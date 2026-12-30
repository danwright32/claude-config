import { expect } from 'claude-code/testing'
import { awaitAtEnd, test } from './mod-kit/tests/hang-ceiling.ts'
import type { On } from 'claude-code'
import type {} from '../types/index.d.ts'
import { LINK_FIXTURES } from './mod-kit/tests/gh-fixtures.ts'
import { REPO_FIXTURES } from './mod-kit/tests/repo-fixtures.ts'
import { asleepRecord, bash, call, closingChecks, command, CURRENT, DIALOG, edit, lastModes, MIN, night, type Opts, say, start, stop, T0, type $T, withDeps, world } from './engine-harness.tsx'
import { closeDecisionEngine } from './closedecision-engine.ts'
import { merged, cleaned, WHY, leave, openPr, reloadedWith, madeOwn, stopWith } from './register-shared.ts'

// ---- Winding down's target, as the milestone audit found it (#702) ----

test('turning winding down on again keeps the PR it already found, rather than reading the target afresh', withDeps, async ($, on) => {
  const { w, clock } = world(on, { gh: merged('OPEN') })
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/PR #12 is not merged yet/)
  // The session is back on main now; saying the phrase again must not drop PR #12.
  w.o.branch = 'main'
  await say($ as never, 'ok, wind down now')
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/PR #12 is not merged yet/)
  expect(w.toasts).toEqual([])
})

// #961: a gh pr create with a global flag before it is read past the flag, by mod-kit's gh reader.
test('a PR opened by gh with a global flag first is noted, so winding down waits on it (#961)', withDeps, async ($, on) => {
  const pr31 = { number: 31, state: 'OPEN', url: 'https://github.com/o/r/pull/31', headRefName: 'fix-31', closingIssuesReferences: [] }
  const { clock } = world(on, { branch: 'main', created: 'https://github.com/o/r/pull/31\n', gh: { pr: pr31, issues: {} } })
  await start($ as never, clock)
  await $.tool.call({ tool: 'Bash', command: 'gh -R o/r pr create --fill', tool_use_id: 'g1' } as never)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: PR #31 is not merged yet\./)
})

test('turned on from the default branch, winding down finishes the PRs this session opened, an agent\'s included', withDeps, async ($, on) => {
  const pr31 = (state: string) => ({ number: 31, state, url: 'https://github.com/o/r/pull/31', headRefName: 'fix-31', closingIssuesReferences: [{ number: 700 }] })
  const { w, clock } = world(on, { branch: 'main', created: 'https://github.com/o/r/pull/31\n', gh: { pr: pr31('OPEN'), issues: { 700: 'OPEN' } } })
  await start($ as never, clock)
  // An agent working in a worktree the session is not in opens the PR.
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --fill', tool_use_id: 'g1', agentId: 'a1' } as never)
  await command($ as never, 'winddown')
  await clock.advance(MIN)
  expect(w.toasts).toEqual([])
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: PR #31 is not merged yet\./)
  w.o.gh = { pr: pr31('MERGED'), issues: { 700: 'CLOSED' } }
  w.o.verdict = { state: 'live', at: T0 }
  w.o.branchHere = false
  w.o.branchOnGitHub = false
  expect((await stop($ as never)).block).toBeUndefined()
  expect(w.toasts).toEqual(['Wind down finished: safe to close this session.'])
  // GitHub was asked about PR #31 in the repository its link names.
  expect(w.runs.some(r => r.join(' ') === 'gh pr view 31 --repo o/r --json number,state,url,closingIssuesReferences,headRefName,headRefOid,closedAt,comments,body')).toBe(true)
})

// #856: winding down finalizes everything the session has open. A session whose own branch PR was
// finished parked three PRs it had opened "waiting on you"; every one it opened is outstanding.
const FINALIZE = [
  /Winding down finalizes everything this session has open/,
  /every PR (it|this session) opened is merged, never left open waiting on Dan/,
  /When a decision or sign off is needed, ask Dan right then with an AskUserQuestion picker, one question at a time, and merge once he answers/,
  // #917: the one way a PR stays open, and only on his answer.
  /A PR stays open only on Dan's own answer to mcp__scope-modes__leave_pr_open/,
  // #1033, #1767 and #3779: a PR closed without merging is finished, and left closed only on his own answer.
  /A PR closed without merging is reopened and finished, as Dan would rather merge it, and left closed only on his own answer: his pick of an answer to close it unmerged in a picker that named it, with nothing more asked, or his answer to the same tool, asked only when its closing comment or his own earlier answer names the PR that superseded it/,
  // #3966: each of the three questions is asked with a recommendation, and his own words are answered, never taken as a choice.
  /Each of those three tools is called with the answer you recommend and why \(recommend, one of the question's own answers, and reason\): recommend merging or cleaning up as readily as leaving, and when Dan answers in his own words, answer what he wrote and ask him again\./,
  // #1812: every issue the session worked is finished, its owed verification included, and no way
  // out is offered; only new work is refused.
  /Every issue this session worked is finished, the verification its fix still owes included \(a live check, a measurement, a follow up PR the fix needs\)/,
  /Never ask Dan whether to turn winding down off or to close an issue unfinished, and never close one before what is left on it is done: do it\. Only new work is refused\./,
]

test('a session whose own PR is finished is not finished while a PR it opened is still open (#856)', withDeps, async ($, on) => {
  const pr31 = (state: string) => ({ number: 31, state, url: 'https://github.com/o/r/pull/31', headRefName: 'fix-31', closingIssuesReferences: [] })
  // PR #40 is open in the same repository, opened by another session: it never holds this one.
  const pr40 = { number: 40, state: 'OPEN', url: 'https://github.com/o/r/pull/40', headRefName: 'other-40', closingIssuesReferences: [] }
  const { w, clock } = world(on, { ...cleaned, verdict: { state: 'live', at: T0 }, created: 'https://github.com/o/r/pull/12\n' })
  w.o.gh = { ...merged(), others: [pr31('OPEN'), pr40] }
  await start($ as never, clock)
  await madeOwn($ as never)
  // The session opens its own branch's PR, then a second one it means to leave for Dan.
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --fill', tool_use_id: 'g1' } as never)
  w.o.created = 'https://github.com/o/r/pull/31\n'
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --title wording', tool_use_id: 'g2' } as never)
  await command($ as never, 'winddown')
  const block = (await stop($ as never)).block ?? ''
  expect(block).toMatch(/^Winding down is not finished: PR #31 is not merged yet\./)
  for (const want of FINALIZE) expect(block).toMatch(want)
  // The branch's own PR is read once, as the branch's, not again as one the session opened.
  expect(block).not.toMatch(/PR #12/)
  expect(w.runs.some(r => r.join(' ').startsWith('gh pr view 12 '))).toBe(false)
  await clock.advance(MIN)
  expect(w.toasts).toEqual([])
  expect(lastModes(w)).toEqual(['WINDING DOWN'])
  // Merged, it finishes; another session's open PR never held it.
  w.o.gh = { ...merged(), others: [pr31('MERGED'), pr40] }
  expect((await stop($ as never)).block).toBeUndefined()
  expect(w.toasts).toEqual(['Wind down finished: safe to close this session.'])
  expect(w.runs.some(r => r.join(' ').startsWith('gh pr view 40 '))).toBe(false)
})

// The lessons review of #857: with no link from GitHub, the branch's own PR is matched by its number
// in the session's own repository, so it is still read once.
test("the branch's own PR GitHub gave no link for is still read once, not again as one the session opened (#856)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...cleaned, verdict: { state: 'live', at: T0 }, created: 'https://github.com/o/r/pull/12\n' })
  w.o.gh = { ...merged(), pr: { number: 12, state: 'MERGED', closingIssuesReferences: [{ number: 616 }] } }
  await start($ as never, clock)
  await madeOwn($ as never)
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --fill', tool_use_id: 'g1' } as never)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/GitHub gave no link for PR #12/)
  expect(w.runs.some(r => r.join(' ').startsWith('gh pr view 12 '))).toBe(false)
})

test('winding down never refuses AskUserQuestion: Claude asks Dan rather than parking a PR (#856)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { gh: merged('OPEN') })
  await start($ as never, clock)
  await command($ as never, 'winddown')
  const r = await call($ as never, { tool: 'AskUserQuestion', questions: [{ question: 'Merge PR #31, the wording change?', options: [{ label: 'Merge' }, { label: 'Close it' }] }], tool_use_id: 'q1' } as never)
  expect(r).toBe('answered Yes')
  expect(w.asked).toEqual(['Merge PR #31, the wording change?'])
  expect(w.cards).toEqual([])
})

test('the winding down note, its command context and the Stop reason all say to finalize everything, asking Dan with a picker and merging (#856)', withDeps, async ($, on) => {
  const { clock } = world(on, { gh: merged('OPEN') })
  await start($ as never, clock)
  await madeOwn($ as never)
  const ran = (await command($ as never, 'winddown')).context?.join('\n') ?? ''
  const note = (await say($ as never, 'carry on')).context?.join('\n') ?? ''
  const block = (await stop($ as never)).block ?? ''
  for (const [where, text] of [['command', ran], ['note', note], ['stop', block]] as const)
    for (const want of FINALIZE) expect({ where, ok: want.test(text) }).toEqual({ where, ok: true })
})
// What Dan reads about a PR whose branch is not on this Mac: each answer's line, then the whole question.
const OPEN_ANSWERS_SAID = [
  'Leave it open: nothing is merged or deleted. Its branch stays as it is on GitHub if it is there, and is not on this Mac. Winding down does not wait on it as it stands, and the answer covers no later push.',
  'Merge it: Claude merges it, then deletes its branch on GitHub if it is there. Nothing of it is on this Mac to delete.',
]
const CLOSED_ANSWERS_SAID = [
  'Leave it closed: nothing is merged or deleted. Its branch stays as it is on GitHub if it is there, and is not on this Mac. Winding down does not wait on it while it stays closed, and the answer does not cover it once reopened.',
  'Reopen it: Claude reopens it and merges it, then deletes its branch on GitHub if it is there. Nothing of it is on this Mac to delete.',
]
const prAsked = (first: string, n: number, state: string, recommends: string, answers: string[]) =>
  [
    first,
    'Read just now, from this Mac and GitHub:',
    `- Pull request: #${n}, ${state}, from the branch fix-${n}.`,
    '- On this Mac: the branch is not here.',
    '- Not committed: nothing.',
    '- Not pushed: nothing to compare, as the branch is not on this Mac.',
    `Claude recommends ${recommends}.`,
    ...answers,
  ].join('\n')

test('a PR Dan chose to leave open settles winding down and is listed as left open by his choice; a new push asks again (#917)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...cleaned, verdict: { state: 'live', at: T0 }, created: 'https://github.com/o/r/pull/31\n', ask: 'Leave it open' })
  w.o.gh = { ...merged(), others: [openPr(31, 'aaa1111')] }
  await start($ as never, clock)
  expect(w.tools).toContain('leave_pr_open')
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --title wording', tool_use_id: 'g1' } as never)
  await command($ as never, 'winddown')
  // Nobody decided yet: #856's default holds.
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: PR #31 is not merged yet\./)
  const r = await call($ as never, leave(31, { repo: 'o/r' }))
  expect(w.asked).toEqual([prAsked('Leave PR #31 in o/r open, or merge it?', 31, 'open at commit aaa1111', `"Leave it open": ${WHY}`, OPEN_ANSWERS_SAID)])
  expect(w.askedOptions).toEqual([['Leave it open (Recommended)', 'Merge it']])
  expect(r).toBe('Dan chose to leave PR #31 in o/r open at aaa1111: winding down counts it settled until it is pushed to again.')
  expect(w.runs.some(a => a.join(' ') === 'gh pr view 31 --repo o/r --json number,state,url,headRefOid,headRefName,closedAt,comments')).toBe(true)
  // Pushed to since he chose: not carried over to commits he never saw.
  w.o.gh = { ...merged(), others: [openPr(31, 'bbb2222')] }
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: PR #31 has new commits since Dan chose to leave it open: merge it, or ask him again \(mcp__scope-modes__leave_pr_open, with the answer you recommend and why\)\./)
  await clock.advance(MIN)
  expect(w.toasts).toEqual([])
  expect(lastModes(w)).toEqual(['WINDING DOWN'])
  // Asked again at the new head, his answer settles it, and the finish says what was left open.
  await call($ as never, leave(31, { repo: 'o/r' }, 'l2'))
  expect(w.asked.length).toBe(2)
  expect((await stop($ as never)).block).toBeUndefined()
  expect(w.toasts).toEqual(["Wind down finished: safe to close this session. Left open by your choice: PR #31 in o/r (awaiting Denys's review)."])
})

