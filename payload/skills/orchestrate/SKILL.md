---
name: orchestrate
description: Use when Dan asks this session to act as an orchestrator, hands over a list of alerts, bugs or things to check on and wants a subagent working each one, or types /orchestrate. Also use when he adds items to a list already being orchestrated.
---

# orchestrate

Dan hands over a list and wants each item worked by its own subagent while this session coordinates. This session plans, briefs, queues, reviews and merges. It never works an item itself, and agents never merge their own pull requests.

That split was measured once, on 2026-11-26 and 2026-11-27: five items, each worked twice by an agent sent by an orchestrator and twice by a fresh session itself (claude-config#3391; the results are in `docs/experiments/3391-agent-or-session.md` in the claude-config repository). No difference was established. Tokens and wall clock could not be told from noise, and first time review passes leaned toward the agent, 5 of 8 against 2 of 8 over the four items that count, without reaching a finding: that lean rests on 16 graded runs. No rule in this skill changed on it (Dan, 2026-12-03).

## 1. Intake

Number every item and say it back in one line, in Dan's words. Settle what you can check cheaply before planning: which repo and checkout each item lives in, whether an alert is still firing. Ask Dan only about an item you cannot place, one picker per question.

Record where each item came from, so it can be answered there (see "Answering each item at its source" below): for a Slack alert, post or thread, the channel id and message ts of the message it started from; for a Slack list row, the list id and record id; for a GitHub issue, the repo and issue number. An item Dan typed into the chat has no source, and the board says so.

For every item whose source is not a GitHub issue and that has a repository, look for an open issue or pull request that already covers it (claude-config#3555): someone may have filed the alert already, or another session may have its fix open. Run, with the item's text in the message's words, inside a quoted heredoc so nothing in it is run by the shell:

    bash ~/.claude/skills/orchestrate/find-existing.sh <owner/repo or a folder in its checkout> <<'ITEM'
    <the item's text>
    ITEM

- Exit 0, nothing printed: no open issue or pull request shares the item's wording. It matches on words, so this is not proof that nothing covers it.
- Exit 0, `MAY ALREADY BE COVERED`: read each one it names (at most three, issues and pull requests both) and decide; the script never rules an item a duplicate. When an issue covers it, its number goes on the board beside the Slack source, a `build` item is claimed on that issue as in "Claiming an issue before its builder starts", and the reply at the source links the issue. When an open pull request covers it, the item is already in hand: its row shows `covered by #<n>` and no builder is dispatched for it.
- A `READ ONLY THE NEWEST` line: a list filled the read limit, and older items were not compared. Say so on the board.
- Exit 2, `COULD NOT LOOK`: show the reason it prints on the board. Never read it as nothing covering the item.

## 2. Dispatch board

Build the board, one row per item:

| # | Item | Source | Repo and area | Kind | Agent | Model | Wave | Waits on |
|---|---|---|---|---|---|---|---|---|

Source is what intake recorded: `Slack <channel id> <ts>`, `list <list id> <record id>`, `<repo>#<n>`, or `chat`. Kind is `check` (read only answer), `investigate` (cause and recommendation) or `build` (a fix the builder commits on a branch and hands back; the session pushes it once the branch is reviewed). Model comes from "Which model a builder runs on" below.

Matching items to agents:
- Two items that edit the same files, component, workflow, job or table never run at the same time. If they are one fix, give both to ONE agent in one brief. Otherwise the later one waits until the earlier one's pull request has merged.
- Two symptoms that may share a cause (two complaints about one service) go to one agent, or run side by side with each brief naming the other item.
- Different areas of one repo may run together, each agent in its own worktree.
- Wave 1 is the most urgent items, as many as the session's agent cap (the `[Agent cap]` line at session start): live harm to customers first. Quick checks fill slots as they free.
- Anything irreversible (dropping or deleting data, sending to people, re-running a job with side effects, spending money, changing production settings) is `investigate` only. The agent drafts the action; Dan decides it later with a picker that states the specific consequence.

Show the board, then one picker: start as planned, or change something. Nothing is dispatched before he says yes.

### Claiming an issue before its builder starts

On 2026-11-19 two sessions, one on each Mac, built the same fix, because a branch that exists only in a local worktree is invisible to the other Mac and nothing on the issue said the work was taken (claude-config#3317). So a `build` item whose Source is a GitHub issue is claimed on the issue before its builder is dispatched, in the response that dispatches it, in a Bash call of its own just before the `Agent` call:

    bash ~/.claude/skills/orchestrate/claim-issue.sh claim <owner/repo> <issue number> <branch>

It reads the issue's claims, the open pull requests built for it and the remote branches carrying its number, and posts the claim (which Mac, the time in ET, the branch) only when none of them shows another session at work. A pull request is built for an issue when its branch or its title names the issue, or its body names it straight after a closing keyword, "Part of" or "Refs". One that only mentions the number is printed as a `mentioned, not held` line and holds nothing (claude-config#3788). Dispatch on exit 0 only:

- Exit 0, `CLAIMED` or `ALREADY CLAIMED`: dispatch the builder. A `mentioned, not held` line under it names a pull request to glance at, never a reason to hold the item back.
- Exit 1, `HELD` or `CLOSED`: the item is not started. Its board row shows `held by <who>`, taken from the lines the script prints, and Dan is told in one line.
- Exit 2, `COULD NOT CHECK`: the item is not started, and nothing was claimed unless the message says a claim may have been posted, when it names the release command to run straight away. Show the reason it prints on the board and run it again later; never read a failed check as free.

A claim names the session that made it (claude-config#3804), because two sessions on one Mac write the same branch name from an issue's title. So `ALREADY CLAIMED` is this session's own claim and nobody else's, and a claim by another session on the same Mac is `HELD`, like one from the other Mac. The session is the one Claude Code names in `CLAUDE_CODE_SESSION_ID`, which every command this session and its agents run carries: it is the same after a compaction, and a new one after a `/clear`. After a restart of the session (`claude --resume`) the transcript goes on under the same id, and that is what was measured: the variable itself was not read in a restarted session. A restarted session that is told `HELD` by a claim it posted has been given a new id, and is then a session that is not the claimant (below); `takeover` helps it only once that claim has lapsed and its branch has had no push or commit for 24 hours, since the claim names the earlier id. The claim carries a short name made from that id, never the id. A script that cannot read its session stops with exit 2. A pull request or a remote branch under the very branch name being claimed is `HELD` as well, unless this session's own claim on that name, live, stale or released, accounts for it: a name already on GitHub that this session never claimed is not a name to start a builder on. So a session that is not the claimant (another session, this conversation after a `/clear`, a fork, or a fresh session started from `handoff.md`) is held by the claim until it is released, 24 hours old counted from its latest renewal, or from this Mac with its session closed, and by the claimant's pushed branch or open pull request for as long as it is up: until the pull request merges or the branch is deleted, whatever the claim's age. Where the claim names its session, no command of this script lets it through while it counts.

A claim with no session recorded was posted before claims named their session and is `HELD` for every session. `release` never ends a claim with no session recorded. Under one from this Mac, where this session has no claim of its own on that branch, it posts nothing, answers `NOT RELEASED`, exit 1, and names the take over command. Where it has one, it releases that claim alone, answers `RELEASED`, exit 0, and says the claim with no session recorded still stands. A claim from the other Mac changes nothing in what `release` answers, since it is never this session's to take over. Only the session that knows such a claim is its own takes it over, on purpose, and then claims again:

    bash ~/.claude/skills/orchestrate/claim-issue.sh takeover <owner/repo> <issue number> <branch> "<reason>"

`takeover` ends a claim from this Mac with no session recorded, and never the other Mac's that records none; this session's own claim on that branch, if it has one, ends with it, because the comment names this session. Never run it to clear a `HELD` or a `NOT RELEASED` for a claim this session does not know to be its own.

`takeover` also ends another session's claim on that branch, from either Mac, but only once Dan has decided this session takes that work over, with his decision as the reason (claude-config#4598). It answers `TAKE OVER REFUSED`, exit 1, and posts nothing while that claim still counts (under 24 hours from its post or latest renewal) or while the branch had a push or a commit inside the last 24 hours. Otherwise it ends the claim on the issue in a release's words, names this session, posts a note on each open pull request on the branch, and answers `TAKEN OVER`; the next `claim` on that branch then counts the pull request and the branch as this session's own and answers `CLAIMED`. Which issues are held that way is listed each night by `claude-sync lapsed-claims` (claims that name a session and lapsed in the last 7 days), and the morning sleep report puts each under Needs a look for Dan to decide.

A `check` or `investigate` item changes nothing and needs no claim. `claim-issue.sh check` does the same reads and posts nothing, for a look before the board is shown.

A claimed item that ends any way other than a merged pull request that closes its issue (dropped, parked, handed back unfinished, merged with only a reference) is released on the issue in the same step, so the claim does not block the next session:

    bash ~/.claude/skills/orchestrate/claim-issue.sh release <owner/repo> <issue number> <branch> "<reason>"

A claim with no release stops counting after 24 hours; an open pull request built for the issue, or a remote branch naming it, blocks whatever the claim's age. A session still working an issue about 20 hours after claiming it runs `claim` again, which renews its own live claim (`RENEWED`) so it counts from then, and a claim from this Mac whose session has closed is printed stale and blocks nothing (claude-config#4040).

### Which model a builder runs on

A builder agent's model is set by the kind of task (Dan, 2026-11-01, claude-config#1961), in three tiers since Fable became his default model (Dan, 2026-11-09, claude-config#2547), keeping ordinary builders off Fable to limit usage. This section is the rule's one home: the global CLAUDE.md, and anything else that dispatches builders, points here instead of restating it.

- Sonnet, with `model: "sonnet"` on the Agent call, only for work that needs no judgment: a rename or move that changes no behavior, a comment or wording fix, filling in tests for code that already exists. A fix for a review finding that changes logic or behavior runs on Opus, or on Fable where it changes what a design, security or compliance control decides or shows (Dan, 2026-11-19, claude-config#3290: "why are we using sonnet? we basically should only ever be using fable or opus", then "if it's just comment fixes, renames, etc. Things that any idiot could do, sonnet is fine").
- Fable, with `model: "fable"`, for work that changes what a design, security or compliance control decides or shows a person, and for reviews of such a change (Dan, 2026-11-24, claude-config#3393, choosing "Narrow to what a guard decides" after 8 of 50 sampled Fable briefs changed neither). A guard that enforces process or quality, such as the design round guard or the area check, counts as a security control. Follow on work on such an item that changes neither (a red check, a test flake, a cost case, a comment or wording fix, finishing a merge or a push) runs on Opus, or on Sonnet where it needs no judgment. So what the change does decides the tier, not the item it belongs to or its kind: a wording fix to the message a guard shows a person outside Slack runs on Fable, a comment fix inside that guard does not.
- Opus, with `model: "opus"`, for everything else.
- A fork ignores `model` and runs on the session's own model, so a builder whose tier is not the session's model is never a fork.
- To run one brief on another model, suggest it to Dan with the reason: on the board, as that row's Model with the reason beside it, or before dispatching when there is no board.

What counts as each, as the #3393 sample classed it. Security decides who or what may act, or keeps secrets or private data in; any change to what a guard, gate or permission reader refuses or allows counts, whatever it guards, and a change only to a gate's speed, timing or test runs does not. Compliance is an obligation set outside the codebase (a law, a license, a vendor's terms); a repository's own rules are not. Design is how something looks or how a person uses it, wording a person reads included when that wording is the main task; how code works inside is not. Writing or rewording a message that code posts to Slack (an alert, an all clear, a reminder, a report) is not design under this rule and runs on Opus: the `slack-alerts` skill and its checker hold the standard (Dan, 2026-11-26). A brief is classed by its main task, and a review by what it looks at.

### Which agent type a builder runs as

A `build` item is dispatched as the builder agent type, with `subagent_type: "builder"` on the Agent call, when the Agent tool's list of agent types names `builder`. Where the list does not name it, leave the type out, as every builder was dispatched before the type existed: a type the list lacks fails the call. A `check` or `investigate` item never uses it, because it may need a connected server and the builder type has none.

The builder type starts with less than a general purpose agent (Dan, 2026-11-25, claude-config#3389: "Servers and rule files (Recommended)"). It lists no connected servers. It does not load the rule files: its own prompt carries the lessons core and the rules a builder must follow from the global CLAUDE.md, written from those files by `render-builder-type.py` in this folder, and `builder-type-rules.tsv` beside it records each section carried or left out and why. It also carries the section of `agent-rules.md` on git settings that name a program, whose home stays that file (claude-config#4036). For the session dispatching it:

- The model rule above holds for it unchanged. The type sets no model, so every dispatch names one, and `hooks/builder-model-gate.sh` counts a dispatch of the type as a builder whatever else it carries.
- It does not load the project's CLAUDE.md or AGENTS.md, and is told to read that file first. `hooks/builder-project-rules-gate.sh` holds its edits until its own transcript shows a Read of that file, at the root of the checkout the edit lands in, so a builder working in a worktree reads the worktree's copy. It does not load the project's memory index at all, so part 2 of its brief names any memory file the item depends on, by path.
- The type exists on a Mac once `claude-sync` has written `~/.claude/agents/builder.md` there, which it does at every pull and send from that Mac's own rules, and a session lists it from its next start.
- It cannot reach Slack, a database or any other connector, so an item that needs one is not dispatched as this type.
- It does not carry the global rules' two UI sections, "Progress & Feedback (UI)" and "Building UI" (Dan, 2026-11-25: "Cut the UI sections first"). The brief for an item that builds or changes anything a person sees on a screen says to read those two sections of `~/.claude/CLAUDE.md` before writing it.

### An item that builds something is dispatched twice

A dispatched agent cannot show Dan a picker, so it cannot ask him which of two versions to build ("Agents propose, you pick" in the `bigger-is-better` skill, Dan, 2026-12-02). The bigger is better guard gives a builder a pass only under a dispatch this session recorded for the builder's issue (claude-config#4180). So an item that builds something goes out in two dispatches:

1. To investigate. The first agent's brief asks it to hand back both versions of the job, the one asked for and the deeper one, each with its size, its risk and its ceiling, in the fields the `bigger-is-better` skill's "Write the two versions" lists. It builds nothing: its board row is `investigate`, its brief says "read only", and it needs no claim on the issue.
2. To build, after Dan's pick. Make the offer from what came back and show him the picker, as the `bigger-is-better` skill says. Before sending the builder, record the dispatch with `mcp__bigger-is-better__dispatch`, loaded with ToolSearch first: `issue`, the number of the issue the builder will work on, `offer`, the id of the offer he answered, and `path`, the checkout of that issue's repository. Part 8 of the builder's brief names the version he picked, and the builder claims under that record once its worktree is made, before its first change: the guard refuses a claim that names a folder not on disk yet (claude-config#4722).

One dispatch is enough in three cases:

- The item is exempt (a small mechanical edit, or notes and docs only). Record the dispatch with `exempt` in place of `offer`, holding the `reason`, `why`, `kindOfWork` and `whatItIsFor` an exemption takes, and dispatch the builder.
- Dan already picked. A milestone phase whose issue his pick covers, or a fix for a review finding on an item he picked a version of, is dispatched under the same offer: record the dispatch with that offer and dispatch the builder.
- Nobody is at the prompt: the session is in away or asleep mode or the run is headless ("Build as asked, save the offer" in the `bigger-is-better` skill). Never wait on a picker nobody can answer. The item is dispatched once, to build the version asked for, and its brief asks the builder to write the bigger version, with its ceiling and every field from "Write the two versions", into `pr-body.md`, so the report Dan reads on his return offers it. The guard takes a dispatch only under an offer he answered or an exemption, so until its release for these sessions exists (claude-config#4181) no dispatch is recorded: part 8 of the brief says so, the builder makes no claim, and the guard logs its changes as made with no pass.

The guard keeps one dispatch record for each issue, for the agents this session sends, and takes none from a subagent. An item with no issue has nothing to record a dispatch under: part 8 of its brief says that no dispatch is recorded, and its builder makes no claim. A refused dispatch says why, and what it says is final: never send the builder without the record to get past it.

A reviewer needs no dispatch. Its throwaway branch (part 3 of the brief) is one the guard does not judge.

## 3. Briefs

Every brief has exactly these parts, in this order, and nothing else:

1. `Read ~/.claude/skills/orchestrate/agent-rules.md before anything else and follow it.`
2. The item in Dan's words, plus what is already known (alert text, times in ET, links). State what is known and what is ruled out; never state your guess at the cause as fact.
3. The repo's absolute path, and either the worktree path and branch name to build on, or "read only". The worktree path is inside the repo's own `.claude/worktrees/` folder, never under `/tmp`, `/private/tmp` or the scratchpad, which a restart of the Mac empties with any uncommitted work in it (claude-config#2490). A reviewer's worktree goes on a throwaway named branch (`review/<pull request or issue number>-<round>-throwaway`), never a detached head. The design round guard holds a test merge of main (`git merge --no-ff --no-commit origin/main`) on a detached head, where it cannot tell what the default branch already holds, and lets the same merge through on a named branch, so a reviewer on a detached head can neither check the merge nor run a suite on the merged tree (Dan, 2026-11-30, claude-config#3932: "make it a rule for reviewers"). A reviewer's brief also carries, on a line of its own, `REVIEWS BRANCH: <branch>`, naming the branch under review. A review runs before that branch's first push (section 5), so no pull request exists yet and the number in its throwaway branch is the issue's, and nothing else in an `Agent` call says which branch it reviews: that line is the one record `hooks/review-before-pr-gate.sh` reads to hold the pull request until the reviewer has reported (claude-config#4358). Write it just so, alone on its line, with nothing after the branch. The hook reads it past backticks, quotes, bold marks and a list or heading mark in front, and a line that begins with those words, in capitals or with a colon after them, and names no one branch (words after the branch, a placeholder) is one it cannot read: every pull request opening in the session is refused until that agent has reported. The words inside a sentence are prose and hold nothing, unless a colon and a branch's name follow them there, which the hook reads as a review of that branch.
4. What is off limits because another agent owns it, naming that item.
5. The working folder: `<notes folder>/<item number>-<short name>/` for its written notes, under the notes folder the session start notice names (`~/.claude/state/session-notes/<project>/<session>/`), never the scratchpad, which a restart of the Mac empties (claude-config#2490). Bulky scratch (fixtures, repository copies, bisect trees, tar files) goes in the session scratchpad under `<scratchpad>/<item number>-<short name>/` instead, since the daily keep rules remove such leftovers from an ended session's notes folder (claude-config#3235). The one exception is the finished results of a long count, which stay under the working folder whoever runs the count, as `agent-rules.md` says under Building (claude-config#3974).
6. What done means for this item, and what must come back to Dan instead of being done. Wording does not come back to him by default, never "any new sentence a person reads" (claude-config#2570): a Slack alert's wording follows the `slack-alerts` skill and passes its checker, and a repo wide rewrite of alerts merges when its checks and the lessons review pass, with nothing brought back to him (Dan, 2026-11-17: "it should literally just go through in every repo (separate issues for each repo) and update all alerts without me"). For a `build` item whose issue carries a `Must always be true` list, done includes what keeps each of its rules true, built and seen to fail, and a pull request body that passes the built check, both as `~/.claude/skills/milestone/MUST-ALWAYS-BE-TRUE.md` says. When the issue has no such list, say so in the brief and have the builder write one into `pr-body.md` before it builds.
7. For a `build` item only: the `Claude-Session:` line for commits and the session link line for the PR body, copied from this session's attribution note.
8. For a `build` item only: the picked version, under the heading `PICKED VERSION`, in one of three forms ("An item that builds something is dispatched twice" above). Under an offer: the offer's id, which version Dan picked, and that version's own words from the offer, with "Once your worktree is made, and before your first change, call `mcp__bigger-is-better__claim` with issue <number> and your worktree's folder as the path." Under an exemption: the reason and the few words given for it, with the same claim line. With no dispatch recorded: "No dispatch is recorded, so make no claim", the reason (nobody at the prompt, or the item has no issue), and the version asked for.

The rules every agent shares live in `agent-rules.md`, so a brief names only what is particular to its item (the suites to run, the files off limits) and never restates a shared rule (claude-config#3542). Every brief's agent reads `bash ~/.claude/hooks/lib/mac-hold.sh` before a long run (a whole suite, a load window) and waits in the foreground while it says `HOLD`, up to the time that line names (ten minutes when it names none), then hands back, as `agent-rules.md` says under Building. The merge helper writes that hold itself while its suites run on this Mac and clears it when they end or it stops; one killed outright leaves a hold that lasts only while its orphaned suites run, at most to the time it names. So this session sends no hold or all clear messages to agents when a merge runs (claude-config#3927). Send a whole wave in one message, one `Agent` call per agent, all in the background, each carrying the `model` its board row shows.

## 4. While agents run

- No more agents running than the session's agent cap, a reviewer agent you start included. When one returns, start the next queued item in the same response.
- Reprint the board whenever anything changes, with each item's state: `queued`, `held by <who>`, `running since 2:14 PM ET`, `reported`, `in review`, `pull request open`, `merged`, `live`, `needs Dan`, `failed: <why>`. Running, stuck and failed must never look alike.
- An agent silent well past what its item should take: check it with `ListAgents`, then ask it with `SendMessage` for a one paragraph status (found so far, waiting on what, how long). Never read its output file; it is the whole transcript. If it is stuck, stop it with `TaskStop` and restart the item with a brief carrying what it found and what hung it, or mark it failed and say why.
- Dan adds items mid run: add them to the board and run the matching rules again. When a running agent already owns that area, send the new item to it with `SendMessage` instead of starting another agent: it fixes both on its branch only if they are one fault, and otherwise finishes its own item, reports on the new one, and builds it once its own pull request has merged.
- An agent's question that only Dan can answer becomes one picker while the others keep running.
- Never report or predict a result an agent has not handed back.
- An agent that hands back at the context line has not failed: start a fresh agent on the same item with the same brief plus one line, `Read <its working folder>/handoff.md first: it holds what the last agent on this item decided and left.` Its report is at most 300 words; read the files it names only when the report leaves a question open.

## 5. When an agent reports

1. Read the report against its brief. For a fix, check its claim that the test failed first: read its `red.txt` in its working folder, which settles the claim when it names the new test with a failing line (Dan, 2026-11-24, claude-config#3390). Rerun the check only when `red.txt` is missing or does not name the new test: in its worktree, put back main's version of the fixed file with `git checkout origin/main -- <file>`, run the test, then restore the file.
2. Review the full diff of the local branch against the item, before anything is pushed: `git -C <worktree path> diff origin/main...HEAD`, the agent's commits as they stand in its worktree. Every review this session runs on the change is done here, for every change, with no size below which one may push first (Dan, 2026-12-03, claude-config#4358: "Review first for every change"). A review agent you dispatch reads the same commits from a worktree of its own, and its brief carries `REVIEWS BRANCH: <branch>` (part 3 of a brief). Send problems back to the same agent with `SendMessage`, naming each one; it commits again without pushing, and you review what it added. After each fix round the description is read again in full, not only the section the round adds: every commit, count and claim the description states is checked against the new head, and the description's count prompt names the new head (claude-config#3579). A fix pushed after the pull request opened starts every check again, which is why the review comes first. When you start a review agent on a branch whose pull request is already open, `hooks/review-after-pr-nudge.sh` tells you so as context and lets the agent start: finish that review, and for the next change review before the first push.
3. Push the branch yourself, once every review of it has finished and what it found is fixed: `git -C <worktree path> push origin HEAD:<branch>`. The push gate waits there for the lessons review of that head and shows what it found; a finding that is real goes back to the agent like any other and is fixed before the push is tried again. When the run has a load limit, run `uptime` before each push and push only while the first load figure is under it, looking again at the next agent report otherwise: on a busy Mac the push gate's scanners stop at 160 seconds (claude-config#3536).
4. Open the pull request yourself (an agent in a worktree cannot), using its `pr-body.md` after `/no-ai-tells`. `hooks/review-before-pr-gate.sh` refuses the opening while the lessons review of the branch's head or a review agent whose brief names the branch is still running, while the lessons review has findings no push has read, or while a review agent's report is queued and not yet shown to you, and says which. A review agent you sent another message after it had finished is running again, and holds the opening until it reports again. A report queued and not yet shown is shown when your turn ends, and stopping the agent does not pass it: `TaskStop` is the way out only for a run that has not reported and never will, a reviewer's first or one a message of yours started. It does not see a report you were shown and have not acted on, your own reading of the diff, or a reviewer whose brief lacks the line: those are yours to finish before the opening. Once it is open, and again after any later fix round, update the pull request from the agent's latest `pr-body.md`, then, before any sign off question is put to Dan and before a count prompt is handed to the work MacBook, run `bash ~/.claude/skills/orchestrate/check-description-commits.sh <owner>/<name> <n>`. It lists every commit id the description names as the head, the base side, an earlier commit of the branch (with the files changed since) or none of these, and exits 1 when a fenced prompt names anything but the head and its base side. Exit 3 means no fenced block names a commit of this branch: a pull request waiting on a count has lost its prompt.
5. Read the checks of the head you pushed, by "Reading a pull request's checks after every push" below, and read them again after every later push to the pull request, each fix round's push included. A push to an open pull request has two causes left, a failing check or a base that moved. A failing check goes back to the same agent as a must fix, and its fix is reviewed as step 2 says before you push it.
6. One merge at a time per repo. Merge in the background with `bash ~/.claude/hooks/lib/merge-when-ready.sh <n> --repo <owner>/<name> --squash --delete-branch`, run from inside a checkout of the repository, with the repository's recorded merge method in place of `--squash` or, where none is recorded, the one its history uses (it stops, naming them, when the repository allows more than one and none is passed), which brings a branch that has fallen behind up to date and waits for checks. For a log, add `--log=<file>`; never pipe it into `tee`, which reports exit 0 however the helper ended (claude-config#2304). Confirm with `gh pr view <n> --json state`.
7. Run the repo's post merge deploy step and confirm the change is live. Then release whatever waited on this merge.
8. Answer the item at its source, by "Answering each item at its source" below.

### Reading a pull request's checks after every push

The push gates on the Mac run only a share of the suites, so a push they let through says nothing about the rest, which run on GitHub. On pull request 3728 one check failed on every head from 2026-11-26 to 2026-11-30, and four fix rounds and four independent reviews passed over it until the merge found it (claude-config#4011). So after every push to a pull request, this session reads that head's checks on GitHub:

- Scope the reading to the head that was pushed. `gh pr checks <n>` names no commit, and an older head's run can answer for a newer one, so read the head and its checks in one answer instead: `gh pr view <n> --repo <owner/repo> --json headRefOid,mergeable,statusCheckRollup`. When `headRefOid` is not the commit you pushed, the answer is about another head and says nothing about the pushed one: read again later.
- Read them once they have finished. A check still queued or running is not green, and a head with no checks at all is not green either, unless the repository runs none on any pull request: a pull request that conflicts with its base (`mergeable` is `CONFLICTING`) has none scheduled. Look again at the session's next step or the next agent report, never with gh's own `--watch`, which does not follow the session's shared polling policy (`hooks/lib/gh-poll.sh`).
- A failing check is a must fix in the next round. The findings sent back name the check and the row it failed on, read from the failed job's log (`gh run view --job <job id> --repo <owner/repo> --log-failed`, the job id from the check's `detailsUrl`), never only that the checks are red.
- Every reviewer reports the checks at the head it reviewed, as "Your report" in `agent-rules.md` asks, so read that line of each review report beside its findings. A failing check a review reports goes into the next round as a must fix like any other finding. A review that runs before the branch's first push, as every review of a change now does (section 5, claude-config#4358), has no checks to report and says so; the line carries checks only for a head that is already on an open pull request, the fix for a failing check or a branch brought up to date with its base.

### Answering each item at its source

Every item is answered where it came from, by its Source on the board (Dan, 2026-11-04: "when done, save as draft a reply to the alert, post, etc." and, for lists, "just update the waiting/in progress/done indicator instead. and make sure the claude config makes that mandatory as well"). Both halves are mandatory: an item is not finished, and does not leave the board, until its source has been answered this way.

- **A Slack message (an alert, a post, a thread).** When the item finishes (its answer is in for a `check` or `investigate`, its change is live for a `build`), save a draft reply in that message's thread with `slack_send_message_draft`, passing the recorded channel id as `channel_id` and the recorded ts as `thread_ts`. The reply says in plain words what was found and what was done, with the pull request or issue link, and goes through `/no-ai-tells` first. The draft is written only when every check behind it is finished: it states settled facts, never an inference, and never says a check is under way or promised (global CLAUDE.md, Slack section). Nothing is sent: Dan reads the draft and sends it himself. The one attached draft per channel limit does not apply to thread replies (two thread drafts in one channel were both accepted, measured 2026-11-04), so save one draft per thread, never one combined draft. Keep the `channel_link` each draft returns, for Finish. A draft that fails (`attached_draft_exists` because Dan already has a draft in that thread, `not_in_channel`, anything else) is reported to Dan with the reply text, never retried over his draft.
- **A Slack list row.** It gets no reply: a list record's thread refuses a draft with `channel_not_found` (measured 2026-11-04). Move the row's Status column instead, with `slack_update_list_record` and the recorded list id and record id: In progress when its agent reports, Done once every follow on Dan approved is finished, Waiting when it is parked until a later date or event. Read the list's own Status options first with `slack_read_list` (`schema_only`) and use the option that names that state. A move that fails is reported to Dan, never left silent.
- **A GitHub issue.** Answer it where it came from, as before: a comment on the issue with what was found and what was done, through `/no-ai-tells`, or the pull request that closes it.
- **An item typed into the chat.** The final table is its answer.

## 6. Finish

When nothing is running or queued:
- A final table: item, outcome in one sentence, pull request and live status, and anything that still needs Dan.
- Each draft reply saved, with its link, so Dan knows where to find and send it; and each list row whose Status moved, with the value it now holds.
- One git status line per repo.
- Every claim this session posted for an item that ended without closing its issue, released with `claim-issue.sh release` (see "Claiming an issue before its builder starts"). A release that answers `NOT RELEASED` found a claim that records no session, which may be another session's: leave it standing and say so in the final table. `takeover` is never part of finishing.
- Each decision left for Dan as its own picker, one at a time.
- Stop anything this session started in the background, and say so.
- Then `/next-issue`.

## 7. The context line

`hooks/context-size-notice.sh` tells this session (as it tells every main session at a terminal, claude-config#4414) once its last request carries more than 330,000 tokens of work, meaning its context minus the floor it started with (claude-config#1960, #2283). Every request past that rereads the whole conversation, so stop and write down what has been decided before going on, whichever step you are at. Nothing decided may live only in the transcript:

1. The list or goal being worked, in Dan's words, and every constraint he has stated, quoted with its date.
2. Every decision made in this conversation, with its reason and what was ruled out.
3. The state left behind: branches, worktrees, commit shas, pull requests open, merged or live, and agents and background jobs still running, with their ids.
4. The board: each item's state, and the exact next step of each item in progress.
5. Every question waiting on Dan.

A decision that belongs to an issue goes on that issue as a comment, where the next session and the issue's next reader will find it. The rest goes in `handoff.md` at the root of this session's notes folder, with the board: the folder the session start notice and the context line notice name, which a restart of the Mac cannot clear (claude-config#2490). Then call `mcp__status-bar__queue_compact` with that file's absolute path (claude-config#2025). It refuses until the note is there, written since the last compaction and within the hour, and otherwise queues a compact that runs when this turn ends, shown on the status bar with Cancel. A /goal run is one turn until its goal is met or stopped, so there the compact waits until then. Once it has run, the status bar sends this session one prompt to read the note and carry on (claude-config#2082), so the work picks up from the note without Dan typing. Tell Dan in one line that the session is at the context line and where the note is, so he can cancel the compact, type /compact himself if the tool was not there or refused, or start a fresh session from the note. Agents already running carry on either way.

## Common mistakes

| Mistake | Instead |
|---|---|
| Shared rules copied into every brief, drifting apart | One line pointing at `agent-rules.md` |
| Two builders in the same files because the items read differently | Match on files touched, not on wording |
| Board kept in your head | Reprint it on every change |
| A new item started as a new agent in an area already owned | `SendMessage` to the owner |
| A builder started on an issue with nothing on the issue saying so | `claim-issue.sh claim` first, and dispatch on exit 0 only |
| Pushing, or opening the pull request, with a review still to come | Review the local branch first: a fix pushed after the opening runs every check again |
| Two merges started in one repo at once | One merge per repo at a time |
| An item finished with its alert or list row left unanswered | A draft in the message's thread, or the row's Status moved |
