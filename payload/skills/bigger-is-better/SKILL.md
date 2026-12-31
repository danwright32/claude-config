---
name: bigger-is-better
description: Use before any job that changes files (a number goal, a new feature or screen, a bug fix, a visual design, upkeep), after any interview and before the plan or the first change. Finds the ceiling of what was asked for and offers two versions, the one asked for and a bigger one, as a picker of their own. Not for a lookup, an answer, a draft message or a small mechanical edit.
---

<!-- The parts between shared:begin and shared:end are also the team's copy of this skill, built and
published by tools/shared-skill/publish.py: they name no guard step or tool, no issue number and no
project, and call Dan "the user". The publish refuses a shared part that does. -->
<!-- shared:begin -->
# Bigger is better

Dan's request, in his words (2026-12-02): "anytime we build something, I want you to upgrade it to
a delusionally good version of it. Like if I ask you to help me increase speed by 10%, your job is
going to be to change it to 100% without me needing to say that. If I ask you for x you should 10x
it, essentially."

So before a job that changes files starts, work out the best that thing could realistically be (its
ceiling) and show the person you are working with (called the user from here on) two versions: the one they
asked for and a bigger one. They pick, and the work is built, or planned, for the version they
picked. Where an interview or a planning step runs first, the two versions come after it and before
the plan is written, so the plan is written for the pick and not rewritten after it.
<!-- shared:end -->

Here the user is Dan. Where an interview runs first (`feature-discovery`, `/plan-lite`,
`/plan-council`), the two versions come after the interview and before the draft.

<!-- shared:begin -->
## Classify the job

First decide whether the job is exempt. These are exempt by nature, and get no picker:

- a lookup (where is it, what does it say, what happened);
- an answer (an explanation, an opinion, a recommendation with nothing built);
- a draft message (a reply, a post, an email, an issue comment);
- a small mechanical edit, one whose whole content follows from the ask with no choice left to
  make: a typo, a rename, a version bump, a line moved where the user said.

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
alert's ceiling is that it speaks only when the user has something to look into, a background job's
is that it never needs a person.

A job that spans kinds takes the kind of the main thing asked for. State both labels in the picker,
so a wrong classification is visible to the user before anything is built.

## When the picker cannot come first

- **Urgent**, something live is harming people now: ship the patch first. Once it is live, offer the
  two versions for the deeper fix.
- **Nobody at the prompt**, the user is away or asleep or the run is headless:
  build the version asked for, and keep the bigger version, with its ceiling and every field from
  "Write the two versions", where the user will find it on their return, so they can pick it then.
  Never wait on a picker nobody can answer.
- **Agents**: a dispatched agent never shows a picker. It builds the version its brief names and
  puts any bigger idea in its report for the session that dispatched it, which offers it to the
  user.
<!-- shared:end -->

### With the guard

Dan decided these three cases on 2026-12-02, and the guard carries each one out.

- **Urgent** ("Patch first, deeper fix right after"): the patch ships under the guard's urgent
  pass. Once it is live the guard has you ask Dan about the deeper fix. "An urgent patch" below has
  the steps.