test("a PR left open by Dan's choice is listed apart from what is outstanding, and the branch's own PR can be left open too (#917)", withDeps, async ($, on) => {
  const own = { ...merged('OPEN'), pr: { ...merged('OPEN').pr, headRefOid: 'ccc3333' } }
  const { w, clock } = world(on, { created: 'https://github.com/o/r/pull/31\n', ask: 'Leave it open' })
  w.o.gh = { ...own, others: [openPr(31, 'aaa1111')] }
  await start($ as never, clock)
  await madeOwn($ as never)
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --title wording', tool_use_id: 'g1' } as never)
  await command($ as never, 'winddown')
  await call($ as never, leave(31, { repo: 'o/r' }))
  const block = (await stop($ as never)).block ?? ''
  expect(block).toMatch(/^Winding down is not finished: PR #12 is not merged yet\. Left open by Dan's choice: PR #31 in o\/r \(awaiting Denys's review\)\. /)
  expect(block).not.toMatch(/PR #31 is not merged/)
  // The branch's own PR, its repository the session's own when none is named.
  const r = await call($ as never, leave(12, { reason: 'the client signs off next week' }, 'l2'))
  expect(r).toMatch(/^Dan chose to leave PR #12 in o\/r open at ccc3333/)
  expect((await stop($ as never)).block).toBeUndefined()
  expect(w.toasts).toEqual([
    "Wind down finished: safe to close this session. Left open by your choice: PR #12 in o/r (the client signs off next week); PR #31 in o/r (awaiting Denys's review).",
  ])
})

test('only his answer to leave_pr_open leaves a PR open: a picker of Claude\'s own, a merge answer or anything typed records nothing (#917)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { created: 'https://github.com/o/r/pull/31\n', ask: 'Leave it open' })
  w.o.gh = { ...merged('OPEN'), others: [openPr(31, 'aaa1111')] }
  await start($ as never, clock)
  await madeOwn($ as never)
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --title wording', tool_use_id: 'g1' } as never)
  await command($ as never, 'winddown')
  // The same words through Claude's own picker are never read as his choice: that would be inferred.
  await call($ as never, { tool: 'AskUserQuestion', questions: [{ question: 'Leave PR #31 open for Denys?', options: [{ label: 'Leave it open' }, { label: 'Merge it' }] }], tool_use_id: 'q1' } as never)
  expect((await stop($ as never)).block).toMatch(/PR #31 is not merged yet/)
  // Asked through leave_pr_open, a merge answer records nothing.
  w.o.ask = 'Merge it'
  expect(await call($ as never, leave(31, { repo: 'o/r' }))).toBe('Dan said merge it: winding down waits on PR #31 in o/r until it is merged.')
  expect((await stop($ as never)).block).toMatch(/PR #31 is not merged yet/)
  // Anything typed is not a choice to leave it open either.
  w.o.ask = 'hold on, ask Denys first'
  expect(await call($ as never, leave(31, { repo: 'o/r' }, 'l2'))).toBe(
    'Dan has not answered: he wrote "hold on, ask Denys first". That is not a choice of either answer, so nothing is recorded as his decision and neither answer may be acted on: winding down still waits on PR #31 in o/r. Answer what he wrote, then ask him again with this tool.',
  )
  expect((await stop($ as never)).block).toMatch(/PR #31 is not merged yet/)
  // A later merge answer withdraws an earlier choice to leave it open.
  w.o.ask = 'Leave it open'
  await call($ as never, leave(31, { repo: 'o/r' }, 'l3'))
  expect((await stop($ as never)).block).not.toMatch(/PR #31 is not merged yet/)
  w.o.ask = 'Merge it'
  await call($ as never, leave(31, { repo: 'o/r' }, 'l4'))
  expect((await stop($ as never)).block).toMatch(/PR #31 is not merged yet/)
  expect(w.toasts).toEqual([])
})

// #961: the branch's own PR is matched to Dan's choice by the repository its link names, read by
// mod-kit's one reader of a github.com link, on the table every reading of a link is pinned on. The
// session's own repository is another, so a link naming none is never taken for o/r.
test("the branch's own PR is matched to Dan's choice to leave it open by the repository its link names, on every shared case (#961)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { ask: 'Leave it open' })
  const own = (url: string) => ({ ...merged('OPEN'), pr: { ...merged('OPEN').pr, url, headRefOid: 'ccc3333' }, others: [] })
  w.o.gh = own('https://github.com/o/r/pull/12')
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  await call($ as never, leave(12, { repo: 'o/r' }))
  w.o.remote = 'git@github.com:x/y.git'
  const got: { why: string; settled: boolean }[] = []
  for (const f of LINK_FIXTURES) {
    w.o.gh = own(f.link)
    await command($ as never, 'winddown')
    got.push({ why: f.why, settled: (await stop($ as never)).block === undefined })
  }
  expect(got).toEqual(LINK_FIXTURES.map(f => ({ why: f.why, settled: f.repo?.toLowerCase() === 'o/r' })))
})

test("a PR link mod-kit cannot read refuses the turn end rather than finish winding down (#961)", withDeps, async ($, on) => {
  const { clock } = world(on, { ...cleaned, verdict: { state: 'live', at: T0 }, linkReaderFails: true })
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: the finish check failed \(.*mod-kit is not loaded/)
})

test('asleep, a merge naming no repository is refused while GH_REPO sends gh to another one, or cannot be read (#961)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...night({ mayDeploy: [], mergeOnly: [{ repo: 'o/r', mergeDeploys: false }], closed: [] }), ghRepoEnv: 'https://github.com/Other/X.git' })
  await start($ as never, clock)
  const said = /did not merge a pull request while GH_REPO names another repository than the checkout of o\/r/
  expect(await call($ as never, bash('gh pr merge 5 --squash'))).toMatch(said)
  w.o.ghRepoEnv = 'git@github.com:O/R.git'
  expect(await call($ as never, bash('gh pr merge 5 --squash'))).toBe('ran')
  w.o.ghRepoEnv = 'nonsense'
  expect(await call($ as never, bash('gh pr merge 5 --squash'))).toMatch(said)
  w.o.ghRepoEnv = 'o/r'
  w.o.ghRepoReaderFails = true
  expect(await call($ as never, bash('gh pr merge 5 --squash'))).toMatch(said)
  expect(await call($ as never, bash('gh issue comment 5 --body hi'))).toBe('ran')
})

test("asleep, a merge is refused while GH_HOST in the session's own environment names another host (#4382)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...night({ mayDeploy: [], mergeOnly: [{ repo: 'o/r', mergeDeploys: false }], closed: [] }), ghHostEnv: 'ghe.example.com' })
  await start($ as never, clock)
  expect(await call($ as never, bash('gh pr merge 5 -R o/r --squash'))).toMatch(/did not merge a pull request with GH_HOST set to ghe\.example\.com in this session's environment\. /)
  expect(await call($ as never, bash('gh issue comment 5 --body x'))).toBe('ran')
  w.o.ghHostEnv = 'github.com'
  expect(await call($ as never, bash('gh pr merge 5 -R o/r --squash'))).toBe('ran')
})

// #961: the deploy verdict is asked for under the repository the PR's link names, read by mod-kit's
// link reader, as is it live keys its cards; a link it cannot read is said, never taken as live.
// A merged PR is read from GitHub once (#1037), so each link is its own session here.
const pr31At = (url: string) => ({ number: 31, state: 'MERGED', url, headRefName: 'fix-31', closingIssuesReferences: [] })
const linkWorld = (url: string): Opts => ({ branch: 'main', created: 'https://github.com/o/r/pull/31\n', gh: { pr: pr31At(url), issues: {} }, verdict: { state: 'live', at: T0 }, branchHere: false, branchOnGitHub: false, linkReaderFailsOn: '#unreadable' })
test("a merged PR's deploy is read under the repository its link names, in any case (#961)", withDeps, async ($, on) => {
  const { clock } = world(on, linkWorld('HTTPS://GITHUB.COM/o/r/pull/31'))
  await start($ as never, clock)
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --fill', tool_use_id: 'g1' } as never)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toBeUndefined()
})

test("a merged PR's link that cannot be read is said, never taken as live (#961)", withDeps, async ($, on) => {
  const { clock } = world(on, linkWorld('https://github.com/o/r/pull/31#unreadable'))
  await start($ as never, clock)
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --fill', tool_use_id: 'g1' } as never)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/could not be read \(GitHub's link for PR #31 could not be read \(mod-kit is not loaded\)\)/)
})

// #961: the PR a gh pr create opened is the last link in its output that mod-kit's link reader
// reads, whatever its case or www, and a link to another host is passed over.
test('the PR gh pr create printed is noted from the last GitHub link its output holds (#961)', withDeps, async ($, on) => {
  const pr31 = { number: 31, state: 'OPEN', url: 'https://github.com/o/r/pull/31', headRefName: 'fix-31', closingIssuesReferences: [] }
  const { clock } = world(on, { branch: 'main', created: 'https://www.github.com/o/r/pull/31\nsee also https://gitlab.example.com/o/r/pull/40\n', gh: { pr: pr31, issues: {} } })
  await start($ as never, clock)
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --fill', tool_use_id: 'g1' } as never)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: PR #31 is not merged yet\./)
})

// With no repository named, leave_pr_open asks about the PR in the session's own, read from its
// origin through mod-kit's one reader (#951), on the table every mod's reading is pinned on.
test("leave_pr_open with no repository named reads the session's from its origin as mod-kit's reader does, on every shared case (#951)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { ask: 'Leave it open' })
  w.o.gh = { ...merged(), others: [] }
  await start($ as never, clock)
  const got: { why: string; github: string | null }[] = []
  for (const f of REPO_FIXTURES) {
    w.o.remote = f.remote
    const said = await call($ as never, leave(77))
    const m = /^PR #77 in (\S+) could not be read/.exec(said)
    got.push({ why: f.why, github: m ? (m[1] as string) : said.startsWith("This session's repository could not be read") ? null : `unexpected: ${said}` })
  }
  expect(got).toEqual(REPO_FIXTURES.map(f => ({ why: f.why, github: f.github })))
  expect(w.asked).toEqual([])
})

test('leave_pr_open asks nothing about a PR it cannot read or that is not open, and records nothing (#917)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ask: 'Leave it open' })
  w.o.gh = { ...merged(), others: [{ ...openPr(31, 'aaa1111'), state: 'MERGED' }, openPr(32, 'bbb2222')] }
  await start($ as never, clock)
  expect(await call($ as never, leave(31, { repo: 'o/r' }))).toBe('PR #31 in o/r is MERGED, so there is nothing to leave as it is. Nothing was asked.')
  expect(await call($ as never, leave(77, { repo: 'o/r' }))).toBe('PR #77 in o/r could not be read (no pull requests found), so Dan was not asked and nothing was recorded: winding down still waits on it.')
  expect(await call($ as never, leave(31, { repo: 'not a repo' }))).toBe('"not a repo" is not a repository (owner/name), so Dan was not asked and nothing was recorded.')
  expect(await call($ as never, leave(0, { repo: 'o/r' }))).toBe('"0" is not a PR number, so Dan was not asked and nothing was recorded.')
  // Dan is never asked about a PR with no reason given for the answer recommended, nor with no answer recommended (#3966).
  const pass =
    'Pass recommend, the answer you recommend to Dan, as exactly "Leave it open" or "Merge it", and reason, one or two plain sentences (at most 160 characters) saying why you recommend it. Dan was not asked and nothing was recorded.'
  expect(await call($ as never, leave(32, { repo: 'o/r', reason: '  ' }))).toBe(`PR #32 in o/r is open. This question is asked only with the reason for the recommendation. ${pass}`)
  expect(await call($ as never, leave(32, { repo: 'o/r', recommend: undefined, why: WHY }))).toBe(`PR #32 in o/r is open. This question is asked only with a recommendation. ${pass}`)
  expect(w.asked).toEqual([])
})

// ---- A PR Dan chose to leave closed (#1033) ----
// On 2026-10-09 danwright32/ovation#711 closed itself when its stacked base branch was deleted, its
// work then merged as #716. Dan answered "leave it closed" twice, and winding down listed it on every
// turn anyway: leave_pr_open asked nothing about a PR that is not open, so nothing could record his
// answer. His own answer to it now settles a closed PR, by repository and number, and only that PR.
// Since #1767 Dan is asked only on a recorded reason it will never merge, so these closed PRs carry
// the closing comment such a close leaves, naming the PR that replaced them, which GitHub holds.
const CLOSED_AT = '2026-10-09T15:00:00Z'
const replacedBy = (n: number) => [{ body: `Replaced by #${n}.`, createdAt: CLOSED_AT }]
const closedPr = (number: number, head: string, comments: { body: string; createdAt: string }[] = replacedBy(716)) => ({ ...openPr(number, head), state: 'CLOSED', closedAt: CLOSED_AT, comments })
const pr716 = { ...openPr(716, 'ddd4444'), state: 'MERGED' }
const WHY_CLOSED = 'its work merged as #716'
// A closed PR is asked about with an answer of its own question recommended (#3966).
const CLOSED_REC = { recommend: 'Leave it closed', reason: WHY_CLOSED }
const closedAsked = (n: number, as: string, recommends = `"Leave it closed": ${WHY_CLOSED}`) =>
  prAsked(`Leave PR #${n} in o/r closed without merging, as ${as}, or reopen it?`, n, 'closed without merging', recommends, CLOSED_ANSWERS_SAID)
const CLOSED_LEFT = (n: number) =>
  new RegExp(`PR #${n} was closed without merging, and its closing comment names PR #716 \\("Replaced by #716\\."\\): ask Dan whether to leave it closed \\(mcp__scope-modes__leave_pr_open, with the answer you recommend and why\\)`)

test('a PR closed without merging that Dan chose to leave closed settles winding down from the next turn, and his answer settles no other PR (#1033)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...cleaned, verdict: { state: 'live', at: T0 }, created: 'https://github.com/o/r/pull/711\n', ask: 'Leave it closed' })
  w.o.gh = { ...merged(), others: [closedPr(711, 'aaa1111'), closedPr(712, 'bbb2222'), pr716] }
  await start($ as never, clock)
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --title stacked', tool_use_id: 'g1' } as never)
  w.o.created = 'https://github.com/o/r/pull/712\n'
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --title other', tool_use_id: 'g2' } as never)
  await command($ as never, 'winddown')
  // Nobody decided: each closed PR is outstanding, named with the one way to settle it.
  const before = (await stop($ as never)).block ?? ''
  expect(before).toMatch(CLOSED_LEFT(711))
  expect(before).toMatch(CLOSED_LEFT(712))
  const r = await call($ as never, leave(711, { repo: 'o/r', ...CLOSED_REC }))
  expect(w.asked).toEqual([closedAsked(711, 'its closing comment names PR #716 ("Replaced by #716.")')])
  expect(w.askedOptions).toEqual([['Leave it closed (Recommended)', 'Reopen it']])
  expect(r).toBe('Dan chose to leave PR #711 in o/r closed: winding down counts it settled unless it is reopened.')
  // From the next turn #711 is settled and listed apart; #712, the same repository, still waits.
  const after = (await stop($ as never)).block ?? ''
  expect(after).toMatch(/^Winding down is not finished: PR #712 was closed without merging/)
  expect(after).not.toMatch(CLOSED_LEFT(711))
  expect(after).toMatch(/ Left closed by Dan's choice: PR #711 in o\/r \(its closing comment names PR #716\)\. /)
  // And on every turn after: the answer is kept, never asked for again.
  await clock.advance(MIN)
  expect((await stop($ as never)).block).not.toMatch(CLOSED_LEFT(711))
  expect(w.asked.length).toBe(1)
  expect(w.toasts).toEqual([])
  // With #712 settled too, winding down finishes, saying what was left closed.
  await call($ as never, leave(712, { repo: 'o/r', recommend: 'Leave it closed', reason: 'superseded by #716' }, 'l2'))
  expect((await stop($ as never)).block).toBeUndefined()
  expect(w.toasts).toEqual(['Wind down finished: safe to close this session. Left closed by your choice: PR #711 in o/r (its closing comment names PR #716); PR #712 in o/r (its closing comment names PR #716).'])
})

test('only his "Leave it closed" settles a closed PR: Reopen it or anything typed records nothing and withdraws an earlier answer, and reopened it is outstanding until merged (#1033)', withDeps, async ($, on) => {
  // The branch's own PR stays open throughout, so winding down never finishes and each turn end says
  // what it holds #711 for.
  const { w, clock } = world(on, { created: 'https://github.com/o/r/pull/711\n', ask: 'Reopen it' })
  const withOwn = (pr711: ReturnType<typeof openPr>) => ({ ...merged('OPEN'), others: [pr711, pr716] })
  w.o.gh = withOwn(closedPr(711, 'aaa1111'))
  await start($ as never, clock)
  await madeOwn($ as never)
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --title stacked', tool_use_id: 'g1' } as never)
  await command($ as never, 'winddown')
  const held = async () => {
    const block = (await stop($ as never)).block ?? ''
    expect(block).toMatch(/^Winding down is not finished: PR #12 is not merged yet/)
    return block
  }
  // The same words through Claude's own picker are never read as his choice.
  await call($ as never, { tool: 'AskUserQuestion', questions: [{ question: 'Leave PR #711 closed?', options: [{ label: 'Leave it closed' }, { label: 'Reopen it' }] }], tool_use_id: 'q1' } as never)
  expect(await held()).toMatch(CLOSED_LEFT(711))
  expect(await call($ as never, leave(711, { repo: 'o/r', ...CLOSED_REC }))).toBe('Dan said reopen it: winding down waits on PR #711 in o/r until it is reopened and merged.')
  expect(await held()).toMatch(CLOSED_LEFT(711))
  w.o.ask = 'not sure yet'
  expect(await call($ as never, leave(711, { repo: 'o/r', ...CLOSED_REC }, 'l2'))).toBe(
    'Dan has not answered: he wrote "not sure yet". That is not a choice of either answer, so nothing is recorded as his decision and neither answer may be acted on: winding down still waits on PR #711 in o/r. Answer what he wrote, then ask him again with this tool.',
  )
  expect(await held()).toMatch(CLOSED_LEFT(711))
  // Left closed, then withdrawn by a later Reopen it.
  w.o.ask = 'Leave it closed'
  await call($ as never, leave(711, { repo: 'o/r', ...CLOSED_REC }, 'l3'))
  expect(await held()).not.toMatch(/PR #711 was closed/)
  w.o.ask = 'Reopen it'
  await call($ as never, leave(711, { repo: 'o/r', ...CLOSED_REC }, 'l4'))
  expect(await held()).toMatch(CLOSED_LEFT(711))
  // Left closed, then reopened on GitHub: his answer was about a closed PR, never an open one.
  w.o.ask = 'Leave it closed'
  await call($ as never, leave(711, { repo: 'o/r', ...CLOSED_REC }, 'l5'))
  w.o.gh = withOwn(openPr(711, 'aaa1111'))
  const reopened = await held()
  expect(reopened).toMatch(/PR #711 is not merged yet/)
  expect(reopened).not.toMatch(/Left closed by Dan's choice/)
  // Merged after all, it is finished as any merged PR is: its deploy and cleanup, nothing of his answer.
  w.o.gh = withOwn({ ...openPr(711, 'aaa1111'), state: 'MERGED' })
  const done = await held()
  expect(done).toMatch(/PR #711 has no is it live card yet/)
  expect(done).not.toMatch(/PR #711 (was closed|is not merged)|Left closed by/)
  expect(w.toasts).toEqual([])
})

// ---- A PR closed without merging is finished unless it will never merge (#1767) ----
// On 2026-10-26 winding down asked Dan whether to leave claude-config#1716 closed. He answered "finish
// and merge it ... I'd always prefer to merge it unless we're never going to merge it". Its closing
// comment named only an issue, #1702 (its words measured from GitHub, cut here). So a closed PR is
// reopened and finished, and Dan is asked only on a recorded reason it will never merge: a closing
// comment, or his own earlier words, naming a PR GitHub confirms is one, quoted in the question.
const REOPEN = (n: number) =>
  `PR #${n} was closed without merging: reopen it (gh pr reopen ${n}) and finish it, as Dan would rather merge it. Ask him whether to leave it closed (mcp__scope-modes__leave_pr_open, with the answer you recommend and why) only when he said earlier that another PR superseded it, passing his words as dan_said`
const NO_REASON = (n: number, dan: string) =>
  `PR #${n} in o/r has no recorded reason it will never merge (no closing comment names the PR that superseded it, and ${dan}), so Dan was not asked and nothing was recorded: reopen it (gh pr reopen ${n} --repo o/r) and finish it, as he would rather merge it.`

test('a PR closed without merging with no recorded reason it will never merge is reopened and finished, and Dan is asked only on his own earlier words naming the PR that superseded it (#1767)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...cleaned, verdict: { state: 'live', at: T0 }, created: 'https://github.com/o/r/pull/1716\n', ask: 'Leave it closed' })
  const said1716 = "Closed unmerged by Dan's choice on 2026-10-25: three review rounds each found another English phrasing that let a stood-by denial read as withdrawn, so #1702 is now fixed by changing the refusal message."
  w.o.gh = { ...merged(), others: [closedPr(1716, 'aaa1111', [{ body: said1716, createdAt: CLOSED_AT }]), closedPr(1717, 'bbb2222', []), pr716], notPrs: [1702] }
  await start($ as never, clock)
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --title a', tool_use_id: 'g1' } as never)
  w.o.created = 'https://github.com/o/r/pull/1717\n'
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --title b', tool_use_id: 'g2' } as never)
  await command($ as never, 'winddown')
  // Neither has a recorded reason: #1716's comment names only an issue, #1717 has none. Each is to be
  // reopened and finished, and the refusal never says to ask Dan about leaving it closed.
  const block = (await stop($ as never)).block ?? ''
  expect(block).toContain(REOPEN(1716))
  expect(block).toContain(REOPEN(1717))
  expect(block).not.toMatch(/, and its closing comment names/)
  // Whether #1702 is a PR is asked of GitHub once: a number never stops being an issue.
  await clock.advance(MIN)
  await stop($ as never)
  expect(w.runs.filter(r => r.join(' ').startsWith('gh pr view 1702 ')).length).toBe(1)
  // Asked anyway, the tool asks Dan nothing and records nothing.
  expect(await call($ as never, leave(1716, { repo: 'o/r' }))).toBe(NO_REASON(1716, "no words of Dan's naming one were given as dan_said"))
  expect(await call($ as never, leave(1716, { repo: 'o/r', dan_said: 'that one fixed #1702 another way' }, 'l2'))).toBe(NO_REASON(1716, "Dan's words given as dan_said name no PR"))
  expect(w.asked).toEqual([])
  // His own earlier words naming the PR that superseded it are a recorded reason, quoted to him.
  expect(await call($ as never, leave(1717, { repo: 'o/r', ...CLOSED_REC, dan_said: 'leave 1717 closed, #716 replaced it' }, 'l3'))).toBe('Dan chose to leave PR #1717 in o/r closed: winding down counts it settled unless it is reopened.')
  expect(w.asked).toEqual([closedAsked(1717, 'you named PR #716 earlier ("leave 1717 closed, #716 replaced it")')])
  const after = (await stop($ as never)).block ?? ''
  expect(after).toContain(REOPEN(1716))
  expect(after).not.toContain('PR #1717 was closed')
  expect(after).toMatch(/ Left closed by Dan's choice: PR #1717 in o\/r \(Dan named PR #716 earlier\)\. /)
  // Reopened, #1716 is an open PR, outstanding until merged; merged, winding down finishes.
  w.o.gh = { ...merged(), others: [openPr(1716, 'aaa1111'), closedPr(1717, 'bbb2222', []), pr716], notPrs: [1702] }
  expect((await stop($ as never)).block).toMatch(/PR #1716 is not merged yet/)
  w.o.gh = { ...merged(), others: [{ ...openPr(1716, 'aaa1111'), state: 'MERGED' }, closedPr(1717, 'bbb2222', []), pr716], notPrs: [1702] }
  expect((await stop($ as never)).block).toBeUndefined()
  expect(w.toasts).toEqual(['Wind down finished: safe to close this session. Left closed by your choice: PR #1717 in o/r (Dan named PR #716 earlier).'])
})

test('whether a PR a closing comment names is one, when GitHub cannot say, is said as unread, never read as no reason (#1767)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...cleaned, created: 'https://github.com/o/r/pull/1718\n' })
  // #999 is neither a PR GitHub holds nor an issue it refuses as one: the read fails some other way.
  w.o.gh = { ...merged(), others: [closedPr(1718, 'aaa1111', replacedBy(999))] }
  await start($ as never, clock)
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --title a', tool_use_id: 'g1' } as never)
  await command($ as never, 'winddown')
  const block = (await stop($ as never)).block ?? ''
  expect(block).toContain("the PR could not be read (whether #999, named in PR #1718's closing comment, is a PR: no pull requests found)")
  expect(block).not.toContain(REOPEN(1718))
  expect(await call($ as never, leave(1718, { repo: 'o/r' }))).toBe(
    "PR #1718 in o/r could not be read (whether #999, named in PR #1718's closing comment, is a PR: no pull requests found), so Dan was not asked and nothing was recorded: winding down still waits on it.",
  )
  expect(w.asked).toEqual([])
})

// ---- The PR that superseded it named by link, and the lookups budgeted (#1777) ----
// #1767 left a closing comment naming its PR only by a github.com link unread, and asked GitHub
// whether each number is a PR outside the shared polling budget, again on every minute's check while
// the read kept failing.
test("a closing comment, or Dan's words, naming the PR that superseded it only by a github.com link is a recorded reason, read through mod-kit's link reader (#1777)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...cleaned, created: 'https://github.com/o/r/pull/1719\n', ask: 'Leave it closed' })
  const byLink = [{ body: 'Superseded by https://github.com/o/r/pull/716, which carries this work.', createdAt: CLOSED_AT }]
  w.o.gh = { ...merged(), others: [closedPr(1719, 'aaa1111', byLink), closedPr(1720, 'bbb2222', []), pr716] }
  await start($ as never, clock)
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --title a', tool_use_id: 'g1' } as never)
  w.o.created = 'https://github.com/o/r/pull/1720\n'
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --title b', tool_use_id: 'g2' } as never)
  await command($ as never, 'winddown')
  const said = 'its closing comment names PR o/r#716 ("Superseded by https://github.com/o/r/pull/716, which carries this work.")'
  expect((await stop($ as never)).block ?? '').toContain(`PR #1719 was closed without merging, and ${said}: ask Dan whether to leave it closed`)
  // GitHub is asked whether #716 is a PR in the repository the link names.
  expect(w.runs.some(r => r.join(' ').startsWith('gh pr view 716 --repo o/r '))).toBe(true)
  await call($ as never, leave(1719, { repo: 'o/r', ...CLOSED_REC }))
  await call($ as never, leave(1720, { repo: 'o/r', ...CLOSED_REC, dan_said: 'leave it closed, https://github.com/o/r/pull/716 replaced it' }, 'l2'))
  expect(w.asked).toEqual([closedAsked(1719, said), closedAsked(1720, 'you named PR o/r#716 earlier ("leave it closed, https://github.com/o/r/pull/716 replaced it")')])
})

test('a link whose repository mod-kit cannot read is said as unread, never read as no reason (#1777)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...cleaned, created: 'https://github.com/o/r/pull/1719\n', linkReaderFailsOn: '/pull/716' })
  w.o.gh = { ...merged(), others: [closedPr(1719, 'aaa1111', [{ body: 'Superseded by https://github.com/o/r/pull/716', createdAt: CLOSED_AT }]), pr716] }
  await start($ as never, clock)
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --title a', tool_use_id: 'g1' } as never)
  await command($ as never, 'winddown')
  const block = (await stop($ as never)).block ?? ''
  expect(block).toContain("the PR could not be read (which repository https://github.com/o/r/pull/716, linked in PR #1719's closing comment, names: mod-kit is not loaded)")
  expect(block).not.toContain(REOPEN(1719))
  expect(await call($ as never, leave(1719, { repo: 'o/r' }))).toBe(
    "PR #1719 in o/r could not be read (which repository https://github.com/o/r/pull/716, linked in PR #1719's closing comment, names: mod-kit is not loaded), so Dan was not asked and nothing was recorded: winding down still waits on it.",
  )
  expect(w.asked).toEqual([])
})

test('whether a number is a PR is asked of GitHub only with a look from the shared budget, and a failed answer is handed to it (#1777)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...cleaned, created: 'https://github.com/o/r/pull/1718\n' })
  w.o.gh = { ...merged(), others: [closedPr(1718, 'aaa1111', replacedBy(999))] }
  await start($ as never, clock)
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --title a', tool_use_id: 'g1' } as never)
  await command($ as never, 'winddown')
  const asked = () => w.runs.filter(r => r.join(' ').startsWith('gh pr view 999 ')).length
  await stop($ as never)
  expect(asked()).toBe(1)
  expect(pollsOf(w, 'failed').map(f => f[1])).toContain('no pull requests found')
  // The policy holds every look: the minute's check keeps its reading and asks GitHub nothing about #999.
  w.o.poll = { take: 'wait\tcap\t40\t' }
  w.o.gh = { ...merged(), others: [closedPr(1718, 'aaa1111', replacedBy(999)), { ...openPr(999, 'ccc3333'), state: 'MERGED' }] }
  await clock.advance(3 * MIN)
  expect(asked()).toBe(1)
  // Looks taken again, #999 is read, found a PR, and named as the reason.
  w.o.poll = {}
  await clock.advance(MIN)
  expect(asked()).toBe(2)
  expect((await stop($ as never)).block ?? '').toContain('PR #1718 was closed without merging, and its closing comment names PR #999 ("Replaced by #999.")')
})

test('a failed read of whether a number is a PR is asked again only once its wait is over, which doubles while it keeps failing, on the engine clock (#1777)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...cleaned, created: 'https://github.com/o/r/pull/1718\n' })
  w.o.gh = { ...merged(), others: [closedPr(1718, 'aaa1111', replacedBy(999))] }
  await start($ as never, clock)
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --title a', tool_use_id: 'g1' } as never)
  await command($ as never, 'winddown')
  const asked = () => w.runs.filter(r => r.join(' ').startsWith('gh pr view 999 ')).length
  expect((await stop($ as never)).block ?? '').toContain("the PR could not be read (whether #999, named in PR #1718's closing comment, is a PR: no pull requests found)")
  expect(asked()).toBe(1)
  // Half a minute on, a turn end does not ask again, and says when GitHub will be.
  await clock.advance(MIN / 2)
  expect((await stop($ as never)).block ?? '').toContain("whether #999, named in PR #1718's closing comment, is a PR: no pull requests found; GitHub is asked again in 30s")
  expect(asked()).toBe(1)
  // Failing on, it is asked after one minute, then two, then four: three more reads in ten minutes, not ten.
  await clock.advance(10 * MIN)
  expect(asked()).toBe(4)
  // Claude asking through leave_pr_open is one read, and is answered.
  await call($ as never, leave(1718, { repo: 'o/r' }))
  expect(asked()).toBe(5)
})

test('a PR the session opened in another repository has its branch cleanup said to be uncheckable here, never read as done (lessons review of #714)', withDeps, async ($, on) => {
  const pr = { number: 31, state: 'MERGED', url: 'https://github.com/o/other/pull/31', headRefName: 'fix-31', closingIssuesReferences: [] }
  const { w, clock } = world(on, { branch: 'main', created: 'https://github.com/o/other/pull/31\n', gh: { pr, issues: {} }, verdict: { state: 'live', at: T0 }, branchOnGitHub: false })
  await start($ as never, clock)
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --repo o/other --fill', tool_use_id: 'g1', agentId: 'a1' } as never)
  await command($ as never, 'winddown')
  const block = (await stop($ as never)).block ?? ''
  expect(block).toMatch(/whether fix-31 is gone here could not be read \(PR #31 is in o\/other, whose checkout this session cannot see\)/)
  expect(block).toMatch(/whether a worktree is still on fix-31 could not be read \(PR #31 is in o\/other, whose checkout this session cannot see\)/)
  // GitHub's copy of the branch is checked in that repository.
  expect(block).not.toMatch(/gone from GitHub/)
  expect(w.runs.some(r => r.join(' ') === 'git -C /repo ls-remote --exit-code https://github.com/o/other.git refs/heads/fix-31')).toBe(true)
  expect(w.toasts).toEqual([])
})

// The lessons review of #714 at b154bc9.
test('a PR opened through bash -lc is noted like any other', withDeps, async ($, on) => {
  const pr31 = { number: 31, state: 'OPEN', url: 'https://github.com/o/r/pull/31', headRefName: 'fix-31', closingIssuesReferences: [] }
  const { clock } = world(on, { branch: 'main', created: 'https://github.com/o/r/pull/31\n', gh: { pr: pr31, issues: {} } })
  await start($ as never, clock)
  await $.tool.call({ tool: 'Bash', command: "bash -lc 'gh pr create --fill'", tool_use_id: 'g1' } as never)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/PR #31 is not merged yet/)
})

test("a session on a branch with no PR of its own still finishes the PRs it opened, as the docs say", withDeps, async ($, on) => {
  const pr31 = { number: 31, state: 'MERGED', url: 'https://github.com/o/r/pull/31', headRefName: 'fix-31', closingIssuesReferences: [] }
  // The merged PR's branch is on this Mac beside the session's own, and git lists it when asked for by name.
  const { clock } = world(on, { branch: 'feature-x', alsoHere: ['fix-31'], created: 'https://github.com/o/r/pull/31\n', gh: { pr: pr31, issues: {} }, verdict: { state: 'live', at: T0 } })
  await start($ as never, clock)
  await madeOwn($ as never, 'feature-x')
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --fill', tool_use_id: 'g1', agentId: 'a1' } as never)
  await command($ as never, 'winddown')
  const block = (await stop($ as never)).block ?? ''
  expect(block).toMatch(/there is no PR for feature-x yet/)
  expect(block).toMatch(/the branch fix-31 still exists here/)
})

test('no build reads what a find -exec runs through a shell', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await command($ as never, 'nobuild')
  expect(await call($ as never, bash("find src -exec sh -c 'echo x > /repo/app.ts' _ {} +"))).toMatch(/did not write to app\.ts/)
  expect(await call($ as never, bash("find src -name '*.ts' -exec wc -l {} +"))).toBe('ran')
  expect(w.reached).toEqual(["find src -name '*.ts' -exec wc -l {} +"])
})

test('a gh pr create that printed no link notes no PR; one that cannot be read to note is said', withDeps, async ($, on) => {
  const { w, clock } = world(on, { branch: 'main', created: 'Warning: 2 uncommitted changes\n' })
  await start($ as never, clock)
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --fill', tool_use_id: 'g1' } as never)
  w.o.created = 'https://github.com/o/r/pull/32\n'
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --title __reader_fails', tool_use_id: 'g2' } as never)
  // The files the call wrote could not be read either, and that is said too (#1108).
  expect(w.toasts).toEqual([
    expect.stringMatching(/^Scope modes could not note the PR this call opened \(.*the reader broke.*\), so winding down will not know to finish it\.$/),
    "Scope modes could not note which files this call wrote (the reader broke), so winding down may not count them as this session's. Later failures go to the debug log.",
  ])
  // Every Bash call is read for its writes, so a reader that stays broken is toasted once, then logged (lessons review).
  await $.tool.call({ tool: 'Bash', command: 'cat __reader_fails', tool_use_id: 'g3' } as never)
  expect(w.toasts.length).toBe(2)
  expect(w.logs.filter(l => l.startsWith('scope-modes: Scope modes could not note which files this call wrote')).length).toBe(1)
  await command($ as never, 'winddown')
  // Neither PR was noted, so on a clean default branch there is nothing to finish.
  expect((await stop($ as never)).block).toBeUndefined()
})

test('on the default branch, winding down follows the session onto the branch it moves to', withDeps, async ($, on) => {
  const { w, clock } = world(on, { branch: 'main' })
  await start($ as never, clock)
  await command($ as never, 'winddown')
  w.o.branch = 'scope-modes-616'
  w.o.gh = merged('OPEN')
  // The branch it moved onto is its own once it has created, committed to or pushed it (#1074).
  await madeOwn($ as never)
  expect((await stop($ as never)).block).toMatch(/PR #12 is not merged yet/)
})

test("an agent sent to fix this PR's merge is allowed though its prompt names the PR or the issue it closes", withDeps, async ($, on) => {
  const pr = { number: 665, state: 'OPEN', url: 'https://github.com/o/r/pull/665', headRefName: 'fix-ci', closingIssuesReferences: [{ number: 700 }] }
  const { w, clock } = world(on, { branch: 'fix-ci', gh: { pr, issues: {} } })
  await start($ as never, clock)
  await madeOwn($ as never, 'fix-ci')
  await command($ as never, 'winddown')
  const agent = (prompt: string, id: string) => call($ as never, { tool: 'Agent', prompt, description: 'x', tool_use_id: id } as never)
  expect(await agent('Watch CI on PR #665 and report why it failed', 'a1')).toBe('ran')
  expect(await agent('Fix the failing check for issue #700', 'a2')).toBe('ran')
  expect(await agent('Build #701', 'a3')).toMatch(/did not dispatch an agent for issue #701/)
  expect(w.cards.map(c => c.toolUseId)).toEqual(['a3'])
})

test('the session ending turns every mode off: nothing carries into a new session', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await command($ as never, 'nobuild')
  await command($ as never, 'away')
  await $.session.end({ sessionId: 's1', reason: 'clear' } as never)
  expect(lastModes(w)).toEqual([])
  expect(await call($ as never, edit('/repo/app.ts'))).toBe('ran')
  expect(await call($ as never, bash(DIALOG))).toBe('ran')
})
closeDecisionEngine({ withDeps, world, start, command, call, stop, merged, cleaned, openPr, closedPr, leave, REOPEN, NO_REASON, CLOSED_AT, pr716, T0, MIN })

// ---- A cleanup branch Dan agrees to while winding down (#1051) ----
// On 2026-10-09 the claude-config checkout held one line a monthly job had appended to a committed
// record. Winding down counted it as unfinished and refused the branch to commit it on, so it could
// finish only with Dan turning it off. His answer to open_cleanup_branch, naming the files, lets that
// one branch start while nothing else is uncommitted.
const CLEANUP = 'mcp__scope-modes__open_cleanup_branch'
const READINGS = 'tests/section-time-readings.tsv'
// Asked with the answer the session recommends and why (#3966): opening it, for the reading.
const cleanupAsk = (branch: string, id = 'k1') => ({ tool: CLEANUP, branch, recommend: 'Open it', reason: 'commit the monthly section time reading', tool_use_id: id }) as never
// The whole question about a branch to commit one file on, as Dan reads it.
const cleanupAsked = (branch: string, file: string) =>
  [
    `Open the branch ${branch} to commit 1 file this session wrote, or not?`,
    'Read just now, from this Mac:',
    `- Not committed in /repo: ${file}.`,
    '- That folder is on the branch: main.',
    '- The new branch: not on this Mac yet.',
    'Claude recommends "Open it": commit the monthly section time reading.',
    'Open it: Claude makes the new branch on this Mac, commits only this file on it, pushes it to GitHub as a pull request and merges that. Once merged, the branch is deleted on this Mac and on GitHub. No worktree is made.',
    'Do not: no branch is made, on this Mac or on GitHub. The file stays uncommitted, and this answer settles nothing about it.',
  ].join('\n')
const onMainDirty = (extra: Opts = {}): Opts => ({ branch: 'main', dirty: ['/repo'], dirtyFiles: [READINGS], ...extra })
// The session wrote the reading itself, so it is this session's work to finish (#1108: a file a job
// wrote, as on 2026-10-09, is no longer the session's and no longer holds it).
const startWrote = async ($: $T, clock: { settle: () => Promise<void> }) => {
  await start($, clock)
  expect(await call($, bash(`echo reading >> ${READINGS}`, 'w0'))).toBe('ran')
}

test('winding down with uncommitted work refuses a new branch until Dan agrees to a cleanup branch for those files, then lets that branch alone start, once (#1051)', withDeps, async ($, on) => {
  const { w, clock } = world(on, onMainDirty({ ask: 'Open it' }))
  await startWrote($ as never, clock)
  expect(w.tools).toContain('open_cleanup_branch')
  await command($ as never, 'winddown')
  const block = (await stop($ as never)).block ?? ''
  expect(block).toContain(`there are uncommitted changes (${READINGS}): commit them on a branch Dan agrees to (mcp__scope-modes__open_cleanup_branch), or ask him whether to leave them (mcp__scope-modes__leave_branch), each asked with the answer you recommend and why`)
  // Refused before he answers, and the refusal names the way through.
  expect(await call($ as never, bash('git switch -c chore/readings'))).toMatch(/^Blocked: winding down, so this did not start a new branch\..*mcp__scope-modes__open_cleanup_branch/)
  const r = await call($ as never, cleanupAsk('chore/readings'))
  expect(w.asked).toEqual([cleanupAsked('chore/readings', READINGS)])
  expect(w.askedOptions).toEqual([['Open it (Recommended)', 'Do not']])
  expect(r).toMatch(/^Dan agreed: make the branch chore\/readings now/)
  // A feature branch is still refused.
  expect(await call($ as never, bash('git checkout -b feature-x', 'c2'))).toMatch(/did not start a new branch/)
  // The cleanup branch starts, and that is said.
  expect(await call($ as never, bash('git switch -c chore/readings', 'c3'))).toBe('ran')
  expect(w.toasts).toEqual([`Winding down let the branch chore/readings start, for the cleanup Dan agreed to (${READINGS}).`])
  // His answer was for one start.
  expect(await call($ as never, bash('git switch -c chore/readings', 'c4'))).toMatch(/did not start a new branch/)
})

// #3398: Dan agrees to a cleanup branch for one checkout, where the uncommitted files are. The start
// was never placed at all, so the same branch name started in any other repository went through as
// the cleanup he agreed to, and used his answer up.
for (const line of [
  'git -C /other switch -c chore/readings',
  'cd /other && git switch -c chore/readings',
  'git --git-dir=/other/.git --work-tree=/other switch -c chore/readings',
  'GIT_DIR=/other/.git GIT_WORK_TREE=/other git checkout -b chore/readings',
  'export GIT_DIR=/other/.git; git switch -c chore/readings',
  'git -C /other -C sub switch -c chore/readings',
  'git -C "$W" switch -c chore/readings',
  'cd "$W" && git switch -c chore/readings',
])
  test(`the cleanup branch Dan agreed to starts only in the checkout he agreed to it for: ${line} is refused, and his answer is kept (#3398)`, withDeps, async ($, on) => {
    const { w, clock } = world(on, onMainDirty({ ask: 'Open it', trees: { '/other': '/other' } }))
    await startWrote($ as never, clock)
    await command($ as never, 'winddown')
    expect(await call($ as never, cleanupAsk('chore/readings'))).toMatch(/^Dan agreed: make the branch chore\/readings now/)
    expect(await call($ as never, bash(line, 'c2'))).toMatch(/^Blocked: winding down, so this did not start a new branch\. Dan agreed to chore\/readings for \/repo only, and this would start it (in \/other|where the repository it names could not be told)\./)
    expect(w.toasts).toEqual([])
    // His answer still lets the branch start where he agreed to it.
    expect(await call($ as never, bash('git switch -c chore/readings', 'c3'))).toBe('ran')
    expect(w.toasts).toEqual([`Winding down let the branch chore/readings start, for the cleanup Dan agreed to (${READINGS}).`])
  })

// The lessons review of #3398 asked whether a call starting TWO agreed branches, each in another
// checkout, lets the second through as the cleanup once the first is taken out. It does not: the
// first one started elsewhere is no cleanup, so the call is refused whole, nothing in it runs, and
// both answers are kept. A pin, green when written.
test('a call starting two cleanup branches Dan agreed to, each in another checkout, is refused whole, and both answers are kept (#3398 lessons review)', withDeps, async ($, on) => {
  const { w, clock } = world(on, onMainDirty({ ask: 'Open it', trees: { '/other': '/other', '/third': '/third' } }))
  await startWrote($ as never, clock)
  await command($ as never, 'winddown')
  expect(await call($ as never, cleanupAsk('chore/readings'))).toMatch(/^Dan agreed: make the branch chore\/readings now/)
  expect(await call($ as never, cleanupAsk('chore/second', 'k2'))).toMatch(/^Dan agreed: make the branch chore\/second now/)
  expect(await call($ as never, bash('git -C /other switch -c chore/readings && git -C /third switch -c chore/second', 'c2'))).toMatch(/^Blocked: winding down, so this did not start a new branch\. Dan agreed to chore\/readings for \/repo only, and this would start it in \/other\./)
  // The same two the other way round: the one refused is the first in the call.
  expect(await call($ as never, bash('git -C /third switch -c chore/second && git -C /other switch -c chore/readings', 'c3'))).toMatch(/^Blocked: winding down, so this did not start a new branch\. Dan agreed to chore\/second for \/repo only, and this would start it in \/third\./)
  expect(w.toasts).toEqual([])
  // Each answer still lets its branch start where he agreed to it.
  expect(await call($ as never, bash('git switch -c chore/second', 'c4'))).toBe('ran')
  expect(w.toasts).toEqual([`Winding down let the branch chore/second start, for the cleanup Dan agreed to (${READINGS}).`])
})

for (const line of ['git -C /repo switch -c chore/readings','cd /repo/tests && git switch -c chore/readings', 'git -C tests checkout -b chore/readings'])
  test(`the control: ${line} starts the cleanup branch in the checkout Dan agreed to it for (#3398)`, withDeps, async ($, on) => {
    const { w, clock } = world(on, onMainDirty({ ask: 'Open it', trees: { '/repo/': '/repo' } }))
    await startWrote($ as never, clock)
    await command($ as never, 'winddown')
    await call($ as never, cleanupAsk('chore/readings'))
    expect(await call($ as never, bash(line, 'c2'))).toBe('ran')
    expect(w.toasts.filter(t => !t.startsWith('Winding down let the branch'))).toEqual([])
  })

test('the cleanup branch Dan agreed to is refused once anything beyond his files is uncommitted, naming it (#1051)', withDeps, async ($, on) => {
  const { w, clock } = world(on, onMainDirty({ ask: 'Open it' }))
  await startWrote($ as never, clock)
  await command($ as never, 'winddown')
  await call($ as never, cleanupAsk('chore/readings'))
  // A file this session wrote since he answered (#1108: one another session wrote is not counted).
  await call($ as never, edit('/repo/app.ts', 'w1'))
  w.o.dirtyFiles = [READINGS, 'app.ts']
  expect(await call($ as never, bash('git switch -c chore/readings', 'c2'))).toMatch(
    /^Blocked: winding down, so this did not start a new branch\. Dan agreed to chore\/readings for tests\/section-time-readings\.tsv only, and app\.ts is uncommitted too\./,
  )
})

test("Dan's cleanup answer is used up only once the checkout is on that branch: a start that did not move it keeps his answer (#1051)", withDeps, async ($, on) => {
  const { w, clock } = world(on, onMainDirty({ ask: 'Open it', switchFails: true }))
  await startWrote($ as never, clock)
  await command($ as never, 'winddown')
  await call($ as never, cleanupAsk('chore/readings'))
  expect(await call($ as never, bash('git switch -c chore/readings', 'c2'))).toBe('ran')
  expect(w.toasts).toEqual([])
  w.o.switchFails = false
  expect(await call($ as never, bash('git switch -c chore/readings', 'c3'))).toBe('ran')
  expect(w.toasts).toEqual([`Winding down let the branch chore/readings start, for the cleanup Dan agreed to (${READINGS}).`])
})

test('a cleanup branch Dan agreed to is refused once nothing is uncommitted, since there is no cleanup left for it to carry (#1051)', withDeps, async ($, on) => {
  const { w, clock } = world(on, onMainDirty({ ask: 'Open it' }))
  await startWrote($ as never, clock)
  await command($ as never, 'winddown')
  await call($ as never, cleanupAsk('chore/readings'))
  w.o.dirty = []
  expect(await call($ as never, bash('git switch -c chore/readings', 'c2'))).toMatch(
    /^Blocked: winding down, so this did not start a new branch\. Dan agreed to chore\/readings to commit tests\/section-time-readings\.tsv, and nothing is uncommitted now\./,
  )
})

test('any answer but Open it records nothing, and the branch stays refused (#1051)', withDeps, async ($, on) => {
  const { w, clock } = world(on, onMainDirty({ ask: 'Do not' }))
  await startWrote($ as never, clock)
  await command($ as never, 'winddown')
  expect(await call($ as never, cleanupAsk('chore/readings'))).toBe('Dan did not agree to the branch chore/readings, so winding down still refuses it.')
  expect(await call($ as never, bash('git switch -c chore/readings', 'c2'))).toMatch(/did not start a new branch/)
  expect(w.toasts).toEqual([])
})

test('a cleanup branch is asked about only while winding down, and only for work that is uncommitted (#1051)', withDeps, async ($, on) => {
  const { w, clock } = world(on, onMainDirty())
  await startWrote($ as never, clock)
  expect(await call($ as never, cleanupAsk('chore/readings'))).toBe("Winding down is not on, so no branch needs Dan's answer: make it as usual. He was not asked.")
  await command($ as never, 'winddown')
  w.o.dirty = []
  expect(await call($ as never, cleanupAsk('chore/readings', 'k2'))).toBe('Nothing is uncommitted in /repo, so there is no cleanup for a branch to commit. Dan was not asked.')
  expect(await call($ as never, cleanupAsk('-bad', 'k3'))).toBe('"-bad" is not a branch name git takes, so Dan was not asked.')
  expect(w.asked).toEqual([])
})

test('while Dan is asleep neither branch question is asked: each is noted for his morning and nothing is recorded (#1051, #1074)', withDeps, async ($, on) => {
  const { w, clock } = world(on, onMainDirty({ ask: 'Open it' }))
  await startWrote($ as never, clock)
  await command($ as never, 'winddown')
  w.files[CURRENT] = asleepRecord()
  expect(await call($ as never, cleanupAsk('chore/readings'))).toBe(
    'Dan is asleep (sleep mode), so he was not asked and nothing was recorded: winding down still refuses the branch chore/readings. The question is noted for his morning.',
  )
  expect(await call($ as never, { tool: 'mcp__scope-modes__leave_branch', branch: 'main', recommend: 'Leave it as it is', reason: 'the reading is a job of its own', tool_use_id: 'b1' } as never)).toBe(
    'Dan is asleep (sleep mode), so he was not asked and nothing was recorded: winding down still waits on the branch main. The question is noted for his morning.',
  )
  expect(w.asked).toEqual([])
  expect(w.appended.map(a => JSON.parse(a.line) as { kind: string; questions: string[] })).toMatchObject([
    { kind: 'question', questions: ['Open the branch chore/readings to commit 1 file this session wrote, or not? Claude recommends "Open it": commit the monthly section time reading.'] },
    { kind: 'question', questions: ['Leave the branch main in o/r as it is, or clean it up? Claude recommends "Leave it as it is": the reading is a job of its own.'] },
  ])
  delete w.files[CURRENT]
  expect(await call($ as never, bash('git switch -c chore/readings', 'c2'))).toMatch(/did not start a new branch/)
})

// ---- Whose branch it is, and leaving one as it is (#1074) ----
// On 2026-10-11 winding down blocked every stop of a Slate session on fix/2210-corrected-number-wins,
// whose PR had merged a month before: the shared primary checkout simply sat on it. Dan answered
// "leave it as is" twice and nothing could record it. A branch is the session's own only once it
// created, committed to or pushed it; Dan's answer to leave_branch settles one left as it is.
const SLATE = 'fix/2210-corrected-number-wins'
const slatePr = { number: 2212, state: 'MERGED', url: 'https://github.com/o/r/pull/2212', headRefName: SLATE, closingIssuesReferences: [{ number: 2210 }] }
const onSlate = (extra: Opts = {}): Opts => ({ branch: SLATE, gh: { pr: slatePr, issues: { 2210: 'CLOSED' } }, verdict: { state: 'live', at: T0 }, worktrees: `worktree /repo\nbranch refs/heads/${SLATE}\n`, ...extra })

test('a branch the checkout already sat on, which this session never created, committed to or pushed, is not its to finish (#1074)', withDeps, async ($, on) => {
  const { w, clock } = world(on, onSlate())
  await start($ as never, clock)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toBeUndefined()
  expect(w.toasts).toEqual(['Wind down finished: safe to close this session.'])
  // Its PR is another session's, so GitHub was never asked about it.
  expect(w.runs.some(r => r[0] === 'gh')).toBe(false)
})

for (const [how, line] of [
  ['created', 'git checkout -b fix-700'],
  ['committed to', 'git commit -m wip'],
  ['pushed', 'git push -u origin fix-700'],
] as const)
  test(`a branch this session ${how} is its own to finish (#1074)`, withDeps, async ($, on) => {
    const { clock } = world(on, { branch: 'fix-700' })
    await start($ as never, clock)
    expect(await call($ as never, bash(line))).toBe('ran')
    await command($ as never, 'winddown')
    expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: there is no PR for fix-700 yet\./)
  })

test("an agent's commit, or one after a cd, names no branch of this session's checkout (#1074)", withDeps, async ($, on) => {
  const { clock } = world(on, { branch: 'fix-700' })
  await start($ as never, clock)
  await $.tool.call({ tool: 'Bash', command: 'git commit -m wip', tool_use_id: 'a1', agentId: 'ag1' } as never)
  await call($ as never, bash('cd ../other && git commit -m wip', 'c2'))
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toBeUndefined()
})

// #3398: the branch a commit lands on is the one checked out in the repository the command names.
// Until then the note read the last -C alone, so a commit into another repository named by
// --git-dir or GIT_DIR made the branch of the folder it was typed in the session's own to finish,
// and a commit through a chain of -C written in full named none.
const UNTOLD_BRANCH = (why: string) => `Scope modes could not note which branch this call made the session's own (${why}), so winding down may not finish it.`
for (const [line, why] of [
  ['git --git-dir=/other/.git commit -m wip', 'it names its repository apart from the folder it runs in (--git-dir or GIT_DIR)'],
  ['git --git-dir /other/.git --work-tree=/other commit -m wip', 'it names its repository apart from the folder it runs in (--git-dir or GIT_DIR)'],
  ['GIT_DIR=/other/.git git commit -m wip', 'it names its repository apart from the folder it runs in (--git-dir or GIT_DIR)'],
  ['export GIT_DIR=/other/.git; git commit -m wip', 'the call names GIT_DIR, GIT_WORK_TREE or GIT_COMMON_DIR somewhere other than as a setting on the git command itself'],
  ['GIT_DIR=/other/.git git push', 'it names its repository apart from the folder it runs in (--git-dir or GIT_DIR)'],
] as const)
  test(`a commit or push into a repository named apart names no branch of this session's checkout, and that is said: ${line} (#3398)`, withDeps, async ($, on) => {
    const { w, clock } = world(on, { branch: 'fix-700' })
    await start($ as never, clock)
    expect(await call($ as never, bash(line))).toBe('ran')
    expect(w.toasts).toEqual([UNTOLD_BRANCH(why)])
    await command($ as never, 'winddown')
    expect((await stop($ as never)).block).toBeUndefined()
  })

// #3398 lessons review: each commit, and each push naming no branch, is placed by its own reading.
// Until then the first git command in the call that named a place answered for all of them, so a
// read of another folder in front of a commit decided whose branch the commit was of.
for (const line of ['git -C /repo log -1 && git --git-dir=/other/.git commit -m wip', 'git -C /repo status; GIT_DIR=/other/.git git push'])
  test(`a commit or push into a repository named apart, behind a git command naming this checkout, still names no branch of it, and that is said: ${line} (#3398 lessons review)`, withDeps, async ($, on) => {
    const { w, clock } = world(on, { branch: 'fix-700' })
    await start($ as never, clock)
    expect(await call($ as never, bash(line))).toBe('ran')
    expect(w.toasts).toEqual([UNTOLD_BRANCH('it names its repository apart from the folder it runs in (--git-dir or GIT_DIR)')])
    await command($ as never, 'winddown')
    expect((await stop($ as never)).block).toBeUndefined()
  })

for (const line of ['git -C tests status && git commit -m wip', 'git -C "$W" log -1; git commit -m wip', 'git --git-dir=/other/.git log -1 && git -C /repo commit -m wip'])
  test(`a commit in this checkout, behind a git command naming another place, is of the branch checked out here: ${line} (#3398 lessons review)`, withDeps, async ($, on) => {
    const { w, clock } = world(on, { branch: 'fix-700' })
    await start($ as never, clock)
    expect(await call($ as never, bash(line))).toBe('ran')
    expect(w.toasts).toEqual([])
    await command($ as never, 'winddown')
    expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: there is no PR for fix-700 yet\./)
  })

// The note runs after every call that may commit, push or start a branch, so a mod-kit that cannot
// say which repository a git command names fails it on each of them, the same way each time: said
// once, as a skew is (#1281).
test('a mod-kit loaded before it said which repository a command names costs every branch note, and that is said once, never on every call that commits or pushes (#3398 lessons review)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { branch: 'fix-700', oldGitReader: true })
  await start($ as never, clock)
  await call($ as never, bash('git commit -m wip', 'g1'))
  await call($ as never, bash('git commit -m more', 'g2'))
  await call($ as never, bash('git push', 'g3'))
  const said = w.toasts.filter(t => t.includes('could not note which branch'))
  expect(said.length).toBe(1)
  expect(said[0]).toContain('the mod-kit loaded in this session does not say which repository a git command names')
  expect(said[0]).toContain('Until then no call that commits, pushes or starts a branch has its branch noted')
})

// The review of #3532: the session's folder is read only for a commit or a push naming no branch
// that also names no folder of its own, as it was before #3398. From #3398 until that review the
// note read it on every call it ran for with no cd before it, so a folder that could not be read
// cost the note of a branch the call names itself, or commits to in a folder written in full, and
// said so on each such call.
for (const line of ['git checkout -b fix-700', 'git push -u origin fix-700', 'git -C /repo commit -m wip', 'git -C /repo push'])
  test(`a branch told without the session's folder is noted when that folder cannot be read: ${line} (the review of #3532)`, withDeps, async ($, on) => {
    const { w, clock } = world(on, { branch: 'fix-700' })
    await start($ as never, clock)
    w.o.cwdThrows = true
    expect(await call($ as never, bash(line))).toBe('ran')
    expect(w.toasts.filter(t => t.includes('could not note which branch'))).toEqual([])
    w.o.cwdThrows = false
    await command($ as never, 'winddown')
    expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: there is no PR for fix-700 yet\./)
  })

for (const line of ['git commit -m wip', 'git push'])
  test(`a commit or push naming no folder is of the branch checked out in the session's, so a folder that cannot be read is said: ${line} (the review of #3532)`, withDeps, async ($, on) => {
    const { w, clock } = world(on, { branch: 'fix-700' })
    await start($ as never, clock)
    w.o.cwdThrows = true
    expect(await call($ as never, bash(line))).toBe('ran')
    const said = w.toasts.filter(t => t.includes('could not note which branch'))
    expect(said.length).toBe(1)
    // The reason is whatever the read threw, as the engine passes it on.
    expect(said[0]).toContain('session.cwd')
    w.o.cwdThrows = false
    await command($ as never, 'winddown')
    expect((await stop($ as never)).block).toBeUndefined()
  })

for (const line of ['git -C / -C repo commit -m wip', 'git -C /repo -C "" commit -m wip', 'git -C / -C repo push'])
  test(`a commit through more than one -C written in full is of the branch checked out where they lead: ${line} (#3398)`, withDeps, async ($, on) => {
    const { w, clock } = world(on, { branch: 'fix-700' })
    await start($ as never, clock)
    expect(await call($ as never, bash(line))).toBe('ran')
    expect(w.toasts).toEqual([])
    await command($ as never, 'winddown')
    expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: there is no PR for fix-700 yet\./)
  })

for (const [line, noted] of [
  ['git -C /repo commit -m wip', true],
  ['git --work-tree=/elsewhere commit -m wip', true],
  ['git -C repo commit -m wip', false],
  ['git -C "$W" -C repo commit -m wip', false],
  ['git -C a -C b commit -m wip', false],
] as const)
  test(`the control: ${line} ${noted ? 'is noted as before' : 'names no folder written in full, so no branch, as before'} (#3398)`, withDeps, async ($, on) => {
    const { w, clock } = world(on, { branch: 'fix-700' })
    await start($ as never, clock)
    expect(await call($ as never, bash(line))).toBe('ran')
    expect(w.toasts).toEqual([])
    await command($ as never, 'winddown')
    expect(/there is no PR for fix-700 yet/.test((await stop($ as never)).block ?? '')).toBe(noted)
  })

test("uncommitted work this session wrote in the checkout of a branch that is not the session's still counts, and Dan's answer to leave it settles it until another file changes (#1074, #1108)", withDeps, async ($, on) => {
  const { w, clock } = world(on, onSlate({ dirty: ['/repo'], dirtyFiles: ['notes.md'], ask: 'Leave it as it is' }))
  await start($ as never, clock)
  await call($ as never, edit('/repo/notes.md', 'w1'))
  expect(w.tools).toContain('leave_branch')
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: there are uncommitted changes \(notes\.md\)/)
  const r = await call($ as never, { tool: 'mcp__scope-modes__leave_branch', branch: SLATE, recommend: 'Leave it as it is', reason: "another session's work", tool_use_id: 'b1' } as never)
  expect(w.asked).toEqual([
    [
      `Leave the branch ${SLATE} in o/r as it is, or clean it up?`,
      'Read just now, from this Mac and GitHub:',
      "- On this Mac: the branch is here, checked out in the repository's main folder, /repo.",
      '- Not committed: 1 file (notes.md).',
      '- Not pushed: nothing, GitHub has every commit.',
      '- Pull request: #2212, merged.',
      'Claude recommends "Leave it as it is": another session\'s work.',
      // The branch is not the session's, so nothing has Claude delete it on GitHub: the answer may say no more than "may".
      'Leave it as it is: the branch stays on this Mac, with the main folder on it. Claude may still delete the branch on GitHub, as pull request #2212 is merged. This answer also covers notes.md, and no other file: winding down does not wait for it to be committed.',
      'Clean it up: Claude moves the main folder to another branch, then deletes this branch on this Mac. The branch on GitHub is deleted too. Pull request #2212 is merged, so its work is kept.',
    ].join('\n'),
  ])
  expect(w.askedOptions).toEqual([['Leave it as it is (Recommended)', 'Clean it up']])
  expect(r).toBe(`Dan chose to leave the branch ${SLATE} in o/r as it is: winding down counts it settled, with notes.md uncommitted.`)
  expect((await stop($ as never)).block).toBeUndefined()
  expect(w.toasts).toEqual([`Wind down finished: safe to close this session. Left as it is by your choice: the branch ${SLATE} in o/r (another session's work).`])
})

test("Dan's answer to leave the session's own merged branch as it is settles the branch here and its worktree, never a new uncommitted file (#1074)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...cleaned, branchHere: true, verdict: { state: 'live', at: T0 }, worktrees: 'worktree /repo\nbranch refs/heads/scope-modes-616\n', ask: 'Leave it as it is' })
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: the branch scope-modes-616 still exists here; a worktree is still on scope-modes-616\./)
  await call($ as never, { tool: 'mcp__scope-modes__leave_branch', branch: 'scope-modes-616', recommend: 'Leave it as it is', reason: 'another session stands on it', tool_use_id: 'b1' } as never)
  expect(w.asked).toEqual([
    [
      'Leave the branch scope-modes-616 in o/r as it is, or clean it up?',
      'Read just now, from this Mac and GitHub:',
      "- On this Mac: the branch is here, checked out in the repository's main folder, /repo.",
      '- Not committed: nothing.',
      '- Not pushed: not compared, as the branch is no longer on GitHub (pull request #12 is merged).',
      '- Pull request: #12, merged.',
      'Claude recommends "Leave it as it is": another session stands on it.',
      'Leave it as it is: the branch stays on this Mac, with the main folder on it.',
      'Clean it up: Claude moves the main folder to another branch, then deletes this branch on this Mac. Pull request #12 is merged, so its work is kept.',
    ].join('\n'),
  ])
  expect((await stop($ as never)).block).toBeUndefined()
  // Clean it up withdraws it.
  w.o.ask = 'Clean it up'
  await command($ as never, 'winddown')
  await call($ as never, { tool: 'mcp__scope-modes__leave_branch', branch: 'scope-modes-616', recommend: 'Leave it as it is', reason: 'another session stands on it', tool_use_id: 'b2' } as never)
  expect((await stop($ as never)).block).toMatch(/the branch scope-modes-616 still exists here/)
})

// ---- A branch with no PR of its own that is gone, left, or pushed into another's PR (#2533) ----
// On 2026-11-09 a session made a local branch only to push one commit into another branch's open PR
// (git worktree add <path> origin/<pr-branch> -b <local>, then git push origin HEAD:<pr-branch>). That
// PR merged and deployed, the local branch was deleted and never existed on GitHub, and winding down
// went on saying there was no PR for it, Dan's answer to leave_branch included.
const prBranchPr = (state: string) => ({ number: 40, state, url: 'https://github.com/o/r/pull/40', headRefName: 'fix-pr', headRefOid: 'abc4040', closingIssuesReferences: [] })
const pushedIntoPr = async ($: $T) => {
  expect(await call($, bash('git worktree add ../wt origin/fix-pr -b fix-local', 'w1'))).toBe('ran')
  expect(await call($, bash('git push origin HEAD:fix-pr', 'p1'))).toBe('ran')
}

test("a branch pushed into another branch's PR is finished by that PR: held while it is open, finished once merged and live (#2533)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { branch: 'fix-local', gh: { pr: prBranchPr('OPEN'), issues: {} }, branchHere: false, branchOnGitHub: false, verdict: { state: 'live', at: T0 } })
  await start($ as never, clock)
  await pushedIntoPr($ as never)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: PR #40 is not merged yet\./)
  w.o.gh = { pr: prBranchPr('MERGED'), issues: {} }
  await clock.advance(11 * MIN)
  expect((await stop($ as never)).block).toBeUndefined()
  expect(w.toasts).toEqual(['Wind down finished: safe to close this session.'])
})

for (const pusher of ['push', 'send-pack'])
  test(`a branch pushed into another branch's PR by git ${pusher} is noted as pushed into it (#5481)`, withDeps, async ($, on) => {
    const { clock } = world(on, { branch: 'fix-local', gh: { pr: prBranchPr('OPEN'), issues: {} }, branchHere: false, branchOnGitHub: false, verdict: { state: 'live', at: T0 } })
    await start($ as never, clock)
    expect(await call($ as never, bash('git worktree add ../wt origin/fix-pr -b fix-local', 'w1'))).toBe('ran')
    expect(await call($ as never, bash(`git ${pusher} origin HEAD:fix-pr`, 'p1'))).toBe('ran')
    await command($ as never, 'winddown')
    expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: PR #40 is not merged yet\./)
  })

test('the local branch pushed into another PR still holds while it exists here, after that PR merged (#2533)', withDeps, async ($, on) => {
  const { clock } = world(on, { branch: 'fix-local', gh: { pr: prBranchPr('MERGED'), issues: {} }, branchOnGitHub: false, verdict: { state: 'live', at: T0 } })
  await start($ as never, clock)
  await pushedIntoPr($ as never)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/the branch fix-local still exists here/)
})

