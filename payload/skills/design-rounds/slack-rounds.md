# Design rounds: rounds about a Slack message, the shared drawing

Part of [SKILL.md](SKILL.md), its section of the same name, which says when a Slack round is run.

```json
{ "builder": "builder.js", "screen": "slack", "width": 1000,
  "project": "<the root of the project's checkout>",
  "variants": [ { "key": "1", "name": "Names the step", "why": "...",
                  "kind": "alert", "urgent": false, "message": { "text": "..." } } ] }
```

```js
function buildScreen(variant) {
  return SlackMock.channel({ channel: "ops-alerts", messages: [variant.message] });
}
```

**One tab per message, or per wording of one message.** Each variant carries the payload the code
sends, taken from the code (run it, or its test, with the longest values it can produce) and never
retyped. The builder states the channel and hands the payload over; how Slack looks is the drawing's,
so two rounds cannot differ in it. The picker file is written as for any round.

**A message is drawn once it passes the checker** (claude-config#5091). Before it writes anything, the
tool hands each tab's `message` to `check_alert.py` of the `slack-alerts` skill, with the app's name
as the project records it: its text, and the words of its blocks and attachments where it has them.
So each tab says what its message is:

| The tab holds | What it says |
| --- | --- |
| `kind` | Which kind of post it is: `alert`, `recovery`, `reminder`, `digest` or `request` |
| `urgent` | `true` or `false`, on an alert and on a reminder, whose mention depends on it |
| `alert` | Which of the project's alerts it is, where the spec names the project's record |
| `message` | The payload the code sends, one message to a tab |
| `names` | Where a list line shows a name somebody typed (a step, a task, a file), list each such name in the tab's `names`, as the code was handed it. A list line that is only one of them is left out of the wording's length. Never list words the code wrote (claude-config#5940) |

A project that keeps a record of what its alerts may do beyond the standard (the `slack-alerts` skill,
"A project's record") names it in the spec as `"record"`, by its path from the project's root, with
every alert the project posts in `"alertKeys"`. The tool refuses, writing nothing and naming each tab
with every rule its message breaks: a message that fails a rule, a tab with no `kind`, an alert or
reminder with no `urgent`, a tab with no `message` or one sent as blocks with no text, a message
sent with `"mrkdwn": false` (Slack shows its asterisks as typed, so no first line is bold), an `alert`
that the spec's `alertKeys` do not hold or that is named with no `record`, a record that is missing,
outside the project or that the checker cannot read, a `names` that is not a list of texts or that
holds an empty one, a listed name the message does not show on any one line, and a checker that is
not there or that ends as neither a pass nor a fail. A pass is the checker's own `OK:` line with exit
0, so a checker file that was emptied, and exits 0 having read nothing, passes no message.

**Every wording Slack shows is judged.** The text alone is the message where nothing else is sent.
Slack shows blocks in the channel in place of the text, and the text in a notification, so a message
sent with blocks is judged twice, once on each, and the refusal says which one broke a rule ("in its
blocks", "in its text"). Attachments are shown under the message and are judged with it. The tool
reads the words of blocks as Slack shows them: a header as a bold line, a section's text and fields,
a context's text, rich text with its bold, lists and links, a picture's title, and a button that opens
a link as that link. The label of a button that acts (Approve, Retry) is shown too. It is no line of
the message, so it is counted toward the wording: the tool adds the labels to the count the checker
gives in its `OK:` line and holds the sum to the limit that line gives, and a round over it is refused
under `wording-length`. Of an attachment the tool reads `pretext`, `author_name`, `title`, `text`,
each field's `title` and `value`, `footer` and its blocks, in the order Slack lays them out. A block
or element of any other type, a `plain_text` object holding markup, an attachment's older `actions`,
a part of an attachment that is neither read nor known to carry no words (its color, its pictures,
its links), and a field part that is not text are refused as unread, since their words would go
unjudged. A message of blocks alone is still refused: its blocks could now be judged, but none of
their words are drawn (claude-config#4343), and Slack would have no text for the notification.

**A tab carries one message, and the drawing draws no other text.** A second payload anywhere else
in the tab (a `reply`, a list of `messages`, a `text` beside the `message`) is refused, whether or
not it would pass: give a reply, a recovery or the next message of a list a tab of its own, with its
own `kind`. The tool hands the drawing the texts it judged, as `SlackMock.checked`, frozen, and
`SlackMock.channel` throws on a message whose text is not among them, so a builder that draws
anything but its tab's `message` shows its refusal on the page in place of the message.

**What this does not do.** It stops a builder's honest mistake, and it does not stop a builder
written to get round it. A builder that replaces `Array.prototype.indexOf`, that puts words where the
drawing shows them unjudged (a block's `type`, which the dashed line names, or the channel's name),
that adds `"mrkdwn": false` to a judged text, or that adds elements of its own beside the drawing
still draws them. The tool judges the tab's copy of the message, and reads the builder only for the
drawing's name. So keep a Slack round's builder to the three lines above.

Fix a failing message in the code that words it, then put the payload the code sends in the round:
never reword the tab alone, and never add an entry to the project's record to make one pass.
`make-settled.py` holds each frame's `variant` to the same, naming the frame.

| The payload holds | The drawing shows |
| --- | --- |
| `text` | Slack's markup as Slack reads it: `*bold*`, `_italic_`, `~struck~`, `` `code` ``, a fenced code block, `<https://address\|label>`, a bare address, a line starting `>`, `<!here>`, `<@U123>`, `<#C123\|name>`, the three escapes `&amp;` `&lt;` `&gt;`, and list lines as the lines they were sent as. With `"mrkdwn": false`, the text as typed, which the drawing can show and the tool refuses in a round (above) |
| `blocks` | Not drawn yet (Dan, 2026-12-03: "Text first, blocks next"; claude-config#4343 adds them). Slack shows blocks in place of the text, so a message sent with them carries a dashed line in the drawing's own colors, counting the blocks and naming their types ("3 blocks are not drawn yet: header, section, actions."), under the message's text where it has one, and the strip says which of the two is on the page |
| Anything else | Left out, and named in a strip under the message, once for the option: attachments, a message's own `username` or icon, a reply in a thread (drawn in the channel), an emoji code outside the short list the drawing holds (shown as typed), and a person or channel given only by id |

`SlackMock.channel` takes `channel` (its name), `messages` (a list, each drawn whole, oldest first)
and `time` (shown on each, "9:41 AM" when left out, so a round never depends on the clock). Every
option is drawn on Slack's light theme and its dark theme, light above dark, with no control to
switch them. A long message is drawn whole; the fold Slack puts on a very long one is not drawn. A
modal or an app's home tab is not a message, and has no drawing here. A mistake in the payload (no
text and no blocks, blocks that are no list, a block with no type, a text the tool did not judge)
throws, and the switcher shows the builder's words on the page.

**The sender is the app that really posts** (Dan, 2026-12-03: "The real app's"). The spec names the
project's checkout in `"project"`, and the tool reads the app's name and picture from that project's
own CLAUDE.md (its AGENTS.md where it has no CLAUDE.md), under a heading reading "Slack apps":

```markdown
## Slack apps

- Harbor Alerts: `docs/slack/harbor-alerts.png`
```

One list line per app: its name as Slack shows it, then a colon and its picture's path from the
project's root, in backticks (png, jpg, gif, webp or svg, at most 512 KB; the page carries it, so
nothing is fetched). A line with a name alone records no picture. Where a project records more than
one app, the spec names the one that posts in `"app"`. A project that records none gets a neutral
stand in, and the switcher's line about the kind says so; record the app before the next round
rather than drawing a name by hand. The tool refuses, writing nothing: a Slack round naming no
project, a folder that is not there or holds neither file, several apps with none named, an app that
is not recorded, and a picture that is missing, outside the project, not a picture or too large.
