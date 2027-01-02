# Telling agents about a change

Everything built is checked for whether the people who use it should be told (Dan, 2027-01-01,
claude-config#6206: "every new thing we build should check if we should announce it to agents moving
forward").

This file is the one home of that rule. The global rules, the feature interview, `/plan-lite`,
`/plan-council`, `/milestone`, `/next-issue` and the dev update point here, and where one of them
differs, this file is right. In a repository that announces, the merge gate holds the rule, and its
refusals say what is missing.

## The question

**Must or can the people who use this app do something differently because of this change?**

The merge gate and the feature interview's picker word it as "agents must or can act differently",
since agents are who a post reaches. A new screen, button or step, one that moved, and a workaround
they can stop using are each a yes. A change they would see and carry on as before is a no.

## The two answers

### Yes

The label is `changelog/announce`. The pull request carries the sentence for managers and, under
`## Announcement`, the whole post for agents:

    ## Changelog

    Agents can now filter the lead list by state.

    ## Announcement

    @here
    **Filter the lead list by state**
    You can now pick one or more states at the top of the lead list, and only those leads show.

    Your choice stays on until you clear it.

    ## Tests

    The filter's own tests pass, and it was tried on the full list.

- Write the post before the label goes on: the label is refused on a description with no post.
- Put another heading after the post, such as `## Tests`. Until claude-config#6219 is built, a
  session link at the end of the description is read as the post's last line when no heading
  stands between them, and it reaches the Slack draft.
- The first line is `@here` alone. The next is a bold line naming the change, then what agents can
  do now, in their words.
- Use only bold, italics, one level of bullets or numbers, and links. No dash as punctuation. Run
  `/no-ai-tells` on it.
- Nobody approves the wording first. Once the change is live the post is saved as a Slack draft,
  and Dan edits it there and sends it himself.

### No, but noticeable

The label is `changelog/visible`. The pull request carries the sentence for managers and, under
`## Agents`, one line: `No: <reason>`, with the reason in plain words on that same line.

    ## Changelog

    The weekly report loads in about a second.

    ## Agents

    No: the report looks and works as before, only faster.

A change nobody would notice is `changelog/technical` or `changelog/none`, which need no answer.

To turn a no into a yes, take the `## Agents` part out, write the post, then change the label. The
merge refuses a no beside the announce label.

## When to ask it

1. **At discovery or planning.** For a feature, whether it is announced is Dan's answer, to the
   picker in item 7 of `~/.claude/skills/feature-discovery/SKILL.md`. Where that interview did not
   run, the plan's interview puts the same picker.
2. **When the pull request is written.** Each pull request answers for what it changes itself, and
   the session writing it decides without asking Dan. A phase agents cannot use yet is a no whose
   reason says so. Where Dan answered `Not announcing` for the feature, that is the reason.
   One pull request is not the session's to decide: the one that closes the last open issue of a
   milestone whose description says `Announce to agents: yes`. It carries the announcement for the
   whole feature, and the merge refuses it without one unless an earlier pull request of the
   milestone merged with it, or Dan declines in the picker the refusal gives.

## Whether the repository announces

    node ~/.claude/hooks/lib/dev-update-registry.js announce-channel <owner/name>

- **A `channel`**: it announces, and everything above applies.
- **`"state": "ok"`, an empty `channel` and `"bad": false`**: it names no channel, so neither the
  announce label nor an `## Agents` line is used there. If people use the app and the answer is yes,
  say so to Dan in one line: what changed for them, and that this repository has no announcements
  channel, so nobody will be told unless he tells them. Never stay silent about it. A builder says
  it in its report.
- **Any other `state`, or `"bad": true`**: whether it announces is not known. Say that, with the
  `why` it prints, never that the repository does not announce.