test('a branch of the session with no PR, gone both here and from GitHub, has nothing left to finish (#2533)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { branch: 'fix-700', branchHere: false, branchOnGitHub: false })
  await start($ as never, clock)
  expect(await call($ as never, bash('git commit -m wip'))).toBe('ran')
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toBeUndefined()
  expect(w.toasts).toEqual(['Wind down finished: safe to close this session.'])
})

for (const [where, opts] of [
  ['still here', { branchHere: true, branchOnGitHub: false }],
  ['gone here but still on GitHub', { branchHere: false, branchOnGitHub: true }],
] as const)
  test(`a branch of the session with no PR that is ${where} still holds winding down (#2533)`, withDeps, async ($, on) => {
    const { clock } = world(on, { branch: 'fix-700', ...opts })
    await start($ as never, clock)
    expect(await call($ as never, bash('git commit -m wip'))).toBe('ran')
    await command($ as never, 'winddown')
    expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: there is no PR for fix-700 yet\./)
  })

test("Dan's answer to leave a branch with no PR as it is settles the question of its PR (#2533)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { branch: 'fix-700', ask: 'Leave it as it is' })
  await start($ as never, clock)
  expect(await call($ as never, bash('git commit -m wip'))).toBe('ran')
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/there is no PR for fix-700 yet/)
  await call($ as never, { tool: 'mcp__scope-modes__leave_branch', branch: 'fix-700', recommend: 'Leave it as it is', reason: 'its commit shipped in PR #40', tool_use_id: 'b1' } as never)
  expect((await stop($ as never)).block).toBeUndefined()
  expect(w.toasts).toEqual(['Wind down finished: safe to close this session. Left as it is by your choice: the branch fix-700 in o/r (its commit shipped in PR #40).'])
})

