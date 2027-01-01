# Milestones, categories and priority

The single source of truth for how a filed issue is organized: which milestone it
belongs to, what it is about, and how urgent it is. Every path that files an issue
(`/milestone`, `/plan-council`, `/plan-lite`, `/production-ready`, `/next-issue`,
the end of turn issue review) points here instead of restating the rules, so there
is one copy to change.

Three separate axes. Keeping them separate is the whole point.

| Axis | Mechanism | How many per issue | Enforced |
|---|---|---|---|
| Which feature does this ship with | Milestone | Exactly one | Yes, a gate |
| What is it about | Category labels | At least one, as many as fit | Yes, a gate |
| How urgent is it | Priority label | Exactly one | Yes, a gate |

All three are required. The category gate checks that a category **exists**, never
which one it is: Dan restricted the priority levels deliberately and left the
categories open, in his words, "it does need category on every issue, and it can be
multiple. I just don't want to restrict what those categories are."

## Why this file exists

On 2026-07-30 Dan opened his milestone list and found this:

    Let Dan act where he is looking
    A queue whose order and contents you can trust
    One store, one truth
    Trustworthy local verification: tests, guards, and the build
    Say it once, and only when Dan can act on it
    One paid contact answer, recorded and reused correctly

Every one of those is a decent sentence and a bad milestone. They read as essay
headings, so the list could not be scanned, and none of them says what feature the
work belongs to. Nothing in the config said what shape a title should be, so each
session invented a theme.

The same day he found the priority labels applied to some issues and not others,
with two rival scales (`sev-*` and `severity:*`) alongside them, so the backlog
could not be read by urgency either.

## Milestone: the feature that ships

A milestone is **an overarching feature**, and its issues are what has to be
finished for that feature to ship. It closes when the feature is done. That is the
whole test: if it can never be completed, it is not a milestone.

The title names the thing being built:

    Saved views
    Salesforce sync v2
    Bulk contact enrichment
    Queue windowing
    Node test coloring in edit mode

The shape, concretely:

| Rule | Why |
|---|---|
| **No `,` `;` `:` `.` `!` `?`, at any length** | Punctuation is never needed in a milestone title. It is there to hold clauses together, and a name has no clauses. Checked first, so `Saved views, part one` is refused even though it is short |
| No pronouns, copulas, modals or relative pronouns (is, are, can, you, he, where, when, that) | Those words describe rather than name |
| No person's name | A milestone is about the work, not about who noticed it |
| At most 8 words, at most 60 characters | A backstop against a title that is plainly a paragraph. Deliberately generous, so `Organisation contact ledger for scouted show venues` fits |

**The narrative still matters, and it goes in the milestone description**, which is
where the detail belongs and where GitHub actually shows it:

    Title:        Node test coloring in edit mode
    Description:  Failed node-test styling persists into view mode, the wider
                  code-panel default never applies, and there is no way to clear
                  test-run coloring. Ships when a test run's color is correct in
                  both modes and clearable.

Nothing is lost, and the list becomes scannable.

### What is NOT a milestone

A **category** is not a milestone. `Accessibility`, `UI/UX`, `Monitoring and
alerting`, `Analytics`, `Tech debt and CI hygiene` never complete, and an issue can
hold only one milestone while it is routinely two categories at once (an
accessibility fix that is also tech debt). Those are labels. See below.

### The catch-all: `Ungrouped`

Some issues are standalone bugs and chores belonging to no feature. They still need
a milestone, so every repo has one holding pen, titled `Ungrouped`.

**It is a holding pen, not a default.** On 2026-09-02 Dan pointed out that the
forward looking sweep was reaching for it almost every time. The measurement:

| Repo | Issues in `Ungrouped` | Still open |
|---|---|---|
| claude-config | 98 | 37 |
| bidspoke | 157 | 82 |
| new-agent-onboarding | 102 | 0 |

And the open ones were not standalone. In claude-config, roughly ten were the
subagent findings spool, ten were test suite reliability, four were the lessons
index. Three causes, all of them in the instruction rather than in anyone's
judgment: it said "most of these ideas are standalone fixes", which primed the
answer before the backlog had been looked at; it banned opening a milestone
outright; and it only ever compared an idea against milestone **titles**, so ten
siblings could already be in the pen and the eleventh still read as a one off.
`milestone-candidates.sh` closes the third one, and the rule below closes the
other two.

