import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import {
  DISPATCH_FORMAT,
  DISPATCH_SCHEMA,
  HAND_BACK,
  REVIEWER_BRANCH_SHAPE,
  REVIEW_FOLDER,
  THROWAWAY_ENDING,
  agentClaimProblem,
  dispatchKey,
  dispatchProblem,
  isReviewerBranch,
  readDispatch,
} from '../hooks/agents.ts'
import { KINDS_OF_WORK, WHAT_IT_IS_FOR } from '../hooks/offer.ts'
import { readOwed } from '../hooks/owed.ts'
import * as A from '../hooks/agents.ts'
import { CLAIM_DESCRIPTION, CLAIM_SCHEMA, EXEMPT_REASONS, KEEP_DAYS, PASS_IDLE_DAYS, PASS_KINDS, issueSubject } from '../hooks/passes.ts'
import { HUNDRED, NONE, TWO } from './fixtures.ts'
import { FORMAT_4_JUDGE } from './stored-format-4.ts'
import { APP, KIT, KIT_SCOPE_LIVE, OLD_RELEASE, answered, answeredUnread, offer, onBranch, said, start, treeWorld, type R, type T$, type TW } from './world.ts'

const CLAIM = 'mcp__bigger-is-better__claim'
const COVER = 'mcp__bigger-is-better__cover'
const EXEMPT = 'mcp__bigger-is-better__exempt'
const DISPATCH = 'mcp__bigger-is-better__dispatch'
const RESULT = 'mcp__bigger-is-better__result'
const DAY = 24 * 60 * 60 * 1000
const FAILED = 'The bigger is better guard could not '
// A builder's worktree as Claude Code makes one: a linked worktree on a branch that names no issue.
const WT = `${APP}/.claude/worktrees/agent-a1`
const WT_FILE = `${WT}/src/report.ts`
const BUILDER = { agentId: 'a1' }
const SMALL = { reason: 'small mechanical edit', why: 'renaming one helper in two files', kindOfWork: 'upkeep', whatItIsFor: 'config and tooling' }

const tool = async ($: T$, name: string, input: object, extra: object = {}) => (await $.tool.call({ tool: name, tool_use_id: 't1', ...input, ...extra } as never)) as R
/** A world with the invented app on its default branch, a builder's worktree beside it, and a session started. */
const app = async ($: T$, on: Parameters<typeof treeWorld>[1], branch = 'worktree-agent-a1', issues: number[] = []) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('main', [])
  w.trees[WT] = onBranch(branch, issues, { gitdir: `${APP}/.git/worktrees/agent-a1` })
  await start($, w)
  return w
}
const passesKept = (w: TW) => w.kept('pass:')
const dispatchesKept = (w: TW) => w.kept('dispatch:')
const lines = (w: TW, kind: string) => w.events().filter(l => l.kind === kind)
// A change the guard refused, and one it let run and wrote down as one it would have held.
const held = (w: TW) => w.events().filter(l => l.kind === 'held' || l.kind === 'would-have-held')
const edit = (w: TW, $: T$, file = WT_FILE, extra: object = BUILDER) => w.call($, 'Edit', { file_path: file, old_string: 'a', new_string: 'b' }, extra)
/** The main session records a dispatch for issue 15 under an offer Dan picked the bigger version of. */
const dispatched = async ($: T$, w: TW, id = 'o1', issue = 15) => {
  await answered($, w, id)
  const r = await tool($, DISPATCH, { issue, offer: id, path: APP })
  expect(r.deny).toBeUndefined()
  return r
}

test('a start registers the dispatch tool, whose fields come in the order they are thought and whose labels are the two fixed lists', KIT, async ($, on) => {
  const w = await app($, on)
  expect(w.tools.map(t => t.name)).toContain('dispatch')
  expect(Object.keys(DISPATCH_SCHEMA.properties)).toEqual(['issue', 'offer', 'released', 'urgent', 'pairing', 'exempt', 'path'])
  expect(Object.keys((DISPATCH_SCHEMA.properties as Record<string, { properties?: object }>).pairing?.properties ?? {})).toEqual(['kindOfWork', 'whatItIsFor'])
  expect(Object.keys(DISPATCH_SCHEMA.properties.exempt.properties)).toEqual(['reason', 'why', 'kindOfWork', 'whatItIsFor'])
  expect(DISPATCH_SCHEMA.properties.exempt.properties.reason.enum).toEqual([...EXEMPT_REASONS])
  expect(DISPATCH_SCHEMA.properties.exempt.properties.kindOfWork.enum).toEqual([...KINDS_OF_WORK])
  expect(DISPATCH_SCHEMA.properties.exempt.properties.whatItIsFor.enum).toEqual([...WHAT_IT_IS_FOR])
  expect(Object.keys(CLAIM_SCHEMA.properties)).toEqual(['offer', 'issue', 'path'])
  expect(CLAIM_SCHEMA.required).toEqual(['path'])
})

test('a dispatch records the offer Dan picked for the issue a builder will work on, and Dan is shown a line', KIT, async ($, on) => {
  const w = await app($, on)
  const r = await dispatched($, w)
  expect(dispatchesKept(w)).toHaveLength(1)
  expect(dispatchesKept(w)[0]).toMatchObject({ v: DISPATCH_FORMAT, subject: issueSubject(APP, 15), issue: 15, offer: 'o1', session: 's1', kindOfWork: 'number goal', whatItIsFor: 'internal tool screen' })
  expect(Object.keys(w.store)).toContain(await dispatchKey(issueSubject(APP, 15)))
  expect(w.logs).toEqual(['Dispatching an agent under your pick, the bigger version (chosen just now): Precompute the report nightly and serve it from a table. For issue #15 in app, offer o1.'])
  const line = w.decisions().filter(l => l.kind === 'dispatched')
  expect(line).toHaveLength(1)
  expect(line[0]).toMatchObject({ issue: 15, subject: issueSubject(APP, 15), offer: 'o1', picked: 'bigger', kindOfWork: 'number goal', whatItIsFor: 'internal tool screen' })
  expect(said(r)).toContain(CLAIM)
  expect(said(r)).toContain('issue 15')
  expect(passesKept(w)).toEqual([])
})

test('R7: a builder in a fresh worktree whose branch names no issue claims under a dispatch record and is passed', KIT, async ($, on) => {
  const w = await app($, on)
  await dispatched($, w)
  w.logs.length = 0
  const r = await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)
  expect(r.deny).toBeUndefined()
  expect(passesKept(w)).toHaveLength(1)
  expect(passesKept(w)[0]).toMatchObject({ v: 1, subject: `${APP}@worktree-agent-a1`, kind: 'claimed', from: 'dan', agent: 'a1', lasting: false, offer: 'o1', picked: 'bigger', kindOfWork: 'number goal', whatItIsFor: 'internal tool screen', session: 's1' })
  expect(w.logs).toEqual([
    'Building under your pick, the bigger version (chosen just now): Precompute the report nightly and serve it from a table. For worktree-agent-a1 in app, issue #15, by a dispatched agent, offer o1. This session only.',
  ])
  const line = w.decisions().filter(l => l.kind === 'claimed')
  expect(line).toHaveLength(1)
  expect(line[0]).toMatchObject({ offer: 'o1', subject: `${APP}@worktree-agent-a1`, picked: 'bigger', issue: 15, agent: 'a1' })
  expect(said(r)).toContain('the bigger version')
  expect(said(r)).toContain('Build that version and no other')
  await edit(w, $)
  await w.call($, 'Write', { file_path: `${WT}/src/new.ts`, content: 'a\n' }, BUILDER)
  expect(held(w)).toEqual([])
})

// A commit, as a checkout on no branch holds one in its HEAD.
const NO_BRANCH = '4f2a9c1d0e\n'
/** The builder's worktree with its HEAD holding a commit: on no branch, or mid rebase of the branch `over` names. */
const offBranch = (w: TW, over: Parameters<typeof onBranch>[2] = {}) => {
  w.trees[WT] = onBranch('x', [], { head: NO_BRANCH, gitdir: `${APP}/.git/worktrees/agent-a1`, ...over })
}
const MEASURED = { label: 'measured', measured: 'the export wrote 110 rows a second', number: 110, basis: 'timed over 20 runs of the export on the test file' }

test("#4743 R2: a builder's claim from a worktree on no branch is kept under the issue its dispatch names, in the main tree, and its changes are judged under it", KIT, async ($, on) => {
  const w = await app($, on)
  offBranch(w)
  await dispatched($, w)
  w.logs.length = 0
  const r = await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)
  expect(r.deny).toBeUndefined()
  expect(passesKept(w)).toHaveLength(1)
  expect(passesKept(w)[0]).toMatchObject({ v: 1, subject: issueSubject(APP, 15), kind: 'claimed', from: 'dan', agent: 'a1', lasting: true, offer: 'o1', picked: 'bigger', session: 's1' })
  expect(w.logs).toEqual(['Building under your pick, the bigger version (chosen just now): Precompute the report nightly and serve it from a table. For issue #15 in app, by a dispatched agent on no branch, offer o1.'])
  expect(w.decisions().filter(l => l.kind === 'claimed')).toHaveLength(1)
  expect(w.decisions().filter(l => l.kind === 'claimed')[0]).toMatchObject({ offer: 'o1', subject: issueSubject(APP, 15), lasting: true, issue: 15, agent: 'a1' })
  expect(said(r)).toContain('Changes to issue #15 in app are now built under offer o1')
  expect(said(r)).toContain('The claim is kept for the issue, since agent-a1 is on no branch.')
  expect(w.kept('claimed:')[0]).toMatchObject({ offer: 'o1', jobs: [{ subject: issueSubject(APP, 15) }] })
  await edit(w, $)
  expect(held(w)).toEqual([])
  // The pass is that builder's: a change there by the main session is under none and is refused.
  // Another agent's is under none too, and an agent with no pass in a linked worktree on no branch
  // is not judged.
  expect((await edit(w, $, WT_FILE, {})).deny).toContain('which has no pass')
  expect(held(w).map(l => [l.kind, l.subject, l.why, l.agent])).toEqual([['held', `tree:${WT}`, 'no-pass', null]])
  expect(await edit(w, $, WT_FILE, { agentId: 'a2' })).toEqual({ result: 'ran beneath' })
  expect(held(w)).toHaveLength(1)
  expect(lines(w, 'not-judged').map(l => [l.subject, l.why, l.agent])).toEqual([[`tree:${WT}`, 'worktree-on-no-branch', 'a2']])
})

test("#4743 R2: a result is recorded for a builder's claim made on no branch, from a path in its worktree", KIT, async ($, on) => {
  const w = await app($, on)
  offBranch(w)
  await answered($, w, 'o1', HUNDRED)
  expect((await tool($, DISPATCH, { issue: 15, offer: 'o1', path: APP })).deny).toBeUndefined()
  expect((await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)).deny).toBeUndefined()
  const r = await tool($, RESULT, { offer: 'o1', path: WT, ...MEASURED }, { tool_use_id: 'r1' })
  expect(r.deny).toBeUndefined()
  expect(w.kept('result:').map(x => [x.offer, x.subject])).toEqual([['o1', issueSubject(APP, 15)]])
})

test("#4743 R1: a builder's claim sent while its worktree is mid rebase is kept on the branch being rebased", KIT, async ($, on) => {
  const w = await app($, on)
  offBranch(w, { rebasing: 'worktree-agent-a1' })
  await dispatched($, w)
  const r = await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)
  expect(r.deny).toBeUndefined()
  expect(passesKept(w).map(p => [p.subject, p.lasting])).toEqual([[`${APP}@worktree-agent-a1`, false]])
  await edit(w, $)
  expect(held(w)).toEqual([])
})

test('#4743 R5: a dispatch recorded from a linked worktree on no branch is kept under the main tree, and a builder on a branch of the repository claims under it', KIT, async ($, on) => {
  const w = await app($, on)
  const PARKED = `${APP}/.claude/worktrees/parked`
  w.trees[PARKED] = onBranch('x', [], { head: NO_BRANCH, gitdir: `${APP}/.git/worktrees/parked` })
  await answered($, w, 'o1')
  expect((await tool($, DISPATCH, { issue: 15, offer: 'o1', path: PARKED })).deny).toBeUndefined()
  expect(dispatchesKept(w).map(d => d.subject)).toEqual([issueSubject(APP, 15)])
  const r = await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)
  expect(r.deny).toBeUndefined()
  expect(passesKept(w).map(p => p.subject)).toEqual([`${APP}@worktree-agent-a1`])
})

/** A world whose main checkout is as given, with the builder's worktree not made yet, and a session started. */
const unmade = async ($: T$, on: Parameters<typeof treeWorld>[1], main = onBranch('x', [], { head: NO_BRANCH })) => {
  const w = treeWorld($, on)
  w.trees[APP] = main
  w.tctl.gone = [WT]
  await start($, w)
  return w
}
/** The builder's worktree is made: its folder is on disk, on a branch of its own. */
const made = (w: TW, wt = WT, name = 'agent-a1') => {
  w.tctl.gone = (w.tctl.gone ?? []).filter(g => g !== wt)
  w.trees[wt] = onBranch(`worktree-${name}`, [], { gitdir: `${APP}/.git/worktrees/${name}` })
}

