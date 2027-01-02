# Bigger is better: wording a cost of machine time

Part of [SKILL.md](SKILL.md), its section of the same name. A section this text names, or calls
above or below, is found under its heading there.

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
