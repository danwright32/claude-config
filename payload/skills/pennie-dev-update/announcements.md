# The dev update: announcements for agents

Part of [SKILL.md](SKILL.md), its section 11. A section this text names by number is there.

`gather.js` lists them per `ok` repo under `announcements`: each announce change in the window or
in `heldBack`, plus every one an earlier run kept in the state file because it was only drafted or
had no outcome, whatever its merge date. Each carries `number`, `title`, `mergedAt`, `oldest` (the
merge as a Slack timestamp), `deploy` and `live`, `carried`, `state` (`owed`, or `unknown` with
`why`), `channel`, `text` (the post) and `previousOutcome`, and `needsOutcome` says whether this
run must settle it. A repo whose `announcements` is null was not read (refused, unreachable or a
first appearance): say its announcements could not be read, never that it has none.

For each announcement:

- `needsOutcome` false: say it in one line, "not live yet" or "already sent" or "not being
  announced" as `deploy` and `previousOutcome` give, and ask nothing.
- `state` `unknown`: there is no channel on this Mac to read. Give its `why` word for word, then
  ask the picker below.
- Otherwise read the channel since the merge with `slack_read_channel`: `channel_id` its
  `channel`, `oldest` its `oldest`, `limit` 100, and again with each `next_cursor` the answer
  holds until one holds none. Write each answer, exactly as the tool returned it, to its own file
  in the scratchpad, then compare:

  ```bash
  __CLAUDE_HOME__/hooks/no-network-run.sh node __CLAUDE_HOME__/skills/pennie-dev-update/gather.js posted --gathered <scratchpad>/gathered.json --repo <owner>/<name> --number <n> --read <scratchpad>/announce-<n>-1.txt,<scratchpad>/announce-<n>-2.txt
  ```

  It takes the post from the gathered file, never retyped, and compares words only, because a post
  read back from Slack has its markup, links, bullets and blank lines changed and opens `<!here>`
  (measured 2026-11-25, claude-config#3664). One answer goes in each file, never two: the tool's
  answer is JSON, in which every line break is written as a backslash and an n, and a file that
  parses as JSON holding a `messages` string is compared as that string, decoded, while any other
  file is compared as the text it is (claude-config#3845). Where it says `found`, say "#<n> found posted at
  <time>", the time of the message it is in, which the read shows just before it (`before`),
  given in ET; its outcome is `sent`, nothing is asked, and Dan is told which button to press
  ("Settling it in every session", below). Where it says not found, ask the picker.

A read that failed, or one cut short (a `next_cursor` left unread, or pages the scratchpad does not
hold), is said as that, with the tool's own error or how far back the read reached, and never as
"nothing posted": then ask the picker. `gather.js posted` refuses an empty read for the same
reason.

The picker: one picker per announcement still unsettled, never one for several, naming the PR
number, its title, when it merged (ET) and what the read showed. The options are "Sent" (outcome
`sent`: no later dev update asks about it), "Drafted, not sent yet" (`drafted`: the next run asks
again) and "Not announcing" (`not-announcing`: no later dev update asks about it). Pass each outcome
to the state commit with `--outcomes` (section 10, step 7). An answer that is none of the options
leaves the announcement unsettled, and the state commit refuses the run until it is settled: say so,
and do not record the run.

### Settling it in every session

An outcome of `sent` or `not-announcing` settles an announcement for the dev update only. It stays
in the list at each session start and in `/live` until Dan presses Mark sent or Not announcing on
its own row in the band, "Announcement for agents". No command or tool does that for him.

So whenever this run gives an announcement one of those two outcomes, his answer or a read that
found it posted, put one step for it on the steps card (`mcp__manual-steps__steps`), and say the
same in the reply:

- `sent`: type `/live`, and where it lists the announcement, press Mark sent on its row.
- `not-announcing`: type `/live`, and where it lists the announcement, press Not announcing on its
  row, then press `Confirm: not announcing #<n>` in its place within 10 seconds.

`/live` lists every announcement not settled on this Mac and puts its row in the band, so one it
does not list needs no press now. The exception is one merged within the last day that no card has found live and that
has no draft: it is listed with no row, and `/live` gives it one once it is a day old.

### Draft it now

An announcement that is live and was never drafted has none of those three answers, so Dan chose a
fourth on 2026-11-25: "Draft it now". Before the picker, for each unsettled announcement whose
`live` is true, whose `state` is `owed` and which was not found posted, ask whether it may be
drafted:

```bash
__CLAUDE_HOME__/hooks/no-network-run.sh node __CLAUDE_HOME__/skills/pennie-dev-update/gather.js draftable --gathered <scratchpad>/gathered.json --repo <owner>/<name> --number <n> --drafts <scratchpad>/announce-drafts
```

Where it answers `draftable` true, add "Draft it now" to that announcement's picker as a fourth
option, and it has written the wording, exactly as gathered, to `messageFile`. Where it answers
false, the picker keeps its three options and what the read showed is followed by its `said`, word
for word: an announcement whose wording was changed in its pull request after it merged, or whose
merged wording cannot be read on this Mac's record, is never drafted from here. Show Dan the wording
its description holds now: he settles it with one of the three options.
The check is the one the is it live card makes (`hooks/lib/announce-compare.js`): the wording's
hash against the hash its pull request merged on.

When Dan picks "Draft it now":

1. Call `slack_send_message_draft` with `channel_id` the announcement's `channel`, no `thread_ts`,
   and `message` set to exactly the contents of `messageFile`, every line and blank line as
   written. Read the file for it; never retype the post from the gathered output or the picker.
   Do not run `/no-ai-tells` or `lint-post.js` on it and do not change a word: a draft counts only
   when it is the wording the pull request merged on, and the draft is where Dan reads and changes
   it. Never send or schedule it: the draft tool is the only Slack call made here.
   This is the one call that drafts an announcement, the same one the is it live card asks for.
2. Write the tool's answer, exactly as it returned it, to `answerFile`, then ask what it left:

   ```bash
   __CLAUDE_HOME__/hooks/no-network-run.sh node __CLAUDE_HOME__/skills/pennie-dev-update/gather.js drafted --gathered <scratchpad>/gathered.json --repo <owner>/<name> --number <n> --drafts <scratchpad>/announce-drafts
   ```

   Add `--tool-error yes` when the tool call itself failed: the state commit then judges that
   answer as a failed call too, without being told again. Running `draftable` again for the same
   announcement removes the earlier answer, so write the answer after it. A draft counts only when Slack's answer
   holds a `draft_id`: with a draft already waiting in the channel the tool answers "Draft created"
   with none and keeps nothing (measured 2026-11-25, claude-config#3664).
3. `state` `saved`: tell Dan it is a draft waiting in that channel for him to send and that
   nothing was sent, and pass `<n>=drafted-now` with `--drafts <scratchpad>/announce-drafts` to the
   state commit, which judges the draft again and records it as drafted. Any other `state`: say its
   `said` to Dan, word for word, record nothing for it, and ask its picker again with the three
   options and no "Draft it now". Never pass `drafted` or `drafted-now` for a draft that was not
   judged `saved`.

With the is it live mod loaded, its own hook judges the same draft call and says so in the tool's
answer. Tell Dan what it says, with its reason, whenever it is anything but that the announcement is
saved word for word: the draft differs from the recorded wording, could not be compared with the
recorded wording, is not counted, could not be checked, is kept with its wording unchecked, or was
not saved at all.

The announcement never goes through `lint-post.js`, which refuses @here for the managers' post:
the post for agents opens with @here on purpose, and its wording is the one its pull request
merged on. It is never
pasted into the managers' post either; the change appears there as its `## Changelog` sentence,
like any change managers notice (section 5).

### Finished milestones nobody announced

A feature Dan said yes to announcing can finish with no pull request the merge gate could stop: its
last issue closed by hand, by a commit message, or by a merge on GitHub's page (claude-config#3805).
So `gather.js` also reads every milestone of each repo that announces, whatever that repo's
`status`, and gives them under `milestones`: `read` of `total`, `owed` (each with `number`, `title`,
`why` and `how`) and `unread` (each with `why`). It is null for a repo that does not announce. An
app left out of the post (`"managerUpdate": false`, section 1) has the same under `leftOut`. A
milestone is owed when it has issues and none is open, its description or this Mac's record holds Dan's yes,
and the record holds neither an announcement that merged for it nor his "Not announcing".

- **Name every owed milestone to Dan, on every run until it is settled**, in the words of its `why`.
- **Ask him about each one with its own picker, put exactly as its `how` says.** Word no question of
  your own: an answer to another wording does not count.
- "Not announcing" settles the milestone, and no announcement already listed for agents: one that is
  listed needs its own press ("Settling it in every session", above). After "Announce it", do what
  the end of `how` says: open an issue in that milestone for the announcement and merge the pull
  request that closes it under `changelog/announce`, carrying its post under `## Announcement`.
- **Say every `unread` entry to Dan in its own words**, never that nothing is owed there, and go on
  with the run.

His answers reach this Mac's record when a command naming this skill's `gather.js` next runs in the
session, which the state commit does, so ask before section 10's step 7. When a hook says beside
that command that an answer of his could not be read, tell him.
