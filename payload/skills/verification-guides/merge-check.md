# Verification guides: the merge check

Part of [SKILL.md](SKILL.md), its section of the same name. What a finished run is judged from is in
[run-folders.md](run-folders.md).

`hooks/require-verification-run.sh` (claude-config#1529) judges every merge in a repository whose
pull request's BASE commit holds `.claude/verification/areas.json`, through
[scripts/merge_check.py](scripts/merge_check.py), which reads everything through
`verification.py`. It reads areas.json and the guides from the base commit, so a pull request
cannot change what judges it: a file no bucket owns needs an owner merged first, and a guide the
pull request edits counts only once it has merged. A run judges by the same copy (#5686): `start`
takes the base commit and keeps its guides, so a pull request that edits a guide passes when the app
meets the base's checks. The record holds the commit those checks came from (`guide_from`, null for
an area the base has no guide for) and, under `proposed`, each check the pull request edits, adds or
takes out, with both wordings and how the app did by the new one, which passes nothing by itself.

Where a check did not pass in the base's words (the app failed it, or the run could not reach it) and
the app meets the pull request's, and nothing else is wrong, the merge waits for Dan in either mode (`check-edit-unapproved`). The refusal gives the exact
picker to ask him, with both wordings. His yes covers that wording in that pull request alone, is
read from the session he gave it in (`hooks/lib/check-edit-merge.py`), and is asked for at the merge,
never before. Wording changed after the run, or a run with another
fault of its own, is `check-edit-untried` and holds the merge in either mode: run the area again. He is not
asked while anything else holds the merge, about wording the app fails too, or about a check taken
out, which merges in a pull request of its own first. When the
base's guide changes after the run, the refusal is `base-guide-changed`: it names the checks that
changed, and only that area is run again. One narrow case reads the pull request's own
areas.json, and only when the pull request changes that file (claude-config#5263): a file the
pull request itself adds (status `added` in its list of files), which the base gives no bucket,
is owned by an area the base already has when the head's areas.json puts the file in that area and
in no other bucket. A new area and an exemption own nothing until they merge, a file the base
already holds is judged by the base alone whatever pattern the head adds, and a head areas.json
that cannot be read or does not validate leaves the base to judge alone.

A merge passes when every changed file lands in exactly one bucket and each touched area's newest
record at the head (or at an earlier commit since which the
pull request's own patch leaves the area alone; a file the base branch alone changed, merged into
the branch since, does not count, claude-config#3574, and a file the pull request changed at the
run and no longer changes makes the record stale whichever area owns it, claude-config#3838)
passes every check and done when
item (or each check that did not pass is one whose new wording the app meets and Dan has approved),
with its receipt on the merging machine showing serve stopped, a clean egress verdict, a
build stamp equal to the record's commit, and a successful drive call for the area, and the record
exactly as `record render` wrote it from that receipt (its fingerprint in `rendered.jsonl`), all of
it read from the run's own folder and none from the receipt folder the served app can write. The
merge must pin that head with `--match-head-commit`.

In `mode: warn` a merge goes ahead on a run that was attempted, whatever the run found (but for a
check this pull request rewrites that waits on Dan's approval or on a new run, above), and the full verdict reaches the
session. A merge that needs a run (an area `merge_check.py need` would
name in `run_areas`) with none attempted at its head is refused, with the RUN step named, and so is
one of which that cannot be told: GitHub did not answer for the pull request's files or comments,
or cut its list of files short (claude-config#5284). A merge that does not pin the head judged
(no `--match-head-commit`, or one naming another commit) is refused as well wherever a run
verifies an area it touches, whatever its run found: an auto merge that pins nothing can land a
later push no run was attempted at. A run counts as attempted for an area when
either holds, and nothing else does:

- the pull request's comments hold a well formed `verification-run` record for the area made at the
  head, or at an older commit since which the pull request's own patch leaves the area alone (the
  rule a record is accepted by), whatever its checks found;
- this machine keeps the record of a run `run_session.py start` made at the head naming the area
  (`kept/<id>/receipt.json`), with the receipt beside that run still that record, so a run that
  started and never posted a record, or ended at its deadline, still counts.

A malformed record block alone, a record made before a later change to the area, and a record whose
"still describes the head" read GitHub did not answer are no attempt. Neither is a run at the head
that is refused: one whose receipt was rewritten or taken away (`receipt-disagrees`), one that
keeps no record of its own (`run-not-kept`), one whose record does not read. The refusal then says
a run was started at the head and is refused, with its receipt id and why, in place of saying no
run was attempted. An area a run cannot mend (a model check area, a guide missing on the base) and a changed
file no area owns never ask for a run, so they merge unverified in warn as before. Refused or not,
the verdict is added to a
tally under `~/.claude-verification/merge-tally/`, as a block mode verdict is with its mode, and a
pull request counts once, by its latest verdict. The tally also holds the merges
no hook saw, made on the GitHub website, by another tool, or with `ALLOW_UNVERIFIED_MERGE=1` at a
head the gate had not judged (the override leaves the gate before it judges):
`merge_check.py unseen` reads the pull requests merged into the default branch since the tally began
and adds each one the gate did not judge at the head that merged, once per pull request. `need`
judges it (claude-config#5748): a pass only where its answer is `merge`, and otherwise not passed, with the
kind `unseen-merge` beside the faults `need` named. A need that could not be read is not a pass
either, and the next count asks again, as it does for a merge counted before any was judged. Each
line keeps `need`'s answer and its reason. A pull request whose base commit holds no areas.json is left out, one in
block mode is counted with its mode, and one that does not read is not a pass. The notice hook starts that count for each repository every 6 hours, in a
process of its own, and an hour after a read that failed. One count of a repository runs at a
time, held by a lock the system drops with its holder, and it reads as the active gh account or,
where that one cannot see the repository, as another signed in one, the active account never
switched. A failed read of the list of merges or of an areas.json (GitHub not answering, more
closed pull requests than the 30 pages one count reads, the GitHub allowance kept for merges)
adds and removes nothing; it is recorded in `<name>.unseen` beside the tally, and the verdict and
the question then say the rate may read high, with why. `hooks/verification-tally-notice.sh`
asks Dan in the main session whether to switch a repository not in block mode to `block` only when the pass rate
over the last 50 pull requests judged has moved 10 points or more since he was last asked (or since
the rate was first measured), or has held at 90% or more across the last 7 days, which recommends
Switch to block; never on a count of merges alone (claude-config#5226). The numbers and the rule
are `tally_due` in `verification.py`; the question names the refusals by reason, and the mark of
the last ask, beside the tally, holds the rate and time it was asked at. It waits while a count of
the merges no hook saw is running, and where they could not be counted it says so and recommends
Keep warn. Before the rule changed,
one work repository was asked about 77 times in 385 merges while its weekly pass rate stayed
between 23% and 43%. The merge steps run the verification first, as "When a session merges a pull
request" says. The override is `ALLOW_UNVERIFIED_MERGE=1 <the same command>`.

The same check judges the pictures (claude-config#2516), under `screenshots.mode` rather than
`mode`. For a UI pull request it names, by area, screen, side, width and theme, every picture the
body's `## Screenshots` block lacks, and refuses a block that is missing, malformed, edited after
render, stale (taken before a later change of the pull request's own to a pictured area, taking
back a change the pictures show included; whose change a file of a pictured area was is told by
the rules a run record is held to, so a merge of the base branch alone does not make them stale,
claude-config#3838), linking a file the branch does not
hold, or showing pictures of a seed not declared synthetic in a public repository. A run record
that says its area's pictures are owed is reported here too, as `screenshots-owed` with the
record's reason, until a record that owes none is posted (claude-config#5632). In `warn` the
merge is allowed and the verdict reaches the session even when the run records pass in `block`;
the screenshot kinds are added to the tally in both modes. The block switch is present and off: a project
moves to `"screenshots": {"mode": "block"}` once warn has been seen working for a week
(claude-config#2697; the first project is claude-config#2698). Its own
override is `ALLOW_NO_SCREENSHOTS=1 <the same command>`, which lifts the pictures check alone.