test('a builder that claims before its worktree is made is refused, and nothing is kept for the main checkout', KIT, async ($, on) => {
  const w = await unmade($, on)
  await dispatched($, w)
  w.logs.length = 0
  const r = await tool($, CLAIM, { issue: 15, path: WT }, BUILDER)
  expect(r.deny).toContain(`${WT} is not on disk yet`)
  expect(r.deny).toContain('Nothing was claimed, and this is no refusal of the job.')
  expect(r.deny).not.toContain(HAND_BACK)
  expect(r.deny).toContain('Make the worktree, then send the claim again with its folder as the path.')
  expect(passesKept(w)).toEqual([])
  expect(w.logs).toEqual([])
  expect(w.decisions().filter(l => l.kind === 'claimed')).toEqual([])
  expect(lines(w, 'claim-refused')).toHaveLength(1)
  expect(lines(w, 'claim-refused')[0]).toMatchObject({ why: 'path-not-there', agent: 'a1', issue: 15 })
})

test('two builders of one session that each claim before their worktree is made, and again once it is, keep a pass each on their own branch, and a result is recorded for each offer', KIT, async ($, on) => {
  const w = await unmade($, on)
  const WT2 = `${APP}/.claude/worktrees/agent-a2`
  w.tctl.gone = [WT, WT2]
  for (const [id, issue] of [['o1', 15], ['o2', 16]] as const) {
    await answered($, w, id, HUNDRED)
    expect((await tool($, DISPATCH, { issue, offer: id, path: APP })).deny).toBeUndefined()
  }
  const first = { issue: 15, path: WT }
  const second = { issue: 16, path: WT2 }
  expect((await tool($, CLAIM, first, BUILDER)).deny).toContain('is not on disk yet')
  expect((await tool($, CLAIM, second, { agentId: 'a2' })).deny).toContain('is not on disk yet')
  expect(passesKept(w)).toEqual([])
  made(w)
  made(w, WT2, 'agent-a2')
  expect((await tool($, CLAIM, first, BUILDER)).deny).toBeUndefined()
  expect((await tool($, CLAIM, second, { agentId: 'a2' })).deny).toBeUndefined()
  expect(passesKept(w).map(p => [p.subject, p.offer, p.agent])).toEqual([
    [`${APP}@worktree-agent-a1`, 'o1', 'a1'],
    [`${APP}@worktree-agent-a2`, 'o2', 'a2'],
  ])
  const claimed = w.decisions().filter(l => l.kind === 'claimed')
  expect(claimed).toHaveLength(2)
  expect(claimed.map(l => l.replaced)).toEqual([undefined, undefined])
  const measured = { label: 'measured', measured: 'the export wrote 110 rows a second', number: 110, basis: 'timed over 20 runs of the export on the test file' }
  expect((await tool($, RESULT, { offer: 'o1', path: WT, ...measured }, { tool_use_id: 'r1' })).deny).toBeUndefined()
  expect((await tool($, RESULT, { offer: 'o2', path: WT2, ...measured }, { tool_use_id: 'r2' })).deny).toBeUndefined()
  expect(w.kept('result:').map(r => r.offer)).toEqual(['o1', 'o2'])
})

test('a claim refused because its worktree is not made is taken on the branch of the worktree once it is, sent again unchanged', KIT, async ($, on) => {
  const w = await unmade($, on)
  await dispatched($, w)
  const claim = { issue: 15, path: WT }
  expect((await tool($, CLAIM, claim, BUILDER)).deny).toContain('is not on disk yet')
  made(w)
  const r = await tool($, CLAIM, claim, BUILDER)
  expect(r.deny).toBeUndefined()
  expect(passesKept(w).map(p => p.subject)).toEqual([`${APP}@worktree-agent-a1`])
  expect(lines(w, 'claim-refused').map(l => l.why)).toEqual(['path-not-there'])
  await edit(w, $)
  expect(held(w)).toEqual([])
})

test('a builder that claims before its worktree is made is refused the same where the main checkout is on its default branch', KIT, async ($, on) => {
  const w = await unmade($, on, onBranch('main', []))
  await dispatched($, w)
  const r = await tool($, CLAIM, { issue: 15, path: WT }, BUILDER)
  expect(r.deny).toContain(`${WT} is not on disk yet`)
  expect(passesKept(w)).toEqual([])
  expect(lines(w, 'claim-refused').map(l => l.why)).toEqual(['path-not-there'])
})

test('a dispatch takes a path that is not on disk yet, since it reads only which repository the path is in', KIT, async ($, on) => {
  const w = await unmade($, on, onBranch('main', []))
  await answered($, w, 'o1')
  const r = await tool($, DISPATCH, { issue: 15, offer: 'o1', path: WT })
  expect(r.deny).toBeUndefined()
  expect(dispatchesKept(w).map(d => d.subject)).toEqual([issueSubject(APP, 15)])
  expect(lines(w, 'dispatch-refused')).toEqual([])
})

test('a dispatch tells the main session that the agent claims once its worktree is made, with the folder of the worktree as the path', KIT, async ($, on) => {
  const w = await app($, on)
  const r = await dispatched($, w)
  expect(said(r)).toContain(`Tell the agent to call ${CLAIM} once its worktree is made and before its first change, with issue 15 and the worktree's folder as the path.`)
  expect(said(r)).not.toContain('first call')
  expect(A.DISPATCH_DESCRIPTION).toContain('once its worktree is made')
  expect(A.DISPATCH_DESCRIPTION).not.toContain('first call')
  expect(CLAIM_DESCRIPTION).toContain('once its worktree is made')
  expect(CLAIM_DESCRIPTION).not.toContain('first call')
})

test("a builder's claim written over a live claim under another offer says so in its answer, and one over the same offer does not", KIT, async ($, on) => {
  const w = await app($, on)
  await dispatched($, w)
  const claim = { issue: 15, path: WT_FILE }
  expect(said(await tool($, CLAIM, claim, BUILDER))).not.toContain('It replaces')
  expect(said(await tool($, CLAIM, claim, BUILDER))).not.toContain('It replaces')
  await dispatched($, w, 'o2')
  const r = await tool($, CLAIM, claim, BUILDER)
  expect(r.deny).toBeUndefined()
  expect(said(r)).toContain('It replaces the claim under offer o1 that worktree-agent-a1 in app was built under.')
  expect(passesKept(w).map(p => p.offer)).toEqual(['o2'])
})

test('R7: the same builder with no dispatch record is told to stop and hand back both versions, and nothing is kept', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  w.logs.length = 0
  const r = await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)
  expect(r.deny).toContain('No dispatch is recorded for issue #15 of app')
  expect(r.deny).toContain(HAND_BACK)
  expect(HAND_BACK).toContain('hand back')
  expect(HAND_BACK).toContain('both versions')
  expect(passesKept(w)).toEqual([])
  expect(w.logs).toEqual([])
  expect(w.decisions().filter(l => l.kind === 'claimed')).toEqual([])
  expect(lines(w, 'claim-refused')).toHaveLength(1)
  expect(lines(w, 'claim-refused')[0]).toMatchObject({ why: 'no-dispatch', agent: 'a1', issue: 15 })
  const refused = await edit(w, $)
  expect(refused.deny).toContain('which has no pass')
  expect(refused.deny).toContain('build nothing and hand both versions of the job back')
  expect(held(w)).toHaveLength(1)
  expect(held(w)[0]).toMatchObject({ kind: 'held', subject: `${APP}@worktree-agent-a1`, why: 'no-pass', agent: 'a1' })
})

test('a dispatch for one issue passes no builder that names another', KIT, async ($, on) => {
  const w = await app($, on)
  await dispatched($, w)
  const r = await tool($, CLAIM, { issue: 16, path: WT_FILE }, BUILDER)
  expect(r.deny).toContain('No dispatch is recorded for issue #16 of app')
  expect(passesKept(w)).toEqual([])
})

test('R14: a dispatch another session recorded passes no builder of this one', KIT, async ($, on) => {
  const w = await app($, on)
  await dispatched($, w)
  w.tctl.session = 's2'
  const r = await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)
  expect(r.deny).toContain('was recorded by another session')
  expect(r.deny).toContain(HAND_BACK)
  expect(passesKept(w)).toEqual([])
  expect(lines(w, 'claim-refused').map(l => l.why)).toEqual(['another-session'])
  w.tctl.session = undefined
  expect((await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)).deny).toBeUndefined()
})

test('a reviewer on any branch under review/ or any branch ending -throwaway is never judged, and each such branch is written down once', KIT, async ($, on) => {
  const w = await app($, on, 'review/4246-2-throwaway')
  await edit(w, $)
  await edit(w, $, `${WT}/src/other.ts`)
  expect(held(w)).toEqual([])
  expect(lines(w, 'not-judged')).toHaveLength(1)
  expect(lines(w, 'not-judged')[0]).toMatchObject({ subject: `${APP}@review/4246-2-throwaway`, why: 'reviewer-branch', tool: 'Edit', agent: 'a1' })
  // Any branch ending -throwaway is one, whatever comes before the ending.
  for (const throwaway of ['my-review/4246-2-throwaway', 'review/x-2-throwaway']) {
    w.trees[WT] = onBranch(throwaway, [], { gitdir: `${APP}/.git/worktrees/agent-a1` })
    expect(await edit(w, $)).toEqual({ result: 'ran beneath' })
  }
  expect(held(w)).toEqual([])
  expect(lines(w, 'not-judged').map(l => l.subject)).toEqual([`${APP}@review/4246-2-throwaway`, `${APP}@my-review/4246-2-throwaway`, `${APP}@review/x-2-throwaway`])
  // So is every branch under review/, whatever follows it.
  for (const review of ['review/4246-2-lab-clean', 'review/notes']) {
    w.trees[WT] = onBranch(review, [], { gitdir: `${APP}/.git/worktrees/agent-a1` })
    expect(await edit(w, $)).toEqual({ result: 'ran beneath' })
  }
  expect(held(w)).toEqual([])
  expect(lines(w, 'not-judged').slice(3).map(l => [l.subject, l.why])).toEqual([
    [`${APP}@review/4246-2-lab-clean`, 'reviewer-branch'],
    [`${APP}@review/notes`, 'reviewer-branch'],
  ])
  for (const judged of ['my-review/4246-2-throwaway-more', 'feat/review/notes']) {
    w.trees[WT] = onBranch(judged, [], { gitdir: `${APP}/.git/worktrees/agent-a1` })
    expect((await edit(w, $)).deny).toContain('which has no pass')
  }
  expect(held(w).map(l => [l.kind, l.subject])).toEqual([
    ['held', `${APP}@my-review/4246-2-throwaway-more`],
    ['held', `${APP}@feat/review/notes`],
  ])
})

test('the reviewer branch rule is every branch under review/ and every branch with the throwaway ending, both taken from the one shape the review brief gives its branch', () => {
  expect(REVIEWER_BRANCH_SHAPE).toBe('review/<pull request or issue number>-<round>-throwaway')
  expect(REVIEW_FOLDER).toBe('review/')
  expect(THROWAWAY_ENDING).toBe('-throwaway')
  const under = ['review/4246-2-lab-clean', 'review/12-1-lab-word', 'review/notes', 'review/4246-2-throwaway/x', 'review/4246-2-throwaway-more', 'review/4246-2-throwaways', 'review/a/b', 'review/x']
  const ending = ['review/4246-2-throwaway', 'review/7-r3-throwaway', 'review/-2-throwaway', 'review/4246--throwaway', 'xreview/4246-2-throwaway', 'check/7-widget-throwaway', 'x-throwaway']
  for (const branch of [...under, ...ending]) expect([branch, isReviewerBranch(branch)]).toEqual([branch, true])
  const neither = ['review', 'review/', 'reviews/12-1', 'xreview/12-1', 'my-review/notes', 'feat/review/12-1', 'Review/12-1', 'review-12-1', 'throwaway', '-throwaway', 'throwaway/41', '']
  for (const branch of neither) expect([branch, isReviewerBranch(branch)]).toEqual([branch, false])
  expect(isReviewerBranch(null)).toBe(false)
})

test('a reviewer that claims is told there is nothing to claim, and no pass is made', KIT, async ($, on) => {
  const w = await app($, on, 'review/4246-2-throwaway')
  const r = await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)
  expect(r.deny).toBeUndefined()
  expect(said(r)).toContain('does not judge')
  expect(passesKept(w)).toEqual([])
  expect(w.logs).toEqual([])
})

