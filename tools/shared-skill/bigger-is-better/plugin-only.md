## Ask with a picker

Show the two versions as one AskUserQuestion picker of their own, never folded into another
question. Show it even when the user's message already said how far to go: what they asked for is
one of the two options, and the picker is how they see the other.

- The question names the kind and what it is for: "Report page speed (number goal, internal tool
  screen): which version?"
- Each option's label names the version, and the recommended one comes first with "(Recommended)"
  at the end of its label.
- Each option's description carries the facts above as short labeled phrases ("Size: 4 files, about
  200 lines. Risk: ..."), never a table or columns lined up with spaces, which fall apart on a
  narrow screen.

When the user types an answer instead of picking, answer it, then show the picker again: only a pick
of one of the two settles which version is built. Name the version picked, in the user's words, in
the plan and in the pull request description.

## An example (invented)

Asked to make a report page a tenth faster (number goal, internal tool screen), the session timed
the page five times: 4.1 seconds on average, 3.7 of it waiting on 38 queries run one after another
that one joined query returns in 0.2 seconds, and the other 0.4 rendering the page. The slowest of
the 38 queries takes 0.4 seconds. The question reads "Report page speed (number goal, internal tool
screen): which version?" and its two options are:

- **Bigger version (Recommended)**: Replace the 38 queries with one joined query. Gets: loads in
  0.6 s instead of 4.1 s, 85% faster. Plan: the page asks the database one combined question
  instead of 38 separate ones, so it waits once instead of 38 times. Size: 4 files, about 200
  lines. Risk: the joined query is new, so its totals are checked against the old page on the same
  data before it ships. Breaks: a wrong figure if that check misses it, noticed by whoever reads
  the report. Removes: the per query loader. Deletes: src/report/loader.ts. Recurring cost: none.
  Safety controls: none touched. Ceiling (measured): 0.6 s, the one query and the render, timed 5
  times. Recommended because it reaches the measured floor for no recurring cost, and one
  comparison catches the risk.
- **Version asked for**: Cache the slowest query for up to a minute. Gets: loads in 3.7 s, 10%
  faster. Plan: the page keeps its 38 questions and saves the answer to the slowest one for up to
  a minute, so most opens skip it. Size: 1 file, about 30 lines. Risk: a stale figure for up to a
  minute. Breaks: a figure up to a minute old, noticed by someone who just changed that record.
  Removes: nothing. Deletes: none. Recurring cost: none. Safety controls: none touched.
