---
name: pennie-dev-update
description: Draft the recurring dev update Dan posts to Pennie's sales managers, covering what shipped since the last update in every internal tool listed in this Mac's dev update registry, except one whose entry says managerUpdate false. Also runs a user-facing issue check that promotes manager-visible issues in the backlog. Use when Dan asks for a dev update, a changelog for managers, or invokes /pennie-dev-update.
trigger: /pennie-dev-update
---

# /pennie-dev-update

Run this only when Dan asks for it. Telling agents about a change does not depend on this skill:
each pull request settles that itself (`~/.claude/skills/milestone/ANNOUNCING.md`), and its post
becomes a Slack draft once the change is live, whether or not a dev update is ever run.

Two jobs, run together every time:

1. **Draft the post.** What shipped and reached production since the last update, written for
   non-technical sales managers, in Dan's voice, ready to paste into Slack.
2. **Run the user-facing issue check.** Find open issues a manager would notice, label them
   and raise them in the backlog. **This never appears in the post.** It exists to stop
   manager-visible problems sitting in the p3 pile.

```
/pennie-dev-update                 # everything since the last update, up to now
/pennie-dev-update --no-issues     # draft only, skip the issue check
/pennie-dev-update --issues-only   # run the check, write no post
/pennie-dev-update --since <date>  # escape hatch, see section 2
```

**Takes no date.** The window is always "since the last update, up to right now". Dan should
never have to remember when he last posted, and a date he types by hand is the one way this
can silently skip a period.

Audience: 7 sales team leads plus Kris Hennen. They open PET daily. They do not read code and
do not care how anything is built.

**Sonar is agent facing, not manager facing** (Dan, 2026-09-28). Its changes still go in this
same manager post, under their own SONAR section, written as what agents will now see or do
("Agents now get...") so a manager can pass it on. For Sonar, "visible" means an AGENT would
notice it: read `changelog/visible` there that way, and in the issue check (section 9) judge
Sonar issues by whether an agent would bump into them.

---

## 1. Repos

### It does not matter where Dan runs this

**Run it from any directory, including one that is not a git repo at all.** Every repo it
touches comes from the registry (section 1, "The registry"), never from the working directory.

So **every gh command must carry `--repo <owner>/<name>` explicitly** (or name the repo in its
API path). This is not a style preference. Dan's usual working directory for PET is the folder
*above* the git repo, which is not a repo at all, so an issue edit with no repo named there fails
or, worse, resolves to whatever repo happens to be nearby.

### Which account reads each repo