for (const [name, call, words] of [
  ['a dispatch', [DISPATCH, { issue: 15, offer: 'o1', path: APP }], 'Only the main session records a dispatch'],
  ['a claim of an offer', [CLAIM, { offer: 'o1', path: WT_FILE }], 'Only the main session claims'],
  ['a cover', [COVER, { offer: 'o1', issues: [15], path: APP }], 'Only the main session names the issues'],
  ['an exemption', [EXEMPT, { ...SMALL, path: WT_FILE }], 'Only the main session declares an exemption'],
] as const)
  test(`a subagent can call nothing else that makes a pass: ${name} by one is refused, with nothing kept`, KIT, async ($, on) => {
    const w = await app($, on)
    await answered($, w, 'o1')
    w.logs.length = 0
    const r = await tool($, call[0], call[1], BUILDER)
    expect(r.deny).toContain(words)
    expect(passesKept(w)).toEqual([])
    expect(dispatchesKept(w)).toEqual([])
    expect(w.logs).toEqual([])
  })

test('R2: a dispatch under an exemption draws its line with the reason, is written to the record, and the builder is passed under it', KIT, async ($, on) => {
  const w = await app($, on)
  const r = await tool($, DISPATCH, { issue: 16, exempt: SMALL, path: APP })
  expect(r.deny).toBeUndefined()
  expect(dispatchesKept(w)[0]).toMatchObject({ v: DISPATCH_FORMAT, subject: issueSubject(APP, 16), issue: 16, exempt: { reason: 'small mechanical edit', why: 'renaming one helper in two files' }, kindOfWork: 'upkeep', whatItIsFor: 'config and tooling' })
  expect(dispatchesKept(w)[0]?.offer).toBeUndefined()
  expect(w.logs).toEqual(['No bigger version offered: small mechanical edit (renaming one helper in two files). For issue #16 in app, by a dispatched agent.'])
  expect(w.decisions().filter(l => l.kind === 'dispatched')[0]).toMatchObject({ issue: 16, reason: 'small mechanical edit', why: 'renaming one helper in two files', kindOfWork: 'upkeep', whatItIsFor: 'config and tooling' })
  w.logs.length = 0
  const c = await tool($, CLAIM, { issue: 16, path: WT_FILE }, BUILDER)
  expect(c.deny).toBeUndefined()
  expect(passesKept(w)[0]).toMatchObject({ subject: `${APP}@worktree-agent-a1`, kind: 'exempt', from: 'tool', agent: 'a1', kindOfWork: 'upkeep', whatItIsFor: 'config and tooling', exempt: { reason: 'small mechanical edit', files: [], lines: 0 } })
  expect(w.logs).toEqual(['No bigger version offered: small mechanical edit (renaming one helper in two files). For worktree-agent-a1 in app, issue #16, by a dispatched agent. This session only.'])
  expect(w.decisions().filter(l => l.kind === 'exempt')[0]).toMatchObject({ reason: 'small mechanical edit', subject: `${APP}@worktree-agent-a1`, issue: 16, agent: 'a1' })
  await edit(w, $)
  expect(held(w)).toEqual([])
  expect(passesKept(w)[0]).toMatchObject({ exempt: { files: ['src/report.ts'], lines: 1 } })
})

for (const [name, input, words] of [
  ['no issue', { offer: 'o1', path: APP }, '"issue" must be the number'],
  ['an issue that is no number', { issue: '15', offer: 'o1', path: APP }, '"issue" must be the number'],
  ['issue 0', { issue: 0, offer: 'o1', path: APP }, '"issue" must be the number'],
  ['no route at all', { issue: 15, path: APP }, 'a dispatch must name one route: "offer", "released", "urgent", "pairing" or "exempt"'],
  ['both an offer and an exemption', { issue: 15, offer: 'o1', exempt: SMALL, path: APP }, 'a dispatch must name one route'],
  ['both a release and a pairing', { issue: 15, released: 'o1', pairing: { kindOfWork: 'upkeep', whatItIsFor: 'config and tooling' }, path: APP }, 'a dispatch must name one route'],
  ['a release that names no offer id', { issue: 15, released: 'o 1', path: APP }, '"released" must be the id of an offer'],
  ['an urgent patch that names no question id', { issue: 15, urgent: 12, path: APP }, '"urgent" must be the id of the question'],
  ['a pairing with a kind of work outside the list', { issue: 15, pairing: { kindOfWork: 'chores', whatItIsFor: 'config and tooling' }, path: APP }, '"kindOfWork" must be one of'],
  ['a pairing with a field it has no place for', { issue: 15, pairing: { kindOfWork: 'upkeep', whatItIsFor: 'config and tooling', why: 'x' }, path: APP }, 'has no place for "why"'],
  ['a pairing that is no object', { issue: 15, pairing: 'upkeep', path: APP }, '"pairing" must hold'],
  ['an id no offer has', { issue: 15, offer: 'o 1', path: APP }, '"offer" must be the id'],
  ['an offer nobody made', { issue: 15, offer: 'o9', path: APP }, 'No offer is stored under o9'],
  ['a path that is not absolute', { issue: 15, offer: 'o1', path: 'src' }, '"path" must be the absolute path'],
  ['a path in no checkout', { issue: 15, offer: 'o1', path: '/tmp/notes' }, 'is in no git checkout'],
  ['a field the tool has no place for', { issue: 15, offer: 'o1', path: APP, branch: 'x' }, 'the dispatch tool has no place for "branch"'],
  ['an exemption whose reason is outside the list', { issue: 15, exempt: { ...SMALL, reason: 'quick' }, path: APP }, '"reason" must be one of'],
  ['an exemption that repeats its label for its words', { issue: 15, exempt: { ...SMALL, why: 'small mechanical edit' }, path: APP }, '"why" must say what the edit is'],
  ['an exemption with a kind of work outside the list', { issue: 15, exempt: { ...SMALL, kindOfWork: 'chores' }, path: APP }, '"kindOfWork" must be one of'],
  ['an exemption with a field it has no place for', { issue: 15, exempt: { ...SMALL, path: APP }, path: APP }, 'has no place for "path"'],
  ['an exemption that is no object', { issue: 15, exempt: 'small mechanical edit', path: APP }, '"exempt" must hold'],
] as const)
  test(`a dispatch with ${name} is refused, with no line, no record and nothing kept`, KIT, async ($, on) => {
    const w = await app($, on)
    await answered($, w, 'o1')
    w.logs.length = 0
    const r = await tool($, DISPATCH, input)
    expect(r.deny).toContain(words)
    expect(dispatchesKept(w)).toEqual([])
    expect(w.logs).toEqual([])
    expect(w.decisions().filter(l => l.kind === 'dispatched')).toEqual([])
    expect(lines(w, 'dispatch-refused')).toHaveLength(1)
  })

test('a dispatch for an item with no issue is refused in words that say to file an issue first, and an issue that is no number is told only what an issue is', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  const none = await tool($, DISPATCH, { offer: 'o1', path: APP })
  expect(none.deny).toContain('file an issue for the item first')
  expect(none.deny).toContain('dispatch its builder under that number')
  expect(dispatchesKept(w)).toEqual([])
  const wrong = await tool($, DISPATCH, { issue: '15', offer: 'o1', path: APP })
  expect(wrong.deny).toContain('"issue" must be the number')
  expect(wrong.deny).not.toContain('file an issue')
  expect(agentClaimProblem({ path: WT_FILE })).not.toContain('file an issue')
})

test('what a dispatch and an agent claim refuse, each fault once, the list cut at a count', () => {
  expect(dispatchProblem({ issue: 15, offer: 'o1', path: APP })).toBeUndefined()
  expect(dispatchProblem({ issue: 15, exempt: SMALL, path: APP })).toBeUndefined()
  expect(agentClaimProblem({ issue: 15, path: WT_FILE })).toBeUndefined()
  expect(agentClaimProblem({ path: WT_FILE })).toContain('"issue" must be the number of the issue your brief names')
  expect(agentClaimProblem({ issue: 1.5, path: WT_FILE })).toContain('"issue" must be the number')
  expect(agentClaimProblem({ issue: 15, path: 'src' })).toContain('"path" must be the absolute path')
  expect(agentClaimProblem({ issue: 15, path: WT_FILE, branch: 'x' })).toContain('the claim tool has no place for "branch"')
  const many = dispatchProblem({ a: 1, b: 2, c: 3, d: 4, e: 5, f: 6, g: 7 }) ?? ''
  expect(many).toContain('more')
  expect(many.split(';').length).toBeLessThanOrEqual(6)
  expect(dispatchProblem({ issue: 15, offer: 'o1', path: APP, ['x'.repeat(300)]: 1 })?.length).toBeLessThan(400)
})

test('R14: an offer still waiting, one Dan declined, and one answered in another session dispatch nothing', KIT, async ($, on) => {
  const w = await app($, on)
  await offer($, TWO, 'o1')
  expect((await tool($, DISPATCH, { issue: 15, offer: 'o1', path: APP })).deny).toContain("Offer o1 still waits on Dan's choice")
  await answered($, w, 'o2', NONE, 'Look for a bigger version')
  expect((await tool($, DISPATCH, { issue: 15, offer: 'o2', path: APP })).deny).toContain('Offer o2 was closed with no pick')
  await answered($, w, 'o3')
  w.tctl.session = 's2'
  expect((await tool($, DISPATCH, { issue: 15, offer: 'o3', path: APP })).deny).toContain('Offer o3 was answered in another session')
  expect(dispatchesKept(w)).toEqual([])
  expect(lines(w, 'dispatch-refused').map(l => l.why)).toEqual(['unanswered', 'declined', 'another-session'])
})

test('a later session dispatches a phase issue an earlier one covered under Dan’s pick, and under no other offer'.replace('’', "'"), KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  await answered($, w, 'o2')
  expect((await tool($, COVER, { offer: 'o1', issues: [15], path: APP })).deny).toBeUndefined()
  w.tctl.session = 's2'
  w.logs.length = 0
  expect((await tool($, DISPATCH, { issue: 15, offer: 'o2', path: APP })).deny).toContain('Offer o2 was answered in another session')
  expect((await tool($, DISPATCH, { issue: 16, offer: 'o1', path: APP })).deny).toContain('Offer o1 was answered in another session')
  expect(dispatchesKept(w)).toEqual([])
  const r = await tool($, DISPATCH, { issue: 15, offer: 'o1', path: APP })
  expect(r.deny).toBeUndefined()
  expect(dispatchesKept(w)[0]).toMatchObject({ issue: 15, offer: 'o1', session: 's2' })
  expect((await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)).deny).toBeUndefined()
  expect(passesKept(w).find(p => p.subject === `${APP}@worktree-agent-a1`)).toMatchObject({ kind: 'claimed', offer: 'o1', session: 's2', agent: 'a1' })
})

test('#4186: a cover that ended for its days without use binds no later session, and a dispatch under a cover is a use of it', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  expect((await tool($, COVER, { offer: 'o1', issues: [15, 16], path: APP })).deny).toBeUndefined()
  w.tctl.session = 's2'
  await w.clock.advance(PASS_IDLE_DAYS * DAY - HOUR)
  expect((await tool($, DISPATCH, { issue: 15, offer: 'o1', path: APP })).deny).toBeUndefined()
  await w.clock.advance(2 * HOUR)
  expect((await tool($, DISPATCH, { issue: 15, offer: 'o1', path: APP })).deny).toBeUndefined()
  const r = await tool($, DISPATCH, { issue: 16, offer: 'o1', path: APP })
  expect(r.deny).toBe(
    'Offer o1 was answered in another session, and a pass binds an answer Dan gave in this one. Make the offer again here with mcp__bigger-is-better__offer and ask him. Issue #16 of app was covered under it, and that pass ended after 14 days without use.',
  )
  expect(dispatchesKept(w).map(d => d.issue)).toEqual([15])
  expect((await tool($, DISPATCH, { issue: 16, exempt: SMALL, path: APP })).deny).toBeUndefined()
  expect(dispatchesKept(w).map(d => d.issue).sort()).toEqual([15, 16])
})

test('a later session dispatches a phase issue under the offer an earlier one covered it under, after another offer covered the same issue, and under no offer that never covered it', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  await answered($, w, 'o2')
  await answered($, w, 'o3')
  expect((await tool($, COVER, { offer: 'o1', issues: [15], path: APP })).deny).toBeUndefined()
  expect((await tool($, COVER, { offer: 'o2', issues: [15], path: APP })).deny).toBeUndefined()
  expect(passesKept(w).filter(p => p.subject === `issue:${APP}#15`).map(p => p.offer)).toEqual(['o2'])
  w.tctl.session = 's2'
  expect((await tool($, DISPATCH, { issue: 15, offer: 'o3', path: APP })).deny).toContain('Offer o3 was answered in another session')
  expect((await tool($, DISPATCH, { issue: 16, offer: 'o1', path: APP })).deny).toContain('Offer o1 was answered in another session')
  expect(dispatchesKept(w)).toEqual([])
  const r = await tool($, DISPATCH, { issue: 15, offer: 'o1', path: APP })
  expect(r.deny).toBeUndefined()
  expect(dispatchesKept(w)[0]).toMatchObject({ issue: 15, offer: 'o1', session: 's2' })
})