// ---- Whose uncommitted files they are (#1108) ----
// In a shared primary checkout, another session's untracked files blocked every stop of this one
// until Dan answered leave_branch. Only what this session or its agents wrote is its unfinished work:
// a file it cannot attribute never blocks, and is said once, when winding down finishes.
test("another session's uncommitted files in a shared checkout never block winding down, and are said once when it finishes (#1108)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { branch: 'main', dirty: ['/repo'], dirtyFiles: ['other/plan.md', 'scratch.txt'] })
  await start($ as never, clock)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toBeUndefined()
  expect(w.toasts).toEqual(['Wind down finished: safe to close this session. Left uncommitted, since this session did not write them: other/plan.md, scratch.txt.'])
})

for (const [how, wrote] of [
  ['an Edit', edit('/repo/app.ts', 'w1')],
  ['a Write', { tool: 'Write', file_path: '/repo/app.ts', content: 'x', tool_use_id: 'w1' } as never],
  ['a shell redirect', bash('echo x > app.ts', 'w1')],
  ["an agent's Edit", { tool: 'Edit', file_path: '/repo/app.ts', old_string: 'a', new_string: 'b', tool_use_id: 'w1', agentId: 'ag1' } as never],
] as const)
  test(`a file this session wrote by ${how} is its own unfinished work, while another session's beside it is not (#1108)`, withDeps, async ($, on) => {
    const { clock } = world(on, { branch: 'main', dirty: ['/repo'], dirtyFiles: ['app.ts', 'other/plan.md'] })
    await start($ as never, clock)
    expect(await call($ as never, wrote)).toBe('ran')
    await command($ as never, 'winddown')
    const block = (await stop($ as never)).block ?? ''
    expect(block).toMatch(/^Winding down is not finished: there are uncommitted changes \(app\.ts\): /)
    expect(block).not.toContain('other/plan.md')
  })