- **Nobody at the prompt**, the session is in asleep mode or the run is headless ("Build as
  asked, save the offer"): make the offer, so the bigger version is stored with its ceiling and
  every field from "Write the two versions". Where his standing answer settles the offer, claim it
  and build the version the tool names, and list it under "Decided for you". Where the offer still
  waits on him, have the guard release the job, build the version asked for, and say in the
  report Dan reads on his return that the bigger version waits as the guard's question. "While Dan
  is away" below has the steps. A session at the prompt in away mode gets no release until #5019 lands (Dan, 2026-12-11): ask him the picker there.
- **Agents** ("Agents propose, you pick"): an agent makes an offer with the tool only when its
  brief asks for one. It then starts work on neither version, and hands the offer's id back in its
  report with both versions: the tool says the same, and only the main session asks Dan. "When an
  agent builds" says how its build is put under his pick.

<!-- shared:begin -->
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
  what it rests on in one line, so the user can tell a measured ceiling from a reasoned one.
- **Name what sets the ceiling.** One sentence naming the constraint that stops it going further
  (the network round trip, the vendor's rate limit, the data that does not exist yet). A ceiling with
  no named constraint has not been found.
- **Scale the digging to the job.** A one file fix earns a few minutes of reading. A new feature
  earns a look at how others solve it. A number goal earns a real measurement. A large project, one
  offered in phases, earns all three. Stop when more digging stops moving the ceiling.

When the version asked for is already at the ceiling, say so and give the basis. Never invent a
bigger version to fill the second option: the picker then offers the version asked for, and a second
option to look again for a ceiling, with the basis for why there is none in the question.

## Write the two versions

Each version states, in this order:

- **What it is**, in a sentence the user could repeat.
- **Size**: roughly how many files and lines in all. One too large for a single reviewable change
  gives the same two numbers for the whole of it, and says how many phases in its What sentence.
- **Risk**: what could break and who would see it.
- **What it removes**: a list, or "nothing" said outright. Removing something people use is its own
  entry in that list, never folded into another entry or into the rest.
- **The files it deletes**: the path of every file the version deletes, each written from the root
  of the repository. They are a list of their own, beside what it removes: an entry of what it
  removes is a sentence about what people lose, and covers no file.
- **New recurring cost**: money, minutes, calls to a paid service, or "none". With any cost, say
  what kind it is: machine time on something already paid for, new spending, or upkeep a person
  must do. Checks billed by the minute are new spending.
- **Safety controls**: each security, permission, compliance or data safety control it touches, or
  "none touched".

The bigger version also states its ceiling, labeled measured or estimated with its basis, and what it
promises: a number with its unit and direction where there is one, otherwise a sentence.

Where there are two versions, each also states what the user is shown to choose on:

- **What you get**: what it gets once built ("Loads in 3.7 s"), with the number where there is one.
  For the bigger version that is what it promises. Where both start from one figure ("4.1 s"),
  give that figure once and the change each version makes from it ("10% faster").
- **The plan**, in plain words for someone who does not write code, in a few sentences.
- **What could break, and who would notice**, each in a few words.

Then mark the one you honestly believe is right, with one line of why. That is often the bigger one
and sometimes not: a risk out of proportion to the gain, or a cost the user never asked to carry, is
a reason to recommend the version asked for, and saying so is the job.

Hard limits on a bigger version:

- No recurring cost the user did not ask for, unless the bigger version's New recurring cost line
  names it and the version asked for carries none, so a free route sits beside it.
- No loosened security, permission, compliance or data safety control. A bigger version that needs
  one is not offered.
- One too large for a single reviewable change is offered as phases, one phase per reviewable
  change, never as one change.
<!-- shared:end -->
<!-- shared:insert plugin-only.md -->

### With the guard

The two numbers of Size are the two the offer tool takes. The picker shows what each version removes
in a Takes away fact, each version's entries on its one line with a semicolon between them, and has
no such fact when neither version takes anything away. It shows the files each version deletes in a
Deletes fact, how many and the first two by path, and has no such fact when neither version deletes
a file. The page that explains the two versions lists every one. A version offered as phases is
offered as a milestone, and a milestone earns all three kinds of digging in "Find the ceiling".

The two versions reach Dan as one picker of their own, never folded into another question, and the
guard words it: you make the offer with its tool and send the call the tool hands back, as "Making
an offer" below says. Never write this picker yourself, except where "A session with no offer
tool" below says to. Make the offer even when Dan's message
already said how far to go: what he asked for is one of the two versions, and the picker is how he
sees the other. Only a pick of one of the two settles which version is built. Name the version
picked in the plan and in the pull request description.

## Making an offer

Call the offer tool, `mcp__bigger-is-better__offer`, once for the job. Write its fields in the order
the tool lists them. The order is the point: the evidence comes first and the recommendation last,
so what you recommend is written after what it rests on.

1. **The two labels**, each from its fixed list.
   - `kindOfWork`, one of:
     - number goal
     - new feature
     - bug fix
     - visual design
     - upkeep
   - `whatItIsFor`, one of:
     - customer screen
     - internal tool screen
     - alert or automated message
     - background job
     - config and tooling
     - integration or data

   An alert or automated message, and any other job that sends one, also says `sentTo`, where every
   message either version sends goes:
     - our own Slack
     - anywhere else (any of it goes to a customer, or by email, text, letter, push, page, phone
       call or another app)
2. **`subject`**, with two versions: what the job is, in words that complete "Two versions of",
   such as "making the report page faster". Then **`now`**, only where both versions start from
   one figure: its `text` ("4.1 s"), and its `number` where it is one.
3. **`asked`**, the version Dan asked for, as he asked for it and never made weaker so the bigger
   one looks better: `what` (one sentence), `size` (`files` and `lines`, whole numbers),
   `risk`, `removes` (a list, one entry for each thing people use that it takes away, empty when it
   takes nothing), `removesPaths` (a list, the path of each file it deletes, written from the root
   of the repository exactly as git names it, one file to an entry and never a folder or a pattern;
   empty or left out when it deletes no file), `recurringCost` ("none" when there is none) and
   `safetyControls` ("none touched" when it touches none). With two versions, also `gets` (what it
   gets once built, as `text`, with its `number` where there is one), `change` (the change it
   makes from `now`, only where there is a `now`), `plan` (in plain words, at most 600
   characters), `breaks` (what could break, in a few words) and `noticedBy` (who would notice, in
   words that complete "noticed by").
4. **`bigger`**, the best this job could realistically be: the same seven fields, its own `change`,
   `plan`, `breaks` and `noticedBy`, then `ceilingBasis` (what you measured, read or counted to
   know this is the ceiling), then `ceilingLabel` (`measured` or `estimated`), then `promises`
   (`text`, and where the promise is a number, `number`, `unit` and `direction`, which is `higher`
   or `lower`). Dan reads the promise's `text` as what the bigger version gets, so it has no
   `gets` of its own. The numbers come together: `now` and `gets` carry a `number` only when the
   promise does, in the promise's unit, and then both carry one.
5. **`reason`**, why the version you recommend is the one to build, in a sentence that says more
   than its name.
6. **`recommended`**, `asked` or `bigger`. Decide it last. It is your honest recommendation, and
   recommending the version asked for is a fine answer.

Where the version asked for is already at its ceiling, send `noBigger` with its `basis` (what you
measured, read or counted) in place of `bigger`, and leave out `subject`, `now`, `reason`,
`recommended` and every field above marked as for two versions.

Each version, `asked` and `bigger` alike, takes one field more beside its `recurringCost`. A version
whose `recurringCost` is anything but "none" says what kind of cost that is, in
`recurringCostKind` (Dan, 2026-12-30, #6071: "I thought we updated it to always choose the
recommended choice on nondestructive actions", of an offer put to him for three minutes of checks):

- machine time (only more time of a machine, a check or a model on something already paid for
  whatever its use, such as this Mac or a plan with no charge by use)
- new spending (anything that adds to a bill, such as a paid service, a higher plan or checks
  billed by the minute)
- upkeep (something a person must keep doing)

A cost of more than one kind is the first of new spending, upkeep and machine time that it is. A
cost of "none" needs no kind, and takes only none where one is said. The guard refuses an offer
whose cost has no kind, a kind outside the list, or a kind and a cost that disagree. Word a cost of
machine time as what it is and nothing else: an amount of time or a count of runs, checks or
readings, with the machine work it belongs to (a run, a check, a test, CI) and how often (per run,
per push, each night), such as "About 3 min of check time per gate run". The guard reads that cost
word by word against a fixed list of words, given under "Wording a cost of machine time" below, and
refuses the offer when any word of it is not on the list or not in a place the list gives it. The
refusal quotes the words it could not read and the word it stopped at. Then either word the cost as
the time or the count it is, or say its true kind, new spending or upkeep, which Dan is then asked
about. Never leave a cost out, or word it as less than it is, to get past the refusal. The kind is
kept beside the offer, never in it, so he reads the cost in your words and no label.

Two versions reach Dan as facts that compare them: Takes away (only when one takes something
away), Deletes (only when one lists a file it deletes), Risk, Recurring cost and You get, and under
them the recommendation with your reason. Each fact is its label on a line of its own, then a line
for each version that starts "As asked:" or "Bigger:", and a fact that reads the same for both is
written once, on a line that starts "Both:". Nothing is set in columns and no rule is drawn: the
phone app shows the same text in a narrow font whose letters differ in width, where a column drifts
and a rule wraps (#4501). Put no line break in any field. A line longer than the 76 columns of the
dialog wraps onto another row, and rows are what the guard counts: the facts and the recommendation
may take 15 rows in all, so the first line stays on a 24 row screen. Where they would take more
than that, the guard first joins each label to its lines ("Risk, as asked: ..."), which saves the
label's own row, and then leaves out the blank lines between facts, so write the fields and leave
the layout to the guard. Keep `risk`, `recurringCost`, the entries of `removes` taken together,
what each version gets with its `change`, and the reason, each to a row or two of the full 76
columns. The Deletes fact counts each version's files and names its first two by path, so list
every file in `removesPaths` however many there are: a longer list adds no path to the line, and
the line's rows count like any other's. The guard refuses an offer whose picker is still taller,
and names each field that runs past one row. `what`, `size`, `safetyControls` and the ceiling's
basis are kept on record and are not in the picker. Where there is no bigger version the picker
is one fact to a line, each line 76 columns wide with its label on it. A version that lists files it
deletes has one line more, Deletes files, with a semicolon between the paths, and that line's rows
count like any other's. Every picker is held to
20 rows, and the guard's own may take at most 2 rows more (Dan's answer of 2026-12-02), of which
that picker uses one, for a second row of `basis`. A picker past 1,500 characters is refused too.

### Wording a cost of machine time

Every word of a cost labeled machine time is one of the words listed here, and there is no place
in it for a name: not of a test, a check, a page, a tool, a service, a team or a person. Say "per
gate run" where you would have said "per money gate run", and "One more build per merge" for a
build you would have named. Leave a name out only where it says which run, check or test this is.
A price, a paid service, a bigger machine and a person's work are never names: a cost that holds
one is new spending or upkeep, and you say that kind. No service is on the list, GitHub included:
where the service bills for the work, as GitHub does for checks by the minute on a private
repository, the cost is new spending, and where it does not, leave its name out ("About 150
minutes of CI a month"). Capitals do not matter, a number in figures is read wherever a count is,
and a word joined to another by a hyphen or a slash is not read.

The cost is read in parts, split at a comma, a semicolon, a bracket and at "and", "plus", "with"
and "but". Each part is one of three things:

1. Machine work: a time or a count, then the machine work it is of, then how often. "About 3 min of
   check time per gate run", "One more nightly job", "Two more hooks per tool call", "A few seconds
   added to each CI run", "About 5 min more each time the whole suite runs", "About 25 s more per
   push". A time says whose time it is in the same part ("of check time", "more CI", "per run",
   "added to the nightly job") unless it is said per tool call, session start, hand back, push or
   commit, which are events of a machine. A time per pull request, deploy, merge, prompt, offer,
   session or turn, where a person may be, names no machine work by itself: "About 20 s more check
   time per merge", never "About 20 s more per merge". Nor does a time "on", "for" or "in" the job,
   a job or this job ("Two hours a week on the nightly job"). Said "on each" or "for every" job it
   is read as "per job" is: "Roughly 2 more minutes on each full suite run". "Reading" and "read"
   name machine work only after a count that says a number ("One more reading per push"), since a
   person reads too. After a time they name none, so "About 20 minutes of reading a week" and "About
   20 minutes per reading" go back, and so does "some extra reading a week", since some, a few, a
   couple of, few and several say no number: "some extra readings a week" is read. The one exception
   is a time said each time the reading runs ("About 3 s more each time the reading runs"), which is
   read. Say whose time it is ("About 3 s of check time per reading"), or say upkeep where the
   reading is a person's.
2. How long the machine work beside it takes: a bare time with nothing after it but each, together
   or in all, as in "One more nightly job, about 2 minutes".
3. A whole part beside machine work, with nothing after it: no charge ("no paid service", "at no
   cost"), a plan already paid for or already used by this work ("on the plan these checks already
   use"), or how the cost was found ("estimated", "measured"). A no charge with a condition after
   it ("no charge until it is live") is not read. The words about a plan may also close the part
   that names the machine work ("One more hourly check on the plan we already pay for"), and
   nothing may follow them there either: "on the plan we already pay for until it is live" and "on
   the plan we already use above 100 gb" are not read.

The words, by what they say:

- before an amount: about, roughly, around, up to, at most, at least, well under, just under, under,
  over, less than, nearly, only, usually
- a count in words: a, an, one, two, three, four, five, six, seven, eight, nine, ten, twelve, a few,
  a couple of, half a, half an, a second, a third, few, several, some
- between two numbers: to, or
- more of it: more, extra, additional, another
- a unit of time: ms, millisecond, milliseconds, sec, secs, second, seconds, min, mins, minute,
  minutes, hr, hrs, hour, hours, s, h
- after a time: or two, more, extra, longer, added
- when the work runs: nightly, daily, hourly, weekly, scheduled
- what the work does: read only, lint, type, unit, browser, build, deploy, push, merge, database,
  ci, load
- the size of the work: short, small, quick, whole, full, single
- machine work: test file, test files, test case, test cases, test, tests, suite, suites, run, runs,
  check, checks, gate, gates, build, builds, ci, job, jobs, cron, crons, hook, hooks, scan, scans,
  sweep, sweeps, readings, reads, query, queries
- work a person does too: reading, read
- whose time it is: check, ci, test, build, push, machine, processor, cpu, run, suite, job, browser,
  database, hook, time
- an event of a machine: tool call, tool calls, hand back, hand backs, session start, session
  starts, push, pushes, commit, commits
- an occasion a person may be at: pull request, pull requests, pr, prs, deploy, deploys, merge,
  merges, prompt, prompts, offer, offers, session, sessions, turn, turns
- a period: day, night, hour, minute, week, weekday, morning, evening, month, release
- how often and where: of, a little, some, slightly, somewhat, longer, slower, the, that, this,
  takes, per, each, every, on, for, in, at, added to, a, an, session start, public, repo,
  repository, seconds, minutes, hours, time, when, it runs, runs, is run, is rebuilt, existing,
  same, to, inside, within, during, mac, that takes, together, in all
- until it is switched: until, while, it, this, that, is, stays, switched, on, off, live, enabled
- past a size: over, under, above, kb, mb, gb, lines, files, bytes
- no charge: at, no, new, extra, added, more, cost, costs, charge, charges, bill, bills, money, fee,
  fees, spending, paid service, by use, free of charge, none, nothing, is, billed
- a plan already paid for: on, within, inside, under, the, a, an, our, this, that, same, existing,
  current, plan, which, we, it, they, these, those, checks, sessions, runs, jobs, tests, readings,
  reviews, suites, work, is, are, already, paid for, pay for, pays for, use, uses, used, in use
- how it was found: estimated, measured

A word of a later group is read only in its own phrase: "paid" only in "paid for" and "paid
service", "money" only after "no", "plan" only in the words about a plan already paid for.

### A job offered again

Where this session already offered the job, Dan picked its bigger version, and nothing was claimed
or dispatched under that pick, make the new offer with `replaces`, the id of the earlier offer.
The guard cannot tell that two offers are one job, so without it the first pick stays on record as
one nothing was built under: it holds this session's merge of a pull request under no pass, and the
weekly review counts the job twice. The guard keeps `replaces` beside the offer, never in it, and
shows Dan a line. The earlier pick stops counting once Dan answers the new offer, whichever way he
answers it, and a new offer he has not answered retires nothing. An offer whose `replaces` names
anything but a bigger pick of this session that nothing was built under is refused with the reason,
and nothing is stored. The one exception is a version his standing answer took: `replaces` may name
either version of it, claimed or not, since that is how Dan gets the other one.

An offer made without `replaces` while this session holds such picks names them in its answer. If
the offer is one of those jobs, do not ask Dan with the call that answer handed you: send the whole
offer again with `replaces`, and ask him with the call the new answer hands you.

### What gets refused

The guard refuses an offer and stores nothing when a field is missing, a label is outside its list,
a size is not whole numbers, a field the tool has no place for is sent, a field holds something Dan
could not read as written, a file it deletes is listed as anything but that one file's path (a
folder, a pattern, a path from outside the repository, the same path twice), or a basis or reason
holds no word, is one word or only repeats its label ("estimated", "the bigger one"). The refusal names
every problem at once. Put each right and send the whole offer again.

### Under his standing answer

Dan gave a standing answer for choices that can be undone (2026-12-22, kept with the guard's other
standing answers). Where the version you recommend takes away nothing the other version keeps (with
no second version, nothing at all), deletes no file, adds no recurring cost but machine time on
something already paid for (#6071) and touches no safety
control, and the job is not a visual design, the guard records it as chosen by that answer and
shows him a line, which names anything both versions take away and any machine time the version
costs. New spending and upkeep a person must do are still asked of him. An alert or automated message, and
any other job that says where it sends one, is settled only where its `sentTo` is our own Slack
(Dan, 2026-12-27, #5884), since the wording of a message code posts only to our own Slack is the
session's to choose and can be changed again at any time (Dan, 2026-12-29, claude-config#5957). The tool's answer then says which version to build and hands you no picker: claim it, build
it, and list it under "Decided for you" in the reply with the version not taken. Where he wants the
other one, send the whole offer again with `replaces` set to that offer's id: he is then asked, and
his answer is the one built, even after a claim. State those facts as they are: a cost or a control
left out of the offer to skip his picker takes a decision that is his.

### Asking

Any other accepted offer is stored, and the tool's answer ends with the exact `AskUserQuestion` call to
make. Send that call as it is. The guard words the question and the answers from the stored offer:
for two versions the question is the facts and the recommendation and nothing else, and the
answers are "As asked", "Bigger" and "Explain in a page", the recommended one first and marked,
each a label with no description. It refuses the call when the text under its source differs by a character,
when answers are already filled in, or when a subagent sends it. Only the main session asks.

What Dan does next decides what is recorded:

- He chooses a version: that is the pick, written with which version you recommended.
- He chooses "Explain in a page": nothing is picked and the offer still waits. The guard writes a
  page explaining the two versions from the offer on record, and tells you where it is and how to
  publish it with the tool this session has: the Artifact tool, or a claude-artifacts tool where
  the session has those in its place, with the title and the text it hands you. Publish the page
  exactly as told, as a new private artifact, by itself. Open nothing and run no command on the
  link: a publish shows him the page, and where it does not, the link in your reply does. Change
  nothing in the page and write no page of your own for the offer: the guard refuses a publish
  of it once it is changed, by whichever tool, and refuses any later edit, copy or republish of
  the published page. Once the publish has come back, make the same call again. Where no publish
  of the page came back (the session has no tool for it, the page could not be written, the
  publish failed or was refused), the guard hands you another call: the same picker with a last
  line saying the page was not shown and why, and no "Explain in a page" answer. Tell him in one
  line and make that call, the only one the guard then takes for the offer.
- He chooses "Look for a bigger version" on an offer with no bigger one: nothing is picked, the
  offer is closed and nothing is built on it. Look again and make a new offer.
- He types an answer: nothing is recorded. Answer what he typed, then make the same call again.
- The dialog closes by itself or comes back empty: nothing is recorded. Ask again when he is back.

The picker of two versions is held to the rows that keep its first line on a 24 row screen. Write
to that limit and no shorter: never drop a fact, or cut a field to a word, to make the picker
smaller than the guard asks.

When the guard itself fails it says so in a line Dan can see, every time, and the call goes ahead.
Tell Dan what that line said. A picker that went ahead unchecked records no pick, so make the offer
again once the fault is cleared.

### An example (invented)

Asked to make a report page a tenth faster, the session timed the page five times: 4.1 seconds on
average, 3.7 of it waiting on 38 queries run one after another that one joined query returns in
0.2 seconds, and the other 0.4 rendering the page. The slowest of the 38 queries takes 0.4
seconds. The offer it makes:

```json
{
  "kindOfWork": "number goal",
  "whatItIsFor": "internal tool screen",
  "subject": "making the report page faster",
  "now": { "text": "4.1 s", "number": 4.1 },
  "asked": {
    "what": "Cache the slowest query, saving its 0.4 seconds",
    "size": { "files": 1, "lines": 30 },
    "risk": "A stale figure for up to a minute",
    "removes": [],
    "removesPaths": [],
    "recurringCost": "none",
    "safetyControls": "none touched",
    "gets": { "text": "Loads in 3.7 s", "number": 3.7 },
    "change": "10% faster",
    "plan": "The page asks the database 38 separate questions every time it opens. This keeps all 38 and saves the answer to the slowest one for up to a minute, so most opens skip it.",
    "breaks": "A figure up to a minute old",
    "noticedBy": "someone who just changed that record"
  },
  "bigger": {
    "what": "Replace the 38 queries with one joined query",
    "size": { "files": 4, "lines": 200 },
    "risk": "New query: totals are checked against the old page first",
    "removes": ["The per query loader"],
    "removesPaths": ["src/report/loader.ts"],
    "recurringCost": "none",
    "safetyControls": "none touched",
    "change": "85% faster",
    "plan": "This replaces the 38 separate questions with one combined question that fetches everything at once, so the page waits on the database once instead of 38 times.",
    "breaks": "A wrong figure, if the check before shipping misses it",
    "noticedBy": "whoever reads the report",
    "ceilingBasis": "Timed 5 times: the one query 0.2 s, the render 0.4 s",
    "ceilingLabel": "measured",
    "promises": { "text": "Loads in 0.6 s", "number": 0.6, "unit": "seconds", "direction": "lower" }
  },
  "reason": "It reaches the measured floor for no recurring cost",
  "recommended": "bigger"
}
```

## A session with no offer tool

Where `mcp__bigger-is-better__offer` is not among this session's tools and a tool search finds
none, the guard is not loaded here: most often the session's process started before the mod was on
this Mac. Offer the two versions anyway, as an ordinary `AskUserQuestion` picker of their own that
gives each version the same facts "Write the two versions" lists and marks the one you recommend
with its reason. This is the one case where you write the picker yourself. No guard stores his
answer here, so record which version Dan picked, in his words, in the plan and in the pull request
description. The guard's other tools are missing with the offer tool, so every later step of this
skill that calls one is left out, and the pull request description says so. In the same turn tell Dan in one line that the guard is not loaded in this session,
because the session predates the mod or the mod is not loaded, and that a new session, or quitting
and resuming this one in a new process (`claude --resume`), is what brings the guard back, never
`/reload-plugins`, which loads nothing for a mod the process did not name when it started.

## Before the first change

The guard keeps a pass for each branch a job changes, and refuses a first change made with no
pass (#4185): an Edit, Write, NotebookEdit, MultiEdit or Bash call that would change a file there
does not run, and the refusal says which of the ways below to take before sending the call again.
A job already under way when the guard arrived on a Mac (a branch with an open pull request, or
with a commit in the 14 days before that came after any pull request of its that merged) has a
pass of its own and is not held; an older branch, or one with no commit since its pull request
merged, got none, and work picked up again on it needs a pass like any new job. A Mac the guard
seeded before that rule is seeded again under it (#5051), so an old or merged branch there has no
pass either. Any pass, a seeded one too, ends after 14 days without use. A
reviewer's branch, a repository kept under a system temp folder (a session's scratchpad
is one), and an agent's probe in a linked worktree on no branch are written down and never
refused, though a push from that worktree with no pass is. Put the pass
on record before the first change, from the main session. A dispatched agent makes one call of
these, a claim with `issue` in place of `offer`, as "When an agent builds" says.

- **Dan picked a version.** Call `mcp__bigger-is-better__claim` with `offer`, the id of the offer
  he answered in this session, and `path`, the absolute path of a file or folder the job is about
  to change. The guard shows him a line naming the offer and the version he chose. On a branch
  that names an issue the claim lasts until the guard sees that branch's pull request merge, or
  until it has gone 14 days without use. On any
  other branch it lasts for this session. A checkout in the middle of a rebase counts as on the
  branch being rebased. A claim from a checkout on no branch is refused, since no merge could end
  it and no result could be recorded for it: check out the job's branch there, or name a path in
  the worktree the job is built in, and send it again. The path is one that
  is on disk already: for a job in a worktree, the worktree's folder once it is made. A claim
  written over a claim under another offer that still passed says so in its answer, naming the
  offer it replaced. Where the guard kept passes for that subject that it could not read, the
  answer says
  the claim replaced them and where each is kept, to a builder as to the main session, and a
  cover's answer says the same for each issue. Put every bigger version he picks on record, by
  this call, a cover or a dispatch: while this session holds a bigger pick that none of them names
  and no later offer replaced ("A job offered again"), the guard holds its merge of any pull
  request under no pass ("The result", step 4).
- **One pick covers a milestone's phases.** Load `mcp__bigger-is-better__cover` with ToolSearch
  first, since it is not shown at the session start, then call it with `offer`,
  `issues` (the phase issues, by number) and `path`, the checkout of their repository. A branch
  that names one of those issues is then built under that offer, in any session, until its pull
  request merges, or until that issue's pass has gone 14 days without use, a phase not yet
  started included.
- **The job is exempt.** Load `mcp__bigger-is-better__exempt` with ToolSearch first, then call it
  with `reason` first, then `why` in a
  few words of your own, then `kindOfWork` and `whatItIsFor` from the lists an offer uses, and
  `path`. The guard shows Dan a line with your reason. The reason is one of two:
  - `small mechanical edit`: the guard counts the files and changed lines written under it, and
    logs it as grown past 3 files or 30 changed lines. A job that grows gets an offer.
  - `notes or docs only`: it covers files the guard reads as docs (md, mdx, markdown, txt, rst,
    adoc) and no other file.
- **Dan exempted the job's pairing.** "An exempt pairing" below says how that pass is recorded.

A lookup, an answer and a draft message change no file, so there is nothing to record for them.

A claim binds only an offer Dan picked a version on, in this session. An offer still waiting on
him, one he closed with no pick, and one he answered in another session are refused: ask him here
first. An exemption never replaces a claim, so under his pick carry on under the pick.

## When an agent builds

A dispatched agent cannot ask Dan anything, so the main session puts the agent's build under his
pick before sending it, and the agent claims under that record. A change an agent makes with no
pass is refused like any other (#4185), so every builder claims: one whose claim is refused, or
whose brief names no picked version, builds nothing and hands both versions back. A build item
gets a GitHub issue before its builder starts, since a dispatch that names no issue is refused.

- **The main session records the dispatch.** Before sending a builder, load
  `mcp__bigger-is-better__dispatch` with ToolSearch, then call it with `issue`, the number of the
  issue the builder will work on, `path`, the checkout of that issue's repository, and one route:
  - `offer`, the id of the offer Dan picked a version on. The guard shows him a line naming the
    version the agent is sent to build. An offer he answered in another session is taken only
    where his pick already covers that issue, through `mcp__bigger-is-better__cover` (loaded
    with ToolSearch).
  - `released`, the id of an offer this session released, only while nobody can answer it: the
    Mac asleep, or a session with nobody at the prompt. The agent builds the version Dan asked
    for and no more, and the bigger one waits as his picker. Once he is at the prompt nothing is
    dispatched under it, even before he has answered it: ask him first.
  - `urgent`, the id of the question kept for an urgent patch this session declared. The agent
    builds the patch and no more; the deeper fix waits for his pick. One patch is for one issue:
    the first dispatch under it names the issue, and another issue needs its own patch or an offer.
  - `pairing`, only for a pairing the committed list of exempt pairings holds: `kindOfWork` and
    `whatItIsFor`. A pairing the list does not hold, or one taken out of it later, passes no
    agent, and a pairing never takes the place of his pick.
  - `exempt`, for a job that is exempt: `reason`, `why`, `kindOfWork` and `whatItIsFor`, as an
    exemption takes them. The guard shows him a line with your reason. An exemption never
    replaces a dispatch or a pass under his pick.

  The record is for the agents this session sends. A subagent cannot make one.
- **The builder claims once its worktree is made.** A builder's worktree is often on a branch
  that names no issue. So once the worktree is made, and before its first change, it calls
  `mcp__bigger-is-better__claim` with `issue`, the number its brief names, and `path`, the
  worktree's folder, and leaves `offer` out. Under a dispatch the guard gives that branch the pass
  the dispatch allows and shows Dan a line. The builder builds that version and no other. Where
  the worktree is on no branch, the pass is kept for the issue instead, and the answer says so.
- **A path that is not on disk claims nothing.** The guard keeps a pass for the checkout and
  branch its path is in, so the claim, the exemption, the pairing, the urgent patch and the
  release each refuse a path that is not there yet and keep nothing: a worktree's folder before
  the worktree is made would be read as the main checkout, which is another job's. Make the
  worktree, then send the same call again with its folder as the path. A dispatch and a cover
  read only which repository the path is in, and take one that is not made yet.
- **No dispatch, no pass.** Where its own main session recorded no dispatch for that issue, the
  claim is refused, and the agent is told to stop, change no file, and hand back both versions to
  the main session: the one asked for and the deeper one, each with its size, its risk and its
  ceiling. Dan picks, and the main session dispatches the build. A subagent can put a pass on
  record no other way: claiming an offer, covering issues and declaring an exemption are the main
  session's.
- **A reviewer is not judged.** A branch named as the orchestrate skill names a reviewer's,
  `review/<pull request or issue number>-<round>-throwaway`, any other branch whose name starts
  with review and a slash, or any other branch whose name ends the same way, needs no dispatch
  and no claim. The
  guard judges no change on it and writes one line to its log for each such branch in a session.
  The same holds for a reviewer or probe agent in a linked worktree on no branch, but what it
  changed there is not pushed with no pass: a push from that worktree is refused until the
  job holds a pass, even once the worktree is put on a branch.
- **Nobody at the prompt.** A session in asleep mode, or a headless run, makes the offer,
  releases it, and dispatches the builder under `released`. The builder claims as any builder
  does and builds the version asked for; the bigger version waits as a question for Dan's return.
  Once he is back, or once he has answered that question, nothing more is dispatched or claimed
  under the release: ask him.

## A visual design settled in design rounds

A visual design that goes through the `design-rounds` skill is offered its two versions there, as
that skill's how far to go round: the expected direction is the version asked for, the ambitious
direction is the bigger one, and both are on screen when Dan answers the offer's picker. Make the
offer in that round, as "Making an offer" says, and no second one for the same design.

The settled design records the offer and the direction he chose. Once `make-settled.py` has written
it, and before it is copied into the repository, load `mcp__bigger-is-better__design` with
ToolSearch and call it with `design`,
the absolute path of the file it wrote, and `path`, the absolute path the file is about to be copied
to. The guard reads the record from the sealed file, checks it against the pick the offer holds,
and binds that pick to the branch exactly as a claim does, showing Dan the same line. So the build
of a settled design needs no claim of its own and is never asked for two versions again.

It binds nothing, and says why, when the file is not as `make-settled.py` wrote it, when it records
no round, when the offer it names holds no pick Dan made in this session, or when the record says
one direction and the offer holds the other. The offer holds what he answered: correct the record,
never the offer. A settled design that records a reason it had no such round binds nothing either,
and that job gets its offer or its exemption as any other job does. Only the main session calls
this tool.

It binds nothing from a checkout on no branch either, and says to check out the job's branch, or
name a path in the worktree the job is built in, and send the design call again.

## An urgent patch

Something live is harming people now, so the patch does not wait on a picker.

1. Load `mcp__bigger-is-better__urgent` with ToolSearch, then call it with `broken`, one sentence saying what is broken and for
   whom, and `path`, the absolute path of a file or folder the patch is about to change. The guard
   first puts on record that the deeper fix is owed to Dan, then passes the patch, and shows him a
   line with your sentence. Only the main session calls it. On a branch already being built under
   his pick it is refused: carry on under the pick.
2. Patch what is broken and no more, and ship it.
3. Leave the deeper fix to the guard. It does not take your word that the patch is live. It asks
   once it has seen the patch merge (the merge command run in this session, or GitHub listing the
   branch's pull request as merged) or the is it live card for that pull request say live. At that
   turn's end it stops you with the question to ask, in its own words. It is asked once you have
   recommended an answer, and the hold says how: then call AskUserQuestion with exactly the input
   handed back and nothing beside it.
4. Dan chooses between leaving it at the patch and building the deeper fix. The deeper fix is a new
   job: work out the fix, make the offer for it with `mcp__bigger-is-better__offer`, and ask him.

A patch with no pull request never comes due by itself. One whose checkout has no GitHub remote,
which the guard tells Dan once, comes due only from a merge the guard sees itself (the declaring
checkout's, or the branch an agent built the patch on). The guard lists each to Dan at every session start
in that repository. When he asks to settle one, call AskUserQuestion with
`metadata` set to `{"source": "bigger-is-better-owed:"}`: the guard refuses that call and hands
back each question that waits. A deeper fix or on return question is asked once you have
recommended an answer, so one still waiting on your recommendation comes with the call that gives
it, and is asked with the input that call hands back; any other comes with the call that asks it.
Where the call that gives your recommendation says his standing answer took the question, it
hands back no input and nothing is asked (#5958, item 5 of "While Dan is away").

## While Dan is away

The session is in asleep mode, or the run has nobody at the prompt. Nobody can answer a
picker, and the job still goes ahead as it was asked for. Away mode with somebody at the prompt
is not such a case until #5019 lands: the guard refuses a release there, so ask the picker.

1. Make the offer first, with `mcp__bigger-is-better__offer`, as for any job. The guard stores it.
   Where the answer says his standing answer settled it, do what it says and skip the rest of this
   list. Otherwise do not ask the picker.
2. Load `mcp__bigger-is-better__release` with ToolSearch, then call it with `offer`, the id the offer tool gave, and `path`, the
   absolute path of a file or folder the job is about to change. The guard reads for itself whether
   anybody can answer: the session start's own word on whether somebody is at the prompt, then
   scope modes for asleep. With Dan at the prompt it refuses, and you ask him.
3. Build the version he asked for and nothing of the bigger one. A release is no pick of his: the
   offer still waits, and nothing built under a release counts as his choice of a version. Say in
   your report that the bigger version waits as the guard's question.
4. On his return the guard lists the question at the next session start in that repository, and
   stops that session's turn end with the question to ask, in its own words: stop at what was
   built, or build the bigger version too. It is asked once you have recommended an answer, and
   the hold says how. Building the bigger version is a new job with an offer of its own. Where
   git shows nothing was built under the release, the question offers both versions again. Where
   no version of the offer takes anything away or deletes a file, the version he chooses there
   is his pick: the guard records it on the offer and tells you so. Claim the offer as "Before
   the first change" says and build that version, and do not make the offer again.
   Where a version takes something away or deletes a file, his answer there is no pick, because
   that question does not show him what is removed: the guard tells you to make the offer again,
   and he picks at its picker, which does. Make the offer again and ask him, before the first
   change, there and wherever else the guard tells you to make it again: the offer was gone,
   could not be read, was declined or had changed, or the pick was not written. An offer
   he had already answered at its own picker is not made again. Where it holds the version he
   chose, the guard says that pick stands: claim the offer and build that version. Where it
   holds the other version, the guard records no pick: tell him both answers, and build nothing
   on either until he says which one stands.
   The question says how far the job got: merged, committed but not merged, started, or that the
   guard could not tell. Started covers three cases: some work is not committed yet, the job merged
   and a file was changed on its branch afterwards, or an agent took the job and its branch holds
   nothing yet. That last one is never asked as a job nothing was built for. For a started job, the
   answer that stops there is "Stop at what you asked for" where a bigger version was offered and
   "Leave it as asked" where none was.
5. Under his standing answer for versions (2026-12-22) the question of a job that was built is
   not asked where the answer you recommend stands for a version the offer tool would have taken
   for him: stopping at what was built stands for the version he asked for, and building the
   bigger version too stands for the bigger one. The recommend tool, and the batch tool for each
   of its rows, records that answer as his standing answer's, shows him one line and tells you
   what follows: do that, and list it under "Decided for you" with the answer not taken. He is
   still asked where that version fails a condition of "Under his standing answer", which the
   guard judges with what the offer's own line in the decision log says of where its messages
   go: an alert whose messages go only to our own Slack is taken like any other job, and a job
   of any kind that sends a message anywhere else is his. He is asked too where the offer was
   sent again in place of an earlier offer's pick, where that line is missing or cannot be read, where nothing was built
   or the guard could not tell whether it was built or merged, where you recommend looking for a bigger version of a job that
   had none, where he typed at the question or was asked it by itself and left it unanswered,
   where it is a row of the batch the guard still keeps or last ended (he may have been shown
   it there and left it unanswered, or it still waits its turn in a batch he ticks himself),
   where it is a row of a batch he typed at or left unanswered in an earlier session (the
   guard keeps that on the question itself), where he ticks the rows himself, and where the
   offer is gone, unreadable, answered or changed.

## The result

A bigger version made a promise. A job built under Dan's pick of one puts what it came to on
record beside that promise before it merges, and the guard holds the merge until it has.

1. Measure what the bigger version promised, the way its offer said it would be measured. Then call
   `mcp__bigger-is-better__result` with `offer`, the id of the offer the job was claimed under,
   `path`, the absolute path of a file or folder in the job's repository, `label`, `measured`, one
   sentence Dan reads beside the promise, `basis`, how it was measured, and what the guard judges
   it from:
   - Where the promise has a number: `number`, what you measured, in the promise's unit. A result
     that leaves it out is refused.
   - Where the promise is words alone: `parts`, the promise split into its parts. Each part holds
     `quote`, the words of the promise that part is, copied in the promise's own order, `mark`,
     which is `met` or `short`, and `evidence`, what you measured or read for that part and where
     (a test by its name, a count, a file). Together the quotes hold every word of the promise;
     only a, an, the, and, or, but may be left out between two parts. A result with no parts, or
     whose parts leave words of the promise out, is refused, and the refusal names the words.
     Mark a part `short` when it came in short or you cannot show it was met: the guard reads
     your marks and does not check the evidence, and the merge is let through on them.

   Only the main session calls it. `label` is one of:
   - `measured`: you measured it.
   - `estimated`: it is an estimate, and `basis` says what it rests on.
   - `after-ship`: it can only be measured once the job is live. Leave `measured`, `number` and
     `parts` out, say in `basis` what will be measured and where, and give `date`, the day it can
     be measured, as YYYY-MM-DD.
2. The guard reads the promise from the stored offer, never from your call, and shows Dan one line
   with the two side by side. A promise with a number is met or short by the number. A promise in
   words is met where every part is marked `met`: nothing is asked, the merge is not held for it,
   and Dan's line lists each part with its evidence, as your marks. It is short where any part is
   marked `short`.
3. A result short of the promise, and one the guard could not judge, is Dan's to answer, and he is
   asked only with your recommendation on the question. The tool shows you the question as it
   stands, with its id and the answers it offers. Load `mcp__bigger-is-better__recommend` with
   ToolSearch, then call it with `question`, that id, `why`, one short line of why, `recommend`,
   the answer you recommend, and, only after Dan typed at the question, `reply`, one line that
   answers what he typed. Write the why from the facts the question shows him, and keep it and the
   reply short: each shares one row of the dialog, and the tool refuses one that would be cut and
   says how many characters fit. Under his standing answer (2026-12-22) the tool records the
   answer you recommend, shows him a line and tells you what follows: do that, and list it under
   "Decided for you". Where he typed at the question, or there is no standing answer, it hands back
   the question in the guard's own words: call AskUserQuestion with exactly that input and nothing
   beside it.
   - A result short by its number, or by a part, is one question, and for a part it names the
     parts marked short with their evidence. Before the job ships he chooses between keeping
     building until it meets the promise, shipping it as it is, and shipping what he asked for
     instead. Keeping building means building toward the promise and recording a new result with
     the same tool.
   - A result the guard could not judge is two. That is a result an earlier version of the guard
     recorded with no number or no parts, or one whose promise holds no word a part could quote.
     First he is asked only whether it met what it promised. Yes settles it. Partly or no records
     his judgment, and the guard owes him the second question at once, what happens to it, which
     takes a recommendation of its own.
   - When he types in place of choosing, nothing is recorded as his answer. His words are kept
     with the question on this Mac only. Call the recommend tool again with a `reply` to them, and
     ask again: the dialog then opens with what he typed and your reply.
   - A recommendation stands once the question has been asked with it: the tool takes another
     only after he types at it.
4. The guard holds a merge this session runs for the job while no result is recorded, while a short
   result or one it could not judge waits on his answer, at either of its two questions, and after
   he chose to keep building. Where it cannot read or word the question a result waits on, it holds the merge
   and says so, and never lets it through. It also holds a
   merge whose pull request deletes a file whose exact path the picked version did not list under
   `removesPaths`, and shows you that question: delete the files, or put them back. It is asked
   as step 3 says, only with your recommendation on it, and what he types at it is answered with
   a `reply` the same way. Where the guard cannot keep, read or word that question, the merge
   stays held and the refusal says so. After "Put it back", restore the files on the branch,
   then send the merge again. A file of
   the same name in another folder is another file, and a sentence of what the version removes
   lists none. So when you make an offer, list every file its bigger version deletes, by its path
   from the root of the repository, under `removesPaths`. An offer Dan answered before offers
   carried that list has none, so every file its pull request deletes is asked about. A held merge
   is no failure: do what the refusal says, then send the same merge again. The guard
   also holds a merge where it cannot read a record it keeps of the job: its result, its offer
   where the pull request deletes a file, the pass of its branch, or the jobs claimed under an
   offer. The refusal names the record and what clears it: recording the result again, claiming
   the work again under an offer Dan picked, or pulling the config and starting a new session.
   A merge the guard cannot place it looks for another way, and holds only where it still cannot
   tell which pull request it is: a merge naming no pull request on a branch with no one open
   pull request, a command it cannot read (its program or its pull request named by a variable,
   a script fed to a shell), or a merge from a folder it could not follow. That refusal names
   what it could not read and the one step past it: name the pull request by its number, write
   out in plain words what the command runs, or run it from a folder written out. Take that
   step. The same command sent again unchanged is held again. Where a merge is sent from makes
   no difference to whether it is judged: one sent from a folder in no checkout, and one that
   names another repository than its folder's, is judged in the repository it is of, as the
   same merge sent from that repository's checkout is. Nor does the route: a merge sent through
   GitHub's API (gh api, to a pull request's merge address) is judged as gh pr merge with that
   pull request's number is, and one sent as a GraphQL document, which names no pull request by
   number, is held where it may be a job's, with the step of sending it as gh pr merge with the
   number. A merge of one branch into another through the API is held only where the branch it
   merges in has an open pull request whose own merge would be held, and the refusal names
   that pull request: merge it instead. Where the command does not write that branch out (its
   head is filled in by the shell, or sent from a file or as a body), the guard cannot tell
   which branch it is, so the merge is held wherever an open pull request could be a job's:
   send it again with the branch written out (-f head=<branch>), and it is judged by that
   branch. A gh command whose word for what it does is
   filled in by the shell (a variable where pr or merge would stand) is held wherever the merge
   of the pull request it names would be, and the refusal says the guard cannot tell whether it
   is a merge: where it merges nothing, send it again with that word written out. A merge
   naming a pull request
   that GitHub did not give the guard (an error, a time out) is held too: send the same merge
   again, and where the same reason comes back, tell Dan what GitHub said. The guard also holds
   a merge of a pull request under no pass (none on its branch or an issue it closes) while this
   session holds a bigger pick of Dan's that no claim, cover or dispatch names, since the result
   tool would refuse a result for that pick. The refusal names each such offer. Where the pull
   request is that job, claim it under the offer as "Before the first change" says (a claim
   with a file in the branch's checkout, or, where the checkout is gone, a cover with the issue
   it closes): the merge is then held for its result. Where it is another job, put that job's
   own pass on record the same way, under the offer Dan picked for it or as an exemption. Never
   claim a pick for a pull request that is not its job. A dispatched agent held this way hands
   back.
5. A result recorded as `after-ship` is listed to Dan at each session start in that repository once
   its day has passed, and so is a bigger pick whose pull request merged with no result. Measure it
   then and record it with the same tool. A shortfall found after shipping is his to answer too,
   asked the same way: close the gap, keep it as shipped, or roll it back. Closing the gap and
   rolling it back are then each a new job with an offer of its own. When he chooses to roll it back, change nothing yet: work out what
   rolling it back takes, make its offer, ask him, and build the version he picks. The guard also
   looks for a bigger pick merged with no result while the session runs, after a command, whichever way it merged (a
   script, an alias, GitHub's API, the website), and says it in the session once it finds one.

The guard also writes down the size of each merged pull request beside the size the version Dan
picked stated, for a job picked as asked or built while he was away too. It holds nothing for
size: that bar only logs until merges have been sized for two weeks and the count is taken again
(#5847). It writes the size once a reading of its own finds the pull request merged, and tries
again at the next reading where the size could not be written. One still open when its merge
command returns is read again for a day, while the session that ran the command is still
running. A merge those readings never find, one that finishes after that session has ended
(#5860), and the oldest of more than 20 waiting in one session are not sized.

A pass ends 14 days after its last use. A change on that branch is then refused as a new job:
make the offer again, or declare the exemption that fits.

## An exempt pairing

A pairing is a kind of work with what it is for. Dan can exempt one, and its jobs are then built
as asked with no offer of two versions. The exempt pairings are a list in the claude-config
repository, `payload/mods/bigger-is-better/pairings.json`, each entry with the day he decided and
the issue that records it. The guard reads that list and never writes it. It changes only by a
pull request made after his answer, and a pairing is exempt on a Mac once that change is installed
there.

- **Building a job of an exempt pairing.** In place of an offer, load
  `mcp__bigger-is-better__pairing` with ToolSearch, then call it with `kindOfWork`, `whatItIsFor` and `path`, the absolute path
  of a file or folder the job is about to change. Only the main session calls it. The guard checks
  the pairing against the list and shows Dan a line with the pairing, the day he decided and the
  issue. A pairing that is not on the list is refused: make the offer with
  `mcp__bigger-is-better__offer`. Where the branch is already being built under his pick, the call
  is refused too: carry on under the pick.
- **Asking Dan about a pairing.** Call the same tool with `kindOfWork`, `whatItIsFor` and `asking`
  in place of `path`. `asking` is `exempt`, for whether its jobs stop getting an offer, or
  `switch back`, for whether an exempt pairing gets its offer back. The tool shows you the
  question as it stands, with his picks for the pairing or the jobs it let through, its id and
  the answers it offers. He is asked only with your recommendation on it: give it as step 3 of
  "The result" says, with the tool that step names, then call AskUserQuestion with exactly the
  input it hands back and nothing beside it. What he types in place of choosing is answered
  with a reply, the same way. His answer comes back with
  what to do next. A yes is a pull request that changes the list, never a change of your own to
  the file on this Mac.
- **When to ask.** When Dan raises it, or when the review lists the pairing. Never ask to get a
  job past its offer.

The review prints what the guard has counted on this Mac, as tallies with no name beside them.
Run it with
`node --experimental-strip-types --no-warnings ~/.claude/hooks/lib/bigger-is-better-review.mjs`,
and add `--since` with a day as YYYY-MM-DD to count from that day on. It writes no file. It lists
every exempt pairing with how many jobs went through under it and the call that has Dan asked
again, and it lists a pairing for exemption only once it has 8 of his picks or more, some of them
between two versions, with at least half of those going to the version asked for. A pairing with
fewer picks prints as not yet measured, and one with 8 or more that falls short of that half is
not listed: do not ask him to exempt either because of the review.
<!-- shared:begin -->
## A better idea found mid-build

Partway through a build you find something better than the version the user picked: another
approach, a wider scope, a second thing worth fixing. It is theirs to pick, never yours to take up.

1. Keep building the version they picked, and none of the idea beyond what that version holds.
2. Tell them the idea at the next stop, in a sentence or two: what it is and what it would get them.
3. If they want it, it is a new job. Find its ceiling and offer its two versions before its first
   change. Their pick of the job in hand does not cover it.
4. Where the idea would replace what is being built, stop and ask before going further, so nothing
   is finished that they may not want.
<!-- shared:end -->

### With the guard

The new job's two versions are an offer: make it with `mcp__bigger-is-better__offer` and ask Dan,
before its first change.

The guard cannot see an idea. It sees the size of what merged beside the size the picked version
stated, so a job that grew is written into its log for his review, and one that changed direction
at the same size is seen by nobody. That is why this rule is yours to keep.