It is exempt from the approval rule: `ensure-milestone.sh` creates it without asking,
because choosing it is not a decision anyone needs to make. Requiring approval there
is what caused the original problem, a session inventing a milestone on the spot to
satisfy the gate. The exemption is an exact title match, so `Ungrouped work and
other things` is an ordinary title, created only with `--create-approved`
("Who creates a milestone" says who may give it).

Its progress bar never completes. That is expected: it is a holding pen, not a
feature. And because it never completes, closing it is easy to do by accident: anyone
tidying a backlog and closing every milestone with no open issues will close this one
too, and the next standalone issue then has nowhere to go. So a CLOSED catch-all is
reopened without approval, on the same grounds its creation is exempt, and the reopen
is announced rather than done in silence. A dry run (`DRY_RUN=1`) only says it would
reopen it and leaves it closed, since a dry run writes nothing. Every other closed title still stops and
asks, because closing one of those was a decision about a feature.

### Who creates a milestone

Two different things get called "creating a milestone", and they have different
rules.

**Planning a feature** happens in `/plan-council`, `/plan-lite` or `/milestone`,
where a feature is designed and its phases become the issues. That is still the only
place a milestone is opened for work that does not exist yet.

**Grouping a cluster that is already in the backlog** is the other one, and every
path that files an issue (the end of turn review, `/next-issue`,
`/production-ready`, anything typed mid flow) may now do it. Three choices, in this
order:

1. **An existing open milestone**, when the work ships with that feature. Always
   preferred. Judge it on the milestone's description as well as its title: a
   feature's name often does not mention the subject.