test("a file this session wrote by a Monitor command is its own unfinished work, as one a Bash command wrote is (#5881)", withDeps, async ($, on) => {
  const { clock } = world(on, { branch: 'main', dirty: ['/repo'], dirtyFiles: ['app.ts', 'other/plan.md'] })
  await start($ as never, clock)
  await call($ as never, { tool: 'Monitor', command: 'echo x > app.ts', description: 'x', timeout_ms: 1000, persistent: false, tool_use_id: 'w1' } as never)
  await command($ as never, 'winddown')
  const block = (await stop($ as never)).block ?? ''
  expect(block).toMatch(/^Winding down is not finished: there are uncommitted changes \(app\.ts\): /)
  expect(block).not.toContain('other/plan.md')
})

// #1123: a file git itself changed was never attributed, so the work was left uncommitted and the
// finish toast named it as another session's.
const PATCH = 'diff --git a/app.ts b/app.ts\n--- a/app.ts\n+++ b/app.ts\n@@ -1 +1 @@\n-a\n+b\n'
for (const [how, line, extra] of [
  ['git mv', 'git mv old.ts app.ts', {}],
  ['git rm', 'git rm --cached app.ts', {}],
  ['a checkout of a path', 'git checkout main -- app.ts', {}],
  ['git restore', 'git restore -s main app.ts', {}],
  ['a patch git applies', 'git apply /tmp/fix.patch', { files: { '/tmp/fix.patch': PATCH } }],
  ['a stash git pops', 'git stash pop', { stash: ['app.ts'] }],
] as [string, string, Opts][])
  test(`a file this session changed by ${how} is its own unfinished work, while another session's beside it is not (#1123)`, withDeps, async ($, on) => {
    const { clock } = world(on, { branch: 'main', dirty: ['/repo'], dirtyFiles: ['app.ts', 'other/plan.md'], ...extra })
    await start($ as never, clock)
    expect(await call($ as never, bash(line, 'g1'))).toBe('ran')
    await command($ as never, 'winddown')
    const block = (await stop($ as never)).block ?? ''
    expect(block).toMatch(/^Winding down is not finished: there are uncommitted changes \(app\.ts\): /)
    expect(block).not.toContain('other/plan.md')
  })

