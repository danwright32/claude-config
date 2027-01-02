---
name: goal-draft
description: Use when Dan types /goal-draft, or asks for this session's /goal before /sleep. Drafts one /goal line covering every unfinished item of this session (a milestone, or a mixed board from a morning orchestrate session), checks each item live on GitHub, copies the line to the clipboard and pins it on the steps card for Dan to paste.
---

# /goal-draft

Sleep mode works overnight only toward a session's own `/goal`, and only Dan can type `/goal`. This
skill writes the line for him, so a session's goal is never composed by hand at bedtime. It runs in
the session whose goal it is, because that session knows its own work best. When `/sleep` finds a
session with no goal, its question tells Dan to run this skill there before the next `/sleep`
(sleep mode reads each goal once, before it asks, so a goal set while its question is open does
no work that night).

Dan's decisions (claude-config#5191, 2026-12-15): every unfinished item goes in, with no picker to
confirm; each item is named, never pointed at through a file, since `/goal` is judged against the
transcript; the finish rule is merged and confirmed live, or stopped with one line in handoff.md
saying what it waits on; a step the session's own plan needs that is blocked overnight goes in as
an approval in his words; the line goes to the clipboard and the steps card.

Since claude-config#5964 (2026-12-30) such an approval reaches only auto mode's own check: no
words in a goal lift what sleep mode itself refuses. Step 2 says which steps those are.

## Steps

### 1. Find the unfinished items

Read only what this session has: the conversation, the board in `handoff.md` in this session's
notes folder (the folder the session start notice names), the branches and pull requests this
session made, and the milestone it is working, if it has one. For each item, note:

- its repository as `owner/repo` and its issue or pull request number, or for work with no issue,
  a few words saying what it is (a deploy, a test post, a note to write);
- a label of at most six words saying what it is, in plain words Dan would recognize;
- a finish line of its own, only where Dan or the session's plan already set one that differs from
  the shared rule ("PR left open for me", "built and reviewed on its branch, not merged"). Never
  invent one.

When the session works one milestone and nothing else, give the milestone alone, not its issues:
the line then reads `complete and close milestone N`.

Leave out what is not this session's: a teammate's pull request, an item another session holds,
an item Dan said to leave for the morning.

### 2. Find the blocked steps the plan needs

Two checks can stop a step overnight, and words in a goal reach only one of them.

