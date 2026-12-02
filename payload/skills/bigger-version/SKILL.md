---
name: bigger-version
description: Use before any job that changes files (a number goal, a new feature or screen, a bug fix, a visual design, upkeep), after any interview and before the plan or the first change. Finds the ceiling of what was asked for and offers two versions, the one asked for and a bigger one, as a picker of their own. Not for a lookup, an answer, a draft message or a small mechanical edit.
---

# Bigger version

Dan's request, in his words (2026-12-02): "anytime we build something, I want you to upgrade it to
a delusionally good version of it. Like if I ask you to help me increase speed by 10%, your job is
going to be to change it to 100% without me needing to say that. If I ask you for x you should 10x
it, essentially."

So before a job that changes files starts, work out the best that thing could realistically be (its
ceiling) and show Dan two versions: the one he asked for and a bigger one. He picks, and the work is
built, or planned, for the version he picked. Where an interview runs first (`feature-discovery`,
`/plan-lite`, `/plan-council`), the two versions come after the interview and before the draft, so
the plan is written for the pick and not rewritten after it.

## Classify the job

First decide whether the job is exempt. These are exempt by nature, and get no picker:

- a lookup (where is it, what does it say, what happened);
- an answer (an explanation, an opinion, a recommendation with nothing built);
- a draft message (a reply, a post, an email, an issue comment);
- a small mechanical edit, one whose whole content follows from the ask with no choice left to
  make: a typo, a rename, a version bump, a line moved where Dan said.

When unsure whether an edit is small and mechanical, it is not: offer the two versions.

Otherwise name the kind of work, one of five, by what was asked for. The kind decides what "bigger"
means:

- **Number goal** (faster, cheaper, fewer, more): a far higher target on the SAME goal, the same
  measure in the same direction. A different goal is not a bigger version of this one.
- **New feature**, a new screen included: a bigger idea, what the feature would be at its best for
  the people using it, not more settings on the small one.
- **Bug fix**: the deeper fix that improves the system around the bug, so the class of fault cannot
  recur, not only the patch for this instance.
- **Visual design**: the design taken to the bar of the best comparable product, usually across the
  whole flow the screen sits in rather than the one element asked about.
- **Upkeep** (an upgrade, a cleanup, a migration, a config change): the version that removes the
  reason the upkeep keeps coming back, not one more round of it.

Then name what the thing is for, one of six: customer screen; internal tool screen; alert or
automated message; background job; config and tooling; integration or data. What it is for
sets where the ceiling sits and what the risk is: a customer screen's risk is what customers see, an
alert's ceiling is that it speaks only when Dan has something to look into, a background job's is
that it never needs a person.

A job that spans kinds takes the kind of the main thing asked for. State both labels in the picker,
so a wrong classification is visible to Dan before anything is built.

## When the picker cannot come first

Dan decided these three cases on 2026-12-02.

- **Urgent**, something live is harming people now ("Patch first, deeper fix right after"): ship the
  patch first. Once it is live, offer the two versions for the deeper fix.
- **Nobody at the prompt**, the session is in away or asleep mode or the run is headless ("Build as
  asked, save the offer"): build the version asked for, and write the bigger version, with its
  ceiling and every field from "Write the two versions", into the report Dan reads on his return,
  so he can pick it then. Never wait on a picker nobody can answer.
- **Agents** ("Agents propose, you pick"): a dispatched agent never shows a picker. It builds the
  version its brief names and puts any bigger idea in its report for the session that dispatched
  it, which offers it to Dan.

## Find the ceiling

The ceiling is the best this thing could realistically be, set by the constraints that are really
there (the platform's limits, the data, the work that cannot be skipped), never by the size of the
ask. The bigger version aims at the ceiling. It never comes from a fixed multiplier: "10x" is the
spirit of the request, and a target picked by multiplying is a guess with no basis.

- **Where a measurement exists, measure before building.** For a number goal that is the number
  itself: time the thing, count the calls, read the bill, and find where the total goes. Take
  several readings, never one, and record what else was running on the machine. The floor is what
  remains once everything avoidable is gone; that floor is the ceiling, and it is labeled measured.
- **Where no measurement exists, research.** Read the code and its history, the platform's
  documented limits, and how the best comparable products do it. Label the result estimated, and say
  what it rests on in one line, so Dan can tell a measured ceiling from a reasoned one.
- **Name what sets the ceiling.** One sentence naming the constraint that stops it going further
  (the network round trip, the vendor's rate limit, the data that does not exist yet). A ceiling with
  no named constraint has not been found.
- **Scale the digging to the job.** A one file fix earns a few minutes of reading. A new feature
  earns a look at how others solve it. A number goal earns a real measurement. A milestone earns all
  three. Stop when more digging stops moving the ceiling.

When the version asked for is already at the ceiling, say so and give the basis. Never invent a
bigger version to fill the second option: the picker then offers the version asked for, and a second
option to look again for a ceiling, with the basis for why there is none in the question.

## Write the two versions

Each version states, in this order:

- **What it is**, in a sentence Dan could repeat.
- **Size**: roughly how many files and lines, or, for one too large for a single reviewable change,
  how many phases.
- **Risk**: what could break and who would see it.
- **What it removes**: a list, or "nothing" said outright. Removing something people use is its own
  line at the start of that option's description, never folded into the rest.
- **New recurring cost**: money, minutes, calls to a paid service, or "none".

The bigger version also states its ceiling, labeled measured or estimated with its basis, and what it
promises: a number with its unit and direction where there is one, otherwise a sentence.

Then mark the one you honestly believe is right, with one line of why. That is often the bigger one
and sometimes not: a risk out of proportion to the gain, or a cost Dan never asked to carry, is a
reason to recommend the version asked for, and saying so is the job.

Hard limits on a bigger version:

- No recurring cost Dan did not ask for, unless it is named in the option and a free route sits
  beside it.
- No loosened security, permission, compliance or data safety control. A bigger version that needs
  one is not offered.
- One too large for a single reviewable change is offered as a milestone, one phase per reviewable
  change, never as one change.

Show the two versions as one AskUserQuestion picker of their own, never folded into another question.
Show it even when Dan's message already said how far to go: what he asked for is one of the two
options, and the picker is how he sees the other. The question names the kind and what it is for.
Each option's label names the version and carries the recommendation; its description carries the
fields above. When Dan types an answer instead of picking, answer it, then show the picker again:
only a pick of one of the two settles which version is built. Name the version picked in the plan and
in the pull request description.

An invented example. Asked to make a report page a tenth faster (number goal, internal tool screen),
the session timed the page five times: 4.1 seconds on average, 3.7 of it waiting on 38 queries run
one after another that one joined query returns in 0.2 seconds, and the other 0.4 rendering the
page. The slowest of the 38 queries takes 0.4 seconds. The question reads "Report page speed
(number goal, internal tool screen): which version?" and its two options are:

- **Version asked for**: cache the slowest query, saving its 0.4 seconds. 1 file, about 30 lines.
  Risk: a stale figure for up to a minute. Removes nothing. Recurring cost none. Promises 4.1 to
  3.7 seconds.
- **Bigger version (Recommended)**: replace the 38 queries with one. 4 files, about 200 lines. Risk: the joined query is new, so the totals are
  checked against the old page on the same data before it ships. Removes the per query loader.
  Recurring cost none. Ceiling measured: 0.6 seconds, set by the one query and the page render.
  Promises 4.1 to 0.6 seconds. Recommended because it reaches the measured floor for no recurring
  cost, and the risk is caught by one comparison.