**Every repo is read as the GitHub account the registry names for it (`account`), whichever account
gh has active** (claude-config#1182). Dan runs sessions under different GitHub accounts at once, and
on the personal MacBook the active one is danwright32, which GitHub answers 404 for the work organization's
private repos. `gather.js` takes the named account's token from gh's own store and hands it to each
call in that call's environment only, the way the merge helper does. **Never switch the active
account** (`gh auth switch`): other sessions are using it.

So **no gh command in this skill runs bare.** The issue check's commands (section 9) run through
`gather.js gh`, which runs the command as the account of the repo it names, refuses one that names
no repo, two repos or a repo missing from the registry, and passes gh's own output and exit code
back unchanged. It runs gh through the GitHub allowance floor, as the gathering reads do, so when
the floor has stopped the run it exits 75 having asked GitHub nothing, and says why on stderr:

```bash
node ~/.claude/skills/pennie-dev-update/gather.js gh -- issue list --repo <owner>/<name> --state all --limit 200
```

If the account is not signed in to gh on this Mac, `gather.js` refuses that repo by name and prints
the one command that signs it in. Tell Dan exactly that, with the command; never report the repo as
quiet, and never read it as another account.

**No step needs a local checkout.** Gathering, the changelog records and the deploy check all ask
GitHub by `owner/name`, so the registry records no path, and `gather.js` refuses an entry that carries one. The paths it used to carry were typed by
hand, pointed at `~/Documents/...`, and stopped existing when the work MacBook's Documents folder
moved on 2026-10-02 (claude-config#679, L153).

If Dan asks for an update "for Slate" or "for PET" specifically, filter the registry to that
one. Otherwise do them all.

### The registry

The repos come from this Mac's own registry, the file `repos.local.json` in this skill's folder
(`~/.claude/skills/pennie-dev-update/`), which no copy of the skill ships with. It names work repositories, so it is **never** in the shared config, which is a public repository
(claude-config#1526): the sync never sends a `*.local.json` and never deletes one, so each Mac keeps
its own copy and an edit on one Mac does not reach the other. Edit it on the Mac you run the update
from, and copy it across by hand when both need the change.

`gather.js`, `lint-post.js` and the merge gate (`hooks/require-changelog-tag.sh`) all read it
through one reader, `hooks/lib/dev-update-registry.js`, so they can never be reading different
files. With no registry on this Mac all three refuse, and say where to create it and what goes in
it; the gate refuses every merge until it exists, because a missing registry cannot tell a gated
repo from one nobody gated. A registry holding `{"repos": []}` gates nothing, on purpose.

It used to be `repos.json` in this folder, shared through the sync. The first pull of the change
that moved it renamed each Mac's copy in place, before the sync could remove the shared one, so
nothing had to be recreated. A copy that turns up under the old name again is never sent, and the
next pull moves it (or sets it aside beside the registry, if the two differ). If a Mac has none,
the last shared version is in the sync clone's history, as the parent of the commit that removed
`payload/skills/pennie-dev-update/repos.json`.

An entry looks like this (an invented repository):

```json
{ "repos": [
  { "name": "Widget",
    "repo": "acme/widget",
    "account": "acme-bot",
    "deployRecord": "build_history",
    "deployRecordFrom": "2026-07-29",
    "changelogFrom": "2026-08-31" }
],
  "slackChannel": "C0000000000" }
```

`slackChannel` is the id of the Slack channel the updates are posted in (in Slack, the channel's
details, at the bottom), where the post's Slack draft is saved (section 10). It is optional: with
none recorded the draft step says so and skips. It is a work name too, so it lives here and never
in this skill. The one reader gives it back with `node ~/.claude/hooks/lib/dev-update-registry.js
channel`, which refuses a channel name such as `#updates` and asks for the id.

**An entry may say `"managerUpdate": false`, which leaves that app out of the post for good**
(claude-config#6205), while its announcements for agents go on. Left off, or `true`, the app is in
the post; anything else refuses the run. Of an app left out:

- Never name it in the post, give it a section or introduce it. `lint-post.js` refuses its name, as
  whole words, in the opener's lines, in a launch line ("Including the launch of ...") wherever it
  stands, and as a heading of its own. It does not check the lines of items, where the name can be
  an ordinary word, so read those yourself.
- It is not under `repos` in the gathered file, and the state commit asks nothing about it.
- Where it announces to agents, its finished milestones are still read, and given under `leftOut`
  with its `name` and `repo`. Where it does not, nothing of it is read and its `milestones` is null.
  Ask Dan about them as for any other app (section 11, "Finished milestones nobody announced").
- Its unsent announcements are not gathered, because every session start lists them until Dan marks
  them sent or not being announced.
- When every app is left out there is no post: `repos` is empty, the run says so and exits 0, and
  the milestones under `leftOut` are all there is to take to Dan. No state commit follows, so run
  the gather again once he has answered: that is what puts his answers on this Mac's record.

**Every other repo is treated alike, apart from its first appearance.** A product's first appearance
(its repo has no `lastEnd` in state) introduces it in general and never lists its changes one by
one; every run after that is the recurring update, exactly as for PET. Section 2, "First
appearance", says how.

- A repo with **no merges in the window** is omitted from the post silently.
- A repo that is **unreachable** is skipped with a line in the terminal. Never fail the whole
  run for it, and never silently pretend it had nothing.
- More than one repo means the post gets a top-level section per project, with categories
  nested under each. One repo means no project heading at all.
- **The products appear in the order the registry lists them**, which is Slate, PET, Sonar
  (Dan, 2026-10-13: "put Slate first"). That one order sets the product line in the opener
  (section 6) and the order of the product sections, and `lint-post.js` reads it from this file,
  so reordering a product means reordering the registry, never only the draft.

### Adding a repo

Add an entry to the registry. That is the entire process. Put a newly launched product at the
top, so its launch section leads the post (section 6), and move it only when Dan asks.

**Every work repository gets an entry**, and one that stays out of the post says
`"managerUpdate": false` in its entry (section 1, above), which is the correct state for a product
managers cannot use yet. A repo absent from this file is invisible to the skill, and the read that
finds merged announcements for agents on GitHub never looks at it.

**Take `managerUpdate` off when you want it appearing in these updates**, which is not the same day
its repo is created and not the same day it launches. Having no `lastEnd` then makes its next run
its first appearance, which introduces the product (section 2), and every run after that is the
recurring update, exactly as for PET.

An entry needs `name`, `repo` and `account`, the GitHub account that can see the repo
(`dwright-pennie` for the work organization's). Give it `changelogFrom` from the day its pull requests
carry changelog records (section 3), and `deployRecord` with `deployRecordFrom` only if it has a
verified deploy record (section 4): a name read by hand and passed with `--live`, or one of the
records `gather.js` reads from GitHub itself, measured against the repo's real merges first.

---

## 2. The window

**`gather.js` computes the window and `gather.js commit-state` is the only thing that writes the
state** (claude-config#680). Never compute a window or edit the state file by hand. This section
is the rule those two implement, and why; `tests/scripts.test.js` holds each rule.

State lives at `~/.pennie-dev-update/state.json`, deliberately **outside `~/.claude`**, because
anything under `~/.claude` auto-pushes to Dan's other Mac within seconds and a run timestamp is
state, not config.

```json
{ "acme/widget": {
    "lastEnd": "2026-09-08T14:22:00Z",
    "heldBack": [1187, 1190],
    "headings": ["COMMISSION AND FIRST PAY", "GOALS"],
    "announcements": [{ "number": 1180, "mergedAt": "2026-09-05T15:10:00Z", "outcome": "drafted" }] } }
```

- **Start** = `lastEnd` for that repo, exclusive. **End** = now. That is the whole rule.
- **No gaps, ever**, because each window begins exactly where the last one ended. No date is
  asked for and none is needed.
- **`heldBack`** carries PR numbers that merged but had not reached production last run, or
  could not be confirmed live (section 4). Add them to this run's candidate set regardless of
  the window.
- **`headings`** is the previous run's section names. See section 6.
- **`announcements`** carries each announcement for agents not yet settled (only drafted, or with
  no outcome), and a settled one only while it could come back into the window. See section 11.

### First appearance

A repo with no `lastEnd` at all is a product appearing for the first time, and it is introduced
in general. Dan decided this on 2026-09-28, when the skill asked him for a starting date for
Sonar: "sonar shouldn't announce specific updates. this would be the announcement of sonar in
general." So no date is asked for, and the product's merged PRs are never listed one by one.

The introduction is the product's own section, placed first (section 6, the launch rules): what
it is, who uses it, when to open it, what it checks, and how to share a result, plus where it is
bookmarked. Write it from the product as it stands in production (its README, its live pages,
what it shows a manager), never from its PR titles. A launch also gets the launch line in the
opener, after the product line (section 6).

Then set that repo's `lastEnd` to the `merged_at` of its newest merged PR that reached
production (section 4), so the next run reports changes only, from after the introduction. A
newer merge not yet in production goes in `heldBack`, as on any run. Record what the boundary
came from in `_seededFrom` beside it (the PR number and its `merged_at`), so a later reader can
tell a seeded boundary from one written after a listed post. The Sonar entry written on
2026-09-28 (on the Mac that holds that state file) is the worked example. `gather.js` reports
such a repo as `first_appearance` with the `seed` it found, and `commit-state` writes the seed
and `_seededFrom` (it refuses `--listed` for it).

A repo with no merged PR at all has nothing live to introduce: say so in the terminal and leave
it without a `lastEnd` until it has one.

A repo missing from a state file that exists is a first appearance. A state file that is missing
**altogether** is lost state, not a set of new products, and `gather.js` refuses rather than
introduce every product again; `--since` (below) is the way back.

### The boundary is an instant, never a day

`lastEnd` is a full UTC timestamp and the comparison is strictly `merged_at > lastEnd`.

This matters because Dan posts an update and then keeps working the same day. A day-granular
boundary breaks both ways and there is no safe rounding: store `2026-08-31` and tomorrow's run
re-reports everything already posted today; store `2026-09-01` and everything merged after the
post is skipped forever. `merged_at` from the GitHub API is a full ISO timestamp, so comparing
instants is exact.

### What to store as the new `lastEnd`

**The `merged_at` of the newest PR actually LISTED in the post.** Not wall-clock now, and not
the newest PR considered.

- Not wall-clock now: a PR that merges while the run is drafting would fall before the boundary
  and never appear in any update.
- Not the newest considered: a held-back PR sits above the newest listed one, and advancing past
  it would make its future inclusion depend entirely on the `heldBack` list being written
  correctly. Leaving the boundary below it means the next window re-covers it naturally *and*
  `heldBack` names it. Two independent paths to the same guarantee, which is what you want for
  the one failure this design exists to prevent.

The cost is that the next run re-examines a handful of already-considered PRs. That is harmless:
it either lists them or holds them back again.

**If nothing was listed** (a quiet period, or everything held back), leave `lastEnd` untouched.
A first appearance lists nothing and still seeds its boundary ("First appearance" above).
The window simply grows until there is something to report.

**Write `lastEnd` only after the draft file exists.** If the run dies partway the boundary must
not move, or that period is skipped forever. `commit-state` takes `--draft` and refuses when the
file is missing or empty, when a `--headings` entry is not a line of it, when a `--listed` PR was
not gathered or was held back, when an announcement for agents that is out has no outcome in
`--outcomes` (section 11), and when the state moved since the gather (so running it twice changes
nothing). It takes `lastEnd` from the gathered `merged_at` of the newest listed PR, `heldBack` from
what gather found not yet live, `announcements` from what section 11 settled (every one only
drafted or with no outcome is kept), and keeps every other field.

**`commit-state` runs under the no network wrapper** (claude-config#3503), as step 7 of section 10
gives it:

```bash
__CLAUDE_HOME__/hooks/no-network-run.sh node __CLAUDE_HOME__/skills/pennie-dev-update/gather.js commit-state --gathered <scratchpad>/gathered.json ...
```

It is handed the gathered file, which carries every gathered PR's body, and a body can name a Slack
posting method: on 2026-11-23 one did, in a PR about Slack alerts. From then on the Slack drafts gate
refused every command handed that file, though `commit-state` only reads it and the draft and
writes the state file, and its refusal of `commit-state` offered no way forward. Under the wrapper
the command cannot reach the network at all, so the gate lets it through. The gate takes that route
only when the wrapper's path is the call's first word and no word after it holds a tilde or a
variable, so every path in the command is written out in full. The gather itself reads GitHub and
never runs under the wrapper. `tests/scripts.test.js` runs `commit-state` under it, so a change that
gives it a network call fails there rather than partway through a run.

### `--since <ISO timestamp>` is an escape hatch

Only for redoing a period or recovering lost state. When it is **later** than `lastEnd`,
`gather.js` refuses that repo, naming exactly the period that would be skipped; ask Dan, and pass
`--confirm-skip` only on his yes. A redo never moves `lastEnd` backwards (`commit-state` keeps the
later of the two). A repo with no `lastEnd` recovered this way gets the `--since` start as its
`lastEnd` even when the post lists nothing, so the next run does not read it as a first
appearance.

---

## 3. Gathering

**`gather.js` does all of this; read its output, never re-fetch by hand.** What it does, and why:

- It reads the REST pulls API page by page until a page comes back short, never `gh pr list`,
  whose `--limit 2000` silently caps at 500 and reads exactly like a repo with 500 PRs.
- It keeps `merged_at > start`, strictly, as section 2 says: the PR merged exactly at `lastEnd`
  is the newest one the last post listed.
- It cross checks that count against GitHub search (`merged:>` the same instant) and refuses the
  repo when they disagree, because a short read reports as a quiet week.
- A repo GitHub cannot be reached for is `unreachable`, with GitHub's own error, and the other
  repos still gather. It never reads as a repo with nothing in it.

Each PR in its output carries `record` (below), `deploy` (section 4), `carried` (true for a
`heldBack` PR from the last run that sits below the window), and its title, labels and body.

### The record each change carries (PET #1186)

From a repo's `changelogFrom` date in the registry, every merged pull request carries the
judgment already, made at merge time by the person who made the change and enforced by
`~/.claude/hooks/require-changelog-tag.sh`:

| Label | Means | `record.managerVisible` | Body |
|---|---|---|---|
| `changelog/visible` | A manager would notice this | true | A `## Changelog` heading with the manager-facing sentence under it, required |
| `changelog/announce` | Agents must or can act differently, and they are told | true | The `## Changelog` sentence, and the post for agents under `## Announcement` |
| `changelog/technical` | Plumbing worth a roll-up line | false | Optional |
| `changelog/none` | Not in the update at all | false | Must not carry a block |

The third column is the one that sorts: every recorded PR carries `record.managerVisible`, set
in code from the parser's own map of the kinds, and the post reads that field, never the label's
name, so a kind this table has never heard of still arrives sorted (claude-config#3668).

`gather.js` reads each record through `hooks/lib/changelog-entry.js`, the same parser the merge
gate uses, so the two cannot disagree about what a record is. A PR's `record.kind` is
`visible` or `announce` (each with `record.line`, the block's sentence; an announce record also
carries `record.announcement`, the post for agents), `technical`, `none`, `gap` (merged on or
after the cutover with no valid record; `record.code` and `record.reason` say what is wrong),
`unrecorded` (merged before the cutover, judged by hand) or `dependency` (Dependabot). The
cutover day is the local day the merge fell on, as the gate judged it. An announce change is a
change managers notice like any other in the post; what agents are told is section 11's, and the
post for agents never goes in the managers' post.

So for anything merged on or after that date: **read the label, and take the sentence from the
block verbatim as the starting point.** Do not re-derive the judgment from the title. That
re-derivation is what made the first post cost a read of 499 titles, and the merge-time
judgment is the better one because the person who made the change was still holding it.

Editing the sentence is still expected. Grouping, wording, and merging two related items into
one line are this skill's job. What is no longer this skill's job is deciding, from an
engineering-voiced title, whether anyone outside engineering would notice.

**Before the cutover date, and for anything with no record, fall back to reading titles and
bodies exactly as below.** Say in the terminal how many of the window's pull requests carried a
record and how many were judged by hand (`gather.js` prints both, from its `counts`), because a window that is entirely hand-judged looks
identical to one that is entirely recorded, and the difference is how much to trust the sort.

A pull request merged **after** the cutover with **no** record is a gap, not a plumbing change:
it means something merged around the gate. Name those explicitly rather than defaulting them
into behind-the-scenes.

### Never filter by changed file paths

Measured against PET's June to August corpus on 2026-08-31: a filter keeping only PRs that
touch `dist/`, `calc.js`, `generate.js`, `functions/` or `app.js` ruled out **62%** of PRs and
would have discarded roughly **90 manager-visible items**, including the late-arriving deals
fix, the first-pay reschedule rule, terminated reps leaving phantom rows, every goal digest
change, the Achieve weekend cutoff, and PET noticing a rep became a manager.

The reason is structural and applies to Slate too: **these are data pipelines with a thin board
on top.** Most manager-visible behavior lives in `scripts/` and `lib/`. Anything that changes
what number appears or what Slack says is manager-visible, and most of that is pipeline code.

So: read every title. No mechanical shortcut is trustworthy.

---

## 4. Did it actually ship

A merged PR is not a shipped change (LESSONS L4). A post announcing something managers cannot
see is the one failure that would make them stop trusting these updates.

Every repo names its deploy record in the registry as `deployRecord`, and each record gives one
thing: the **live commit**, the newest commit known to be serving everyone. Three records exist:

**PET, `build_history` (read by hand).** PET records one row per **verified** deploy in
`build_history`, appended by `scripts/record-build-history.js` only after the live site is
confirmed serving the new build. Measured 2026-08-31: 94 rows, all 94 carrying `commit_sha`.
Read the newest row yourself (the one step `gather.js` cannot do, since it needs the database):

```sql
select commit_sha, recorded_at from build_history
where commit_sha is not null order by recorded_at desc limit 1;
```

and hand it over as `--live <owner>/<name>=<commit_sha>@<recorded_at>`. A repo whose
`deployRecord` is a name like this is refused without it.

**Slate, `actions_deploy_job` (read by `gather.js` from GitHub).** Slate deploys from the
`deploy` job of its CI run on main, through a 10% canary that is probed and then promoted to 100%
or put back (slate#3165). The exit code of the job's "Deploy gradually" step says
where production ended (Slate's DEPLOY.md), and GitHub keeps it as the annotation "Process
completed with exit code N". The live commit is the newest run whose step succeeded or exited
with a `liveExits` code (the new version serving 100%); an `unchangedExits` code (production put
back as it was, the canary failing at 10% among them) is passed over. Any other ending since then,
or any Rollback run since then, makes the live commit unknown, because GitHub does not record
which commit a rollback put back (`unconfirmed`, below). Measured 2026-10-13: 175 merges since
2026-10-04, all 175 reached 100%, a median of 11 minutes after merge, 90th percentile 19 minutes,
longest 15 hours (waiting behind a deploy that exited 11); no Rollback run had ever been made.

**Sonar, `deploy_check_run` (read by `gather.js` from GitHub).** Sonar is built and deployed by
Cloudflare Pages, which writes a "Cloudflare Pages" check run on each merge commit. The live
commit is the newest merge whose check run, from Cloudflare's own app, succeeded. Pages swaps in
a whole version at once, so there is no canary to tell apart. Measured 2026-10-13: 71 of 72
merges since 2026-09-25 had a successful run, about 30 seconds after merge; the 72nd (#123) had
no check run at all and went live with the next merge.

**What neither GitHub record can see:** a deploy or a rollback done by hand outside GitHub
(`wrangler` from a laptop for Slate, the Pages dashboard for Sonar). Pass nothing for these two:
`gather.js` refuses a `--live` for a repo whose record it reads itself.

A PR is live when its merge commit is an ancestor of the live commit. `gather.js` asks GitHub's
compare endpoint, never a local checkout, which may not have fetched the live sha at all: `ahead`
or `identical` means live, `behind` or `diverged` means not live yet, and an error means the check
could not be made, which makes the repo `unreachable` rather than holding the PR.

Seven cases that must stay distinct (L11, L98), each a `deploy` value or a refusal in the output:

| Situation | What to do |
|---|---|
| Merge commit is an ancestor of the live commit (`live`) | List it |
| Merged, not yet live (`held`) | Hold it back; it is in the repo's `heldBack`. Say so in the terminal |
| Production may have changed to a commit nobody recorded since the newest full deploy: a Slate deploy that may have left the 10% split standing (exit 20), was interfered with (22) or failed without saying (24, or no exit code), or a Rollback run (`unconfirmed`) | **Do not list it, and do not call it held.** It is in `heldBack` and checked again next run. Tell Dan in the terminal, in these words or close: "N Slate changes could not be confirmed live", with the reason from the repo's note |
| Merged before the record exists, PET before 2026-07-29, Slate before 2026-10-04, Sonar before 2026-09-25 (`uncovered`) | List it, with the note that the deploy record does not cover this period. Do NOT hold back a whole backdated run |
| `build_history` has no row in the last 3 days (refused) | **Refuse.** The recorder has stopped, so an empty answer means "cannot tell", not "nothing shipped" |
| No run or merge `gather.js` read reached production, or a successful deploy job has no "Deploy gradually" step (refused) | **Refuse**, naming the record. The record has stopped or changed shape, so holding everything would read as a quiet week |
| GitHub fails to answer for the deploy record (`unreachable`) | Skip the repo with GitHub's own error, as for any unreachable repo |

A repo with no deploy record at all (`unchecked`): list everything, and say the check could not
run for it. No repo is like this today.

---

## 5. Classifying

Every PR is **manager-visible** or **behind the scenes**.

**Where a record exists (section 3), it decides by `record.managerVisible`.** True is
manager-visible (`changelog/visible` and `changelog/announce` today), false is behind the scenes
(`changelog/technical`), and a `none` record is neither and does not appear. Never sort by the
label's name: the field is set in code, so a fourth label added since this was written is
already sorted, and a sort by name would drop it.
Overrule a record only when it is plainly wrong, and when you do, say so in the terminal and
fix the label on the pull request, so the next run does not make the same correction again.
A judgment corrected only in a draft is a judgment nobody recorded.

Everything below is how to classify a pull request with **no** record: everything merged before
the cutover date, and any gap.

Manager-visible means it changes something a manager sees, changes what a number says, or
changes what they can do. That includes changes to the Slack alerts and digests they receive,
and to data correctness even when no pixel moved.

Behind the scenes: tests, CI, refactors, schema guards, monitoring plumbing, dependency
updates, internal error handling nobody outside sees.

**Read the body of anything whose meaning is not obvious from the title.** Titles are written
for the person merging, not the person reading this post. On 2026-08-31 a title-only reading
produced a wrong item that a body read caught. If in doubt, open it.

Dependabot pull requests never carry a record, by design: they merge themselves and gating them
would stall the auto-merge workflow. They collapse into one standing line about dependency
updates, as in the June to August post.

---

## 6. Format

**Read [format.md](format.md) before you write the first line of a draft, and before you change one.**
It holds the accepted post, what Dan changed in the last two, the layout, the voice, what to cut and
the quiet period post, which is the draft of a period with nothing for managers in it. It is not
needed to gather or to classify. Without it the draft comes out in a shape Dan has already rejected (long bullets, a dash before each
item, a title line, lines managers never see), and he rewrites it by hand.

---

## 7. Accuracy

The failure mode is a confident sentence describing something that did not happen.

- **Every number traces to a PR body or the code.** Never carry a figure forward from memory
  or from another summary.
- **Never describe a change from an ambiguous title alone.** Open the PR.
- **Before handing over, spot-check the three or four claims you would least want to be wrong**
  (anything asserting a thing was previously broken, anything naming a quantity, anything
  saying who receives something). Read those PRs properly. Report what you checked.
- When you are not sure a change is manager-visible, put it in behind-the-scenes. An item
  wrongly omitted is invisible; an item wrongly claimed damages trust.

---

## 8. Output

Write to the session scratchpad directory and check it against the format rules:

```bash
node ~/.claude/skills/pennie-dev-update/lint-post.js <file>
```

It refuses (exit 1, one `line N:` per finding) a dash as punctuation, an item prefix, bold, an
emoji or a shortcode other than the opener's `:thread:`, a heading that is not bare uppercase or
ends in a colon or has no item under it, an opener that is not `Updates for <period> :thread:`,
a bare @channel, @here or @everyone, a multi product post whose product line is missing or does not match its product sections, a
product line on a one product post, product sections out of the registry's order, and the
deleted "backend only" line. It reads the products from this Mac's registry (`--config`
points it at another), and refuses to run if that cannot be read. Fix every finding before Dan sees the draft. A hyphenated
word is only a warning: keep it if it is the literal name of something on screen, such as the
Top-out column. Other people read this post, so run `/no-ai-tells` over it next, apply what it
finds to the file, and run `lint-post.js` again until it is clean: what Dan reviews is the
reviewed text, and any Slack draft holds that text with no change but his own edits.

Do not open it yet. Dan reads an open editor as the run being finished and starts editing (Dan,
2026-11-23: "You shouldn't open bbedit until it's ready to post"), so it opens only at step 8 of
section 10, after the issue check and the state commit and just before the run tells Dan it is
finished. At that step, open it with:

```bash
/Applications/BBEdit.app/Contents/Helpers/bbedit_tool --front-window <file>
```

`bbedit` is not on PATH and `open` triggers the Island browser. Use the helper above, with
`--front-window`: without it the helper opens the file in the background, reports success, and
Dan sees nothing. Say in the same reply that focus is about to move.

The file in the editor stays the whole post whatever happens next. Saving it as a Slack draft is
an optional step once Dan has finished his edits, set out in section 10.

Not archived. The window mechanism already prevents repeating content, so there is nothing to
compare against.

---

## 9. The user-facing issue check

Runs every time unless `--no-issues`. **Its output never goes in the post.**

### What counts

A **defect or rough edge a manager would notice** (for Sonar, an agent; see the audience note
at the top). Two categories:

- **Defects**: something currently wrong they could bump into. Wrong or missing data, a
  control that does nothing, a misleading message, a page that contradicts itself.
- **Rough edges**: unfinished behavior they would call a gap. No empty state, no undo, no
  loading state, an unverified layout, accessibility defects such as a missing skip link or
  an invisible focus ring.

Not included: planned features and roadmap phases (this is not a roadmap), fragile
dependencies that are not currently broken, and anything only Dan ever sees such as operator
alerts, heartbeats, schema guards, pagination sweeps, CI and test work.

### Read bodies, not titles

Both traps below were caught this way on 2026-08-31 and would have reached managers otherwise:

- An issue whose body says outright it is **"a live landmine rather than a current visible
  fault"**, found while measuring something else, never reported by anyone.
- An issue still open whose contents **mostly shipped three months earlier**, so it reads as a
  live bug and is a stale bundle.

So for each candidate: read the body, and check whether it was since fixed. PET's audit-derived
issues carry explicit `### User Impact` and `### UX Impact` fields. Read those where present;
they are a far better signal than labels.

**Labels are not a gate.** Real user-facing issues in PET carry no `ux` label at all, for
example a rep whose PET team disagrees with Salesforce. Use labels to rank what to read first,
never to decide.

### What it does

Every gh command here, the reads that find the candidates included, runs through `gather.js gh`
so it runs as the repo's account (section 1, "Which account reads each repo"). For each issue
judged user-facing:

```bash
node ~/.claude/skills/pennie-dev-update/gather.js gh -- issue edit <n> --repo <owner>/<name> --add-label user-facing
node ~/.claude/skills/pennie-dev-update/gather.js gh -- issue edit <n> --repo <owner>/<name> --remove-label priority-p3 --add-label priority-p2
```

A non zero exit is gh's own, or 75 from the allowance floor: the edit did not happen, so report it
as failed, never as changed.

- Add the **`user-facing`** label. This is the durable record of the judgment, so the priority
  change has a visible reason and later runs can see what was already decided.
- Raise priority to **p2**, **unless it is already p0 or p1**, which would be a demotion. Leave
  those alone.
- Already p2: label only, no priority change.
- Create the label if missing:
  `node ~/.claude/skills/pennie-dev-update/gather.js gh -- label create user-facing --repo <owner>/<name> --color 0E8A16 --description "A manager would notice this"`

### Across runs

- Each run classifies issues **opened or updated since the last run**.
- Issues **already carrying `user-facing`** are revisited only to **remove the label** when the
  issue was misjudged. **A closed issue keeps the label** (Dan, 2026-09-16): it is the record
  of which fixes were manager-visible, and stripping it on close would erase that.
- **Never lower a priority.** Dan or a human reviewer may have set it deliberately.

### Report it

Print exactly what changed, one line per issue, old and new priority. A silent bulk mutation of
the backlog is not acceptable even when authorized.

---

## 10. Sequence

The scripts sit beside this file, at `~/.claude/skills/pennie-dev-update/`. Keep this run's
files in the session scratchpad.

1. For each repo whose `deployRecord` is a name read by hand (PET's `build_history`), read its
   newest row (section 4). Slate's and Sonar's are read by `gather.js` itself.
2. Gather, with one `--live` per repo read by hand (and `--only <name>` when Dan asked for one product):

   ```bash
   node ~/.claude/skills/pennie-dev-update/gather.js gather --live <owner>/<name>=<commit_sha>@<recorded_at> --out <scratchpad>/gathered.json
   ```

   Exit 0 is every repo gathered, 3 is at least one refused or unreachable (say which and why,
   carry on with the rest), 1 is the whole run refused. Each repo's `status` is `ok`,
   `first_appearance` (section 2: introduce it, list nothing), `refused` or `unreachable`. A repo
   refused because its account is not signed in names the account and the command that signs it
   in; give Dan both, word for word.
3. Classify (section 5) the `ok` repos' PRs. Read bodies where ambiguous. Read the gathered file
   with the Read tool, or, for counts and summaries, with a command run under the no network
   wrapper, every path written out in full, for the reason in section 2 (a PR body that names a
   Slack posting method makes the Slack drafts gate refuse any command handed the file):

   ```bash
   __CLAUDE_HOME__/hooks/no-network-run.sh node -e 'const g = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); for (const r of g.repos) console.log(r.repo, r.status, (r.prs || []).length + " PRs", (r.heldBack || []).length + " held")' <scratchpad>/gathered.json
   ```
4. Draft in the format (section 6), applying the accuracy pass (section 7).
5. Write it, run `lint-post.js` until it is clean, run `/no-ai-tells` and lint again (section 8).
   Do not open it yet: the editor opens at step 8, once nothing is left to run.
6. Run the issue check (section 9), every gh command through `gather.js gh` so it runs as the
   repo's account, and print what it changed.
7. Settle the announcements for agents (section 11) of every `ok` repo first: the state commit
   refuses while one that is out has no outcome. Name every finished milestone still owed one, and
   ask about each (section 11, "Finished milestones nobody announced"). Then commit the state, once per repo that was
   `ok` or `first_appearance`, naming the PRs the post listed, the headings it used and each
   announcement's outcome:

   ```bash
   __CLAUDE_HOME__/hooks/no-network-run.sh node __CLAUDE_HOME__/skills/pennie-dev-update/gather.js commit-state --gathered <scratchpad>/gathered.json --draft <file> --repo <owner>/<name> --listed <n,n,...> --headings 'HEADING ONE|HEADING TWO' --outcomes <n>=sent,<n>=drafted,<n>=not-announcing
   ```

   Leave out `--listed` for a first appearance and for a repo the post listed nothing from, and
   `--outcomes` where no announcement asks for one (`needsOutcome`). An announcement this run
   drafted on Dan's "Draft it now" is passed as `<n>=drafted-now`, with `--drafts <the folder
   holding its draft's files>` (section 11): the commit judges that draft again and refuses
   the run unless Slack kept it. It runs under the no network wrapper with every path written out
   in full, never with a tilde (section 2).

   This records the post as checked, before Dan edits it, and does not wait for him. Waiting
   would keep the run going after the editor opens, and a post that goes out with no later turn
   would leave the boundary where it was, so the next update repeats it. The cost: a change Dan
   deletes from the post in the editor is already behind the boundary and no later run offers it
   again, and a heading he removes stays in the stored `headings`, which only steer wording. Say
   so at step 9. To bring a cut change back, redo that period with `--since` (section 2).
8. Open the file in BBEdit with the helper in section 8, saying in the same reply that focus is
   about to move. This is the last thing the run does before telling Dan, because an open editor
   tells him the post is ready to post.
9. Tell Dan the run is finished, and: the window covered, how many changes, how many held back
   and why, how many could not be confirmed live and why (never folded into the held count), and
   what the issue check changed, each announcement for agents with its outcome, and each finished
   milestone still owed one, with any that could not be read (section 11).
   Add that anything he deletes from the post now is not offered by a later run (step 7).
10. In the same reply, offer the Slack draft as one picker: "Save as a Slack draft" (choose it once
    your edits in the editor are done) or "Leave it in the editor". Offer it even when Dan already
    asked for it in Slack: choosing it is how he says his edits are done, and a draft saved before
    then would hold text he has not finished. On a yes:

    ```bash
    node ~/.claude/hooks/lib/dev-update-registry.js channel
    ```

    It prints `{state, file, why, channel}` from this Mac's registry. When `channel` is empty there
    is no channel, say so and skip the draft: give Dan its `why` word for word. Never search Slack
    for the earlier posts to find one, and never guess.

    With a channel, read the file as it stands now, with Dan's edits from the editor, and save it
    unchanged, the whole post as one draft, with `slack_send_message_draft` to that channel and no
    thread. Reword nothing after Dan chose. It is one draft rather than the opener alone because a
    channel holds one draft, and a reply cannot be drafted to a post that does not exist yet. Use
    that tool and no other: never a send or schedule tool, and if Dan says to post it, it is still
    a draft.

    Then tell Dan it is a draft waiting in that channel in Slack's Drafts and nothing was sent, and
    where to split it: the opener and the product line go out as the post (the opener alone on a
    one product post), and everything below them belongs in the thread, as a reply to it. The full
    text is still in the editor.

---

## 11. Announcements for agents

A change labeled `changelog/announce` also owes agents a post, written in its pull request under
`## Announcement`, which the merge records with nobody approving it first. Once live, the post is
saved as a Slack draft in the repo's announcements channel and Dan sends it; this skill sends
nothing, and saves a draft only when Dan picks "Draft it now". What it does is the safety net
Dan chose on 2026-11-25: every run lists each announcement with no outcome, or only drafted, in the
dev update's own state file, so an unsent one is seen. That file is the dev update's alone: the list
at each session start and in `/live` is kept apart from it, and only Dan's press settles that one
("Settling it in every session", in announcements.md).

**Read [announcements.md](announcements.md) before you settle an announcement or a finished
milestone, in step 7 of section 10, and before you save one as a draft.** It holds how each is
looked for in its channel, the picker each gets, "Settling it in every session", "Draft it now", and
"Finished milestones nobody announced". A repo whose `announcements` is null was not read, whatever
its `status`: say its announcements could not be read, never that it has none. The file is not
needed only where every repo's `announcements` was read and is empty and no repo, those under
`leftOut` included, has a milestone owed or unread. Without it a post agents never got is recorded
as sent, a draft Slack did not keep is counted as saved, one settled here stays listed in every
session with Dan never told which button ends that, or the state commit refuses the run.