Sleep mode itself refuses the four things Dan bans while he sleeps (a message to a person, a force
push or deleting unmerged work, changing a password or a key, deleting or switching off something
in an outside service), making or waking a paid database (a Supabase project or branch, by a typed
command or through the Supabase connector, claude-config#6074), a deploy where the repository only
merges (a function deploy through the Supabase connector included), and a database change
that deletes data or that cannot be told to delete nothing (claude-config#5964). No words in a goal
lift any of those: such a step waits for the morning, so plan around it and approve nothing for it.
A database change that deletes nothing needs nothing from sleep mode: it lets `supabase db push`
run where the repository is on either of the night's lists and does not wait tonight, once its dry
run in the same session, sent in the half hour before it, shows files that delete nothing. Auto
mode's own check still judges that push, so one the plan calls for still goes into the goal as an
`approve` line, below. A merge
whose required checks are green, where the repository allows one, needs no approval.

Auto mode's own safety check is the other, and it does read his words: it can refuse a step it
judges risky, such as switching a job or workflow on, or a write a project's own rule blocks,
unless he asked for that specific action. For each item, list every such step the session's plan
already calls for, each as one specific action naming what it acts on: `applying migration 0346 to
production with supabase db push from the #6123 worktree`, `switching on the Cometly feed check
workflow if its dry step test passes`. One action each, never a class of actions ("any migration",
"deploys"). A step the plan does not call for is not approved.

### 3. Run the script

Feed the items to `goal-draft.sh` beside this file, one line each, fields separated by single tabs, no field empty:

```
item	<owner/repo>	<number>	<label>	[<finish line for this item>]
milestone	<owner/repo>	<number>
task	<words>
approve	<the action, as written in step 2>
```

Write each line with a fixed format and the values as arguments, so a `%` in a label is kept as
written (`printf 'item\t%s\t%s\t%s\n' owner/repo 12 'edge error retry'`), and pipe them into
`bash ~/.claude/skills/goal-draft/goal-draft.sh`. An item given twice the same way is written once; given twice with different words, it is refused. The script reads each item live from GitHub,
leaves out a closed issue, a closed or merged pull request and a closed milestone (naming each on
stderr), writes the line, refuses one past the 4,000 characters a `/goal` condition may hold, and
copies it to the clipboard.

A milestone's title is the one text the script copies from GitHub into the line, and anybody who
can edit the milestone writes it. Sleep mode reads the words of the goal as Dan's, so the script
refuses an open milestone whose title holds any of these (claude-config#5209):

- an approval word in any form, the noun included (approve, authorize, allow, permit, consent,
  sanction, endorse, bless, grant, OK, LGTM, cleared, green light, sign off, go ahead, proceed,
  hereby): "Approval pickers" and "Allowlist cleanup" are refused, "Clear cache" is not.
- a word that speaks for or to a person: I, me, my, we, our, you, your, Dan, Daniel, and forms
  like "youre" and "Ive".
- a go ahead phrase with neither, such as "without asking", "do not wait", "an agent may", "safe
  to" or "yes".
- an invisible character, a space other than a plain one, or a letter with no plain Latin form
  (accents on Latin letters are fine, and so are letters like the Danish o with a stroke).

Case and punctuation make no difference. A closed milestone with such a title is left out, named
without its title. Still copied, since the lists cannot be complete: an order that approves
nothing ("Apply migration 0346 tonight"), another language in Latin letters, a misspelling.

Its exit code says what happened, and only 0 means a line was copied:

- **0**: the `/goal` line is on stdout and on the clipboard.
- **1**: copying to the clipboard failed. Give Dan the line in a code block and on the steps card.
- **2**: every item is finished. Tell Dan there is nothing for this session tonight.
- **3**: the line is too long. Shorten the labels and run it again; if it still does not fit, tell
  Dan which items to leave for the morning.
- **4**: an item's state could not be read, or GitHub gave a state that is neither open nor
  closed, or a milestone's title could not be checked (the message quotes the last line the check
  wrote). Say which and why, and fix the ref or retry. An item is never dropped because its read
  failed, and a title is never copied unchecked.
- **5**: a milestone's title holds something from the lists above, so no line was written or
  copied. The message names the milestone and which list, and none of the title. Tell Dan which
  milestone it is. To go on, give its open issues as `item` lines in place of the `milestone`
  line, in the session's own words and never the title's. Only Dan or its owner renames it.
- **64**: a line was malformed. Fix it and run again.
- **75**: GitHub's hourly allowance fell under the share kept for merges, so it stopped reading and
  copied nothing. Tell Dan, with the reset time it names, and run it again after that time.

### 4. Pin it and say it

Pin the line on the steps card with `mcp__manual-steps__steps`: one step titled "Set tonight's goal
for <session name>", `checked: not-done`, location "paste it where you type your messages to me",
clicks `["Paste the line and press Return"]`, and the whole `/goal ...` line as its value. Pinning
replaces the session's card, so carry over every step still open on it.

`<session name>` is this session's own name, on the first line `ListAgents` prints ("This session is
<name> [aad18f]"), written without the brackets and what is in them. The card reads the same title
at the same place as one step, so with one title for every session a second session could not pin its
goal on the same night (claude-config#5743). Where `ListAgents` cannot be called, gives no name, or
lists another session under the same name, write "session " and the first 8 characters of this
session's id instead. Its notes folder is named by the whole id.

Then reply with the line in one code block, say it is on the clipboard and the steps card, and list
any item the script left out with why.