test('his answer outranks a tool: an exemption is dispatched over neither a dispatch under his pick nor an issue covered by it', KIT, async ($, on) => {
  const w = await app($, on)
  await dispatched($, w)
  const r = await tool($, DISPATCH, { issue: 15, exempt: SMALL, path: APP })
  expect(r.deny).toContain("is already dispatched under Dan's pick (offer o1)")
  expect(dispatchesKept(w)).toHaveLength(1)
  expect(dispatchesKept(w)[0]).toMatchObject({ offer: 'o1' })
  expect((await tool($, COVER, { offer: 'o1', issues: [17], path: APP })).deny).toBeUndefined()
  const c = await tool($, DISPATCH, { issue: 17, exempt: SMALL, path: APP })
  expect(c.deny).toContain("is already built under Dan's pick (offer o1)")
  expect(dispatchesKept(w)).toHaveLength(1)
  expect(lines(w, 'dispatch-refused').map(l => l.why)).toEqual(['claimed', 'claimed'])
})

test('a dispatch under his pick replaces one under an exemption, and a builder then builds under the pick', KIT, async ($, on) => {
  const w = await app($, on)
  expect((await tool($, DISPATCH, { issue: 15, exempt: SMALL, path: APP })).deny).toBeUndefined()
  await dispatched($, w)
  expect(dispatchesKept(w)).toHaveLength(1)
  expect(dispatchesKept(w)[0]).toMatchObject({ offer: 'o1' })
  expect(dispatchesKept(w)[0]?.exempt).toBeUndefined()
  expect(w.decisions().filter(l => l.kind === 'dispatched')[1]).toMatchObject({ offer: 'o1', replaced: [{ what: 'dispatch', route: 'exempt' }] })
  await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)
  expect(passesKept(w)[0]).toMatchObject({ kind: 'claimed', offer: 'o1' })
})

test('a builder whose branch is already built under his pick is not moved onto an exemption', KIT, async ($, on) => {
  const w = await app($, on)
  await dispatched($, w)
  expect((await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)).deny).toBeUndefined()
  expect((await tool($, DISPATCH, { issue: 16, exempt: SMALL, path: APP })).deny).toBeUndefined()
  const r = await tool($, CLAIM, { issue: 16, path: WT_FILE }, BUILDER)
  expect(r.deny).toContain("is already being built under Dan's pick (offer o1)")
  expect(passesKept(w)).toHaveLength(1)
  expect(passesKept(w)[0]).toMatchObject({ kind: 'claimed', offer: 'o1' })
})

test('the offer behind a dispatch is read again at the claim: one the store no longer holds passes no builder', KIT, async ($, on) => {
  const w = await app($, on)
  await dispatched($, w)
  delete w.store['offer:o1']
  w.logs.length = 0
  const r = await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)
  expect(r.deny).toContain('names offer o1, and the guard no longer holds an answer of Dan')
  expect(r.deny).toContain(HAND_BACK)
  expect(passesKept(w)).toEqual([])
  expect(w.logs).toEqual([])
  expect(lines(w, 'claim-refused').map(l => l.why)).toEqual(['offer-gone'])
})

test('the offer behind a dispatch is read again at the claim: one the store holds with no pick passes no builder', KIT, async ($, on) => {
  const w = await app($, on)
  await dispatched($, w)
  const waiting: Record<string, unknown> = { ...(w.store['offer:o1'] as object), state: 'pending' }
  delete waiting.picked
  w.store['offer:o1'] = waiting
  w.logs.length = 0
  const r = await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)
  expect(r.deny).toContain('names offer o1, and the guard no longer holds an answer of Dan')
  expect(r.deny).toContain(HAND_BACK)
  expect(passesKept(w)).toEqual([])
  expect(w.logs).toEqual([])
  expect(lines(w, 'claim-refused').map(l => l.why)).toEqual(['offer-gone'])
})

for (const [name, input, words] of [
  ['no issue', { path: WT_FILE }, '"issue" must be the number'],
  ['an issue that is no number', { issue: 'fifteen', path: WT_FILE }, '"issue" must be the number'],
  ['a path that is not absolute', { issue: 15, path: 'src/report.ts' }, '"path" must be the absolute path'],
  ['a path in no checkout', { issue: 15, path: '/tmp/notes.txt' }, 'is in no git checkout'],
  ['a field the tool has no place for', { issue: 15, path: WT_FILE, reason: 'small mechanical edit' }, 'the claim tool has no place for "reason"'],
] as const)
  test(`a builder's claim with ${name} is refused, with nothing kept and no line drawn`, KIT, async ($, on) => {
    const w = await app($, on)
    await dispatched($, w)
    w.logs.length = 0
    const r = await tool($, CLAIM, input, BUILDER)
    expect(r.deny).toContain(words)
    expect(passesKept(w)).toEqual([])
    expect(w.logs).toEqual([])
    expect(lines(w, 'claim-refused')).toHaveLength(1)
  })

test('the main session’s claim names an offer: one that names an issue is refused, with nothing kept'.replace('’', "'"), KIT, async ($, on) => {
  const w = await app($, on)
  await dispatched($, w)
  const r = await tool($, CLAIM, { issue: 15, path: WT_FILE })
  expect(r.deny).toContain('"issue" is for an agent the main session dispatched')
  const both = await tool($, CLAIM, { offer: 'o1', issue: 15, path: WT_FILE })
  expect(both.deny).toContain('"issue" is for an agent the main session dispatched')
  expect(passesKept(w)).toEqual([])
})

test('R13: a dispatch the store does not keep is refused in a line of its own, every time, with no line drawn for it', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  w.logs.length = 0
  w.tctl.writesLeft = 0
  for (const n of [1, 2]) {
    const r = await tool($, DISPATCH, { issue: 15, offer: 'o1', path: APP })
    expect(r.deny).toContain(`${FAILED}keep the dispatch for issue #15`)
    expect(r.deny).toContain('nothing was dispatched')
    expect(w.logs.filter(l => l.startsWith(FAILED))).toHaveLength(n)
  }
  expect(w.logs.filter(l => l.startsWith('Dispatching'))).toEqual([])
  expect(dispatchesKept(w)).toEqual([])
  expect(w.errors()).toHaveLength(2)
})

test('R13: a dispatch the store says it kept and does not hold is refused, with no line drawn for it', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  w.logs.length = 0
  w.ctl.setLost = true
  const r = await tool($, DISPATCH, { issue: 15, offer: 'o1', path: APP })
  expect(r.deny).toContain(`${FAILED}keep the dispatch for issue #15`)
  expect(r.deny).toContain('nothing was dispatched')
  expect(w.logs.filter(l => l.startsWith('Dispatching'))).toEqual([])
  expect(dispatchesKept(w)).toEqual([])
})

test('R13: a store read that comes back with no version is the guard’s own failure, and nothing is dispatched or claimed'.replace('’', "'"), KIT, async ($, on) => {
  const w = await app($, on)
  await dispatched($, w)
  w.tctl.noVersions = true
  const d = await tool($, DISPATCH, { issue: 16, offer: 'o1', path: APP })
  expect(d.deny).toContain(FAILED)
  const c = await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)
  expect(c.deny).toContain(`${FAILED}read the dispatch for issue #15`)
  expect(c.deny).not.toContain(HAND_BACK)
  expect(dispatchesKept(w)).toHaveLength(1)
  expect(passesKept(w)).toEqual([])
})

test('R13: a stored dispatch that no longer reads as one is the guard’s own failure, never a verdict'.replace('’', "'"), KIT, async ($, on) => {
  const w = await app($, on)
  await dispatched($, w)
  const key = await dispatchKey(issueSubject(APP, 15))
  w.store[key] = { ...(w.store[key] as object), v: 3 }
  const c = await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)
  expect(c.deny).toContain(`${FAILED}read the dispatch for issue #15`)
  expect(c.deny).not.toContain(HAND_BACK)
  expect(passesKept(w)).toEqual([])
  expect(w.errors().length).toBeGreaterThan(0)
})

test('writes are versioned: a dispatch under his pick that another session landed while an exemption was being written is not overwritten', KIT, async ($, on) => {
  const w = await app($, on)
  const key = await dispatchKey(issueSubject(APP, 15))
  const theirs = { v: 1, subject: issueSubject(APP, 15), issue: 15, at: '2026-12-02T15:00:00.000Z', session: 's1', headless: false, kindOfWork: 'number goal', whatItIsFor: 'internal tool screen', offer: 'o7' }
  w.tctl.race = { key, value: theirs }
  const r = await tool($, DISPATCH, { issue: 15, exempt: SMALL, path: APP })
  expect(r.deny).toContain("is already dispatched under Dan's pick (offer o7)")
  expect(w.store[key]).toMatchObject({ offer: 'o7' })
})

const KEPT = { v: 1, subject: 'issue:/w/app#15', issue: 15, at: '2026-12-02T15:00:00.000Z', session: 's1', headless: false, kindOfWork: 'number goal', whatItIsFor: 'internal tool screen', offer: 'o1' }
test('a stored dispatch is read back whole, by the format that wrote it, and never cast', () => {
  expect(readDispatch('issue:/w/app#15', KEPT)).toEqual({ dispatch: KEPT })
  const exempt = { ...KEPT, offer: undefined, exempt: { reason: 'notes or docs only', why: 'two typos in the guide' } }
  delete (exempt as { offer?: string }).offer
  expect(readDispatch('issue:/w/app#15', exempt)).toEqual({ dispatch: exempt })
  for (const [broken, why] of [
    [{ ...KEPT, v: 3 }, 'it was written under format 3'],
    [{ ...KEPT, v: undefined }, 'it names no format'],
    [{ ...KEPT, subject: 'issue:/w/app#16' }, 'it is the dispatch of another issue'],
    [{ ...KEPT, issue: 16 }, 'its issue is not the one it is kept for'],
    [{ ...KEPT, issue: '15' }, 'its issue is not the one it is kept for'],
    [{ ...KEPT, at: 'yesterday' }, 'it does not say when it was recorded'],
    [{ ...KEPT, session: '' }, 'it names no session'],
    [{ ...KEPT, headless: 'no' }, 'it does not say what kind of session recorded it'],
    [{ ...KEPT, kindOfWork: 'chores' }, 'its kind of work is outside the list'],
    [{ ...KEPT, whatItIsFor: undefined }, 'what it is for is outside the list'],
    [{ ...KEPT, offer: 'o 1' }, 'it names no offer and holds no exemption'],
    [{ ...KEPT, offer: undefined }, 'it names no offer and holds no exemption'],
    [{ ...KEPT, exempt: { reason: 'small mechanical edit', why: 'renaming one helper' } }, 'it names an offer and holds an exemption too'],
    [{ ...KEPT, offer: undefined, exempt: { reason: 'quick', why: 'renaming one helper' } }, 'it names no offer and holds no exemption'],
    ['dispatched', 'it names no format'],
    [null, 'it names no format'],
  ] as const) {
    const read = readDispatch('issue:/w/app#15', broken)
    expect('unread' in read ? read.unread : 'read').toContain(why)
  }
})

const sweepLine = (w: TW) => lines(w, 'swept').filter(l => l.mode === 'start')

test('a session start removes a dispatch record once it is past the days kept, leaves a newer one, and counts what it cannot read', KIT, async ($, on) => {
  const w = await app($, on)
  await dispatched($, w, 'o1', 15)
  await w.clock.advance((KEEP_DAYS - 1) * DAY)
  await dispatched($, w, 'o2', 16)
  w.store['dispatch:unreadable'] = { v: 9 }
  await w.clock.advance(2 * DAY)
  await start($, w)
  expect(dispatchesKept(w).map(d => d.issue)).toEqual([16, undefined])
  expect(sweepLine(w)).toHaveLength(1)
  expect(sweepLine(w)[0]).toMatchObject({ dispatches: 1, unread: 1, keepDays: KEEP_DAYS })
  expect(w.archive().filter(l => String(l.key).startsWith('dispatch:')).map(l => (l.value as { issue: number }).issue)).toEqual([15])
  await start($, w)
  expect(sweepLine(w)).toHaveLength(1)
  await w.clock.advance(KEEP_DAYS * DAY)
  await start($, w)
  expect(dispatchesKept(w).map(d => d.issue)).toEqual([undefined])
  expect(sweepLine(w)).toHaveLength(2)
})

test('a start with no dispatch in the store clears nothing out and writes no line for it', KIT, async ($, on) => {
  const w = await app($, on)
  await start($, w)
  expect(sweepLine(w)).toEqual([])
  expect(w.logs).toEqual([])
})

test('R13: a clearing out that cannot read the store says so and removes no dispatch record', KIT, async ($, on) => {
  const w = await app($, on)
  await dispatched($, w)
  await w.clock.advance((KEEP_DAYS + 1) * DAY)
  w.logs.length = 0
  w.tctl.noVersions = true
  await start($, w)
  expect(w.logs.some(l => l.startsWith(`${FAILED}clear out its store`))).toBe(true)
  expect(dispatchesKept(w)).toHaveLength(1)
  expect(sweepLine(w)).toEqual([])
})

