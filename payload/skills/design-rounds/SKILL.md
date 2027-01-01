---
name: design-rounds
description: Use when a product or feature is about to get its look settled, when the first screen is about to be designed or built, when an existing screen is being redesigned, or when a choice between visual directions (layout, type, density, chrome, color) has to be made with Dan. Also use when a settled design decision needs to survive past the session that made it.
---
<!-- design-round-guard contract: 3 -->

# Design rounds

## Overview

Dan does not choose a design from prose. Asked to pick between directions described in
words he said: **"I think I need to see renderings of these to get an idea. I'm not
really sure."** A design round is therefore a rendering he can look at and switch
between, never a list of options he is asked to imagine.

**The core rule: one variable per round, everything else held byte identical.** Eleven
rounds settled Ovation's main screen on 2026-09-06, one decision at a time. Rounds that
moved several things at once produced "still not loving any of them" with no usable
signal. Rounds that moved one produced a precise answer every time.

## When to run this

After the PRD is agreed and the screen's content is known, and before the first screen
is built in the real framework. Not earlier: there is nothing to draw until the document
says what is on the screen. Not later: once the screen exists in the real framework
every round costs a rebuild rather than an edit, and the question quietly changes from
what this should look like to what is cheap to change now.

## The eight rules

1. **Render, do not describe.** Build the options and show them. Ask afterwards.
2. **One variable per round.** Everything else identical, produced by one builder, so
   the difference on screen is the only difference there is.
3. **One window, full context, in a switcher.** Draw the whole screen including its
   surrounding chrome, and let him swap options in place. His words: "render the whole
   page. I need the context", then "would it be possible for you to show it to me
   through a switch". A difference you scroll between is remembered; a difference that
   swaps under a frame that stays put is seen.
4. **Color last.** Settle structure, type and density first. "I think I need to nail
   down the design before the color. let's just do black and work on the rest of it
   before the color."
5. **Every objection is a candidate rule.** Check it against the product, and where it
   holds, promote it into a standing rule with its reason rather than applying it once.
   "I don't think I like red because that feels like something is wrong" became a rule
   that red is reserved for the one place something is genuinely wrong.
6. **Count the facts before showing any chrome.** No number may appear twice. A sidebar
   was rejected on sight for stating the same count in two places.
7. **Ask with a picker, never in prose.** EVERY question this skill puts to Dan is an
   AskUserQuestion picker: the choice between rendered options, and equally whether a
   round settled it or needs another, whether an objection should become a standing
   rule, what the next round's one variable should be, and whether the design is done.
   He answers by selecting, so a question asked in a paragraph hands him the work back
   as typing.
8. **Draw the loading state of every screen whose content loads.** It is a frame of its
   own in the round and in the settled design, with a decision saying which kind it is
   and why. Where the layout is known before the data arrives, a skeleton at the real
   content's shape, never a line of loading text; where the data decides the layout (a balance for one person,
   an offer for another), a neutral indicator, or a skeleton of only what every outcome
   shares, because a skeleton of one outcome misleads everyone who gets the other. Past
   a couple of seconds it shows the work is still alive, and a stall becomes an error
   with a retry (the global CLAUDE.md, "Progress & Feedback"; Dan, 2026-11-01).

## Asking for the choice

Every round closes the same way: build the switcher, tell him it is open, then put up
the picker. Not a sentence inviting a reply, not a numbered list in the message.

**The options are not retyped.** `make-switcher.py` writes them beside the page, as
`<out>.picker.json`, and names that file in its output. Read it and use what is in it:
one option per tab, in the switcher's order, labeled as the tab is and described by
what the readout says that option is testing. Typing them out again is a second copy of
two facts already on screen, and it drifts, so the picker ends up naming an option
differently from the tab or giving a different reason for it.

- **One question per call.** Multi question calls have lost answers mid selection. So a
  round that has both a choice to make and a follow up to ask puts up the choice, waits,
  then puts up the follow up.