// #1765: a patch git applies from a device (/dev/stdin, /dev/fd/0) or a fifo is never opened to find
// the files it changes: a read of one waits for ever, so the call's result never came back. The call
// is raced against any such read, so one attempted fails at once rather than at the hang ceiling.
// Its files cannot be told, as a missing patch's cannot, and the file the call wrote by a redirect is
// still the session's.
for (const source of ['/dev/stdin', '/dev/fd/0', '/tmp/fix.fifo'])
  test(`a patch git applies from ${source} is never opened, and the call settles (#1765)`, withDeps, async ($, on) => {
    const { w, clock, readAttempted } = world(on, { branch: 'main', dirty: ['/repo'], dirtyFiles: ['app.ts'], fifos: ['/tmp/fix.fifo'] })
    await start($ as never, clock)
    const r = await Promise.race([awaitAtEnd(call($ as never, bash(`echo x > app.ts && git apply ${source} <<'EOF'\n${PATCH}EOF`, 'g1'))), readAttempted])
    expect(r).toBe('ran')
    expect(w.devicesOpened).toEqual([])
    expect(w.toasts.filter(t => t.includes('the patch this call applied'))).toEqual([])
    await command($ as never, 'winddown')
    expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: there are uncommitted changes \(app\.ts\): /)
  })

test("a patch that cannot be read is said, and the files the same call wrote by other routes are still the session's (#1123 lessons review)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { branch: 'main', dirty: ['/repo'], dirtyFiles: ['app.ts'], files: { '/tmp/fix.patch': PATCH }, unreadableFiles: ['/tmp/fix.patch'] })
  await start($ as never, clock)
  expect(await call($ as never, bash('echo x > app.ts && git apply /tmp/fix.patch', 'g1'))).toBe('ran')
  const said = w.toasts.filter(t => t.includes('the patch this call applied'))
  expect(said.length).toBe(1)
  expect(said[0]).toMatch(/^Scope modes could not tell which files the patch this call applied changed \(the file could not be read: permission denied \(\/tmp\/fix\.patch\)\), so winding down may not count them as this session's\. Later failures go to the debug log\.$/)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: there are uncommitted changes \(app\.ts\): /)
})

test('a checkout the patch applies in that cannot be found is said with that cause, not as a patch that could not be read (#1123 lessons review)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { branch: 'main', dirty: ['/repo'], dirtyFiles: ['app.ts'], files: { '/tmp/fix.patch': PATCH }, workingTreeFails: 'the disk cannot read /repo' })
  await start($ as never, clock)
  await call($ as never, bash('git apply /tmp/fix.patch', 'g1'))
  const said = w.toasts.filter(t => t.includes('the patch this call applied'))
  expect(said.length).toBe(1)
  expect(said[0]).toContain('the disk cannot read /repo')
  expect(said[0]).not.toContain('EACCES')
})

test('a stash that cannot be read is said once, and the pop still runs (#1123)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { branch: 'main', dirty: ['/repo'], dirtyFiles: ['app.ts'], stash: { fails: 'fatal: not a git repository' } })
  await start($ as never, clock)
  expect(await call($ as never, bash('git stash pop', 'g1'))).toBe('ran')
  expect(await call($ as never, bash('git stash apply', 'g2'))).toBe('ran')
  expect(w.toasts.filter(t => t.includes('could not read which files the stash'))).toEqual([
    "Scope modes could not read which files the stash this call takes holds (fatal: not a git repository), so winding down may not count them as this session's. Later failures go to the debug log.",
  ])
})

// #3398: a stash and a patch belong to the checkout of the repository the command names. Until then
// each was read in the checkout of the last -C alone, else the session's, so a stash popped in
// another repository named by --git-dir was read from the session's own stash (a stranger's files
// counted as this session's), and one reached through a chain of -C was read in the wrong folder.
for (const [how, line, extra] of [
  ['a stash popped in a repository named by its options', 'git --git-dir=/other/.git --work-tree=/other stash pop', { stash: ['app.ts'] }],
  ['a stash popped in a repository named by GIT_DIR', 'GIT_DIR=/other/.git GIT_WORK_TREE=/other git stash pop', { stash: ['app.ts'] }],
  ['a stash popped with a working folder named apart', 'git --work-tree=/other stash apply', { stash: ['app.ts'] }],
  ['a stash popped after GIT_DIR is exported', 'export GIT_DIR=/other/.git; git stash pop', { stash: ['app.ts'] }],
  ['a patch applied in a repository named by its options', 'git --git-dir=/other/.git --work-tree=/other apply /tmp/fix.patch', { files: { '/tmp/fix.patch': PATCH } }],
  ['a patch applied after GIT_WORK_TREE is exported', 'export GIT_WORK_TREE=/other; git apply /tmp/fix.patch', { files: { '/tmp/fix.patch': PATCH } }],
] as [string, string, Opts][])
  test(`${how} gives this session's checkout no file: its files land where only git can say (#3398)`, withDeps, async ($, on) => {
    const { w, clock } = world(on, { branch: 'main', dirty: ['/repo'], dirtyFiles: ['app.ts'], ...extra })
    await start($ as never, clock)
    expect(await call($ as never, bash(line, 'g1'))).toBe('ran')
    // The session's own stash is never read for a command that names another repository.
    expect(w.runs.filter(r => r.includes('stash') && r.includes('show'))).toEqual([])
    await command($ as never, 'winddown')
    expect((await stop($ as never)).block ?? '').not.toContain('app.ts')
  })

// The review of #3532: each of those dropped with no word, so winding down stopped counting files
// that may be this session's and nobody was told. Each is said as the branch note beside them says
// its own: one line a call, with what names the repository or the working folder apart.
const APART = {
  repository: 'it names its repository apart from the folder it runs in (--git-dir or GIT_DIR)',
  workingFolder: 'it names its working folder apart from the folder it runs in (--work-tree or GIT_WORK_TREE)',
  elsewhere: 'the call names GIT_DIR, GIT_WORK_TREE or GIT_COMMON_DIR somewhere other than as a setting on the git command itself',
}
const stashUntold = (why: string) => `Scope modes could not tell which files the stash this call takes holds (${why}), so winding down may not count them as this session's.`
const patchUntold = (why: string) => `Scope modes could not tell which files the patch this call applied changed (${why}), so winding down may not count them as this session's.`
const notCounted = (w: { toasts: string[] }) => w.toasts.filter(t => t.includes('so winding down may not count them'))
for (const [how, line, extra, said] of [
  ['a stash popped in a repository named by its options', 'git --git-dir=/other/.git --work-tree=/other stash pop', { stash: ['app.ts'] }, stashUntold(APART.repository)],
  ['a stash popped in a repository named by GIT_DIR', 'GIT_DIR=/other/.git GIT_WORK_TREE=/other git stash pop', { stash: ['app.ts'] }, stashUntold(APART.repository)],
  ['a stash popped with a working folder named apart', 'git --work-tree=/other stash apply', { stash: ['app.ts'] }, stashUntold(APART.workingFolder)],
  ['a stash popped after GIT_DIR is exported', 'export GIT_DIR=/other/.git; git stash pop', { stash: ['app.ts'] }, stashUntold(APART.elsewhere)],
  ['a patch applied in a repository named by its options', 'git --git-dir=/other/.git --work-tree=/other apply /tmp/fix.patch', { files: { '/tmp/fix.patch': PATCH } }, patchUntold(APART.repository)],
  ['a patch applied in a repository named by GIT_DIR', 'GIT_DIR=/other/.git git apply /tmp/fix.patch', { files: { '/tmp/fix.patch': PATCH } }, patchUntold(APART.repository)],
  ['a patch applied with a working folder named by GIT_WORK_TREE', 'GIT_WORK_TREE=/other git apply /tmp/fix.patch', { files: { '/tmp/fix.patch': PATCH } }, patchUntold(APART.workingFolder)],
  ['a patch applied after GIT_WORK_TREE is exported', 'export GIT_WORK_TREE=/other; git apply /tmp/fix.patch', { files: { '/tmp/fix.patch': PATCH } }, patchUntold(APART.elsewhere)],
] as [string, string, Opts, string][])
  test(`${how} says in one line that its files are not counted, with what names it apart (#3532 review)`, withDeps, async ($, on) => {
    const { w, clock } = world(on, { branch: 'main', dirty: ['/repo'], dirtyFiles: ['app.ts'], ...extra })
    await start($ as never, clock)
    expect(await call($ as never, bash(line, 'g1'))).toBe('ran')
    expect(notCounted(w)).toEqual([said])
  })