// ---- Every route a builder starts under ----
//
// Invented: an app at /w/app, its issues, a pairing Dan exempted on a made up day under a made up
// issue, and a made up outage.

const RELEASE = 'mcp__bigger-is-better__release'
const URGENT = 'mcp__bigger-is-better__urgent'
const BROKEN = 'Sign in fails for every agent since the 2 PM deploy.'
const UPKEEP = { kindOfWork: 'upkeep', whatItIsFor: 'config and tooling' } as const
const ENTRY = { ...UPKEEP, decided: '2026-12-01', issue: 4300 }
const fileOf = (...entries: unknown[]) => JSON.stringify({ v: 1, pairings: entries })
const owedKept = (w: TW) => w.kept('owed:')
const builderPasses = (w: TW) => passesKept(w).filter(p => p.agent === 'a1')
/** The Mac asleep, and offer o1 made in this session and released, which keeps question t1 for his return. */
const releasedAsleep = async ($: T$, w: TW, id = 'o1') => {
  w.tctl.asleep = true
  expect((await offer($, TWO, id)).deny).toBeUndefined()
  expect((await tool($, RELEASE, { offer: id, path: APP })).deny).toBeUndefined()
}
/** An urgent patch declared in this session, which keeps question t1 for the deeper fix. */
const declared = async ($: T$) => expect((await tool($, URGENT, { broken: BROKEN, path: APP })).deny).toBeUndefined()

test('R9: while the Mac is asleep, a dispatch under an offer this session released passes its builder the version he asked for and nothing of the bigger one, and his question stays owed', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  await releasedAsleep($, w)
  w.logs.length = 0
  const r = await tool($, DISPATCH, { issue: 15, released: 'o1', path: APP })
  expect(r.deny).toBeUndefined()
  expect(dispatchesKept(w)).toHaveLength(1)
  expect(dispatchesKept(w)[0]).toMatchObject({ v: 2, subject: issueSubject(APP, 15), issue: 15, released: 'o1', session: 's1', kindOfWork: 'number goal', whatItIsFor: 'internal tool screen' })
  expect(w.logs).toEqual(['Dispatching an agent to build as asked, with no pick of yours: Cache the report query for ten minutes. For issue #15 in app, offer o1, which waits for your return.'])
  expect(w.decisions().filter(l => l.kind === 'dispatched')[0]).toMatchObject({ issue: 15, released: 'o1', absent: 'asleep', kindOfWork: 'number goal' })
  expect(said(r)).toContain('Cache the report query for ten minutes')
  expect(said(r)).not.toContain('Precompute')
  w.logs.length = 0
  const c = await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)
  expect(c.deny).toBeUndefined()
  expect(builderPasses(w)).toHaveLength(1)
  expect(builderPasses(w)[0]).toMatchObject({ subject: `${APP}@worktree-agent-a1`, kind: 'released', from: 'tool', agent: 'a1', lasting: false, kindOfWork: 'number goal', whatItIsFor: 'internal tool screen' })
  expect(said(c)).toContain('Cache the report query for ten minutes')
  expect(said(c)).toContain('nothing of the bigger one')
  expect(said(c)).not.toContain('Precompute')
  expect(w.logs).toEqual(['Building as asked, with no pick of yours: Cache the report query for ten minutes. For worktree-agent-a1 in app, issue #15, by a dispatched agent, offer o1, which waits for your return. This session only.'])
  expect(w.decisions().filter(l => l.kind === 'released').at(-1)).toMatchObject({ offer: 'o1', issue: 15, agent: 'a1', absent: 'asleep', subject: `${APP}@worktree-agent-a1` })
  expect(w.decisions().filter(l => l.kind === 'picked')).toEqual([])
  expect(owedKept(w)).toHaveLength(1)
  expect(owedKept(w)[0]).toMatchObject({ kind: 'released', offer: 'o1' })
  expect(owedKept(w)[0]?.answer).toBeUndefined()
  await edit(w, $)
  expect(held(w)).toEqual([])
})

test('R9: once Dan is back a released offer dispatches nothing, even before he has answered it, and a dispatch made while the Mac was asleep passes no builder', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  await releasedAsleep($, w)
  w.tctl.asleep = false
  w.logs.length = 0
  const r = await tool($, DISPATCH, { issue: 15, released: 'o1', path: APP })
  expect(r.deny).toContain('Dan is at the prompt, so nothing is dispatched under the release of offer o1')
  expect(dispatchesKept(w)).toEqual([])
  expect(w.logs).toEqual([])
  expect(lines(w, 'dispatch-refused').map(l => l.why)).toEqual(['at-the-prompt'])
  w.tctl.asleep = true
  expect((await tool($, DISPATCH, { issue: 15, released: 'o1', path: APP })).deny).toBeUndefined()
  w.tctl.asleep = false
  w.logs.length = 0
  const c = await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)
  expect(c.deny).toContain('The guard cannot see that Dan is away now (what it read: ')
  expect(c.deny).toContain('scope modes says Dan is home and awake), so nothing is built under the release of offer o1')
  expect(c.deny).toContain(HAND_BACK)
  expect(builderPasses(w)).toEqual([])
  expect(w.logs).toEqual([])
  expect(lines(w, 'claim-refused').map(l => l.why)).toEqual(['back'])
})

test('R7: a release dispatches only an offer this session released and Dan has not answered', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  w.tctl.asleep = true
  expect((await offer($, TWO, 'o1')).deny).toBeUndefined()
  const notReleased = (await tool($, DISPATCH, { issue: 15, released: 'o1', path: APP })).deny
  expect(notReleased).toContain('Offer o1 was not released')
  expect(notReleased).toContain('load it with ToolSearch first: query "select:mcp__bigger-is-better__release"')
  const unknown = (await tool($, DISPATCH, { issue: 15, released: 'o9', path: APP })).deny
  expect(unknown).toContain('No offer is stored under o9')
  expect(unknown).toContain('load it with ToolSearch first: query "select:mcp__bigger-is-better__release"')
  await answered($, w, 'o2')
  expect((await tool($, DISPATCH, { issue: 15, released: 'o2', path: APP })).deny).toContain('Offer o2 was already answered by Dan')
  expect(dispatchesKept(w)).toEqual([])
  expect(lines(w, 'dispatch-refused').map(l => l.why)).toEqual(['not-released', 'unknown-offer', 'answered'])
})

test('R7: Dan answering a released offer after its dispatch moves no builder onto the release', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  await releasedAsleep($, w)
  expect((await tool($, DISPATCH, { issue: 15, released: 'o1', path: APP })).deny).toBeUndefined()
  w.store['offer:o1'] = { ...(w.store['offer:o1'] as object), state: 'picked', picked: { picked: 'bigger', at: '2026-12-02T15:00:00.000Z', session: 's1' } }
  const c = await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)
  expect(c.deny).toContain('Dan answered offer o1 after this dispatch')
  expect(builderPasses(w)).toEqual([])
  expect(lines(w, 'claim-refused').map(l => l.why)).toEqual(['answered'])
})

test('R7: once Dan has answered the question a release kept, nothing is dispatched or claimed under that release, even with him away again', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  await releasedAsleep($, w)
  expect((await tool($, DISPATCH, { issue: 15, released: 'o1', path: APP })).deny).toBeUndefined()
  w.store['owed:t1'] = { ...(w.store['owed:t1'] as object), answer: { at: '2026-12-02T15:00:00.000Z', session: 's1', chose: 'bigger' } }
  w.logs.length = 0
  const c = await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)
  expect(c.deny).toContain('Dan has answered the question the release of offer o1 kept')
  expect(c.deny).toContain(HAND_BACK)
  expect(builderPasses(w)).toEqual([])
  const r = await tool($, DISPATCH, { issue: 16, released: 'o1', path: APP })
  expect(r.deny).toContain('Dan has answered the question the release of offer o1 kept')
  expect(dispatchesKept(w).map(d => d.issue)).toEqual([15])
  expect(w.logs).toEqual([])
  expect(lines(w, 'claim-refused').map(l => l.why)).toEqual(['release-answered'])
  expect(lines(w, 'dispatch-refused').map(l => l.why)).toEqual(['release-answered'])
})

test('R7: an offer released again after Dan answered its first release dispatches and claims nothing, though the new release waits unanswered', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  await releasedAsleep($, w)
  expect((await tool($, DISPATCH, { issue: 15, released: 'o1', path: APP })).deny).toBeUndefined()
  w.store['owed:t1'] = { ...(w.store['owed:t1'] as object), answer: { at: '2026-12-02T15:00:00.000Z', session: 's1', chose: 'bigger' } }
  expect((await tool($, RELEASE, { offer: 'o1', path: APP }, { tool_use_id: 't2' })).deny).toBeUndefined()
  expect(owedKept(w).filter(o => o.kind === 'released' && o.answer === undefined)).toHaveLength(1)
  const c = await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)
  expect(c.deny).toContain('Dan has answered the question the release of offer o1 kept')
  expect(builderPasses(w)).toEqual([])
  const r = await tool($, DISPATCH, { issue: 16, released: 'o1', path: APP })
  expect(r.deny).toContain('Dan has answered the question the release of offer o1 kept')
  expect(dispatchesKept(w).map(d => d.issue)).toEqual([15])
  expect(lines(w, 'claim-refused').map(l => l.why)).toEqual(['release-answered'])
  expect(lines(w, 'dispatch-refused').map(l => l.why)).toEqual(['release-answered'])
})

test('a builder under a release whose guard cannot read scope modes is told what was read, never that Dan is back', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  await releasedAsleep($, w)
  expect((await tool($, DISPATCH, { issue: 15, released: 'o1', path: APP })).deny).toBeUndefined()
  w.tctl.scopeFails = true
  const c = await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)
  expect(c.deny).toContain('scope modes could not answer')
  expect(c.deny).not.toContain('Dan is back')
  expect(builderPasses(w)).toEqual([])
  expect(lines(w, 'claim-refused').map(l => l.why)).toEqual(['back'])
})

test('R12: a dispatch under a pairing the committed file lists passes its builder as asked, and Dan is shown a line', KIT, async ($, on) => {
  const w = await app($, on)
  w.tctl.pairings = fileOf(ENTRY)
  const r = await tool($, DISPATCH, { issue: 16, pairing: UPKEEP, path: APP })
  expect(r.deny).toBeUndefined()
  expect(dispatchesKept(w)[0]).toMatchObject({ v: 2, issue: 16, pairing: { decided: '2026-12-01', issue: 4300 }, kindOfWork: 'upkeep', whatItIsFor: 'config and tooling' })
  expect(w.logs).toEqual(['No bigger version offered: upkeep, config and tooling jobs are exempt (you decided on 2026-12-01, issue #4300). For issue #16 in app, by a dispatched agent.'])
  expect(w.decisions().filter(l => l.kind === 'dispatched')[0]).toMatchObject({ issue: 16, kindOfWork: 'upkeep', whatItIsFor: 'config and tooling', pairing: { decided: '2026-12-01', issue: 4300 } })
  w.logs.length = 0
  const c = await tool($, CLAIM, { issue: 16, path: WT_FILE }, BUILDER)
  expect(c.deny).toBeUndefined()
  expect(builderPasses(w)[0]).toMatchObject({ subject: `${APP}@worktree-agent-a1`, kind: 'pairing', from: 'tool', agent: 'a1', kindOfWork: 'upkeep', whatItIsFor: 'config and tooling' })
  expect(w.logs).toEqual(['No bigger version offered: upkeep, config and tooling jobs are exempt (you decided on 2026-12-01, issue #4300). For worktree-agent-a1 in app, issue #16, by a dispatched agent. This session only.'])
  expect(w.decisions().filter(l => l.kind === 'paired')[0]).toMatchObject({ ...UPKEEP, subject: `${APP}@worktree-agent-a1`, issue: 4300, forIssue: 16, agent: 'a1', decided: '2026-12-01' })
  expect(said(c)).toContain('build this one as asked')
  await edit(w, $)
  expect(held(w)).toEqual([])
})

test('R12: a pairing the committed file does not list, or one taken out of it after the dispatch, passes no builder, in the pairing tool own words', KIT, async ($, on) => {
  const w = await app($, on)
  const NOT_LISTED = 'upkeep, config and tooling jobs are not exempt: pairings.json holds no entry for the pairing'
  const r = await tool($, DISPATCH, { issue: 16, pairing: UPKEEP, path: APP })
  expect(r.deny).toContain(NOT_LISTED)
  expect(dispatchesKept(w)).toEqual([])
  expect(lines(w, 'dispatch-refused').map(l => l.why)).toEqual(['not-exempt'])
  expect(((await $.tool.call({ tool: 'mcp__bigger-is-better__pairing', tool_use_id: 'p1', ...UPKEEP, path: APP } as never)) as R).deny).toContain(NOT_LISTED)
  w.tctl.pairings = fileOf(ENTRY)
  expect((await tool($, DISPATCH, { issue: 16, pairing: UPKEEP, path: APP })).deny).toBeUndefined()
  w.tctl.pairings = fileOf()
  w.logs.length = 0
  const c = await tool($, CLAIM, { issue: 16, path: WT_FILE }, BUILDER)
  expect(c.deny).toContain(NOT_LISTED)
  expect(c.deny).toContain(HAND_BACK)
  expect(c.deny).toContain(A.ROUTES_TOLD)
  expect(builderPasses(w)).toEqual([])
  expect(w.logs).toEqual([])
  expect(lines(w, 'claim-refused').map(l => l.why)).toEqual(['not-exempt'])
})

