# Design rounds: posting a score and closing on it

Part of [SKILL.md](SKILL.md), its section "Scoring the build against the settled design". What this
text calls above about making a score is in [scoring.md](scoring.md).

**Done is 100%, and a hook holds it.** Every pull request in a design milestone posts the current
score, on itself and on the milestone's "Match the settled design" issue:

```bash
python3 ~/.claude/skills/design-rounds/score/design_score.py post <capture folder>/score.json --repo <owner/name> --pr <number>
```

The comment is public, so it names the settled design by its path inside the repository and says
nothing of where files are on the Mac that made the score (claude-config#5734). The post writes
nothing, and names the field, where any value in the score holds a path that starts at the root of
a disk, a path that starts at a drive letter (`C:\...`, `D:/...`), a `~/` path, a `file:` address
or this Mac's home folder, or where the design is in no git repository. For a path, change whatever
wrote the named field so that it names a file by its path inside the repository or a page by its
web address. For a design in no repository, commit it to the app's repository. Either way, capture
and score again, then post that score. A score that read no design is
not posted either: fix what it says kept the design from being read, then score again. A web
address, a route of the app such as `/reports` and a path inside the repository are posted as they
are. The score file on disk is left as it was.

Two kinds of route are not always posted. A route of two folders or more is refused where its first
folder is one a disk has (`private`, `var`, `tmp`, `opt`, `Users` and the like) or where that path
exists on this Mac. And a route whose first folder is `home`, `root` or `github`
reads the same as a folder on a Linux machine. It is posted where it holds no dot, does not start
with a folder a build machine keeps there (`runner` under `home`; `workspace`, `home`, `workflow`
and `file_commands` under `github`) and its first two folders are not on this Mac's disk. Otherwise
the post refuses it. Write a refused route as its whole web address in the design or the check, then
capture and score again. A path from another machine is not caught where it reads as a route: one
under those three names with no dot in it, or one whose first folder is not on that list and that is
not on this Mac.

`design-score-gate.sh` refuses to close that issue, or the milestone, unless the newest score
posted on it for the code being closed on (the default branch's head, or the head of a pull request
whose closing keywords name it; a squash merge of the scored branch has the same tree and counts)
reads matched on both halves, was drawn with nothing uncommitted, and was measured against the
design file as committed there. It reads `gh issue close`, `delete` and `transfer`, a REST close of
the issue or the milestone, `gh pr merge` and `merge-when-ready.sh`; a GraphQL `closeIssue` is
refused, since `gh issue close` does the same readably. Anything it cannot read refuses, saying
what. There is no override: a difference Dan means to keep is a new round or an exception in his
words.

**A branch update that leaves the design untouched keeps its score** (claude-config#4474).
Bringing a branch up to date with main makes new code even when nothing the design is drawn from
changed. Where no score was measured on that code, the gate carries the newest score posted to it
when that score recorded what its preview reads (`--reads-from`, above) and every one of those files
is the same, byte for byte, in the code it was measured on and the code being closed on. It then
says the score was carried, and from which commit. It refuses as before, saying which, when the
newest score recorded no list or no time it was measured, when a listed file differs or is gone
(the first few are named), or when GitHub's listing of either commit's files was cut short; and an
older score is never carried past a newer one. Newest is the score measured last, by the time the
capture recorded, never the one posted last, since two runs can post out of order; the time posted
and then the comment's id break a tie. A time measured more than two minutes after GitHub's time
for posting it came from a Mac whose clock ran ahead, so that score is placed by when it was posted
and never carried. A clock running behind cannot be seen that way, so the newest is not carried
either where another score was posted after it: the two clocks then disagree on which was measured
last. The cost is that a score posted late stops a newer one being carried; score the code being
closed on instead. A carried score is still held to the design file as
committed on the code being closed on. The list is the app's to get right: a file left off it can
change the build with the old score still carried, so when in doubt leave `--reads-from` out and
score again. The daily reopen check takes its own reading of every close that stood on a carried
score: it names, in one comment on the Match issue and in what it tells Dan, each file that differs
between the two commits, is not on the list, and sits in the very folder a listed file is in, never
one above or below it, whatever its ending, since a file beside a listed one is the likeliest one the lister missed. It leaves the issue closed, since only a person can say whether the preview
reads one; if it does, reopen the issue and score that code again. A score posted on a Match issue
after it was closed changes nothing about that close, whatever code it was measured on and
whichever way it reads: the check judges a close on the scores posted by then.
It neither reopens a closed issue nor keeps one closed, and it is read when the issue is closed
again.

The Match issue is the one whose body carries the mark itself, outside code; an issue quoting the
mark in backticks or a code block to document it is not one (claude-config#1394). A design Dan
abandons is closed as not planned, `gh issue close <n> --reason "not planned"`, or as a duplicate,
`gh issue close <n> --duplicate-of <m>` (or `--reason duplicate`): the gate lets either through
below 100%, and the milestone then closes too, since its Match issue is the record that the design
was abandoned (claude-config#1405, #1424). That is his decision to make, never a way past a refusal.

A close the gate cannot see, on GitHub's website or by a closing keyword in a commit pushed straight
to the default branch, is undone afterwards: once a day `design-score-reopen.py` finds Match issues
and design milestones closed below 100% (no score, an unreadable one, or one for other code than the
close was made on), comments once on the Match issue with the score it read and the way to 100%, and
reopens them. So score and post before closing anywhere; an exception Dan approves, recorded in the
design file and scored, reads 100% and is left closed, and so is a Match issue closed as not planned
or as a duplicate.