test('two stashes taken in one call, each named apart, are said in one line, and a later call says its own again (#3532 review)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { branch: 'main', dirty: ['/repo'], dirtyFiles: ['app.ts'], stash: ['app.ts'] })
  await start($ as never, clock)
  expect(await call($ as never, bash('git --git-dir=/other/.git stash pop; git --work-tree=/third stash apply', 'g1'))).toBe('ran')
  expect(notCounted(w)).toEqual([stashUntold(APART.repository)])
  expect(await call($ as never, bash('git --work-tree=/third stash apply', 'g2'))).toBe('ran')
  expect(notCounted(w)).toEqual([stashUntold(APART.repository), stashUntold(APART.workingFolder)])
})

test('two patches applied in one call, each named apart, are said in one line, and a later call says its own again (#3532 review)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { branch: 'main', dirty: ['/repo'], dirtyFiles: ['app.ts'], files: { '/tmp/fix.patch': PATCH } })
  await start($ as never, clock)
  expect(await call($ as never, bash('git --git-dir=/other/.git apply /tmp/fix.patch; git --work-tree=/third apply /tmp/fix.patch', 'g1'))).toBe('ran')
  expect(notCounted(w)).toEqual([patchUntold(APART.repository)])
  expect(await call($ as never, bash('git --work-tree=/third apply /tmp/fix.patch', 'g2'))).toBe('ran')
  expect(notCounted(w)).toEqual([patchUntold(APART.repository), patchUntold(APART.workingFolder)])
})

// The controls: a stash or a patch in this session's checkout is counted and nothing is said, and
// one whose folder the shell fills in names no checkout without a word, as it always did.
for (const [line, extra] of [
  ['git stash pop', { stash: ['app.ts'] }],
  ['git -C /repo stash pop', { stash: ['app.ts'] }],
  ['git -C "$W" stash pop', { stash: ['app.ts'] }],
  ['git apply /tmp/fix.patch', { files: { '/tmp/fix.patch': PATCH } }],
  ['git -C "$W" apply /tmp/fix.patch', { files: { '/tmp/fix.patch': PATCH } }],
] as [string, Opts][])
  test(`the control: ${line} names no repository apart, so nothing is said of it (#3532 review)`, withDeps, async ($, on) => {
    const { w, clock } = world(on, { branch: 'main', dirty: ['/repo'], dirtyFiles: ['app.ts'], ...extra })
    await start($ as never, clock)
    expect(await call($ as never, bash(line, 'g1'))).toBe('ran')
    expect(notCounted(w)).toEqual([])
  })

// The review of #3532: whether a call names a git variable is asked of one reading everywhere. The
// patch note asked it of the reader's commands without their git reading, so a commit message
// quoting `GIT_DIR=` beside a patch was plain data to every rule but this note.
test("a patch applied behind a commit whose message quotes a setting is still read in this session's checkout (#3532 review)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { branch: 'main', dirty: ['/repo'], dirtyFiles: ['app.ts'], files: { '/tmp/fix.patch': PATCH } })
  await start($ as never, clock)
  expect(await call($ as never, bash('git commit -m "read GIT_DIR=/other/.git as git does" && git apply /tmp/fix.patch', 'g1'))).toBe('ran')
  expect(w.toasts.filter(t => t.includes('the patch this call applied'))).toEqual([])
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block ?? '').toContain('app.ts')
})

test('a patch read with a mod-kit loaded before it said which repository a command names is never placed in the session checkout: that is said (#3398 lessons review)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { branch: 'main', dirty: ['/repo'], dirtyFiles: ['app.ts'], files: { '/tmp/fix.patch': PATCH }, oldGitReader: true })
  await start($ as never, clock)
  expect(await call($ as never, bash('git --git-dir=/other/.git --work-tree=/other apply /tmp/fix.patch', 'g1'))).toBe('ran')
  const said = w.toasts.filter(t => t.includes('the patch this call applied'))
  expect(said.length).toBe(1)
  expect(said[0]).toContain('the mod-kit loaded in this session does not say which repository a git command names')
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block ?? '').not.toContain('app.ts')
})

for (const [how, line, extra] of [
  ['a stash popped', 'git -C / -C repo stash pop', { stash: ['app.ts'] }],
  ['a patch applied', 'git -C / -C repo apply /tmp/fix.patch', { files: { '/tmp/fix.patch': PATCH } }],
] as [string, string, Opts][])
  test(`${how} through more than one -C is read in the checkout they lead to (#3398)`, withDeps, async ($, on) => {
    const { clock } = world(on, { branch: 'main', dirty: ['/repo'], dirtyFiles: ['app.ts', 'other/plan.md'], ...extra })
    await start($ as never, clock)
    expect(await call($ as never, bash(line, 'g1'))).toBe('ran')
    await command($ as never, 'winddown')
    const block = (await stop($ as never)).block ?? ''
    expect(block).toMatch(/^Winding down is not finished: there are uncommitted changes \(app\.ts\): /)
    expect(block).not.toContain('other/plan.md')
  })

for (const line of ['git -C /repo stash pop', 'git -C "$W" stash pop', 'git -C "$A" -C repo stash pop'])
  test(`the control: ${line} is read ${line.includes('$') ? 'nowhere, as a folder the shell fills in always was' : 'in the checkout it names, as before'} (#3398)`, withDeps, async ($, on) => {
    const { clock } = world(on, { branch: 'main', dirty: ['/repo'], dirtyFiles: ['app.ts'], stash: ['app.ts'] })
    await start($ as never, clock)
    expect(await call($ as never, bash(line, 'g1'))).toBe('ran')
    await command($ as never, 'winddown')
    expect(((await stop($ as never)).block ?? '').includes('app.ts')).toBe(!line.includes('$'))
  })

test("two calls finishing at once, the session's and an agent's, each keep the files they wrote (lessons review of #1108)", withDeps, async ($, on) => {
  const { clock } = world(on, { branch: 'main', dirty: ['/repo'], dirtyFiles: ['a.ts', 'b.ts', 'c.ts'] })
  await start($ as never, clock)
  await Promise.all([
    call($ as never, bash('echo x > a.ts', 'w1')),
    $.tool.call({ tool: 'Bash', command: 'echo y > b.ts', tool_use_id: 'w2', agentId: 'ag1' } as never),
    call($ as never, bash('echo z > c.ts', 'w3')),
  ])
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: there are uncommitted changes \(a\.ts, b\.ts, c\.ts\): /)
})

// #3418: the list of files a session wrote was read whole and written whole after every call that
// named a new path, so a long session paid for its whole list on every call: 10,547 paths (1.5 MB
// as JSON) measured on 2026-11-21, most naming nothing on disk. The paths of that list moved through
// $.state in one call, read and written, counted rather than timed (L290).
const listMoved = (on: On) => {
  const m = { read: 0, written: 0, reset: () => void Object.assign(m, { read: 0, written: 0 }) }
  const count = (v: unknown) => (Array.isArray(v) ? v.length : 0)
  on('state.get', async ($, e, next) => {
    const r = (await next(e)) as { value?: { value?: unknown } }
    if ((e as { key: string }).key.startsWith('written')) m.read += count(r?.value?.value)
    return r as never
  })
  on('state.set', async ($, e, next) => {
    const { key, value } = e as { key: string; value: unknown }
    if (key.startsWith('written')) m.written += count(value)
    return next(e)
  })
  return m
}
// A path handed to a program and never written, as most of the measured list's were.
const gonePath = (i: number, j: number) => `gone/run-${i}/a-path-handed-to-a-program-that-never-wrote-it-and-names-nothing-on-disk-${j}.json`
const seedGone = async ($: $T, runs: number) => {
  for (let i = 0; i < runs; i++) {
    const words = Array.from({ length: 250 }, (_, j) => gonePath(i, j)).join(' ')
    expect(await call($, bash(`rm -f ${words}`, `seed${i}`))).toBe('ran')
  }
}

test('a call that writes a new file moves a bounded part of the list of files the session wrote, not all 10,500 of them (#3418)', withDeps, async ($, on) => {
  const { clock } = world(on, { branch: 'main', dirty: ['/repo'], dirtyFiles: ['app.ts', gonePath(0, 0), 'other/plan.md'] })
  const moved = listMoved(on)
  await start($ as never, clock)
  await seedGone($ as never, 42)
  // Each side of the counter sees the list: every one of the 10,500 paths was written through it at
  // least once, and parts of it read back, so the bounds below are never met by a counter that
  // counts nothing (lessons review of 4b789d8).
  expect(moved.written).toBeGreaterThanOrEqual(10_500)
  expect(moved.read).toBeGreaterThan(0)
  moved.reset()
  expect(await call($ as never, bash('echo x > app.ts', 'w1'))).toBe('ran')
  // At most two parts of the list and the call's own path, whatever the list's length: 10,500 paths
  // and more were moved here before. The call's own new path was written, and its part read.
  expect(moved.written).toBeGreaterThan(0)
  expect(moved.read).toBeGreaterThan(0)
  expect(moved.read + moved.written).toBeLessThanOrEqual(520)
  moved.reset()
  expect(await call($ as never, edit('/repo/app.ts', 'w2'))).toBe('ran')
  expect(moved.read + moved.written).toBeLessThanOrEqual(520)
  // Nothing is lost by it: the first path noted, a removal git still names, is the session's, as is
  // the newest, and another session's file is not.
  await command($ as never, 'winddown')
  const block = (await stop($ as never)).block ?? ''
  expect(block).toMatch(/^Winding down is not finished: there are uncommitted changes \(app\.ts, gone\/run-0\/[^)]*-0\.json\): /)
  expect(block).not.toContain('other/plan.md')
})

test('a list of written files kept whole before #3418, as a session running when this ships holds it, still counts, beside what is noted after (#3418)', withDeps, async ($, on) => {
  const { clock } = world(on, { branch: 'main', dirty: ['/repo'], dirtyFiles: ['before.ts', 'after.ts', 'other/plan.md'] })
  reloadedWith(on, { written: ['/repo/before.ts'] })
  await start($ as never, clock)
  expect(await call($ as never, bash('echo x > after.ts', 'w1'))).toBe('ran')
  await command($ as never, 'winddown')
  const block = (await stop($ as never)).block ?? ''
  expect(block).toMatch(/^Winding down is not finished: there are uncommitted changes \(before\.ts, after\.ts\): /)
  expect(block).not.toContain('other/plan.md')
})

test('a new session starts with none of the files the last one wrote, however many parts its list took (#3418)', withDeps, async ($, on) => {
  const { clock } = world(on, { branch: 'main', dirty: ['/repo'], dirtyFiles: ['app.ts', gonePath(0, 0)] })
  await start($ as never, clock)
  await seedGone($ as never, 3)
  expect(await call($ as never, bash('echo x > app.ts', 'w1'))).toBe('ran')
  await $.session.end({ sessionId: 's1', reason: 'clear' } as never)
  await start($ as never, clock)
  expect(await call($ as never, bash('echo y > later.ts', 'w2'))).toBe('ran')
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toBeUndefined()
})

test('a call refused beneath the mod wrote nothing, so its file is not the session\'s (#1108)', withDeps, async ($, on) => {
  const { clock } = world(on, { branch: 'main', dirty: ['/repo'], dirtyFiles: ['app.ts'], refusedBeneath: 'app.ts' })
  await start($ as never, clock)
  expect(await call($ as never, edit('/repo/app.ts'))).toBe('refused beneath')
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toBeUndefined()
})

test("the cleanup branch question names only this session's files, and another session's file appearing does not refuse the branch Dan agreed to (#1108)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { branch: 'main', dirty: ['/repo'], dirtyFiles: ['app.ts', 'other/plan.md'], ask: 'Open it' })
  await start($ as never, clock)
  await call($ as never, edit('/repo/app.ts', 'w1'))
  await command($ as never, 'winddown')
  await call($ as never, cleanupAsk('chore/app'))
  expect(w.asked).toEqual([cleanupAsked('chore/app', 'app.ts')])
  w.o.dirtyFiles = ['app.ts', 'other/plan.md', 'other/more.md']
  expect(await call($ as never, bash('git switch -c chore/app', 'c2'))).toBe('ran')
})

test("with nothing of this session's uncommitted, no cleanup branch is asked about, and the reply names the other files (#1108)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { branch: 'main', dirty: ['/repo'], dirtyFiles: ['other/plan.md'], ask: 'Open it' })
  await start($ as never, clock)
  await command($ as never, 'winddown')
  expect(await call($ as never, cleanupAsk('chore/app'))).toBe('Nothing this session wrote is uncommitted in /repo (other/plan.md is not its own), so there is no cleanup for a branch to commit. Dan was not asked.')
  expect(w.asked).toEqual([])
})

// ---- How often winding down asks GitHub (#1037) ----
// Every minute it read every PR the session opened, and one gh issue view per closing issue of each:
// for an orchestrating session, about 2N GraphQL points a minute from the allowance every gh command
// on the Mac shares (#1014). It now asks only for what can still change, backs off for a PR that has
// not moved, and reads closing issues only once a PR has merged.
const ghOf = (w: { runs: string[][] }) => w.runs.filter(r => r[0] === 'gh')
const fanned = (state: string, issues: string) => ({
  pr: null,
  others: [31, 32, 33].map(n => ({ number: n, state, url: `https://github.com/o/r/pull/${n}`, headRefName: `fix-${n}`, headRefOid: `h${n}`, closingIssuesReferences: [{ number: n * 10 }, { number: n * 10 + 1 }] })),
  issues: Object.fromEntries([31, 32, 33].flatMap(n => [[n * 10, issues], [n * 10 + 1, issues]])),
})

test('winding down backs off reading open PRs that have not moved, never reads their issues, and reads a merged one no more once its issues closed (#1037)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { branch: 'main', gh: fanned('OPEN', 'OPEN') })
  await start($ as never, clock)
  for (const n of [31, 32, 33]) {
    w.o.created = `https://github.com/o/r/pull/${n}\n`
    await $.tool.call({ tool: 'Bash', command: 'gh pr create --fill', tool_use_id: `g${n}`, agentId: `a${n}` } as never)
  }
  await command($ as never, 'winddown')
  const before = ghOf(w).length
  await clock.advance(10 * MIN)
  const ticked = ghOf(w).slice(before)
  // An open PR's issues decide nothing, so none is read.
  expect(ticked.filter(r => r[1] === 'issue')).toEqual([])
  // Each PR asked at the first minute, then after 1, 2 and 4 minutes unchanged: 4 asks in 10 minutes, not 10.
  for (const n of [31, 32, 33]) expect(ticked.filter(r => r.join(' ').startsWith(`gh pr view ${n} `)).length).toBe(4)
  // A turn end always asks afresh.
  const atStop = ghOf(w).length
  expect((await stop($ as never)).block).toMatch(/PR #31 is not merged yet/)
  expect(ghOf(w).slice(atStop).length).toBe(3)
  // Merged with its issues closed, a PR is read once more, then never again.
  w.o.gh = fanned('MERGED', 'CLOSED')
  const merging = ghOf(w).length
  await stop($ as never)
  expect(ghOf(w).slice(merging).length).toBe(3 + 6)
  const done = ghOf(w).length
  await clock.advance(10 * MIN)
  await stop($ as never)
  expect(ghOf(w).slice(done)).toEqual([])
})

test("the minute's check never ends winding down on a kept reading: a push since Dan chose to leave a PR open is read before it finishes (#1037)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { branch: 'main', created: 'https://github.com/o/r/pull/31\n', gh: { pr: null, others: [openPr(31, 'aaa1111')], issues: {} }, ask: 'Leave it open' })
  await start($ as never, clock)
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --fill', tool_use_id: 'g1' } as never)
  await command($ as never, 'winddown')
  // Read at the first minute and again at the second, unchanged, so it is kept for two minutes.
  await clock.advance(2 * MIN)
  await call($ as never, leave(31, { repo: 'o/r' }))
  // Pushed to since he answered, while the minute's check holds the reading from before.
  w.o.gh = { pr: null, others: [openPr(31, 'bbb2222')], issues: {} }
  await clock.advance(MIN)
  expect(w.toasts).toEqual([])
  expect(lastModes(w)).toEqual(['WINDING DOWN'])
})