test('R12: a list of exempt pairings that cannot be read dispatches nothing, and says it is the guard own failure', KIT, async ($, on) => {
  const w = await app($, on)
  w.tctl.pairingsFails = 'EACCES: permission denied'
  const r = await tool($, DISPATCH, { issue: 16, pairing: UPKEEP, path: APP })
  expect(r.deny).toContain(`${FAILED}read its list of exempt pairings`)
  expect(dispatchesKept(w)).toEqual([])
})

test('R14: a pairing never takes the place of Dan pick: not over a dispatch under it, not for an issue covered by it, not on a branch built under it', KIT, async ($, on) => {
  const w = await app($, on)
  w.tctl.pairings = fileOf(ENTRY)
  await dispatched($, w)
  expect((await tool($, DISPATCH, { issue: 15, pairing: UPKEEP, path: APP })).deny).toContain("is already dispatched under Dan's pick (offer o1), and an exempt pairing never replaces his answer")
  expect((await tool($, COVER, { offer: 'o1', issues: [17], path: APP })).deny).toBeUndefined()
  expect((await tool($, DISPATCH, { issue: 17, pairing: UPKEEP, path: APP })).deny).toContain("is already built under Dan's pick (offer o1), and an exempt pairing never replaces his answer")
  expect((await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)).deny).toBeUndefined()
  expect((await tool($, DISPATCH, { issue: 16, pairing: UPKEEP, path: APP })).deny).toBeUndefined()
  const c = await tool($, CLAIM, { issue: 16, path: WT_FILE }, BUILDER)
  expect(c.deny).toContain("is already being built under Dan's pick (offer o1), and an exempt pairing never replaces his answer")
  expect(builderPasses(w)).toHaveLength(1)
  expect(builderPasses(w)[0]).toMatchObject({ kind: 'claimed', offer: 'o1' })
})

test('R8: a dispatch under an urgent patch this session declared passes its builder for the patch only, and the deeper fix stays owed', KIT, async ($, on) => {
  const w = await app($, on)
  await declared($)
  w.logs.length = 0
  const r = await tool($, DISPATCH, { issue: 18, urgent: 't1', path: APP })
  expect(r.deny).toBeUndefined()
  expect(dispatchesKept(w)[0]).toMatchObject({ v: 2, issue: 18, urgent: { owed: 't1', broken: BROKEN }, kindOfWork: 'bug fix' })
  expect(dispatchesKept(w)[0]?.whatItIsFor).toBeUndefined()
  expect(w.logs).toEqual(['Dispatching an agent to patch what is broken, with no bigger version offered first: Sign in fails for every agent since the 2 PM deploy. For issue #18 in app. The deeper fix stays owed to you.'])
  expect(w.decisions().filter(l => l.kind === 'dispatched')[0]).toMatchObject({ issue: 18, urgent: 't1', broken: BROKEN, kindOfWork: 'bug fix' })
  expect(said(r)).toContain(
    "Once the guard sees main in app merge, or the agent's branch merge while the pass its claim keeps there stands, the deeper fix comes due and the guard has Dan asked about question t1. A merge of that branch after it is claimed again, for another job or by another session, does not make it due: the patch then stays listed as waiting at each session start in app until Dan settles it.",
  )
  expect(said(r)).not.toContain("not the agent's branch")
  expect(said(r)).not.toContain("Once the guard sees the agent's branch or main in app merge, the deeper fix comes due")
  w.logs.length = 0
  const c = await tool($, CLAIM, { issue: 18, path: WT_FILE }, BUILDER)
  expect(c.deny).toBeUndefined()
  expect(builderPasses(w)[0]).toMatchObject({ subject: `${APP}@worktree-agent-a1`, kind: 'exempt', from: 'tool', agent: 'a1', kindOfWork: 'bug fix', exempt: { reason: 'urgent patch', why: BROKEN, files: [], lines: 0 } })
  expect(said(c)).toContain('Patch what is broken and no more')
  expect(w.logs).toEqual(['Urgent patch, with no bigger version offered first: Sign in fails for every agent since the 2 PM deploy. For worktree-agent-a1 in app, issue #18, by a dispatched agent. This session only.'])
  expect(w.decisions().filter(l => l.kind === 'exempt').at(-1)).toMatchObject({ reason: 'urgent patch', why: BROKEN, owed: 't1', issue: 18, agent: 'a1', subject: `${APP}@worktree-agent-a1` })
  expect(owedKept(w)).toHaveLength(1)
  expect(owedKept(w)[0]).toMatchObject({ kind: 'urgent', id: 't1' })
  expect(owedKept(w)[0]?.due).toBeUndefined()
  await edit(w, $)
  expect(held(w)).toEqual([])
})

test('R8: an urgent dispatch names a patch this session declared that still waits: an unknown question, a release question, and a settled patch dispatch nothing', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  const unknownUrgent = (await tool($, DISPATCH, { issue: 18, urgent: 'q9', path: APP })).deny
  expect(unknownUrgent).toContain('No urgent patch is kept under question q9')
  expect(unknownUrgent).toContain('load it with ToolSearch first: query "select:mcp__bigger-is-better__urgent"')
  await releasedAsleep($, w)
  expect((await tool($, DISPATCH, { issue: 18, urgent: 't1', path: APP })).deny).toContain('No urgent patch is kept under question t1')
  w.tctl.asleep = false
  expect((await tool($, URGENT, { broken: BROKEN, path: WT_FILE }, { tool_use_id: 'u1' })).deny).toBeUndefined()
  w.store['owed:u1'] = { ...(w.store['owed:u1'] as object), due: { at: '2026-12-02T15:00:00.000Z', by: 'merged' } }
  expect((await tool($, DISPATCH, { issue: 18, urgent: 'u1', path: APP })).deny).toContain('The urgent patch under question u1 has already merged')
  expect(dispatchesKept(w)).toEqual([])
  expect(lines(w, 'dispatch-refused').map(l => l.why)).toEqual(['unknown-urgent', 'unknown-urgent', 'urgent-done'])
})

test('R8: one urgent patch is dispatched for one issue: the first dispatch writes its issue onto the question under format 5, another issue is refused, and the same issue again is not', KIT, async ($, on) => {
  const w = await app($, on)
  await declared($)
  expect((await tool($, DISPATCH, { issue: 18, urgent: 't1', path: APP })).deny).toBeUndefined()
  expect(owedKept(w)[0]).toMatchObject({ v: 5, id: 't1', kind: 'urgent', broken: BROKEN, dispatched: { issue: 18, subject: issueSubject(APP, 18) } })
  expect(readOwed('t1', owedKept(w)[0])).toMatchObject({ owed: { v: 5, dispatched: { issue: 18 } } })
  w.logs.length = 0
  const r = await tool($, DISPATCH, { issue: 19, urgent: 't1', path: APP })
  expect(r.deny).toContain('The urgent patch under question t1 is for issue #18 of app: the first dispatch under it named that issue, and one urgent patch is one issue')
  expect(dispatchesKept(w).map(d => d.issue)).toEqual([18])
  expect(w.logs).toEqual([])
  expect(lines(w, 'dispatch-refused').map(l => l.why)).toEqual(['urgent-other-issue'])
  expect((await tool($, DISPATCH, { issue: 18, urgent: 't1', path: APP })).deny).toBeUndefined()
  expect(dispatchesKept(w).map(d => d.issue)).toEqual([18])
  expect(owedKept(w)[0]).toMatchObject({ v: 5, dispatched: { issue: 18 } })
})

const OTHER_BROKEN = 'Exports time out for every report over a year long.'

test('R8: a refused urgent dispatch for another issue names the tied issue with its repository and a way out that works: a patch declared again keeps a new question, which is dispatched for that issue', KIT, async ($, on) => {
  const w = await app($, on)
  await declared($)
  expect((await tool($, DISPATCH, { issue: 18, urgent: 't1', path: APP })).deny).toBeUndefined()
  const r = await tool($, DISPATCH, { issue: 19, urgent: 't1', path: APP })
  expect(r.deny).toContain('The urgent patch under question t1 is for issue #18 of app: the first dispatch under it named that issue')
  expect(r.deny).toContain(`For another issue, declare its own patch with ${URGENT} (load it with ToolSearch first: query "select:${URGENT}"), which keeps a new question beside this one, and dispatch under the question it names; or make the offer with mcp__bigger-is-better__offer.`)
  const again = await tool($, URGENT, { broken: OTHER_BROKEN, path: APP }, { tool_use_id: 't2' })
  expect(again.deny).toBeUndefined()
  expect(said(again)).toContain('question t2')
  expect(owedKept(w).map(o => ({ id: o.id, broken: o.broken, issue: (o.dispatched as { issue?: number } | undefined)?.issue }))).toEqual([
    { id: 't1', broken: BROKEN, issue: 18 },
    { id: 't2', broken: OTHER_BROKEN, issue: undefined },
  ])
  expect((await tool($, DISPATCH, { issue: 19, urgent: 't2', path: APP })).deny).toBeUndefined()
  expect(dispatchesKept(w).map(d => d.issue).sort()).toEqual([18, 19])
  expect(owedKept(w).map(o => (o.dispatched as { issue: number }).issue)).toEqual([18, 19])
})

test('R8: an urgent dispatch refused by the dispatch it would replace leaves its question tied to no issue, so the next dispatch under it, for another issue, passes', KIT, async ($, on) => {
  const w = await app($, on)
  await dispatched($, w, 'o1', 18)
  await declared($)
  const r = await tool($, DISPATCH, { issue: 18, urgent: 't1', path: APP })
  expect(r.deny).toContain("is already dispatched under Dan's pick (offer o1)")
  expect(owedKept(w)[0]?.dispatched).toBeUndefined()
  const next = await tool($, DISPATCH, { issue: 19, urgent: 't1', path: APP })
  expect(next.deny).toBeUndefined()
  expect(owedKept(w)[0]).toMatchObject({ v: 5, dispatched: { issue: 19 } })
})

test('R8: two urgent dispatches under one patch for two issues at once: one is kept and tied, and the other is taken back and refused', KIT, async ($, on) => {
  const w = await app($, on)
  await declared($)
  const both = await Promise.all([tool($, DISPATCH, { issue: 18, urgent: 't1', path: APP }), tool($, DISPATCH, { issue: 19, urgent: 't1', path: APP })])
  expect(both.filter(r => r.deny === undefined)).toHaveLength(1)
  const tied = (owedKept(w)[0]?.dispatched as { issue: number }).issue
  expect(dispatchesKept(w).map(d => d.issue)).toEqual([tied])
  expect(w.decisions().filter(l => l.kind === 'dispatched').map(l => l.issue)).toEqual([tied])
  expect(lines(w, 'dispatch-refused').map(l => l.why)).toEqual(['urgent-other-issue'])
})

test('R8: a dispatch record under an urgent patch that is not tied to its issue, as a failed take back would leave, passes no builder', KIT, async ($, on) => {
  const w = await app($, on)
  await declared($)
  expect((await tool($, DISPATCH, { issue: 18, urgent: 't1', path: APP })).deny).toBeUndefined()
  w.store[await dispatchKey(issueSubject(APP, 19))] = { ...dispatchesKept(w)[0], subject: issueSubject(APP, 19), issue: 19 }
  const c = await tool($, CLAIM, { issue: 19, path: WT_FILE }, BUILDER)
  expect(c.deny).toContain('names the urgent patch under question t1, and that patch is not dispatched for this issue')
  expect(builderPasses(w)).toEqual([])
  expect(lines(w, 'claim-refused').map(l => l.why)).toEqual(['urgent-untied'])
})

test('R8: an urgent question built from parts takes the tie to its issue under the format that holds both: the dispatch is kept, and the question keeps its parts', KIT, async ($, on) => {
  const w = await app($, on)
  await declared($)
  const built = { ...owedKept(w)[0], v: 4, called: 'the deeper fix for main in app', parts: FORMAT_4_JUDGE.parts }
  expect(readOwed('t1', built)).toMatchObject({ owed: { v: 4, kind: 'urgent' } })
  w.store['owed:t1'] = built
  expect((await tool($, DISPATCH, { issue: 18, urgent: 't1', path: APP })).deny).toBeUndefined()
  expect(owedKept(w)[0]).toEqual({ ...built, v: 6, dispatched: { issue: 18, subject: issueSubject(APP, 18), at: (owedKept(w)[0]?.dispatched as { at: string }).at } })
  expect(dispatchesKept(w).map(d => d.issue)).toEqual([18])
  expect(w.decisions().filter(l => l.kind === 'dispatched').map(l => l.issue)).toEqual([18])
})