- The file carries no none of these option, deliberately. The picker's own free text
  answer is the escape hatch, and offering a refusal invites one when the round's job is
  a comparison.
- The one thing it does not give you is the picker's short header chip, so write that
  yourself.

The same applies to every OTHER question the round raises, which is where prose creeps
back in. Carry on with another round or settle here, promote this objection to a standing
rule or apply it once, which variable the next round moves: each of those is a picker with
the concrete candidates as its options, never a question at the end of a paragraph.

## One round is how far to go

Every design gets ONE round whose single variable is how far to go: the direction the request
expects beside an ambitious one, the furthest this screen could realistically be taken (the
`bigger-is-better` skill, "Find the ceiling"). Both are drawn whole in the switcher by the round's
one builder, as any round's options are, and nothing differs between the two tabs but how far the
design goes. Every other round goes on comparing one variable, as rule 2 says. Run it once
structure is settled enough to draw both directions honestly, and before color.

This round is the design job's two version question, asked once, with both versions on screen. So
its question is the bigger is better guard's own picker, never the `<out>.picker.json` one, and it
is the one round that puts up no picker of its tabs:

1. Build the switcher with the two directions, and tell Dan it is open.
2. Make the offer as the `bigger-is-better` skill says ("Making an offer"), with the expected
   direction as the version asked for and the ambitious direction as the bigger version, each with
   what BUILDING it takes: its size, risk, what it removes, its cost and its safety controls.
3. Send the call the offer tool hands back, as it is. Dan answers "As asked", which is the
   expected direction, or "Bigger", which is the ambitious one, and the guard records which.
4. Carry the remaining rounds on from the direction he chose.

Keep the offer's id, which the offer tool's answer names: the settled design records it, under
"The deliverable" below, and that record is how the build that follows is not asked the two
version question a second time.

A design with no further direction to take it in (one confirmation line, a color changed to match
its neighbors) has no such round. Its settled design records the reason instead, and the job gets
its offer or its exemption from the `bigger-is-better` skill as any other job does.

## The tool

`make-switcher.py` builds the switcher page so it is not rewritten, and quietly
weakened, once per round. That is not hypothetical: on 2026-09-07 a hand written
switcher drew a keyboard badge on every tab and had no key handler at all, so it
offered three shortcuts that did nothing, while the round before it had working ones.

```bash
python3 ~/.claude/skills/design-rounds/make-switcher.py spec.json switcher.html
```

The spec names the round, the builder, the options, and the product's captured `chrome`
(below, "No stand ins"), with the round's `fixture` when it has one. Run the script with no
arguments for the exact shape, and see `example/` for a working one. A spec naming no
captured chrome is refused, writing nothing, unless it asks for the shared terminal screen or
names a kind of screen with no product page around it, one `NO_PAGE_KINDS` lists (below, "No stand ins").
Each option is then the captured page with the round drawn into its slot, in an iframe of
its own at the width it was captured at, every option kept in the stage so switching never
reloads one, and a key pressed inside an option still switches.