test('a PR read GitHub did not answer is asked again the next minute, never backed off (#1037)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { gh: { ...merged('OPEN'), fails: 'HTTP 502' } })
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  const before = ghOf(w).length
  await clock.advance(3 * MIN)
  expect(ghOf(w).length - before).toBe(3)
})

// ---- The one polling policy (#1482) ----
// On 2026-10-22 GitHub's burst limit refused every session on the account for about 40 minutes while
// one session's loops polled at once. Winding down's minute check of the session's PRs is one such
// loop, so each read takes a look from the session's shared budget through hooks/lib/gh-poll.sh
// (mod-kit's ghpoll.ts), hands a failed read's error back, and takes its next wait from the library,
// within winding down's own ceiling of ten minutes.
const pollsOf = (w: { polls: { argv: string[] }[] }, what: string) => w.polls.filter(p => p.argv[2] === what).map(p => p.argv.slice(3))

test("winding down's wait between reads of an unchanged PR comes from the polling policy, with its own ten minute ceiling, as this session (#1482)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { gh: { ...merged('OPEN') } })
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  await clock.advance(6 * MIN)
  const nexts = pollsOf(w, 'next')
  // Every wait asked for within winding down's own base and ceiling, and grown while unchanged.
  expect(nexts.length).toBeGreaterThan(2)
  expect(nexts.every(n => n[2] === '60' && n[3] === '600')).toBe(true)
  expect(nexts).toContainEqual(['120', '0', '60', '600'])
  expect(w.polls.find(p => p.argv[2] === 'take')?.env).toEqual({ CLAUDE_CODE_SESSION_ID: 's1' })
  expect(pollsOf(w, 'answered').length).toBeGreaterThan(0)
})

test('a PR read the polling policy holds is not made: the minute keeps its last reading, and a turn end never finishes on one (#1482)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { gh: { ...merged('OPEN') } })
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  await clock.advance(MIN)
  const before = ghOf(w).length
  w.o.poll = { take: 'wait\tpause\t300\tGitHub said to wait 300s (Retry-After)' }
  w.o.gh = { ...merged('MERGED') }
  await clock.advance(3 * MIN)
  expect(ghOf(w).length).toBe(before)
  expect(lastModes(w)).toEqual(['WINDING DOWN'])
  expect((await stop($ as never)).block).toMatch(/rate limit/)
  expect(ghOf(w).length).toBe(before)
})

test('a failed PR read is handed to the polling policy, which a rate limit answer pauses (#1482)', withDeps, async ($, on) => {
  const limited = 'gh: API rate limit exceeded for user ID 241846707. (HTTP 403)'
  const { w, clock } = world(on, { gh: { ...merged('OPEN'), fails: limited }, poll: { failed: 'paused\t60\ta burst limit' } })
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  await clock.advance(MIN)
  expect(pollsOf(w, 'failed')[0]?.[1]).toBe(limited)
})

// ---- Settled PRs past the look budget (#2433) ----
// On 2026-11-07 a session that merged a train of 19 folded PRs was refused at every stop for over half
// an hour: each stop read every PR again, the minute's looks ran out before the last one or two, and
// those were said as unreadable; the next minute spent its looks on the same reads. A PR whose last
// reading was settled by Dan's recorded choice now keeps that reading when the policy holds its look,
// and the PRs still to be read take the minute's looks first. A reading from before this session
// pushed or reopened a PR is not kept that way, and a PR never read is never settled.
const FOLDED = Array.from({ length: 20 }, (_, i) => 801 + i)
const foldedTrain = async ($: $T, on: On, o: { unreadable?: number } = {}) => {
  const { w, clock } = world(on, { ...cleaned, verdict: { state: 'live', at: T0 }, ask: 'Leave it closed' })
  w.o.gh = { ...merged(), others: [...FOLDED.map(n => closedPr(n, `h${n}`)), pr716] }
  await start($ as never, clock)
  for (const n of [...FOLDED, ...(o.unreadable ? [o.unreadable] : [])]) {
    w.o.created = `https://github.com/o/r/pull/${n}\n`
    await $.tool.call({ tool: 'Bash', command: `gh pr create --title fold-${n}`, tool_use_id: `g${n}` } as never)
  }
  await command($ as never, 'winddown')
  for (const n of FOLDED) await call($ as never, leave(n, { repo: 'o/r', ...CLOSED_REC }, `l${n}`))
  // Fewer looks a minute than the PRs to read.
  w.o.poll = { budget: 5 }
  return { w, clock }
}
const UNREAD = /the PR could not be read \(GitHub is not being asked: this session's loops have used their looks for this minute/

// ---- A PR this session's own merge runs are merging, past the look budget (#2901) ----
// On 2026-11-13, with six of a session's PRs merging through merge-when-ready, the turn end was
// refused four times running with only "the PR could not be read (GitHub is not being asked: this
// session's loops have used their looks for this minute ...)": the session's own merge runs held
// every look the check draws on. A PR the budget holds while a merge run of this session's is alive
// for it is in hand: the turn ends, winding down stays on, and the next stop reads again. Alive is
// both halves at once: Claude Code lists the run as this session's work in flight (background_tasks),
// and a process running the helper for that PR is on this Mac now (pgrep). Anything less holds.
const HELPER = `${'/Users'}/x/.claude/hooks/lib/merge-when-ready.sh`
const mergeTask = (id: string, n: number, args = '--repo o/r --squash', before = '') => ({
  id,
  type: 'shell',
  status: 'running',
  description: `merge #${n}`,
  command: `${before}bash ~/.claude/hooks/lib/merge-when-ready.sh ${n} ${args} --log=/notes/merge-${n}.log`,
})
const helperRunning = (pid: number, n: number, args = '--repo o/r --squash') => `${pid} /bin/bash ${HELPER} ${n} ${args} --log=/notes/merge-${n}.log\n`
const mergingTwo = async ($: $T, on: On) => {
  const { w, clock } = world(on, { gh: { ...merged('OPEN'), others: [openPr(40, 'eee5555')] }, created: 'https://github.com/o/r/pull/40\n' })
  await start($ as never, clock)
  await madeOwn($ as never)
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --title other', tool_use_id: 'g1' } as never)
  await command($ as never, 'winddown')
  // Read with looks to spare: both open, so both outstanding.
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: PR #12 is not merged yet; PR #40 is not merged yet\./)
  // From here the session's own merge runs use every look.
  w.o.poll = { budget: 0 }
  return { w, clock }
}
const BOTH_TASKS = [mergeTask('b1', 12), mergeTask('b2', 40)]
const BOTH_RUNNING = helperRunning(4101, 12) + helperRunning(4102, 40)

test('a turn end whose every PR the look budget holds ends while a live merge run of this session is merging each, and winding down stays on (#2901)', withDeps, async ($, on) => {
  const { w } = await mergingTwo($, on)
  w.o.helpers = BOTH_RUNNING
  expect((await stopWith($, BOTH_TASKS)).block).toBeUndefined()
  expect(lastModes(w)).toEqual(['WINDING DOWN'])
  expect(w.toasts).toEqual([])
  expect(w.pgreps).toContainEqual(['-lf', 'merge-when-ready'])
  // The next stop reads again: with looks to spare it sees both still open.
  w.o.poll = {}
  expect((await stopWith($, BOTH_TASKS)).block).toMatch(/^Winding down is not finished: PR #12 is not merged yet; PR #40 is not merged yet\./)
})

test('a turn end the look budget holds is still refused when a PR has no merge run of this session, and names the one that has (#2901)', withDeps, async ($, on) => {
  const { w } = await mergingTwo($, on)
  w.o.helpers = BOTH_RUNNING
  const block = (await stopWith($, [mergeTask('b1', 12)])).block ?? ''
  expect(block).toMatch(UNREAD)
  expect(block).toMatch(/ Being merged by this session's own merge runs, so not read while the looks are in use: PR #12 in o\/r\./)
  expect(block).not.toMatch(/PR #40 in o\/r/)
})

for (const [what, tasks, helpers] of [
  ['no work of this session is in flight', [], BOTH_RUNNING],
  ["the merge runs this session lists are not running on this Mac (only another session's would be)", BOTH_TASKS, helperRunning(4101, 12)],
  ['a merge run is listed as finished', [mergeTask('b1', 12), { ...mergeTask('b2', 40), status: 'completed' }], BOTH_RUNNING],
  ['a merge run is for the same number in another repository', [mergeTask('b1', 12), mergeTask('b2', 40, '--repo o/other --squash')], BOTH_RUNNING],
  ["Claude Code's list of work in flight cannot be read", 'not a list', BOTH_RUNNING],
  ['which processes run the helper cannot be read', BOTH_TASKS, { fails: 'pgrep: cannot get process list' }],
] as const)
  test(`a turn end the look budget holds is still refused when ${what} (#2901)`, withDeps, async ($, on) => {
    const { w } = await mergingTwo($, on)
    w.o.helpers = helpers
    expect((await stopWith($, tasks)).block).toMatch(UNREAD)
    expect(lastModes(w)).toEqual(['WINDING DOWN'])
  })

test('a rate limit pause is not the look budget: a turn end is still refused while merge runs are alive (#2901)', withDeps, async ($, on) => {
  const { w } = await mergingTwo($, on)
  w.o.poll = { take: 'wait\tpause\t300\tGitHub said to wait 300s (Retry-After)' }
  w.o.helpers = BOTH_RUNNING
  expect((await stopWith($, BOTH_TASKS)).block).toMatch(/rate limit/)
})

test("a merge run naming no repository is the session's own repository's, unless its command moves to another folder first (#2901)", withDeps, async ($, on) => {
  const { w } = await mergingTwo($, on)
  w.o.helpers = helperRunning(4101, 12, '--squash') + helperRunning(4102, 40, '--squash')
  expect((await stopWith($, [mergeTask('b1', 12, '--squash'), mergeTask('b2', 40, '--squash')])).block).toBeUndefined()
  expect((await stopWith($, [mergeTask('b1', 12, '--squash'), mergeTask('b2', 40, '--squash', 'cd /elsewhere && ')])).block).toMatch(UNREAD)
})

test('twenty PRs left closed on Dan\'s choice, with fewer looks a minute than that, finish winding down once each has been read (#2433)', withDeps, async ($, on) => {
  const { w, clock } = await foldedTrain($, on)
  // A PR not read yet is never taken as settled: the first stop says so.
  expect((await stop($ as never)).block).toMatch(UNREAD)
  let finished = false
  for (let i = 0; i < 8 && !finished; i++) {
    await clock.advance(MIN)
    finished = !lastModes(w)?.includes('WINDING DOWN') || (await stop($ as never)).block === undefined
  }
  expect(finished).toBe(true)
  expect(w.toasts.at(-1)).toMatch(/^Wind down finished: safe to close this session\. Left closed by your choice: PR #801 in o\/r/)
})

test('a PR that cannot be read still holds winding down, however settled the others are (#2433)', withDeps, async ($, on) => {
  const { w, clock } = await foldedTrain($, on, { unreadable: 830 })
  const blocks: string[] = []
  for (let i = 0; i < 8; i++) {
    await clock.advance(MIN)
    blocks.push((await stop($ as never)).block ?? '')
  }
  // Every stop refused, on the one PR GitHub never answers for, never taken as settled.
  expect(blocks.every(b => b.startsWith('Winding down is not finished: the PR could not be read ('))).toBe(true)
  expect(lastModes(w)).toEqual(['WINDING DOWN'])
  expect(w.toasts).toEqual([])
  // By then every folded PR is settled by his choice, and with looks to spare the refusal says why #830 is not.
  expect(blocks.at(-1)).toMatch(/Left closed by Dan's choice: PR #801 in o\/r .*PR #820 in o\/r /)
  w.o.poll = {}
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: the PR could not be read \(no pull requests found\)\. Left closed by Dan's choice: PR #801/)
})

test("the branch's own PR left open on Dan's choice keeps its settled reading past the look budget too (#2433)", withDeps, async ($, on) => {
  const own = { ...merged('OPEN'), pr: { ...merged('OPEN').pr, headRefOid: 'ccc3333' } }
  const { w, clock } = world(on, { branchHere: false, branchOnGitHub: false, verdict: null, created: 'https://github.com/o/r/pull/40\n', ask: 'Leave it open' })
  w.o.gh = { ...own, others: [{ ...openPr(40, 'eee5555'), state: 'MERGED' }] }
  await start($ as never, clock)
  await madeOwn($ as never)
  await $.tool.call({ tool: 'Bash', command: 'gh pr create --title other', tool_use_id: 'g1' } as never)
  await command($ as never, 'winddown')
  await call($ as never, leave(12, { reason: 'the client signs off next week' }))
  // #40, merged, has no is it live card yet, which needs no look; #12 is read by its number from the second stop.
  const card = /^Winding down is not finished: PR #40 has no is it live card yet/
  expect((await stop($ as never)).block).toMatch(card)
  expect((await stop($ as never)).block).toMatch(card)
  w.o.poll = { budget: 0 }
  const held = (await stop($ as never)).block ?? ''
  expect(held).toMatch(card)
  expect(held).toMatch(/ Left open by Dan's choice: PR #12 in o\/r /)
  expect(held).not.toMatch(/could not be read/)
})

// The branch's own PR has no is it live card yet, so every stop but the last holds for that alone.
for (const [what, cmd] of [
  ['pushed to', 'git push origin fix-31'],
  ['pushed to by send-pack', 'git send-pack origin fix-31'],
  ['reopened', 'gh pr reopen 31 --repo o/r'],
] as const)
  test(`a PR left open is not taken as settled from a reading older than the session having ${what} a PR: with no look to spare it is said as unreadable, and read it shows the new commits (#2433)`, withDeps, async ($, on) => {
    const { w, clock } = world(on, { ...cleaned, verdict: null, created: 'https://github.com/o/r/pull/31\n', ask: 'Leave it open' })
    w.o.gh = { ...merged(), others: [openPr(31, 'aaa1111')] }
    await start($ as never, clock)
    await madeOwn($ as never)
    await $.tool.call({ tool: 'Bash', command: 'gh pr create --title wording', tool_use_id: 'g1' } as never)
    await command($ as never, 'winddown')
    await call($ as never, leave(31, { repo: 'o/r' }))
    const card = /^Winding down is not finished: PR #12 has no is it live card yet/
    // Read twice with looks to spare: #31 settled by his choice, the branch's own PR by its number.
    expect((await stop($ as never)).block).toMatch(card)
    expect((await stop($ as never)).block).toMatch(card)
    // No look to spare: #31's settled reading stands, so only the card is left.
    w.o.poll = { budget: 0 }
    const held = (await stop($ as never)).block ?? ''
    expect(held).toMatch(card)
    expect(held).toMatch(/ Left open by Dan's choice: PR #31 in o\/r /)
    expect(held).not.toMatch(/could not be read/)
    // Once the session has pushed or reopened, that reading is not taken without asking GitHub.
    w.o.gh = { ...merged(), others: [openPr(31, 'bbb2222')] }
    await $.tool.call({ tool: 'Bash', command: cmd, tool_use_id: 'p1' } as never)
    expect((await stop($ as never)).block).toMatch(/the PR could not be read \(GitHub is not being asked/)
    // With a look, GitHub's answer shows the commits Dan was never asked about.
    w.o.poll = {}
    expect((await stop($ as never)).block).toMatch(/PR #31 has new commits since Dan chose to leave it open/)
  })

closingChecks({ holds: ['cleanup branch', 'left branch', 'left open'], ownAsksOver: 50 })