// A question the store holds that no longer reads, as a write between the dispatch's two reads leaves it.
const UNREAD_URGENT = (w: TW) => ({ key: 'owed:t1', value: { ...owedKept(w)[0], v: 5 } })
const TIED_AT = '2026-12-02T15:00:00.000Z'

test('R8: the dispatch a refused urgent dispatch replaced is written back, not removed, so the agent sent under it is still passed', KIT, async ($, on) => {
  const w = await app($, on)
  expect((await tool($, DISPATCH, { issue: 18, exempt: SMALL, path: APP })).deny).toBeUndefined()
  const before = dispatchesKept(w)
  await declared($)
  w.tctl.race = UNREAD_URGENT(w)
  expect((await tool($, DISPATCH, { issue: 18, urgent: 't1', path: APP })).deny).toContain('nothing was dispatched')
  expect(dispatchesKept(w)).toEqual(before)
  expect((await tool($, CLAIM, { issue: 18, path: WT_FILE }, BUILDER)).deny).toBeUndefined()
  expect(builderPasses(w)[0]).toMatchObject({ kind: 'exempt', exempt: { reason: 'small mechanical edit' } })
})

// Each way an urgent dispatch is refused once kept, with its take back failing: what is set up,
// and what the failure line must say a claim under the record left standing meets.
const TAKE_BACK_FAILS: [string, ($: T$, w: TW) => Promise<void>, string][] = [
  [
    'the patch settled meanwhile',
    async ($, w) => {
      w.tctl.race = { key: 'owed:t1', value: { ...owedKept(w)[0], due: { at: TIED_AT, by: 'merged' } } }
      w.tctl.deleteFails = true
    },
    'that record may still stand, and a claim under it is refused, since the urgent patch under question t1 has already merged or been settled',
  ],
  [
    'the question tied to another issue meanwhile',
    async ($, w) => {
      w.tctl.race = { key: 'owed:t1', value: { ...owedKept(w)[0], v: 5, dispatched: { issue: 19, subject: issueSubject(APP, 19), at: TIED_AT } } }
      w.tctl.deleteFails = true
    },
    'that record may still stand, and a claim under it is refused, since the urgent patch under question t1 is dispatched for issue #19 of app',
  ],
  [
    'a question that no longer reads',
    async ($, w) => {
      w.tctl.race = UNREAD_URGENT(w)
      w.tctl.deleteFails = true
    },
    'that record may still stand, and a claim under it is refused, since question t1 is tied to no issue',
  ],
  [
    'a tie the store may or may not have kept',
    async ($, w) => {
      w.tctl.lost = 'owed:'
      w.tctl.deleteFails = true
    },
    'that record may still stand, and a claim under it passes if question t1 was tied to issue #18 before the failure, and is refused if it was not',
  ],
  [
    'a dispatch replaced, whose write back fails',
    async ($, w) => {
      expect((await tool($, DISPATCH, { issue: 18, exempt: SMALL, path: APP })).deny).toBeUndefined()
      w.tctl.race = UNREAD_URGENT(w)
      // The dispatch is written, the tie loses to the other write, and the third write is the write back.
      w.tctl.writeFailsAt = 3
    },
    'that record may still stand, and a claim under it is refused, since question t1 is tied to no issue, and the dispatch it replaced, under an exemption, was not written back;',
  ],
]

for (const [name, setUp, says] of TAKE_BACK_FAILS)
  test(`R8: a failed take back of a refused urgent dispatch says what a claim under the record it left meets: ${name}`, KIT, async ($, on) => {
    const w = await app($, on)
    await declared($)
    await setUp($, w)
    w.logs.length = 0
    expect((await tool($, DISPATCH, { issue: 18, urgent: 't1', path: APP })).deny).toBeDefined()
    const line = w.logs.find(l => l.includes('take back the dispatch'))
    expect(line).toContain(says)
  })

test('R8: a patch declared again while a dispatch ties its question to an issue keeps a new question, and the tied question keeps its own words', KIT, async ($, on) => {
  const w = await app($, on)
  await declared($)
  w.tctl.race = { key: 'owed:t1', value: { ...owedKept(w)[0], v: 5, dispatched: { issue: 18, subject: issueSubject(APP, 18), at: TIED_AT } } }
  const again = await tool($, URGENT, { broken: OTHER_BROKEN, path: APP }, { tool_use_id: 't2' })
  expect(again.deny).toBeUndefined()
  expect(said(again)).toContain('question t2')
  expect(owedKept(w).map(o => ({ id: o.id, broken: o.broken, issue: (o.dispatched as { issue?: number } | undefined)?.issue }))).toEqual([
    { id: 't1', broken: BROKEN, issue: 18 },
    { id: 't2', broken: OTHER_BROKEN, issue: undefined },
  ])
})

test("R8: an urgent patch's tie to its issue is the question's own: it holds once every dispatch record is gone, and a dispatch record that does not read plays no part", KIT, async ($, on) => {
  const w = await app($, on)
  await declared($)
  w.store['dispatch:unreadable'] = { v: 9, subject: 'issue:/w/app#19' }
  w.logs.length = 0
  expect((await tool($, DISPATCH, { issue: 18, urgent: 't1', path: APP })).deny).toBeUndefined()
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
  for (const key of Object.keys(w.store).filter(k => k.startsWith('dispatch:'))) delete w.store[key]
  const r = await tool($, DISPATCH, { issue: 19, urgent: 't1', path: APP })
  expect(r.deny).toContain('The urgent patch under question t1 is for issue #18')
  expect(dispatchesKept(w)).toEqual([])
})

test('R8: an urgent question whose record does not read refuses the urgent dispatch, naming that one question and the way out, a patch declared again, and dispatches nothing', KIT, async ($, on) => {
  const w = await app($, on)
  await declared($)
  w.store['owed:t1'] = { ...owedKept(w)[0], v: 5 }
  w.logs.length = 0
  const r = await tool($, DISPATCH, { issue: 18, urgent: 't1', path: APP })
  expect(r.deny).toContain(`${FAILED}read question t1 (what the store holds as question t1 no longer reads as one: it does not say which issue its patch was dispatched for)`)
  expect(r.deny).toContain('nothing was dispatched')
  expect(r.deny).toContain(`It will not read however often the dispatch is sent again. Declare the patch again with ${URGENT} (load it with ToolSearch first: query "select:${URGENT}"), which keeps a new question beside it, dispatch under the question it names, and tell Dan question t1 does not read.`)
  expect(r.deny).not.toContain('Send the dispatch again')
  expect(dispatchesKept(w)).toEqual([])
  expect(w.logs.filter(l => l.startsWith(FAILED))).toHaveLength(1)
  const again = await tool($, URGENT, { broken: BROKEN, path: APP }, { tool_use_id: 't2' })
  expect(said(again)).toContain('question t2')
  expect((await tool($, DISPATCH, { issue: 18, urgent: 't2', path: APP })).deny).toBeUndefined()
  expect(dispatchesKept(w).map(d => d.issue)).toEqual([18])
})

// ---- A dispatched agent's merge, judged as the main session's own ----

const AGENT_BRANCH = 'worktree-agent-a1'
const HOUR = 60 * 60 * 1000
const turnEnd = async ($: T$, w: TW) => {
  const r = (await ($ as unknown as { classic: { Stop: (e: never) => Promise<unknown> } }).classic.Stop({ hook_event_name: 'Stop', stop_hook_active: false } as never)) as { block?: string }
  await w.clock.settle()
  return r
}
/** An urgent patch declared in this session, dispatched for issue 18, and claimed by the agent. */
const urgentBuilt = async ($: T$) => {
  await declared($)
  expect((await tool($, DISPATCH, { issue: 18, urgent: 't1', path: APP })).deny).toBeUndefined()
  expect((await tool($, CLAIM, { issue: 18, path: WT_FILE }, BUILDER)).deny).toBeUndefined()
}

test('R8: the deeper fix comes due when the guard sees the agent branch that built the urgent patch merge', KIT, async ($, on) => {
  const w = await app($, on)
  await urgentBuilt($)
  await turnEnd($, w)
  expect(owedKept(w)[0]?.due).toBeUndefined()
  w.tctl.prs['31'] = { number: 31, state: 'MERGED', headRefName: AGENT_BRANCH, closingIssuesReferences: [] }
  await w.call($, 'Bash', { command: 'gh pr merge 31 --squash' })
  const r = await turnEnd($, w)
  expect(owedKept(w)[0]).toMatchObject({ kind: 'urgent', id: 't1', due: { by: 'merged', pr: 31 } })
  expect(r.block).toContain('owes Dan 1 question')
})

test('R8: the deeper fix comes due when GitHub says the agent branch that built the urgent patch merged, though the guard never saw the merge', KIT, async ($, on) => {
  const w = await app($, on)
  await urgentBuilt($)
  w.tctl.lists[AGENT_BRANCH] = [{ number: 32, state: 'MERGED', mergedAt: new Date(Date.parse(String(owedKept(w)[0]?.at)) + HOUR).toISOString(), url: 'https://github.com/sam/app/pull/32' }]
  await w.clock.advance(2 * HOUR)
  w.tctl.session = 's2'
  await start($, w)
  expect(owedKept(w)[0]).toMatchObject({ kind: 'urgent', id: 't1', due: { by: 'merged', pr: 32 } })
})

test('R8: an agent branch merged for another job does not make the urgent patch due', KIT, async ($, on) => {
  const w = await app($, on)
  await urgentBuilt($)
  // The same worktree branch is claimed again for another job, so its pass is no longer the patch's.
  w.tctl.pairings = JSON.stringify({ v: 1, pairings: [ENTRY] })
  expect((await tool($, DISPATCH, { issue: 18, pairing: UPKEEP, path: APP })).deny).toBeUndefined()
  expect((await tool($, CLAIM, { issue: 18, path: WT_FILE }, BUILDER)).deny).toBeUndefined()
  w.tctl.prs['31'] = { number: 31, state: 'MERGED', headRefName: AGENT_BRANCH, closingIssuesReferences: [] }
  await w.call($, 'Bash', { command: 'gh pr merge 31 --squash' })
  await turnEnd($, w)
  expect(owedKept(w)[0]?.due).toBeUndefined()
})

test("R8: a record of what an agent branch is built under that does not read is said once a session for that record, as the guard's own failure, however many turn ends and waiting patches meet it, and the readable one still makes the patch due", KIT, async ($, on) => {
  const w = await app($, on)
  await urgentBuilt($)
  // A second patch, declared once the first was dispatched, waits beside it.
  expect((await tool($, URGENT, { broken: OTHER_BROKEN, path: APP }, { tool_use_id: 't2' })).deny).toBeUndefined()
  w.store['handed:unreadable'] = { v: 9, subject: `${APP}@worktree-agent-a9` }
  w.logs.length = 0
  const failures = () => w.logs.filter(l => l.startsWith(FAILED))
  await turnEnd($, w)
  await turnEnd($, w)
  await turnEnd($, w)
  expect(failures()).toHaveLength(1)
  expect(failures()[0]).toContain(`${FAILED}read a record of what an agent branch is built under, while looking for one built under the urgent patch for main in app (what the store holds for ${APP}@worktree-agent-a9 `)
  expect(failures()[0]).toContain("so if it is one of that patch's, that branch's merge does not make the deeper fix after it due, and this is said once a session for this record;")
  w.store['handed:unreadable-too'] = { v: 9, subject: `${APP}@worktree-agent-a8` }
  await turnEnd($, w)
  await turnEnd($, w)
  expect(failures()).toHaveLength(2)
  expect(failures()[1]).toContain(`what the store holds for ${APP}@worktree-agent-a8 `)
  w.tctl.prs['31'] = { number: 31, state: 'MERGED', headRefName: AGENT_BRANCH, closingIssuesReferences: [] }
  await w.call($, 'Bash', { command: 'gh pr merge 31 --squash' })
  await turnEnd($, w)
  expect(owedKept(w)[0]).toMatchObject({ kind: 'urgent', id: 't1', due: { by: 'merged', pr: 31 } })
  expect(failures()).toHaveLength(2)
  w.tctl.session = 's2'
  await start($, w)
  expect(failures()).toHaveLength(4)
})