**A round's files go in this session's scratchpad**, under `<issue number>/round<N>/`: the
builder, the stylesheet, the spec, the switcher and its picker file. They are working files for
choosing with, never screens of the product, so the design round guard never holds a file there,
and needs no issue or branch for it. Name them by their full path, after a cd there, or joined onto
a folder the command names by its full path. The same files written into the project's checkout
are held like any screen edit until Dan answers Settled (claude-config#1191: a round for Slate's
#3718 was refused twice for its own files, and the only way on looked like a skip).

| It gives you | Why |
| --- | --- |
| Tabs, arrow keys, and a jump key per option | Comparing is the whole activity, so it has to be one keystroke |
| A readout naming each option and what it is testing | An option with no stated reason cannot be judged, so the tool refuses one |
| One `buildScreen(variant)` for every option | Makes "everything else identical" structural rather than a promise |
| A page needing nothing from the network | It still renders in a year, on a plane, from a git checkout |
| A refusal instead of a page, on any fault | A switcher with a dead frame or an unwired key looks finished |
| `<out>.picker.json`, the closing picker's options | The tab and the picker entry are the same two facts, so they are emitted once rather than retyped |
| The same scroll position on every option | A round about anything below the fold is compared in place, without scrolling back down after each switch |
| `screenShown(variant, element)`, called after each switch when the builder defines it | The builder always knows which option is on the stage |
| Every option whole, on a stage as wide as the window, scaled with its true width and percentage said when the window is narrower | The part cut off or scrolled away is so often the part being judged (claude-config#1499) |
| A warning when two options draw the same picture, judged on each option's whole page, its root and stylesheets included | A round set on the page root, the theme or the spacing, differs outside the slot (claude-config#1512) |

**A builder that changes its screen after load (a click that opens an editor, switches a
partner, redraws a list) keeps no single global redraw function and reads no global set in
`buildScreen` when a click lands.** Every option is built once, at load, so whatever global
`buildScreen` last set belongs to the LAST option built: a click in option 1 then redraws
option 4, off the stage, and the screen showing does not move (claude-config#1206, from
Dan's Bidspoke partners rounds). Define `screenShown(variant, element)` instead, which the
page calls with the option on the stage and its element after every switch, the first one
included, and redraw from those. In a round drawn in captured chrome it runs inside the option's
own frame, with the element drawn in the slot, each time that option is shown, once its frame
has loaded (claude-config#1522); a throw is said on the page either way. The page also keeps how far each scrolling region was
scrolled across a switch, matched by where each sits in the screen, so no builder needs its own scroll listener.

`bash test-make-switcher.sh` runs its checks, and `run-all-tests.sh` finds that suite on its own. The refusals above each have a test that produces them, including the unwired key.

**The page's own chrome is namespaced `dr-`, and the screen keeps whatever width it
declares.** Both were failures, on 2026-09-08, in one round. The chrome styled a class it
called `frame` with a 1180px ceiling, and the round's builder happened to name its element
`frame` too; separately, the stage is a flexbox, so a screen wider than the stage was
shrunk to fit whatever it was called. Three options declaring 1100, 1440 and 1720 all drew
at the same size, under a readout naming three different widths, and nothing refused,
because the page was structurally perfect. A person spotted that the pictures matched.
So: every class the chrome styles now carries the `dr-` prefix, the round's heading has a
class rather than being a bare `h1` that reached into the screen, and `.dr-stage > *` is
`flex: none` so a screen is laid out at the width it declares rather than squeezed (one
wider than the stage is then scaled down whole, with its true width said, as below). A builder may use any class name
it likes except a `dr-` one. Two tests hold this, one asserting the namespace and one
measuring that a 1400px screen is 1400px on the page.

**Draw an option wider than the window inside an iframe, scaled, and say the scale on
screen.** A screen 1720px wide cannot be shown actual size in a 1330px window, and the
three ways of coping all lie: clamping it draws the wrong width, clipping it hides the
part being judged, and scrolling it defeats the comparison. Scale it, and caption it with
its true width and the percentage, so a scaled option can never be mistaken for a clamped
one. It has to be an iframe rather than a scaled div, because a media query inside a
scaled div answers to the outer window and reports the wrong width, which is precisely the
variable a round about width is testing. The switcher does this for every option: a round in
captured chrome is already an iframe at its captured width, the stage is the window's width, and
an option still wider is scaled down whole with the caption above the stage (claude-config#1499,
from PET #1876, whose 1280 options were cut off at the right in a 1900px window).

## Rounds about a Claude Code mod: the shared terminal

**Read [terminal-rounds.md](terminal-rounds.md) before you write the spec or the builder of a mod's
round, and before you change either.** The terminal ships with the tool, asked for as
`"screen": "terminal"`, and that file holds every call that draws in it. It is not needed for a round
or a settled design about a web page, an app or a message. Without it the
terminal is drawn by hand again, so the options differ in something nobody chose, or the tool
refuses the builder.

## Rounds about a Slack message: the shared drawing

Dan, 2026-12-03, from a session rewording an alert: "in the future, you can just do a slack mock (and
we just keep a standing one so you don't have to build it each time)". The round before it was drawn
in a saved copy of the real channel: 85 MB, six hidden screenshots to find the message in it, and
other people's names and a customer's details on the page. So the drawing of a Slack message ships
with the tool, as the terminal does, and a message code posts to Slack is a kind of round of its own
(claude-config#3971). A message code posts only to our own Slack has no round: its wording is the
session's to choose (Dan, 2026-12-29, claude-config#5957). A Slack round is run only where Dan asks to see a
message, or the message reaches people outside our own Slack, as the `slack-alerts` skill says
under "The wording is yours to choose".

**Read [slack-rounds.md](slack-rounds.md) before you write a Slack round's spec, or put a Slack
message in `settled.json`.** It holds the spec, what each tab says of its message, the checker every
message passes first, and where the sender's name and picture come from. It is not needed for any
other round, nor for a message that is in no round and no settled design. Without it the tool refuses the round, or a message
is retyped by hand and Dan picks words the code does not send.

The tool also refuses a builder declaring `SlackMock` itself, and one calling it from a spec that
did not ask for `"screen": "slack"`. `example-slack/` is a working round, of three invented wordings of one alert.
A Slack round that is run ends like any other, with "Is this design settled?" (below). Nothing yet
holds an edit to a file that words a Slack message, or a commit of one: the tool's refusal is met only
when a round is built. A guard now records, and only records, each such edit and commit it would have
held, and the `slack-alerts` skill says what it records and what a repository adds for it
(claude-config#5091).

## When there is nothing to render

Before round one, name the round's one variable. If there is none, because the change
alters nothing on screen (a prop's value, which data a page hands a component, logic in a
screen file), there is nothing to draw and no round to run. On 2026-10-09 the only route
here was a switcher, so a one prop data change on a page ended in "Is this design
settled?" with nothing in front of Dan (claude-config#1010). So: say in one sentence that
nothing on screen changes, build no switcher, and close one of two ways.

- **A refused edit is waiting** (the design round guard named its id): ask the guard's own
  question about it, one AskUserQuestion with
  `"metadata": { "source": "design-round-guard:<the id the refusal named>", "onScreen": "Nothing on screen changes: <what the edit does instead, in plain words>", "contract": 3 }`
  and the question "Skip design rounds for this issue?". The guard words it, and its answer
  **Not a look change** lets that one edit through, recorded as his word, while
  every other look changing edit stays held. Then send the refused call again, unchanged.
- **Nothing is waiting**: there is nothing to unblock, so ask nothing and carry on.

Since claude-config#2294 the guard decides the logic case itself and the question is no longer
asked for it. An edit to an app's React screen file that the guard's own reading finds changes
only logic (no JSX, no string, comment, number or true or false, no word a look is spelled in, no
stylesheet or swapped import) goes ahead with nothing asked, and is recorded under
`auto:<the call's key>` with why. Dan, 2026-11-05: "If you're confident that nothing on screen
changes don't ask me to make a decision and just skip design rounds automatically". Your own
sentence that nothing changes never lets an edit through: on 2026-11-05 one said so of an edit
adding a refusal message Dan reads (claude-config#2173). So any edit the guard still refuses is
one it could not show leaves the look unchanged, and is asked about as above, with an honest
`onScreen`. Since claude-config#2845 the guard itself passes an edit to a mod hook file that
changes only a message's words (below), so that edit would now go through, recorded.

## What Dan reads first: what changes on screen

Every time the guard's skip question is asked, its metadata carries `"onScreen"`: one plain
sentence saying what Dan will see change, which control or area on which screen ("The Save
button on the invoice screen turns from gray to blue"), or that nothing visible changes and what
the edit does instead. The question leads with it, then asks "Skip design rounds for this
issue?", and names the issue and the file last. Dan, 2026-10-13, shown a question built from a
file path: "I don't know what the file name means or what this change will do"
(claude-config#1138). So the guard refuses to ask without the sentence, or with one that names a
file, and nothing is asked until it is given. A subagent that was refused reports the sentence
with the line the refusal gave it, and the main session asks with it.

When the refused edit was a builder's, on its worktree's starting branch (`worktree-agent-<id>`,
which names no issue), add the number of the issue that builder works on to the skip question's
metadata, `"issue": <the issue number>`, so Dan reads "issue #N in <project> (this builder only)"
rather than the throwaway branch (claude-config#1904). Only what he reads changes: his answer is
still kept for that builder's worktree alone, never for the issue, so another worktree and the main
checkout are still asked. Leave it out when no builder is waiting; an issue that is not a whole
number is refused and nothing is asked.

A Claude Code mod's own hook file (`mods/<mod>/hooks/<file>.tsx`) counts as a screen file, because
it draws Claude Code's panels, but an edit to one that touches none of its JSX and names none of
the words a mod draws with (a color, a frame, a border, a row) is logic and goes through unasked.
So does an Edit, MultiEdit or Write to any mod hook file, `.ts` included, that changes only its
comments (claude-config#1341), and, since claude-config#2845, any edit to a mod hook file that
adds, rewords or removes only the words of a message (a toast, a notification, a refusal's
reason, a tool's result, a picker's question or answers), recorded as an automatic pass naming
those words. Dan, 2026-11-12: "any words". Words inside what the mod draws (a band row, a pane, a
card's text) are part of the look and still held. A shell command writing one that draws is still held whole, since
what it leaves cannot be read before it runs: make a comment only change there with the Edit tool.

## The last step: is this design settled?

Every run that rendered a round ends with one more picker, after the last round and before the
deliverable is written: the question **"Is this design settled?"**. Dan's answer to it is
what lets the build start. The design round guard mod holds every edit that changes how a
screen looks (style files, screen and component files, SwiftUI views) until Dan has
answered Settled for the issue, or has said to skip design rounds for it (claude-config#978,
his words: "claude should never design something without my input").

Ask it exactly like this, one question in one AskUserQuestion call:

```json
{
  "questions": [{ "question": "Is this design settled?", "header": "Design round", "options": [{ "label": "Settled", "description": "x" }, { "label": "Not yet", "description": "x" }], "multiSelect": false }],
  "metadata": { "source": "design-settled", "path": "<a folder or file in the project's checkout>", "contract": 3 }
}
```

- The guard words the question and its two answers itself (Settled, Not yet), naming the
  issue it records for, so what you put there is replaced; the metadata is what matters.
- `"contract": 3` is the version of these steps the guard must know. A session keeps the
  guard it started with while these steps are read fresh, so when the guard answers that it
  predates the steps you read, nothing was asked or recorded: tell Dan, and go on in a new
  session. Asking again in this one gets the same answer (claude-config#1057).
- `"path"`, an absolute path (a relative one is refused, by name), names the project the
  design is for, and the settlement is recorded for the issue its checkout's branch names
  (or the branch, when it names none). Never the folder this session runs in, which can be
  another project altogether (claude-config#1010: a Settled for a trypennie edit landed on
  a Slate issue).
- When the guard refused an edit and this round is for it, give
  `"call": "<the id the refusal named>"` instead of `"path"`: the settlement is then for
  exactly what that edit waits on, the issue the refusal named, as Skip them would be, so
  the edit goes through when you send it again, with whatever new id it gets. With neither,
  it is for the refused edits waiting in this session when they all wait on the same
  answer, and refused when none is waiting.
- When the branch names no issue, say on the default branch, add the number of the issue
  this design is for, in that project, to the metadata as a number,
  `"issue": <the issue number>`, and Dan reads that issue in the question. Beside `"call"`
  it is recorded as well as what the refused edit waits on, never instead of it
  (claude-config#1046: recorded instead, the edit sent again was refused again).
- Only Dan's own choice of Settled records it. Never fill in `answers`, never ask from a
  subagent, and never write anything else to record it: the guard refuses all three, and a
  write to its record. Not yet records nothing: carry on. An answer he types instead of
  choosing counts as Not yet (claude-config#1336): nothing is settled, and what he typed is
  the feedback for the next round. Act on it, answer anything it asks, and ask whether the
  design is settled only once he has seen that round, never straight away.
- Then write the deliverable below. Look changing edits on that issue now go through.

## No stand ins: draw inside the product's real chrome

Dan, 2026-10-19: "No stand ins." A round draws the product's real header, sidebar and controls
(selects, inputs, buttons as they ship), never a copy drawn by hand beside the part being decided,
so nothing in a round is masked and the settled design can be scored against the build pixel for
pixel. A hand drawn copy drifts from the product, and a design that differs from the product
outside the part being decided can never reach 100%.

So capture the chrome before round one, in the main session (a subagent never drives the browser):
open the product's page at the width the round is drawn at, signed in as the person the screen is
for, and run `capture-chrome.js` (beside this skill) by whichever route the session's browser tools
give it. It makes the page one self contained document, every stylesheet the page draws with and every
font and image inlined and every script taken out, and names anything it could not inline in its first
comment. That includes a style rule the browser reads back with empty values and whose source it could
not read or match, which is drawn without those values, often a border (claude-config#5754), and the
open shadow root of any element that has one, which is not copied. A closed shadow root is not copied
either and cannot be detected, so the comment never names one. The comment also names each stylesheet
left out because the page has it switched off, and says when an element's own `style` holds values as
the page drew them, which do not follow a theme (claude-config#5874).

**First, read the page's content security policy and pass it as `csp`** (claude-config#2894). The
capture reads fonts, images and the page's own markup with `fetch`, which the policy governs, and a read
it refuses is reported to whoever the policy names, as the loopback post below was. Page script cannot
see a policy sent as a response header, so read it with `curl -sS -D - -o /dev/null '<the page's URL>'`
and pass the values of its `Content-Security-Policy` and `Content-Security-Policy-Report-Only` lines,
joined by `", "`, or `""` when there are neither. When curl does not get the page itself (a redirect to
sign in, an error), those headers are not the page's: pass no `csp`. Given no `csp`, the capture reads
nothing over the network, inlines its stylesheets alone, and its first comment names every font and
image left out; a read the policy does not allow is named the same way and never attempted.

- **Playwright:** run it with `browser_evaluate`, the file's text wrapped as the function
  `() => (<the file's text>)({csp: "<the policy>"})`. It answers with the document.
- **Claude in Chrome** (claude-config#2774), in the tab the session opened and with nothing typed or
  clicked:
  1. Run the javascript tool on that tab with the file's text wrapped as
     `await (<the file's text>)({saveAs: "chrome-<round>-<yyyymmddhhmm>.html", csp: "<the policy>"})`.
  2. The page saves the document itself, as a download into `~/Downloads`, and answers with one line:
     the file name, its size in bytes, and the first comment.
  3. Check the file is in `~/Downloads` at exactly that size (`stat -f %z`), then move it beside the
     round. If it is not there, stop and tell Dan: Chrome may be set to ask where to save, or to ask
     before a site's second download, and either is his to answer.

**A capture never posts the page anywhere.** No receiver, on `127.0.0.1`, `localhost` or any other
address, and no fetch, beacon or request carrying the page. Twice (2026-11-01 and 2026-11-11) a session
capturing a production admin page in Dan's Chrome started a receiver on `127.0.0.1:8765` and had the
page post a copy of itself there; the page's content security policy refused it and paged Dan, with
nothing for him to act on. The download sends nothing over the network, so a policy has nothing to
refuse. `hooks/chrome-loopback-post-gate.sh` refuses a Claude in Chrome script that names a loopback
address beside a network call.

A theme the page's
own script stamped on `<html>` (a `data-theme`, a `dark` or `light` class) is taken out with the
scripts, so the chrome follows the same theme rule as the built page; one in the markup the server
sent is kept, and the first comment names the theme either way (claude-config#2045). Save it beside the
round as `chrome.html`. A native app's chrome is a screenshot of its real window, `chrome.png`. Name
it in the spec, with where it came from and where the round draws:

```json
"chrome": {"captured": "chrome.html", "from": "<the URL, who was signed in, the date>",
           "slot": "#main", "width": 1280}
```

(for a picture, `"slot": [x, y, width, height]` in its pixels). The round's builder then draws only
what goes in the slot, with the product's own classes and controls. A round about a Claude Code mod
asks for `"screen": "terminal"` instead, the terminal that ships with the tool.

**Each option's frame is as tall as its page, and follows it** (claude-config#1795). The switcher
watches the page's root and sizes the frame from it when the option is shown and whenever the page
changes height, so a step revealing or a list opening after a click grows the frame, and closing it
shrinks the frame again. A captured page whose root or body is `h-full` or `min-h-screen` (Slate's)
has both given an automatic height in the frame, so it reports its content rather than the frame's own
height. So a round needs no `html, body { height: auto }` override in its stylesheet and no builder
resizing its own frame. An area inside the page as tall as its window (a `min-h-screen` panel under a
header) grows whenever the frame does; the frame is not sized again for a growth its own resize caused,
only when the page itself changes, so the part the header adds scrolls inside the frame, as it would in
a window. A picture's frame is its picture's size. A settled design's frames are sized the same way, by
the same code in `chrome_frame.py` (claude-config#1816), except a frame the spec gives a `"height"`,
which keeps it.

**A round whose options belong to different pages is still one round** (claude-config#1536): a panel
in edit mode against a card in view mode, say. List every captured page in `"chromes"`, in place of
`"chrome"`, each with a `"name"`, and have each option name the one it is drawn in, as a settled
design's frames do ([settled-design.md](settled-design.md)):

```json
"chromes": [{"name": "edit", "captured": "edit.html", "from": "<URL, edit mode, date>", "slot": "#panel", "width": 1280},
            {"name": "view", "captured": "view.html", "from": "<URL, view mode, date>", "slot": "#card", "width": 1280}],
"variants": [{"key": "1", "name": "Espresso", "why": "...", "chrome": "edit"}, {"key": "2", "name": "Ink", "why": "...", "chrome": "view"}]
```

Each option is drawn in its own page, into that page's slot, at that page's width, and each page is
carried once however many options share it. It is read and refused by the same code as a settled
design's `"chromes"`, with the same refusals, and a round with one `"chrome"` writes exactly the page
it always did.

**A screen with no product page around it names its kind instead** (Dan, 2026-10-20, on #1393:
"allow named kinds"). The kinds are the ones `NO_PAGE_KINDS` in `design_file.py` lists, each with the line the
switcher shows for it, and no others. A message code posts to Slack is the one that also ships its
own drawing (above, "Rounds about a Slack message"). The round names the kind in `"screen"`, where the
terminal is named, and the width it is drawn at:

```json
{ "builder": "builder.js", "screen": "email", "width": 600, "variants": [ ... ] }
```

`"screen"` takes `"email"`, `"document"`, `"new-product"` or `"slack"`. Each option is then the round's drawing
alone, in a document of its own at that width with no margin, and the switcher says the kind in one
plain line ("An email, with no product page around it."). Every other screen is drawn in the captured
page. The tool refuses, writing nothing: any other kind, naming the allowed ones; a kind with no `"width"`;
a `"width"` without a kind (a captured page's width is its own); and a kind beside a captured chrome,
rather than letting either win, since each says the other is wrong. A screen that sits inside the
product is never a kind: capture its page.

## The deliverable

**Read [settled-design.md](settled-design.md) before you write the settled file, before you change,
copy or commit one, and when Dan may mean to keep a difference between the build and the design.** The settled design is one self contained file in the repository, written by
`make-settled.py` and never by hand. That file holds its spec, how Dan's answer on how far to go is
bound to the branch, where the file is copied, his exceptions, and the decision map. It is not
needed while rounds are still being shown. Without it the chooser is committed as though it were the
design, a hand edit breaks its seal and is held, or decisions nobody owns ship as the old screen.

## Scoring the build against the settled design

Dan, 2026-10-19: "you'd know you're done not when all issues are completed but instead when the
match up score is equal to each other so the designs are exactly alike" (claude-config#1364). The
build is scored against the settled file on two halves, and it matches only when BOTH are 100%:

- **Decisions.** Each decision in the map is checked by a written, automated check run against the
  built page, and is met only when it passes on every frame it is checked on. The map is what is
  counted, never the checks, so a decision with no check reads `UNCHECKED` and is not met. A
  decision too visual for a check says `"verify": "picture"` in the map and rests on the picture
  half; one another test proves says `"verify": "elsewhere"` and `"provenBy"`. Both are listed on
  every score and left out of the count.
- **Pictures.** Every frame, drawn at its own width, beside the build drawing the same committed
  fixture data. A pixel matches when no channel differs by more than 8 out of 255 (Slate's trial,
  #3934: 8 absorbs rounding, while 24 let a blank white page match a beige one at 97%). Area only
  one side has counts as different, and a frame is 100% only when every pixel matches.

The settled file therefore carries two more blocks beside the decision map: `design-frames`, every
frame with its id, title and width in pixels (and a height when the frame is a fixed size rather than
a full page), and, once Dan approves one, `design-exceptions`. An exception is how a deliberate
difference reaches 100% without a new round: it names one decision, one frame, or a region of one
frame, with Dan's own words, the date and where he said them, and the score skips it and lists it
every time. Nothing else excuses a difference.

**Read [scoring.md](scoring.md) before you score a build, write a decision's check, or copy the score
into an app's repository.** It holds the commands, the adapter for a web page, a SwiftUI view and a
mod, and which browser draws. Checks are written with the settled design, before there is a build, so
it is needed then too, and so it is when a tool finds no Chrome or Playwright to draw with. It is not
needed while rounds are still being shown. Without it a frame is pictured half loaded, the two sides draw different data, or a frame that was never measured is read as a match.

**Read [score-gate.md](score-gate.md) before you post a score, and before you close or merge anything
in a design milestone, a design Dan abandons included.** Done is 100% on both halves, and a hook holds
the close. That file holds the post, what the hook refuses and why, and when an update from main keeps
a score. It is not needed while there is no score to post and nothing in a design milestone to close
or merge. Without it the close is refused with no way on that you can see, or an
issue closed below 100% is reopened the next day.

## Common mistakes

1. Describing the options in a message and asking him to choose.
2. Moving two things in one round, then reading "I don't love any of them" as taste
   rather than as the round being unreadable.
3. Stacking the options down one page instead of swapping them under one frame.
4. Opening with color.
5. Rewriting the switcher by hand each round, which is how the working keyboard
   shortcuts were lost between one round and the next. The same goes for the terminal in
   a mod round: ask for `"screen": "terminal"` rather than drawing another copy.
6. Committing the chooser as though it were the design.
7. Building the switcher and then asking for the pick in prose, which turns a one
   keystroke comparison back into a message he has to write.
8. Putting the option choice in a picker and then asking everything else that round in
   prose, which is the same mistake wearing the rule as cover.
9. Retyping the picker's options instead of reading the ones the tool wrote, which is how
   the tab and the picker come to disagree about what an option is called.
10. Ending a round without the "Is this design settled?" picker, or asking it in prose: the design
   is then settled in conversation only, and the guard holds every screen edit after it.
11. Designing only the loaded screen, so the build invents its loading state, usually a
   skeleton of one outcome on a screen whose data decides which outcome it shows.