2. **A new milestone**, when **2 or more issues would go into it at once.** Count
   the new issues being filed together plus the issues already in `Ungrouped` that
   would be moved into it. For the issues a session files itself, Dan approved this once
   for all (2026-12-24, #5715: sessions file issues without asking), so say the new
   milestone under "Decided for you". Any other new milestone needs his approval.
3. **`Ungrouped`**, for a genuinely standalone bug or chore with no siblings and no
   feature.

**One issue with no siblings never justifies a new milestone.** A milestone holding
a single issue is not a feature, it is a label with extra steps, and inventing one
on the spot to satisfy the gate is what produced the six essay titled milestones
above. That is the whole reason the threshold exists, and it is why the threshold is
counted in issues rather than left to judgment.

**And it is enforced, not merely written here.** `ensure-milestone.sh` refuses to
create anything but the catch-all without `--for-issues <n>`, and refuses a stated
count of 1. The planning paths pass their plan's own issue count, so the same rule
holds there. The count is stated by the caller rather than verified, because the
issues usually do not exist yet; what it removes is opening a milestone by momentum,
since `--create-approved` is no longer enough on its own. A deliberately empty
milestone (`--for-issues 0`, which `/milestone` uses to create a container before
its issues exist) is allowed and announces itself.

If the resolver exits 5, the title matches nothing and `--create-approved` was not given:
either the cluster is real, as choice 2 above says, or the answer is `Ungrouped`.

### Resolving a milestone

Before choosing, read what the repo already holds. `milestone-candidates.sh` prints
the open milestones **with their descriptions**, and the open issues already in the
holding pen that share words with the idea, as `CANDIDATE` lines ranked best first.

The score RANKS the shortlist. It does not rule on what is related, and the
`CANDIDATE-COUNT` says how many were listed, never how many are related. The count
the "2 or more" rule reads is one **you** state, after reading the titles, and pass
to `ensure-milestone.sh --for-issues <n>`. Word counting was wrong three times on
the day it was written, always claiming a cluster that was not there (ten false
siblings on bidspoke, because alert, drop and call are generic there; two more here
on issue, open and already), and each fix excluded the words that exposed it, which
is the tell: the next repo has its own generic words and nothing in the script can
know them. You can read the titles, so you decide (#265).

    bash ~/.claude/skills/milestone/milestone-candidates.sh "<owner/name>" --like "<the idea's title>"

It also prints `DUPLICATE-RISK` lines for open issues **anywhere in the repo** that
overlap with the idea, each naming the milestone it already sits in, with a
`DUPLICATE-COUNT`. Read those before filing. A `DUPLICATE-RISK` is not a sibling and
never counts toward the "2 or more" rule: it is a warning that the work may already
be filed. This exists because it was not there on 2026-09-02 and a duplicate was
filed within the hour (#264, closed as a duplicate of #226): the helper read only the
holding pen, so an issue for the same work sitting in a real milestone was invisible
however the overlap was scored.

It only ever reads. It deliberately does **not** say whether a new milestone is
warranted: the caller usually holds several new ideas at once and the helper only
ever sees one of them, so a verdict there would be a claim it cannot measure. Exit 6
means it could not read the repo, which is a different answer from finding nothing,
and it never prints a count in that case.

Then resolve through the helper, which reuses a match, refuses to create a near
duplicate, and never creates without `--create-approved` (except the catch-all):

    bash ~/.claude/skills/milestone/ensure-milestone.sh "<owner/name>" "<title>"                    # reuse only
    bash ~/.claude/skills/milestone/ensure-milestone.sh "<owner/name>" "<title>" --create-approved --for-issues <n>  # a real cluster, n >= 2
    bash ~/.claude/skills/milestone/ensure-milestone.sh "<owner/name>" "Ungrouped"                  # catch-all, no approval

Pass the exact title it reports on the `MILESTONE-TITLE` line to
`gh issue create --milestone`, because `gh` matches milestones by name and a case
variant is not found.

The shape rule guards **creation only**. Dan kept the narrative milestones he
already had, so an issue must still be able to attach to one: a lookup is never
shape checked.

## Categories: labels

What an issue is *about* is a label. **Every issue needs at least one**, and carries
**as many as genuinely apply**. An accessibility fix that is also tech debt gets both.
That is the whole reason categories are labels rather than milestones.

A gate blocks any `gh issue create` that has no label other than its priority. It does
not check which label, only that one is there.

Aim for **one type label plus every area label that fits**.

**Type**, what kind of work it is. Pick exactly one:

    bug              something is broken
    enhancement      new or improved behavior
    tech-debt        works, but the way it is built is a liability
    documentation    docs, comments, READMEs

**Area**, what part of the product or practice it touches. Pick all that apply:

    accessibility      ui-ux              performance
    security           data-integrity     error-handling
    monitoring         analytics          ci-hygiene
    test-coverage      onboarding         deployment

This is a **starting list, not a closed one.** Two rules govern going outside it:

1. **Reuse what the repo already has, first.** The repos already carry
   `accessibility`, `ux`, `tech-debt`, `frontend`, `canvas`, `data-pipeline`, `bug`,
   `enhancement`. If the repo says `ux` and this list says `ui-ux`, use `ux`: a
   second name for a category that already has one is worse than an imperfect fit.
   Read the repo's labels before you decide (`gh label list --limit 100`).
2. **Add a new label when nothing above covers it.** Do not force a bad fit and do
   not leave the issue bare. Create it first, then apply it:

       gh label create <name> --color <hex> --description "<what it means>"

   Keep new names short, kebab-case, and reusable across issues. A label used once
   is a note, not a label.

   A plan filed through `create-milestone.sh` needs no manual step: once the
   milestone check has passed, and before the milestone is touched, it creates every
   label the plan uses that the repo lacks, and names each one it made. A plan it
   refuses creates nothing: not when a missing label is not kebab case or cannot be
   created, and not when the milestone is refused (claude-config#1034).

Never apply `claude-suggested` or any label attributing the issue to Claude or AI.
Never apply `sev-*` or `severity:*`: priority is the only urgency scale.

The vocabulary above is guidance, and the presence of a category is enforced. Those
are different things on purpose: a closed list would go stale and start forcing bad
fits, while a missing category leaves an issue that can never be found by area.

## Priority: p0 to p4

Every issue carries exactly one priority label. This is the only urgency scale.

| Label | Meaning |
|---|---|
| `priority-p0` | Someone cannot get work done, it is failing for customers now, or it speeds up all our work |
| `priority-p1` | Top priority: a valuable feature, makes money, leadership asked, or a risk that is real today |
| `priority-p2` | Normal work, and the level when nothing points higher or lower |
| `priority-p3` | Backlog: worth doing, and nobody is waiting on it |
| `priority-p4` | Nice to do, and fine if it never happens |

These are Dan's own definitions (2026-12-31): "p0 = either actively stopping someone getting work
done or is so valuable that it will increase the speed that we finish work, p1 is something that's
top priority (either because it's a valuable feature, will make us money, or is a direct request
from [leadership], p2 is normal work, p3 is backlog, p4 is nice to do but ultimately if I don't get
to it it's fine". The same day he settled three cases those words leave open:

- Something failing for customers right now, such as orders being lost, is `p0` even when no
  teammate is stopped. It has to be failing now, not a failure that could happen.
- A risk that is real today is `p1`: contacting people against their wishes, breaking the law,
  exposed credentials or personal data. A risk that is only theoretical is `p2` or lower.
- `p2` stays the level when nothing points higher or lower.

Reading them:

- A speedup is `p0` only when it is large and shared: a big cut in test, merge or deploy time, or a
  flaky check that keeps blocking merges. Name who is stopped, or how much time it gives back.
- Being mentioned by leadership, or asked a question, is not a direct request.
- A step of a valuable feature is not `p1` because the feature is. The next step that can start now
  is; later steps are `p2`.

`priority-levels.tsv`, beside this file, is the one home of these meanings. The scripts read it, the
end of turn review sends the session to it, and `test-priority-levels.sh` fails when this table or
`/next-issue` says anything else. To change a meaning, change it there, move the old words to its last column so the
labels already on GitHub are recognized and refreshed, then follow the test.

If a repo does not have the labels yet, create them first. Idempotent, safe to
re-run, and it reports any leftover rival labels without deleting them. It also
brings a label description that is empty or in former words up to date, and leaves
one somebody wrote themselves:

    bash ~/.claude/skills/milestone/ensure-priority-labels.sh "<owner/name>"

### Who picks the level

**You do, whoever noticed it** (Dan, 2026-12-24, #5715: sessions file issues without
asking). Say the level in one line under "Decided for you", so he can change it after.
Default to `priority-p2` unless there is a reason to go up or down, and take what he
said about urgency as that reason when he reported it himself.

### The retired scales

`sev-low`, `sev-medium`, `sev-high` and `severity:*` are retired. Priority replaced
them on 2026-07-30, because an issue carrying both said the same thing twice and an
issue carrying only a severity said nothing about when it would be done.

Do not apply them to new issues. Do not delete the existing ones without asking:
removing a label strips it from every issue that carries it, so that is Dan's call.
`ensure-priority-labels.sh` reports any it finds.

## Already filed, or already turned down

Dan no longer sees an issue before it is filed (claude-config#5715), so he cannot say no to the same
one twice. A sweep that files what it finds (an audit, a bug bash, an architecture pass), the end of
turn review, the reflection and the morning's filing of overnight proposals all find a thing again. So before any of
them files, in every repository it is about to file in, it reads what he turned down there:

    gh issue list --repo "<owner/name>" --state closed --search 'reason:"not planned"' --limit 1000 --json number,title > "<scratchpad>/turned-down.json"
    gh api "repos/<owner/name>/issues?state=closed&sort=updated&direction=desc&per_page=100" --jq '.[] | select(.pull_request == null and .state_reason == "not_planned") | {number, title}'

The first goes to a file in the scratchpad, to be searched there, since a long list is cut short on
screen. The second is for an issue closed just now, which GitHub's search can miss.

An issue there covers the finding: do not file it, and name that issue where the filed ones are listed.

A sweep also reads every open issue, and the closed ones carrying the label it files under, because its
whole last run may be there. Send each list to a file in the scratchpad and search it there, since a long one
is cut short on screen:

    gh issue list --repo "<owner/name>" --state open --limit 5000 --json number,title,body > "<scratchpad>/open-issues.json"
    gh api --paginate "repos/<owner/name>/issues?state=closed&labels=<that label>&per_page=100" --jq '.[] | select(.pull_request == null) | {number, title, body, state_reason}' > "<scratchpad>/closed-issues.json"

- An open issue covers it: do not file it, and name that issue in the report.
- One closed as `completed` covers it: file it only where the code shows the problem is back, with the
  closed issue's number in the body.

A list that comes back at exactly its limit is cut short: say so.
A read that fails is not an empty list: file nothing in that repository, say so, and keep the
findings.

## In a public repository

A session files its own issues without asking (Dan, 2026-12-24, claude-config#5715), and an issue in
a public repository is read by anyone. Closing it, or editing it, takes nothing back. So before
filing a finding that would show a stranger a way into a running system, somebody's data, or a law
being broken, or one that rests on another repository, read who can see the one it is filed in:

    gh repo view "<owner/name>" --json visibility --jq .visibility

Unless it answers `PRIVATE` or `INTERNAL`, a failed read included, leave a finding of the first three
kinds out of the issues, keep it in the report, and ask Dan before publishing it, with metadata
`needs` `cannot-be-undone` and `does` the label of the answer that publishes it. Every other finding is filed without asking.

An issue filed there names no other repository that is not public, and none of its paths, its code
or its company. Where a finding or its fix rests on one, describe the pattern in general words in the
issue, and keep the name and the path for the report.

## What is enforced, and how to override it

| Rule | Enforced by | Visible override |
|---|---|---|
| An issue has a milestone | `~/.claude/hooks/require-issue-fields.sh` (PreToolUse) | `SKIP_MILESTONE_CHECK=1 <command>` |
| An issue has a priority | the same gate | `SKIP_PRIORITY_CHECK=1 <command>` |
| An issue has at least one category | the same gate | `SKIP_CATEGORY_CHECK=1 <command>` |
| An issue's body has an `## Open questions` section (claude-config#1279, Dan 2026-10-17): one unchecked item (`- [ ] ...`) for each decision only Dan can make, or `None`. `/sleep` reads the open items in its goal issues' sections before the night begins and asks each one that is a question with answers to pick (claude-config#5177; the next row says what happens to the rest), and a question Dan is asked about an issue later is added there. An item is a line opening with a bullet or a number; the next row says what one that asks a question carries. Any heading level counts; the words in a sentence do not, nor does a heading inside a fenced code block, whose lines are code (claude-config#1320: mod-kit's reader, this gate and `create-milestone.sh` read it by one rule, held to one set of cases in `mods/mod-kit/tests/openquestions-fixtures.ts`) | the same gate, in and out of a session | `SKIP_OPEN_QUESTIONS_CHECK=1 <command>` |
| Each open item of that section that asks a question (a sentence of it ends in a question mark) is one line naming the answers Dan can pick, at least two, each saying what picking it does, then the one recommended, word for word one of them, and one line of why: `- [ ] Keep the old flag? (choices: Keep it on / Turn it off) Recommended: Keep it on, since nothing reads the new one.` (claude-config#4757). It is the shape `sleep_note` holds a noted question to (claude-config#4734), judged by that writer's own check. `/sleep` offers the choices in its dialog (claude-config#1771), the recommended one first and labeled, its reason under the question. A question written as a paragraph is refused too, since `/sleep` reads only items. So is a create whose command spells the body so that the gate finds the heading and cannot read the lines under it (the heading and its items echoed one word at a time, say): it says so rather than pass the section unread, and asks for a heredoc or a `--body-file`. An open item that asks nothing is refused too (claude-config#5177), since `/sleep` asks only questions and it would sit in the section unasked: one that states something is told to become the question Dan must answer or to move into the issue's own text, and one that records a decision already made (a sentence of it opens "Decided by" or "Decided:", the line's first or one after the question it settled) is told to go in the issue's own text. An item that says there are no open questions is none, however it is worded: "None", "None yet.", "None for this phase.", "N/A", "No open questions". A paragraph that asks nothing is the section's prose. `/sleep` reads every bullet as an item of its own, whatever its indent, and only the bullet's own line, so a refused item that is indented under another, and a statement that goes on under its own line, are told so. Only a new issue is judged: an older issue's line is asked with the choices it names, or with Yes and No for a yes or no question; one with fewer than two answers to pick, with more than the three the dialog can offer, or that asks nothing, is left for a morning picker and never asked with an answer to type; and one that records a decision is checked off as it is written (mod-kit's reader and this gate read items by one rule, held to one set of cases in `mods/mod-kit/tests/openquestions-item-fixtures.ts`, and what an item is by another, `OPEN_LINE_FIXTURES` in `mods/scope-modes/tests/night-question-fixtures.ts`) | the same gate, in and out of a session | `SKIP_OPEN_QUESTIONS_CHECK=1 <command>`, the section's own, since one issue never fails both rules |
| An issue filed from a Claude session ends with its `Claude-Session:` line (claude-config#536), the same line commits and pull requests carry, so concurrent sessions can tell who filed what. The refusal names the exact line; `hooks/lib/claude-session-line.sh` is the one place it is spelled, and `create-milestone.sh` and `post-discussion.sh` append it themselves. A body the gate cannot read before the command runs (written by a script, by `cat` of another file, or by a heredoc or `printf` expanding a variable) is checked after it: `hooks/check-filed-issue-session.sh` reads the filed issue back from GitHub and, where the line is missing, adds it to the issue's body and says so to Dan and to Claude (claude-config#1272) | the same gate and the check after it, only inside a session | `SKIP_SESSION_LINE_CHECK=1 <command>` |
| A `--body-file` names a file that will be there, with something in it, when the command runs (claude-config#1416). It is read as the shell will read it: a variable the command does not set itself (one set in an earlier Bash call, or in a shell profile without `export`, is gone: the environment the gate is given is the one every Bash call starts from) is refused, so are a missing file, an empty one, and a path the gate cannot work out (a substitution, or a relative path after a `cd` whose directory the command does not show). A relative path is read against the command's directory and any `cd`, `cd -`, `pushd` or `popd` before the create (claude-config#1436). A loop's or function's value in the path may hold a `/`. A file the command itself writes is the one where it was written, even before a later `cd`, and it and `-F -` are judged from the command as before. The refusal names each path and why | the same gate, in and out of a session | `SKIP_BODY_FILE_CHECK=1 <command>` |
| The same body file rule, and only it, on `gh issue edit`, `gh issue comment`, `gh pr create`, `gh pr edit` and `gh pr comment` (claude-config#1435), where an empty file would post a blank body or blank the description an edit replaces. A missing file is left to gh, which stops on one before any request. Not judged: `gh pr merge` (a commit message, which may be empty), `gh pr review` (gh refuses a blank comment itself) and `gh release` notes | the same gate | `SKIP_BODY_FILE_CHECK=1 <command>` |
| A plan's issues carry a milestone and a priority, and an Open questions section (`None` when the plan gave the phase none, claude-config#1279) | `create-milestone.sh`, which the gates cannot see into | none, fix the plan JSON |
| A `Lesson <Lnnn> sweep` issue carries an Open questions section saying `None` (claude-config#1321), since a sweep leaves nothing for Dan to decide | `hooks/lib/lesson-fanout.sh`, which writes it into every body it files; the gate never sees a `gh` call made inside that script | none, it is part of the body |
| A new milestone title names a feature | `ensure-milestone.sh`, on the create path only | `ALLOW_ANY_MILESTONE_TITLE=1 <command>` |
| A new milestone is for 2 or more issues | the same script, which refuses to create without `--for-issues <n>` and refuses a stated count of 1 | `ALLOW_SINGLE_ISSUE_MILESTONE=1 <command>` |
| A new milestone is not a twin of an open one | the same script, comparing titles with any generic noun the two SHARE (integration, sync, page, dashboard, cleanup, migration) removed first | `--distinct-approved`, once Dan has confirmed the two are separate features |
| Nothing these helpers create in a public repository names a work organization or repository (claude-config#5230): not a milestone's title or description, an issue's title or body, or a new label's name or description. A repository that is not public and says in its `.github/expected-visibility` that it is meant to be is held to the same rule. A public repository a work owner owns is not: the publish gate judges nothing written there, and this rule is the gate's | `create-milestone.sh`, over the whole plan before it creates anything (exit 13, listing each part and its line and never the name), and `ensure-milestone.sh`, over a new milestone's title and description. Both ask `~/.claude/hooks/work_names_publish_gate.py --plan-text`, the publish gate's own answer. A check that could not run, or that judged fewer texts than it was handed, creates nothing either and says so (exit 14), in a private repository too | none, reword the text |

Every override is visible in the command itself, so it cannot happen by accident or
go unnoticed in the transcript. Explain to Dan why you are using one, first. An
override is good for that one command, never standing permission.

One gate carries these rules, in a table in `~/.claude/hooks/issue_field_gate.py`.
A create missing two things says so once, and each rule keeps its own override so
waiving one never waives another. Adding another rule is one entry in that table.

Tests: `test-ensure-milestone.sh`, `test-ensure-priority-labels.sh`,
`test-create-milestone.sh` and `test-create-milestone-work-names.sh` in this directory, and
`test-require-issue-fields.sh` in
`~/.claude/hooks/`. All use a fake `gh`, so none of them can reach a real repo.