test('what an agent branch is built under is kept while its pass stands, at any age, and cleared out once the pass has ended and the record is old', KIT, async ($, on) => {
  const branch = '18-signin-patch'
  const w = await app($, on, branch, [18])
  await urgentBuilt($)
  expect(w.kept('handed:')).toMatchObject([{ v: 1, subject: `${APP}@${branch}`, urgent: 't1', branch, lasting: true }])
  await w.clock.advance((KEEP_DAYS + 1) * DAY)
  w.tctl.session = 's2'
  await start($, w)
  expect(w.kept('handed:')).toHaveLength(1)
  w.tctl.prs['31'] = { number: 31, state: 'MERGED', headRefName: branch, closingIssuesReferences: [] }
  await w.call($, 'Bash', { command: 'gh pr merge 31 --squash' })
  await w.clock.advance(2 * DAY)
  w.tctl.session = 's3'
  await start($, w)
  expect(w.kept('handed:')).toEqual([])
  expect(lines(w, 'swept').at(-1)).toMatchObject({ handed: 1 })
})

test('R9: a released job an agent built that grew past the version asked for is logged at its merge, as the main session own is', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  await releasedAsleep($, w)
  expect((await tool($, DISPATCH, { issue: 15, released: 'o1', path: APP })).deny).toBeUndefined()
  expect((await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)).deny).toBeUndefined()
  w.tctl.prs['34'] = { number: 34, state: 'OPEN', headRefName: AGENT_BRANCH, closingIssuesReferences: [], additions: 900, deletions: 0, changedFiles: 3, files: [{ path: 'src/report.ts', additions: 900, deletions: 0, changeType: 'MODIFIED' }] }
  w.tctl.mergesLand = true
  await w.call($, 'Bash', { command: 'gh pr merge 34 --squash' })
  expect(w.decisions().filter(l => l.kind === 'grew')).toMatchObject([{ offer: 'o1', picked: 'released', pr: 34, stated: { files: 2, lines: 40 }, counted: { files: 3, lines: 900 }, subject: `${APP}@${AGENT_BRANCH}` }])
})

const KEPT_1 = { v: 1, subject: 'issue:/w/app#15', issue: 15, at: '2026-12-02T15:00:00.000Z', session: 's1', headless: false, kindOfWork: 'number goal', whatItIsFor: 'internal tool screen', offer: 'o1' }
const KEPT_2 = { ...KEPT_1, v: 2 }

test('a dispatch the store holds under format 1 still reads, and still passes its builder', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  w.store[await dispatchKey(issueSubject(APP, 15))] = { ...KEPT_1, subject: issueSubject(APP, 15) }
  const c = await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)
  expect(c.deny).toBeUndefined()
  expect(builderPasses(w)[0]).toMatchObject({ kind: 'claimed', offer: 'o1', picked: 'bigger' })
})

test('a dispatch stored under format 2 is read back whole for each route, and one naming no route or two is none', () => {
  const without = (o: Record<string, unknown>, key: string) => Object.fromEntries(Object.entries(o).filter(([k]) => k !== key))
  const bare2 = without(KEPT_2, 'offer')
  for (const kept of [
    KEPT_2,
    { ...bare2, released: 'o1' },
    { ...without(bare2, 'whatItIsFor'), kindOfWork: 'bug fix', urgent: { owed: 't1', broken: BROKEN } },
    { ...bare2, kindOfWork: 'upkeep', whatItIsFor: 'config and tooling', pairing: { decided: '2026-12-01', issue: 4300 } },
    { ...bare2, exempt: { reason: 'notes or docs only', why: 'two typos in the guide' } },
  ])
    expect(readDispatch('issue:/w/app#15', kept)).toEqual({ dispatch: kept })
  for (const [broken, why] of [
    [bare2, 'it names no route it was dispatched under'],
    [{ ...KEPT_2, released: 'o2' }, 'it names more than one route'],
    [{ ...bare2, released: 'o 1' }, 'its release names no offer'],
    [{ ...without(bare2, 'whatItIsFor'), urgent: { owed: 't1' } }, 'its urgent patch names no question and what is broken'],
    [{ ...bare2, urgent: { owed: 't1', broken: BROKEN } }, 'what it is for is outside the list'],
    [{ ...bare2, pairing: { decided: '2026-12-01' } }, 'its pairing does not say when Dan exempted it and under which issue'],
    [{ ...bare2, exempt: { reason: 'quick', why: 'x' } }, 'its exemption holds no reason from the list'],
    [{ ...bare2, released: 'o1', whatItIsFor: undefined }, 'what it is for is outside the list'],
    [{ ...KEPT_2, session: '' }, 'it names no session'],
  ] as const) {
    const read = readDispatch('issue:/w/app#15', broken)
    expect('unread' in read ? read.unread : 'read').toContain(why)
  }
})

const ROUTE_SETUP: Record<string, ($: T$, w: TW) => Promise<object>> = {
  offer: async ($, w) => {
    await answered($, w, 'o1')
    return { offer: 'o1' }
  },
  released: async ($, w) => {
    await releasedAsleep($, w)
    return { released: 'o1' }
  },
  urgent: async $ => {
    await declared($)
    return { urgent: 't1' }
  },
  pairing: async (_, w) => {
    w.tctl.pairings = fileOf(ENTRY)
    return { pairing: UPKEEP }
  },
  exempt: async () => ({ exempt: SMALL }),
}

test('R15: every kind of pass a builder can start under has a route in the dispatch tool, or is named as needing none, and a kind added with neither fails', () => {
  expect(A.unrouted(PASS_KINDS)).toEqual([])
  expect(A.unrouted([...PASS_KINDS, 'handed-over'])).toEqual(['handed-over'])
  expect(Object.keys(A.NEEDS_NO_ROUTE)).toEqual(['predates-guard'])
  for (const kind of Object.keys(A.NEEDS_NO_ROUTE)) expect(PASS_KINDS as readonly string[]).toContain(kind)
  for (const kind of A.DISPATCH_ROUTES.map(r => r.kind)) expect(PASS_KINDS as readonly string[]).toContain(kind)
  expect(Object.keys(DISPATCH_SCHEMA.properties).filter(k => k !== 'issue' && k !== 'path')).toEqual(A.DISPATCH_ROUTES.map(r => r.field))
  expect(Object.keys(ROUTE_SETUP)).toEqual(A.DISPATCH_ROUTES.map(r => r.field))
})

for (const route of A.DISPATCH_ROUTES)
  test(`R15: the ${route.field} route, driven through the dispatch tool and a builder claim, writes the kind of pass it is listed for (${route.kind})`, KIT_SCOPE_LIVE, async ($, on) => {
    const w = await app($, on)
    const setup = ROUTE_SETUP[route.field]
    if (setup === undefined) throw new Error(`no test drives the ${route.field} route: add it to ROUTE_SETUP`)
    const r = await tool($, DISPATCH, { issue: 15, ...(await setup($, w)), path: APP })
    expect(r.deny).toBeUndefined()
    expect((await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)).deny).toBeUndefined()
    expect(builderPasses(w).map(p => p.kind)).toEqual([route.kind])
  })

test('a builder whose claim is refused is told which route fits its job, each route with when it fits', KIT, async ($, on) => {
  const w = await app($, on)
  const r = await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)
  expect(r.deny).toContain(HAND_BACK)
  expect(r.deny).toContain(A.ROUTES_TOLD)
  for (const route of A.DISPATCH_ROUTES) expect(A.ROUTES_TOLD).toContain(`"${route.field}" ${route.fits}`)
  expect(A.ROUTES_TOLD).toContain('Name the one that fits this job in your report')
  await dispatched($, w)
  w.tctl.session = 's2'
  expect((await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)).deny).toContain(A.ROUTES_TOLD)
})

// ---- A Claude Code older than the store's versions ----

const TOO_OLD =
  'The bigger is better guard cannot judge changes in this session: this Claude Code is 2.1.328, too old for it, and the guard needs 2.1.333 or newer. No claim, cover or exemption is kept, and nothing is held. This is said once a session; the error is kept in ~/.claude-bigger-is-better/errors.jsonl.'
const TOLD_BEFORE = 'The bigger is better guard recorded nothing: this Claude Code is too old for it, as its earlier line in this session says.'

// The release is read once a load of the mod, so each world is put on the old release before the
// guard first reads the store through its versioned read.

test('R28: on a Claude Code too old for the guard, a first dispatch is refused in the one line Dan is shown, with no advice to send it again, and every dispatch and claim after it in a few words that point back to it', KIT, async ($, on) => {
  const w = await app($, on)
  await answeredUnread($, w, 'o1')
  w.logs.length = 0
  w.ctl.release = OLD_RELEASE
  expect((await tool($, DISPATCH, { issue: 15, exempt: SMALL, path: APP })).deny).toBe(TOO_OLD)
  const after = [
    [DISPATCH, { issue: 15, exempt: SMALL, path: APP }, {}],
    [DISPATCH, { issue: 16, offer: 'o1', path: APP }, {}],
    [CLAIM, { issue: 15, path: WT_FILE }, BUILDER],
  ] as const
  for (const [name, input, extra] of after) {
    const r = await tool($, name, input, extra)
    expect(r.deny).toBe(TOLD_BEFORE)
    expect(r.result).toBeUndefined()
  }
  expect(w.logs).toEqual([TOO_OLD])
  expect(w.errors()).toHaveLength(1)
  expect(lines(w, 'too-old')).toHaveLength(1)
  expect(dispatchesKept(w)).toEqual([])
  expect(passesKept(w)).toEqual([])
})

test("R28: on a Claude Code too old for the guard, a builder's first claim under a dispatch the store holds is refused in the one line Dan is shown, with no advice to send it again, and the claim after it in a few words", KIT, async ($, on) => {
  const w = await app($, on)
  const subject = issueSubject(APP, 15)
  const standing = { v: DISPATCH_FORMAT, subject, issue: 15, at: '2026-12-02T15:00:00.000Z', session: 's1', headless: false, kindOfWork: 'upkeep', whatItIsFor: 'config and tooling', exempt: { reason: SMALL.reason, why: SMALL.why } }
  expect(readDispatch(subject, standing)).toEqual({ dispatch: standing })
  const key = await dispatchKey(subject)
  w.store[key] = standing
  w.logs.length = 0
  w.ctl.release = OLD_RELEASE
  expect((await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)).deny).toBe(TOO_OLD)
  const again = await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)
  expect(again.deny).toBe(TOLD_BEFORE)
  expect(again.result).toBeUndefined()
  expect(w.logs).toEqual([TOO_OLD])
  expect(w.errors()).toHaveLength(1)
  expect(builderPasses(w)).toEqual([])
  expect(w.store[key]).toEqual(standing)
})

// ---- What a builder's claim says it replaced (#4768) ----

test("#4768, #6165: a builder's claim written over a pass the guard kept and could not read says so in its decisions line and to Dan, and not in its answer, and one that replaced nothing says nothing of it", KIT, async ($, on) => {
  const w = await app($, on)
  await dispatched($, w)
  const first = await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)
  expect(first.deny).toBeUndefined()
  expect(said(first)).not.toContain('did not read as one')
  expect(w.decisions().filter(l => l.kind === 'claimed')[0]?.replaced).toBeUndefined()
  const key = Object.keys(w.store).find(k => k.startsWith('pass:')) ?? ''
  w.store[key] = { ...passesKept(w)[0], kind: 'mislaid' }
  const r = await tool($, CLAIM, { issue: 15, path: WT_FILE }, BUILDER)
  expect(r.deny).toBeUndefined()
  expect(said(r)).not.toContain('did not read as one')
  await w.clock.advance(5_000)
  expect(w.logs.at(-1)).toBe(
    "The bigger is better guard replaced 1 pass it kept that did not read as one (its kind is none a pass has) with a claim under Dan's pick; its shape is kept in ~/.claude-bigger-is-better/errors.jsonl, and none of its text.",
  )
  expect(w.decisions().filter(l => l.kind === 'claimed').at(-1)).toMatchObject({ offer: 'o1', agent: 'a1', replaced: [{ what: 'unread', why: 'its kind is none a pass has' }] })
  expect(builderPasses(w).map(p => p.kind)).toEqual(['claimed'])
})

test("#4768: a builder's claim under a pairing sets no pass aside: over a pass the guard kept and could not read it is not kept, said as the guard's own failure, and no decisions line says it replaced one", KIT, async ($, on) => {
  const w = await app($, on)
  w.tctl.pairings = fileOf(ENTRY)
  expect((await tool($, DISPATCH, { issue: 16, pairing: UPKEEP, path: APP })).deny).toBeUndefined()
  expect((await tool($, CLAIM, { issue: 16, path: WT_FILE }, BUILDER)).deny).toBeUndefined()
  const key = Object.keys(w.store).find(k => k.startsWith('pass:')) ?? ''
  const mislaid = { ...passesKept(w)[0], kind: 'mislaid' }
  w.store[key] = mislaid
  const again = await tool($, CLAIM, { issue: 16, path: WT_FILE }, BUILDER)
  expect(again.deny).toContain('The bigger is better guard could not keep the pass for this claim')
  expect(again.deny).toContain('nothing was claimed')
  expect(w.store[key]).toEqual(mislaid)
  expect(w.decisions().filter(l => l.kind === 'paired')).toHaveLength(1)
  expect(w.decisions().filter(l => l.kind === 'paired')[0]?.replaced).toBeUndefined()
})
