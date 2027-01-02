---
name: next-issue
description: Keep the GitHub issue loop moving without the user driving it. Use the moment work on an issue is finished (tests green, PR up), whenever the user says "what's next" or similar, or when a session starts with no active task in a repo with open issues. Closes out the current work (merge, deploy step) and presents the next issues as a picker.
---

# next-issue

Dan does not write code and should never have to pump the loop by typing "what's next". This skill is the loop: settle the finished work, then hand him the next choice as a picker. His standing spec, verbatim: "You can merge and then always suggest next issues."

## 1. Settle the current work

Before any merge this skill makes, here and in sections 3 and 5, follow
"When a session merges a pull request" in the verification-guides skill (`merge_check.py need`):
where a pull request touches a checked area with no passing verification run at its head, the main
session runs one and merges after its record is posted (claude-config#5226).

Before the same merge, settle whether agents should be told about what the pull request changes, as
`~/.claude/skills/milestone/ANNOUNCING.md` says. Its last section tells a repository that announces
from one that does not and from one that could not be read, and what to do for each.

If there is an open PR for the work just finished:
1. Wait for CI and merge in one step, through the shared watcher, run from a checkout of the
   repository: `bash ~/.claude/hooks/lib/merge-when-ready.sh <pr> --squash --delete-branch` (match
   the repo's usual merge method if different). It updates a branch that is behind its base, waits
   for the head's checks and lessons review, and merges exactly that head, PINNED, only when every
   merge gate allows it, saying what it waits on as it goes. Never watch checks with gh's own
   `--watch` loop: the watcher follows the one polling policy every loop in the session shares
   (`hooks/lib/gh-poll.sh`, claude-config#1482), a wait that grows while nothing changes, a pause
   on GitHub's rate limit, and a cap on the session's looks a minute, so one session cannot trip
   the account's burst limit for every other one, as on 2026-10-22.
2. The pin is what stops a push that lands between the check reading and the merge being merged
   unjudged, and the merge gate refuses an unpinned merge for that reason (claude-config#345). The
   gate also refuses a branch that does not contain the base branch's current tip, because its
   green was earned against an older base and two green pull requests can merge into a red main
   (claude-config#766); the watcher updates the branch and waits for the new head's checks itself.
   Then CONFIRM it, because a merge command
   that exits 0 is not a merge. Ask `gh pr view <pr> --json state --jq .state` and treat anything but `MERGED` as
   not merged: say so, do not delete a branch, do not close the issue, and do not move on to the
   next one. Measured 2026-08-13 in Overture: `gh pr merge` failed with a transient
   `GraphQL: Something went wrong while executing your query`, and the script around it reported
   `merged PR #2609`, deleted the local branch of a PR that was still open, and exited 0. If the
   repo has its own merge script that already does this (Overture:
   `scripts/verify-and-merge-branch.sh`), prefer it. Never ask Dan to merge, and never ask him
   whether something merged when `gh pr view` can answer it.
3. If CI fails, fix it before moving on; that is still the current issue.
4. Close the issue if the merge did not auto-close it, with a one-line comment linking the PR.

## 2. Run the project's post-merge step

Check the project's CLAUDE.md and memory for a deploy step that does not happen automatically (for example PET requires a manually triggered build after merge). Run it and confirm it took effect. If the project has no such step, skip silently.

## 3. Settle the pull requests sessions left open

A pull request is looked after only while the session that opened it is alive. One of Dan's open more than 2 days has outlived that session, and nothing else looks at it (claude-config#4691). So before any issue is ranked, list them, from the repo's checkout:

    python3 ~/.claude/skills/next-issue/old-pull-requests.py list

It reads only the repository it runs in. Each row is `OLD PR #<n> [<age>, <state>] <bucket>: <why> | <title>`, oldest first, then an `OLD PRS` count line; nothing printed means there are none, and the picker holds only issues, as before. A last line starting `LEFT OUT` says how many open pull requests here older than 2 days were opened by an account not signed in to gh on this Mac, and by which accounts, so they were not counted as Dan's (claude-config#5811): pass that line on to Dan in one line of your own, with the count and the accounts as it gives them, and merge, close or offer none of them on it, since an account not signed in here can be his on the other Mac or somebody else's. When it is the only line printed, none of his waits here and the picker holds only issues. Sorting reads every pull request's issues from GitHub, so the list is kept for 36 hours and written again by the daily count (`claude-sync old-prs`); the count line says how old the reading is, and `list --fresh` reads GitHub now. A kept row can be out of date, so nothing below acts on a row without the pull request being read from GitHub again. The state is what GitHub says: `draft`, `conflicting`, `not yet checked for conflicts` (GitHub works this out lazily, so it is never read as no conflict), `checks red`, `checks running`, `changes requested`, `approved`, or `waiting`. A check that ran more than once on the head is judged by its newest run, as the merge gate judges it, so a failure a later run of the same check passed is not red (claude-config#5656). Exit 2 means the pull requests could not be listed: say so in one line, with its message, never as having none, and go on to rank the issues. Exit 3 means the list reached its limit: run it again with a higher `--limit`.

The bucket is the helper's, never a judgment made here, and what a pull request changes is not judged at all (Dan, 2026-12-08: "I don't think it needs to even judge as safe. if it's ready to merge and all checks are green, it can merge"). Nothing in this section closes a pull request, and nothing merges one that is not ready: for those he picks, in a picker that names it, in that moment.

1. **merge** (it is not a draft, or it is one in a repository whose drafts wait for their merge turn, where the merge helper marks it ready at its turn (`.claude/drafts-until-turn.json`, claude-config#5018); has no conflict with its base, every check on it is green, and when its base is not the default branch, it is another open pull request's branch, that pull request was opened by the same account and would be in this bucket too): first ask `python3 ~/.claude/skills/verification-guides/scripts/merge_check.py need --repo <owner>/<name> --pr <n>` and do what its decision says, as "When a session merges a pull request" in the verification-guides skill sets out (a `run` decision is a run before this merge, never after it). Then merge it with the check and the watcher in one command, so the watcher runs only when the check passes: `python3 ~/.claude/skills/next-issue/old-pull-requests.py check <n> && bash ~/.claude/hooks/lib/merge-when-ready.sh <n> --squash --delete-branch` (the repo's usual merge method in place of `--squash`). The check reads the pull request from GitHub again, and the watcher's own merge gates still judge the merge. When GitHub has not yet said whether it conflicts, the check asks again for up to `SETTLE_SECONDS` seconds (a setting in old-pull-requests.py) before it answers, so there is no need to read the pull request yourself first. A check that exits 4 means it is settled already or no longer ready: leave it for the question of section 5. Both commands read the repository of the folder they run in. `--repo <owner>/<name>` on both names another, so the one checked is the one merged, and the watcher still has to run from a checkout of it.
2. **ask about closing** (every issue it closes is closed, so Dan may want it closed unmerged): a question for Dan, section 5. Never close a pull request without his pick, whatever the row says about its issues. A closed issue is no proof the work is unwanted, and he would rather merge a pull request than close it (claude-config#1767).
3. **ask** (it is not ready to merge: it is a draft where drafts do not wait for their merge turn, or where whether they do could not be read or the switch says neither on nor off, or a draft whose title or description holds it where they do (`HOLD_WORDS` in old-pull-requests.py: "do not merge", "held for Dan", "draft until", "WIP" and the like), it conflicts with its base, a check did not pass or has not finished, no check has reported on it, a review is asked for or missing, its description mentions his sign off anywhere but on a line of its own recording it as given, `Dan's sign off: given on <date>`, its base is not the default branch and is the branch of another open pull request that is not ready to merge or that another account opened (a teammate's, however green: Dan, 2026-12-15), or of no open pull request at all, which the why names with what holds it (claude-config#5106), or something about it could not be read; a section of its description saying why it is held does not make a ready pull request an ask row: Dan, 2026-12-15): a question for Dan, section 5. Never merge an ask row without his answer, and never decide one yourself.

## 4. Pick the next issues

The ranking is a script, not a judgment: run it and offer exactly the picks it prints, in its order (claude-config#1505). It used to be prose, and nothing in the prose ever brought structural work forward.

1. List EVERY open issue and rank them in one step, from the repo's checkout:

       gh issue list --state open --limit 1000 --json number,title,labels,milestone,body | python3 ~/.claude/skills/next-issue/rank-next-issues.py --limit 1000 --milestone "<title of the milestone just shipped, if any>" --touched <(gh pr list --state merged --limit 50 --json number,files)

   Leave `--milestone` out when the finished work had none. Never rank a first page: on 2026-09-17 in PaperBoi a `--limit 50` listing of 90 open issues showed one p1 while fourteen more sat past the cut, and a p1 was reported as the only one. Exit 3 means the listing reached its limit and was cut off: raise both limits and run it again. Exit 2 means the issue listing or the merged pull request listing could not be read: say so and rank nothing, never treat it as an empty backlog.
2. What the script does, so its picks can be explained. **Priority label first**: every issue carries one of `priority-p0` through `priority-p4` (`p0` blocks work, failing for customers now, or speeds up all work; `p1` valuable, makes money, leadership asked, or a risk real today; `p2` normal, the default; `p3` backlog; `p4` fine if it never happens; the full scale is in NAMING.md), and a higher level always outranks a lower one. A **`lesson-sweep`** issue (it asks for this project to be checked for a defect a lesson recorded in another project, filed by `hooks/lib/lesson-fanout.sh`, titled `Lesson Lnnn sweep: ...`) is ranked by its own level like any other: Dan decided so on 2026-12-31, choosing "Rank by their own level", in place of his decision of 2026-10-02 that sweeps come ahead of `p1`. Within a level: a **`user-facing`** issue first (somebody judged a real user would notice it; in Dan's projects `/pennie-dev-update`'s issue check applies it; it never crosses levels), then whatever continues the milestone just shipped, then `bug`, then a structural issue whose files recent merges keep changing, then oldest first. The last rule is oldest first, not value for effort, because effort is recorded on no issue (claude-config#2300).
   **Recently touched files** (claude-config#2300): a structural issue counts how many of the last 50 merged pull requests changed a file its body names by path, and more sorts first. It is below every other rule, so it only reorders issues tied on all of them. A bare file name (`SKILL.md`) or a partial path that fits two changed files counts nothing, since it could be any of them. The `TOUCHED` line lists each structural issue whose count is above zero, with that count (a structural issue naming no changed file is left off), says `none` when no structural issue names a changed file, and says `off` when `--touched` was left out.
3. **The structural slot.** When none of the picks carries `tech-debt`, `refactor` or `test-refactor` (the area check's own list), the last pick goes to the highest ranked open issue that does, marked `structural slot`. It never displaces a `p0` or a `p1`, and never adds a second structural pick. The `SLOT` line says which happened: `filled`, `already` (a structural issue is already a pick), `held` (every pick is p0 or p1) or `none` (no structural issue is open). Say a filled slot plainly in the picker, so Dan sees why a lower level is offered.
4. Show each pick's level in the picker so Dan can see he is being offered the right tier, and say which are `user-facing`. A `LOW` line means every pick is `p3` or below: say so plainly, because that is worth knowing.
5. An `UNLABELLED` line names issues with no priority label, which predate the rule and are ranked at the `p2` default meanwhile. Label each as you go, `gh issue edit <n> --add-label priority-pN`, choosing the level yourself (these are not Dan's to arbitrate, he has not read them; the scale is in `~/.claude/skills/milestone/NAMING.md`), then run step 1 again.

## 5. Present the picker and continue

Present the script's picks, all of them and in its order, with AskUserQuestion (label = issue number + short title, description = one plain-language line on what it is and why it is next; for the structural slot, that it is the structural work brought forward), passing `metadata: { source: "next-issue" }` so the picker manners mod knows it is a next issue offer. If that call is refused because Dan turned next issue pickers off for the session, give the same 3 as a plain numbered list instead, with one line naming the old pull request that waits on him, if one does. On selection, start immediately: read the issue, plan if non-trivial, then implement test-first per the global rules.

**The old pull request question.** At most one old pull request is put to Dan in a picker, as a second question after the issue question in the same AskUserQuestion call. The issues always have their question that way, however many pull requests wait: with every ask row ahead of the issues, 50 rows left the issues no question for a dozen runs (claude-config#4691). Which pull request it is is the helper's choice, never yours. From the repo's checkout:

    python3 ~/.claude/skills/next-issue/old-pull-requests.py offer

It prints `ASK PR #<n> [<age>, <state>] <bucket>: <why> | <title>` for the pull request offered longest ago, one never offered first, after reading it from GitHub again, then `ASK STACKED <sentence>` saying what it is stacked on (the pull request by number and title, a branch no open pull request merges, or that this could not be read) when its why does not already say so, and `ASK HELD <sentence>` when its description has a section saying why it is held (a heading such as `Held as a draft`, `Held for Dan` or `Before merging`), quoting that section's first sentence (claude-config#5207), then `ASK WAITING <sentence>` when old pull requests of his are stacked on it, naming how many and which wait on this answer, then `ASK CLOSE <words>`, the close answer's words, then `ASK MORE` with how many others wait. A stack is one question, about the pull request at its bottom: one stacked on a pull request that also waits on him cannot merge before it, so a row whose bottom the helper's walk down the stack finds waits under that bottom's question, and is offered itself once the one under it has merged, closed or become ready; one in a stack that loops back, or more than `STACK_DEPTH` (50) steps above its bottom, is asked about as itself (claude-config#5256). Nothing printed means none waits on him, and the picker holds only the issue question. Each run offers the next one, so one he leaves open comes round again only after the others have had their turn. Exit 2 means it could not be read: say so in one line and ask only the issue question.

Word the question so that his pick is on record as his own. Name it `pull request <n>`, with its title, its age and the row's why, put in the text of each `ASK STACKED`, `ASK HELD` and `ASK WAITING` line as the helper wrote it, so his pick knows what a merge waits on and what waits on his answer, and say how many more wait. Those lines and the why may name other pull requests (the one it is stacked on, one a held section waits on, the ones stacked on it), so the close answer always names the one asked about. Offer exactly these three answers:

- `Merge it once green`: bring it up to date with its base, make its checks green, and merge it with `bash ~/.claude/hooks/lib/merge-when-ready.sh <n> --squash --delete-branch`, confirmed as in section 1.
- The `ASK CLOSE` line's words, `Close pull request <n> unmerged`, exactly: the scope modes mod records a close as his decision only when the words he picked name exactly one pull request, and it reads the answer before the question, so these are recorded whatever else the question names (claude-config#5207). Then `gh pr close <n> --comment "<that Dan chose to close it unmerged, and the row's why>"`, and confirm that `gh pr view <n> --json state --jq .state` reads `CLOSED`.
- `Leave it open`: do nothing to it.

Recommend the close answer only for an `ask about closing` row. Do only what he picked: an answer in his own words is none of the three, so answer what he wrote and leave the pull request as it is, and a picker refused or left unanswered changes nothing.

## 6. Loop

When that issue is finished, run this skill again from step 1 without being asked. Never end a working session by saying "we're done" while open issues remain; the session ends when Dan ends it or the picker goes unanswered.

## Status line

Every cycle ends with an explicit status before the picker: what merged (PR number), what deployed, and what state the branch is in (pushed and merged, awaiting CI, blocked by the test gate, or intentionally local).
