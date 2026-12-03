import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import {
  DISPATCH_FORMAT,
  DISPATCH_SCHEMA,
  HAND_BACK,
  REVIEWER_BRANCH_SHAPE,
  agentClaimProblem,
  dispatchKey,
  dispatchProblem,
  isReviewerBranch,
  readDispatch,
} from '../hooks/agents.ts'
import { KINDS_OF_WORK, WHAT_IT_IS_FOR } from '../hooks/offer.ts'
import { CLAIM_SCHEMA, EXEMPT_REASONS, KEEP_DAYS, issueSubject } from '../hooks/passes.ts'
import { NONE, TWO } from './fixtures.ts'
import { APP, KIT, answered, offer, onBranch, said, start, treeWorld, type R, type T$, type TW } from './world.ts'

const CLAIM = 'mcp__bigger-is-better__claim'
const COVER = 'mcp__bigger-is-better__cover'
const EXEMPT = 'mcp__bigger-is-better__exempt'
const DISPATCH = 'mcp__bigger-is-better__dispatch'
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
const held = (w: TW) => lines(w, 'would-have-held')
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
  expect(Object.keys(DISPATCH_SCHEMA.properties)).toEqual(['issue', 'offer', 'exempt', 'path'])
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
  await edit(w, $)
  expect(held(w)).toHaveLength(1)
  expect(held(w)[0]).toMatchObject({ subject: `${APP}@worktree-agent-a1`, why: 'no-pass', agent: 'a1' })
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

test('a reviewer on a throwaway branch is never judged, and each such branch is written down once', KIT, async ($, on) => {
  const w = await app($, on, 'review/4246-2-throwaway')
  await edit(w, $)
  await edit(w, $, `${WT}/src/other.ts`)
  expect(held(w)).toEqual([])
  expect(lines(w, 'not-judged')).toHaveLength(1)
  expect(lines(w, 'not-judged')[0]).toMatchObject({ subject: `${APP}@review/4246-2-throwaway`, why: 'reviewer-branch', tool: 'Edit', agent: 'a1' })
  for (const judged of ['review/4246-2-throwaway-more', 'review/notes', 'my-review/4246-2-throwaway', 'review/x-2-throwaway']) {
    w.trees[WT] = onBranch(judged, [], { gitdir: `${APP}/.git/worktrees/agent-a1` })
    await edit(w, $)
  }
  expect(held(w).map(l => l.subject)).toEqual([`${APP}@review/4246-2-throwaway-more`, `${APP}@review/notes`, `${APP}@my-review/4246-2-throwaway`, `${APP}@review/x-2-throwaway`])
})

test('the reviewer branch rule is one shape, and the test of a branch is made from it', () => {
  expect(REVIEWER_BRANCH_SHAPE).toBe('review/<pull request or issue number>-<round>-throwaway')
  expect(isReviewerBranch('review/4246-2-throwaway')).toBe(true)
  expect(isReviewerBranch('review/7-r3-throwaway')).toBe(true)
  expect(isReviewerBranch('review/4246-2-throwaway/x')).toBe(false)
  expect(isReviewerBranch('review/-2-throwaway')).toBe(false)
  expect(isReviewerBranch('review/4246--throwaway')).toBe(false)
  expect(isReviewerBranch('xreview/4246-2-throwaway')).toBe(false)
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
  expect(dispatchesKept(w)[0]).toMatchObject({ v: 1, subject: issueSubject(APP, 16), issue: 16, exempt: { reason: 'small mechanical edit', why: 'renaming one helper in two files' }, kindOfWork: 'upkeep', whatItIsFor: 'config and tooling' })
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
  ['neither an offer nor an exemption', { issue: 15, path: APP }, 'must name either "offer" or "exempt"'],
  ['both an offer and an exemption', { issue: 15, offer: 'o1', exempt: SMALL, path: APP }, 'must name either "offer" or "exempt", never both'],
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
  expect(w.decisions().filter(l => l.kind === 'dispatched')[1]).toMatchObject({ offer: 'o1', replaced: 'exempt' })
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
  w.store[key] = { ...(w.store[key] as object), v: 2 }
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
    [{ ...KEPT, v: 2 }, 'it was written under format 2'],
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

const sweepLine = (w: TW) => lines(w, 'dispatches-swept')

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
  expect(sweepLine(w)[0]).toMatchObject({ removed: 1, kept: 1, unread: 1, keepDays: KEEP_DAYS })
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

test('R13: a clearing out of dispatch records that cannot read the store says so and removes nothing', KIT, async ($, on) => {
  const w = await app($, on)
  await dispatched($, w)
  await w.clock.advance((KEEP_DAYS + 1) * DAY)
  w.logs.length = 0
  w.tctl.noVersions = true
  await start($, w)
  expect(w.logs.some(l => l.startsWith(`${FAILED}clear out its dispatch records`))).toBe(true)
  expect(dispatchesKept(w)).toHaveLength(1)
  expect(sweepLine(w)).toEqual([])
})
