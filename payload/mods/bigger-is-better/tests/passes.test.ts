import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { KINDS_OF_WORK, WHAT_IT_IS_FOR } from '../hooks/offer.ts'
import {
  CLAIM_SCHEMA,
  COVER_SCHEMA,
  EXEMPT_REASONS,
  EXEMPT_SCHEMA,
  KEEP_DAYS,
  MAX_COVERED,
  PASS_IDLE_DAYS,
  PASS_KINDS,
  SWEEP_EVERY_MS,
  changedLines,
  isDocs,
  issueSubject,
  passKey,
  placedIn,
  readPass,
  uncovered,
} from '../hooks/passes.ts'
import { readClaimed } from '../hooks/claimed.ts'
import { STORE_LIMIT, STORE_WARN_SHARE } from '../hooks/settled.ts'
import { NONE, TWO } from './fixtures.ts'
import { APP, T0, KIT, OLD_RELEASE, answered, answeredUnread, offer, onBranch, said, start, treeWorld, type R, type T$, type TW } from './world.ts'

const CLAIM = 'mcp__bigger-is-better__claim'
const COVER = 'mcp__bigger-is-better__cover'
const EXEMPT = 'mcp__bigger-is-better__exempt'
const DAY = 24 * 60 * 60 * 1000
const FAILED = 'The bigger is better guard could not '
const FILE = `${APP}/src/report.ts`

const tool = async ($: T$, name: string, input: object, extra: object = {}) => (await $.tool.call({ tool: name, tool_use_id: 't1', ...input, ...extra } as never)) as R
const SMALL = { reason: 'small mechanical edit', why: 'renaming one helper in two files', kindOfWork: 'upkeep', whatItIsFor: 'config and tooling', path: FILE }
/** A world with the invented app checked out on a branch naming issue 12, and a session started. */
const app = async ($: T$, on: Parameters<typeof treeWorld>[1], branch = '12-faster-report', issues = [12]) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch(branch, issues)
  await start($, w)
  return w
}
const passesKept = (w: TW) => w.kept('pass:')

test('the kinds of pass, the reasons for an exemption, and the three tools a start registers beside the offer tool', KIT, async ($, on) => {
  const w = await app($, on)
  expect([...PASS_KINDS]).toEqual(['claimed', 'exempt', 'released', 'pairing', 'predates-guard'])
  expect([...EXEMPT_REASONS]).toEqual(['small mechanical edit', 'notes or docs only'])
  expect(w.tools.map(t => t.name).filter(n => ['offer', 'claim', 'cover', 'exempt'].includes(n))).toEqual(['offer', 'claim', 'cover', 'exempt'])
})

test('the exempt tool takes its reason before the kind of work, and its labels are the two fixed lists', () => {
  expect(Object.keys(EXEMPT_SCHEMA.properties)).toEqual(['reason', 'why', 'kindOfWork', 'whatItIsFor', 'path'])
  expect(EXEMPT_SCHEMA.properties.kindOfWork.enum).toEqual([...KINDS_OF_WORK])
  expect(EXEMPT_SCHEMA.properties.whatItIsFor.enum).toEqual([...WHAT_IT_IS_FOR])
  expect(EXEMPT_SCHEMA.properties.reason.enum).toEqual([...EXEMPT_REASONS])
  expect(Object.keys(CLAIM_SCHEMA.properties)).toEqual(['offer', 'issue', 'path'])
  expect(Object.keys(COVER_SCHEMA.properties)).toEqual(['offer', 'issues', 'path'])
})

test('a claim binds an answered offer of this session to the branch it is about to change, and Dan is shown a line naming the offer', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  const r = await tool($, CLAIM, { offer: 'o1', path: FILE })
  expect(r.deny).toBeUndefined()
  expect(passesKept(w)).toHaveLength(1)
  expect(passesKept(w)[0]).toMatchObject({ v: 1, subject: `${APP}@12-faster-report`, kind: 'claimed', from: 'dan', lasting: true, offer: 'o1', picked: 'bigger', kindOfWork: 'number goal', whatItIsFor: 'internal tool screen', session: 's1' })
  expect(w.logs).toEqual(['Building under your pick, the bigger version (chosen just now): Precompute the report nightly and serve it from a table. For 12-faster-report in app, offer o1.'])
  const line = w.decisions().filter(l => l.kind === 'claimed')
  expect(line).toHaveLength(1)
  expect(line[0]).toMatchObject({ offer: 'o1', subject: `${APP}@12-faster-report`, picked: 'bigger', kindOfWork: 'number goal', whatItIsFor: 'internal tool screen', lasting: true })
  expect(said(r)).toContain('built under offer o1')
  expect(said(r)).toContain('pull request')
})

test('a claim of a pick made days ago says how old the pick is', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', TWO, 'As asked')
  await w.clock.advance(3 * DAY + 5000)
  await tool($, CLAIM, { offer: 'o1', path: FILE })
  expect(w.logs).toEqual(['Building under your pick, the version you asked for (chosen 3 days ago): Cache the report query for ten minutes. For 12-faster-report in app, offer o1.'])
})

test('a claim on the default branch, or on a branch naming no issue, is a pass for this session only, and its line says so', KIT, async ($, on) => {
  const w = await app($, on, 'main', [])
  await answered($, w, 'o1')
  await tool($, CLAIM, { offer: 'o1', path: FILE })
  expect(passesKept(w)[0]).toMatchObject({ subject: `${APP}@main`, lasting: false, session: 's1' })
  expect(w.logs[0]).toContain('For main in app, offer o1. This session only.')
  w.trees[APP] = onBranch('tidy-names', [])
  await tool($, CLAIM, { offer: 'o1', path: FILE })
  expect(passesKept(w)[1]).toMatchObject({ subject: `${APP}@tidy-names`, lasting: false })
})

// A commit, as a checkout on no branch holds one in its HEAD.
const NO_BRANCH = '4f2a9c1d0e\n'
const WT = `${APP}/.claude/worktrees/side`
/** The app's main checkout on a branch, with a linked worktree beside it whose HEAD holds a commit. */
const beside = async ($: T$, on: Parameters<typeof treeWorld>[1], over: Parameters<typeof onBranch>[2] = {}) => {
  const w = await app($, on)
  w.trees[WT] = onBranch('x', [], { head: NO_BRANCH, gitdir: `${APP}/.git/worktrees/side`, ...over })
  return w
}

test("#4743 R3: the main session's claim from a checkout on no branch is refused with the fix named, and nothing is kept", KIT, async ($, on) => {
  const w = await beside($, on)
  await answered($, w, 'o1')
  const r = await tool($, CLAIM, { offer: 'o1', path: `${WT}/src/report.ts` })
  expect(r.deny).toContain(`${WT} is on no branch`)
  expect(r.deny).toContain('Nothing was claimed.')
  expect(r.deny).toContain("Check out the job's branch there, or name a path in the worktree the job is built in, then send the claim again.")
  expect(passesKept(w)).toEqual([])
  expect(w.kept('claimed:')).toEqual([])
  expect(w.logs).toEqual([])
  expect(w.decisions().filter(l => l.kind === 'claimed')).toEqual([])
  expect(w.events().filter(l => l.kind === 'claim-refused').map(l => l.why)).toEqual(['detached'])
})

test('#4743 R1: a claim sent while a rebase is in progress is kept for the branch being rebased, and lasts as that branch does', KIT, async ($, on) => {
  const w = await beside($, on, { rebasing: '14-export-retry', issues: [14] })
  await answered($, w, 'o1')
  const r = await tool($, CLAIM, { offer: 'o1', path: `${WT}/src/report.ts` })
  expect(r.deny).toBeUndefined()
  expect(passesKept(w)).toHaveLength(1)
  expect(passesKept(w)[0]).toMatchObject({ subject: `${APP}@14-export-retry`, kind: 'claimed', lasting: true, offer: 'o1' })
  expect(w.logs[0]).toContain('For 14-export-retry in app, offer o1.')
})

test('#4743 R1: a checkout whose HEAD holds a commit is read again at every change, so a rebase that begins or ends on that commit is seen', KIT, async ($, on) => {
  const w = await beside($, on)
  await answered($, w, 'o1')
  const claim = { offer: 'o1', path: `${WT}/src/report.ts` }
  expect((await tool($, CLAIM, claim)).deny).toContain('is on no branch')
  // A rebase stopped on its first commit leaves HEAD holding the commit it held before.
  w.trees[WT] = { ...(w.trees[WT] as NonNullable<(typeof w.trees)[string]>), rebasing: '14-export-retry', issues: [14] }
  expect((await tool($, CLAIM, claim)).deny).toBeUndefined()
  expect(passesKept(w).map(p => p.subject)).toEqual([`${APP}@14-export-retry`])
  // A rebase given up with its notes removed leaves HEAD on the same commit, on no branch.
  w.trees[WT] = onBranch('x', [], { head: NO_BRANCH, gitdir: `${APP}/.git/worktrees/side` })
  expect((await tool($, CLAIM, claim)).deny).toContain('is on no branch')
  expect(passesKept(w).map(p => p.subject)).toEqual([`${APP}@14-export-retry`])
})

test('#4743 R5: an exemption on a checkout on no branch is kept for that checkout, for this session only', KIT, async ($, on) => {
  const w = await beside($, on)
  const r = await tool($, EXEMPT, { ...SMALL, path: `${WT}/src/report.ts` })
  expect(r.deny).toBeUndefined()
  expect(passesKept(w)[0]).toMatchObject({ subject: `tree:${WT}`, kind: 'exempt', lasting: false })
  expect(w.logs[0]).toContain('For the detached checkout side. This session only.')
})

test('#4743 R5: a cover from a linked worktree on no branch is still refused, with the rule it is refused by and the way out, and nothing is kept', KIT, async ($, on) => {
  const w = await beside($, on)
  await answered($, w, 'o1')
  const r = await tool($, COVER, { offer: 'o1', issues: [21], path: WT })
  expect(r.deny).toBe(
    `${WT} is on no branch, and a cover is taken only from a checkout that is on a branch. Nothing was covered. Name a path in a checkout of the repository that is on a branch, such as a worktree a phase is built in, then send the cover again.`,
  )
  // The repository is read for such a checkout, so the refusal never says it cannot be.
  expect(r.deny).not.toContain('cannot say which repository')
  expect(passesKept(w)).toEqual([])
  expect(w.events().filter(l => l.kind === 'cover-refused').map(l => l.why)).toEqual(['detached'])
})

test('#4831: mod-kit is asked which branch a checkout is on at every change, and what the session keeps is written only when the subject changes', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  await tool($, CLAIM, { offer: 'o1', path: FILE })
  expect(w.counts.branch).toBe(1)
  // A write of what the session keeps takes this, so it is still here when none was made.
  const unwritten = { key: 'subjects', change: (value: unknown) => value }
  w.ctl.stateWritten = unwritten
  await tool($, CLAIM, { offer: 'o1', path: `${APP}/README.md` })
  expect(w.counts.branch).toBe(2)
  expect(w.ctl.stateWritten).toBe(unwritten)
  w.trees[APP] = onBranch('13-export-retry', [13])
  await tool($, CLAIM, { offer: 'o1', path: FILE })
  expect(w.counts.branch).toBe(3)
  expect(w.ctl.stateWritten).toBeUndefined()
  expect(passesKept(w).map(p => p.subject)).toEqual([`${APP}@12-faster-report`, `${APP}@13-export-retry`])
})

test('#4831: a reftable checkout whose branch is switched, its HEAD file as it was, has its next change placed under the new branch', KIT, async ($, on) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('12-faster-report', [12], { reftable: true })
  await start($, w)
  await answered($, w, 'o1')
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  expect(passesKept(w).map(p => p.subject)).toEqual([`${APP}@12-faster-report`])
  w.trees[APP] = onBranch('13-export-retry', [13], { reftable: true })
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  expect(passesKept(w).map(p => p.subject)).toEqual([`${APP}@12-faster-report`, `${APP}@13-export-retry`])
  expect(w.logs[1]).toContain('For 13-export-retry in app, offer o1.')
})

test('#4831: a default branch named since the last change reaches the subject, so a pass on what is now the default branch is for this session only', KIT, async ($, on) => {
  const w = await app($, on)
  expect((await tool($, EXEMPT, SMALL)).deny).toBeUndefined()
  expect(passesKept(w).map(p => p.lasting)).toEqual([true])
  w.trees[APP] = onBranch('12-faster-report', [12], { defaultBranch: '12-faster-report' })
  expect((await tool($, EXEMPT, SMALL)).deny).toBeUndefined()
  expect(passesKept(w).map(p => p.lasting)).toContain(false)
  expect(w.logs[w.logs.length - 1]).toContain('This session only.')
})

test('git is asked where a checkout keeps its HEAD once, and the file is read from there after', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  await tool($, CLAIM, { offer: 'o1', path: FILE })
  await tool($, CLAIM, { offer: 'o1', path: `${APP}/README.md` })
  w.trees[APP] = onBranch('13-export-retry', [13])
  await tool($, CLAIM, { offer: 'o1', path: FILE })
  expect(w.counts.headPlace).toBe(1)
  expect(passesKept(w).map(p => p.subject)).toEqual([`${APP}@12-faster-report`, `${APP}@13-export-retry`])
})

test('a linked worktree is read through the folder git says its HEAD is kept in', KIT, async ($, on) => {
  const w = await app($, on)
  const tree = `${APP}/.claude/worktrees/14-labels`
  w.trees[tree] = onBranch('14-labels', [14], { gitdir: `${APP}/.git/worktrees/14-labels` })
  await answered($, w, 'o1')
  await tool($, CLAIM, { offer: 'o1', path: `${tree}/src/labels.ts` })
  expect(passesKept(w)[0]).toMatchObject({ subject: `${APP}@14-labels`, lasting: true })
})

for (const [name, input, extra, words] of [
  ['an offer nobody made', { offer: 'o9', path: FILE }, {}, 'No offer is stored under o9'],
  ['a path that is not absolute', { offer: 'o1', path: 'src/report.ts' }, {}, '"path" must be the absolute path'],
  ['a path in no checkout', { offer: 'o1', path: '/tmp/notes.txt' }, {}, 'is in no git checkout'],
  ['a path that climbs out of its checkout', { offer: 'o1', path: `${APP}/../notes.txt` }, {}, 'is in no git checkout'],
  ['a subagent', { offer: 'o1', path: FILE }, { agentId: 'a1' }, 'Only the main session claims'],
  ['an id no offer has', { offer: 'o 1', path: FILE }, {}, '"offer" must be the id'],
] as const)
  test(`a claim by ${name} is refused, with nothing kept and no line drawn`, KIT, async ($, on) => {
    const w = await app($, on)
    await answered($, w, 'o1')
    const r = await tool($, CLAIM, input, extra)
    expect(r.deny).toContain(words)
    expect(passesKept(w)).toEqual([])
    expect(w.logs).toEqual([])
    expect(w.decisions().filter(l => l.kind === 'claimed')).toEqual([])
  })

test('R14: an offer still waiting, one Dan declined, and one answered in another session cannot be claimed', KIT, async ($, on) => {
  const w = await app($, on)
  await offer($, TWO, 'o1')
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toContain("Offer o1 still waits on Dan's choice")
  await answered($, w, 'o2', NONE, 'Look for a bigger version')
  expect((await tool($, CLAIM, { offer: 'o2', path: FILE })).deny).toContain('Offer o2 was closed with no pick')
  await answered($, w, 'o3')
  w.tctl.session = 's2'
  expect((await tool($, CLAIM, { offer: 'o3', path: FILE })).deny).toContain('Offer o3 was answered in another session')
  expect(passesKept(w)).toEqual([])
  w.tctl.session = undefined
  expect((await tool($, CLAIM, { offer: 'o3', path: FILE })).deny).toBeUndefined()
})

test('cover names the phase issues of a milestone under one offer, a pass an issue, with the same line', KIT, async ($, on) => {
  const w = await app($, on, 'main', [])
  await answered($, w, 'o1')
  const r = await tool($, COVER, { offer: 'o1', issues: [12, 13, 14], path: APP })
  expect(r.deny).toBeUndefined()
  expect(passesKept(w).map(p => [p.subject, p.kind, p.from, p.lasting, p.offer])).toEqual([
    [`issue:${APP}#12`, 'claimed', 'dan', true, 'o1'],
    [`issue:${APP}#13`, 'claimed', 'dan', true, 'o1'],
    [`issue:${APP}#14`, 'claimed', 'dan', true, 'o1'],
  ])
  expect(w.logs).toEqual(['Building under your pick, the bigger version (chosen just now): Precompute the report nightly and serve it from a table. For issues #12, #13 and #14 in app, offer o1.'])
  expect(w.decisions().filter(l => l.kind === 'covered')).toHaveLength(1)
  expect(w.decisions().filter(l => l.kind === 'covered')[0]).toMatchObject({ offer: 'o1', issues: [12, 13, 14], kindOfWork: 'number goal', whatItIsFor: 'internal tool screen' })
})

for (const [name, issues, extra, words] of [
  ['a subagent', [12], { agentId: 'a1' }, 'Only the main session'],
  ['no issue', [], {}, '"issues" must name'],
  ['a number that is no issue', [12, 0], {}, '"issues" must name'],
  ['the same issue twice', [12, 12], {}, '"issues" must name'],
  ['more issues than one offer covers', Array.from({ length: MAX_COVERED + 1 }, (_, i) => i + 1), {}, `at most ${MAX_COVERED}`],
] as const)
  test(`cover for ${name} is refused, with nothing kept`, KIT, async ($, on) => {
    const w = await app($, on)
    await answered($, w, 'o1')
    const r = await tool($, COVER, { offer: 'o1', issues, path: APP }, extra)
    expect(r.deny).toContain(words)
    expect(passesKept(w)).toEqual([])
    expect(w.logs).toEqual([])
  })

test('R2: an exemption draws its line with its reason and is written to the record, by the mod itself', KIT, async ($, on) => {
  const w = await app($, on)
  const r = await tool($, EXEMPT, SMALL)
  expect(r.deny).toBeUndefined()
  expect(w.logs).toEqual(['No bigger version offered: small mechanical edit (renaming one helper in two files). For 12-faster-report in app.'])
  const line = w.decisions().filter(l => l.kind === 'exempt')
  expect(line).toHaveLength(1)
  expect(line[0]).toMatchObject({ reason: 'small mechanical edit', why: 'renaming one helper in two files', kindOfWork: 'upkeep', whatItIsFor: 'config and tooling', subject: `${APP}@12-faster-report` })
  expect(passesKept(w)).toHaveLength(1)
  expect(passesKept(w)[0]).toMatchObject({ kind: 'exempt', from: 'tool', exempt: { reason: 'small mechanical edit', why: 'renaming one helper in two files', files: [], lines: 0 } })
})

for (const [name, change, extra, words] of [
  ['a subagent', {}, { agentId: 'a1' }, 'Only the main session declares'],
  ['a reason outside the list', { reason: 'urgent patch' }, {}, '"reason" must be one of'],
  ['a kind of work outside its list', { kindOfWork: 'refactor' }, {}, '"kindOfWork" must be one of'],
  ['a label outside its list', { whatItIsFor: 'screen' }, {}, '"whatItIsFor" must be one of'],
  ['a why of one word', { why: 'trivial' }, {}, '"why" must say'],
  ['a why that only repeats the reason', { why: 'small mechanical edit' }, {}, '"why" must say'],
  ['a why over its length', { why: `renaming ${'one helper and '.repeat(20)}its callers` }, {}, 'at most'],
  ['a why holding a line break', { why: 'renaming one helper\nin two files' }, {}, 'one line'],
  ['a field the tool has no place for', { urgent: true }, {}, 'has no place for "urgent"'],
  ['a path in no checkout', { path: '/tmp/notes.txt' }, {}, 'is in no git checkout'],
] as const)
  test(`an exemption with ${name} is refused, with no line, no record and no pass`, KIT, async ($, on) => {
    const w = await app($, on)
    const r = await tool($, EXEMPT, { ...SMALL, ...change }, extra)
    expect(r.deny).toContain(words)
    expect(w.logs).toEqual([])
    expect(w.decisions()).toEqual([])
    expect(passesKept(w)).toEqual([])
  })

test('a pass written from Dan’s answer is never replaced by one a tool wrote'.replace('’', "'"), KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  await tool($, CLAIM, { offer: 'o1', path: FILE })
  const before = JSON.stringify(passesKept(w))
  const r = await tool($, EXEMPT, SMALL)
  expect(r.deny).toContain("already being built under Dan's pick (offer o1)")
  expect(JSON.stringify(passesKept(w))).toBe(before)
  expect(w.logs).toHaveLength(1)
  expect(w.decisions().filter(l => l.kind === 'exempt')).toEqual([])
})

test('a claim replaces an exemption, since his answer outranks a tool', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, EXEMPT, SMALL)
  await answered($, w, 'o1')
  const r = await tool($, CLAIM, { offer: 'o1', path: FILE })
  expect(r.deny).toBeUndefined()
  expect(passesKept(w)).toHaveLength(1)
  expect(passesKept(w)[0]).toMatchObject({ kind: 'claimed', from: 'dan', offer: 'o1' })
  expect(w.decisions().filter(l => l.kind === 'claimed')[0]).toMatchObject({ replaced: [{ what: 'pass', kind: 'exempt' }] })
})

test('writes are versioned: a claim another session landed while an exemption was being written is not overwritten', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  await tool($, CLAIM, { offer: 'o1', path: FILE })
  const [key, claim] = Object.entries(w.store).find(([k]) => k.startsWith('pass:')) as [string, unknown]
  delete w.store[key]
  w.logs.length = 0
  w.tctl.race = { key, value: claim }
  const r = await tool($, EXEMPT, SMALL)
  expect(r.deny).toContain("already being built under Dan's pick (offer o1)")
  expect(w.store[key]).toEqual(claim)
  expect(w.logs).toEqual([])
})

test('R13: a claim the store does not keep is refused in a line of its own, every time', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  w.ctl.setFails = true
  for (const n of [1, 2]) {
    const r = await tool($, CLAIM, { offer: 'o1', path: FILE })
    expect(r.deny).toContain(`${FAILED}keep the pass for this claim (the store could not be written)`)
    expect(w.logs.filter(l => l.startsWith(FAILED))).toHaveLength(n)
  }
  expect(passesKept(w)).toEqual([])
})

test('R13: a cover the store stops keeping part way takes back the pass it had written, so no issue is covered', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  w.tctl.faultsOn = 'pass:'
  w.tctl.writesLeft = 1
  const r = await tool($, COVER, { offer: 'o1', issues: [13, 14], path: FILE })
  expect(r.deny).toContain(`${FAILED}keep the passes for this cover (the store could not be written)`)
  expect(passesKept(w)).toEqual([])
  expect(w.logs.filter(l => l.startsWith(FAILED))).toHaveLength(1)
  expect(w.decisions().filter(l => l.kind === 'covered')).toEqual([])
})

test('R13: a cover that fails part way puts back the pass an issue had before it, and takes back the rest', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  expect((await tool($, COVER, { offer: 'o1', issues: [12], path: FILE })).deny).toBeUndefined()
  const before = JSON.parse(JSON.stringify(passesKept(w)))
  await answered($, w, 'o2')
  w.logs.length = 0
  w.tctl.faultsOn = 'pass:'
  w.tctl.writeFailsAt = 3
  const r = await tool($, COVER, { offer: 'o2', issues: [12, 13, 14], path: FILE })
  expect(passesKept(w).map(p => [p.subject, p.offer])).toEqual([[`issue:${APP}#12`, 'o1']])
  expect(passesKept(w)).toEqual(before)
  expect(r.deny).toContain(`${FAILED}keep the passes for this cover (the store could not be written), so no issue was covered and issue #12 keeps the pass it had before`)
  expect(w.logs.filter(l => l.startsWith(FAILED))).toHaveLength(1)
  expect(w.decisions().filter(l => l.kind === 'covered')).toHaveLength(1)
})

test('R13: a cover that fails part way leaves the ended pass an issue had as it was', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  expect((await tool($, COVER, { offer: 'o1', issues: [12], path: FILE })).deny).toBeUndefined()
  const [key, kept] = Object.entries(w.store).find(([k]) => k.startsWith('pass:')) as [string, object]
  w.store[key] = { ...kept, ended: { at: '2026-12-01T10:00:00.000Z', why: 'merged', pr: 5 } }
  const before = JSON.parse(JSON.stringify(passesKept(w)))
  await answered($, w, 'o2')
  w.tctl.faultsOn = 'pass:'
  w.tctl.writeFailsAt = 3
  const r = await tool($, COVER, { offer: 'o2', issues: [12, 13, 14], path: FILE })
  expect(r.deny).toContain('so no issue was covered and issue #12 keeps the pass it had before')
  expect(passesKept(w)).toEqual(before)
  expect(passesKept(w)[0]).toMatchObject({ offer: 'o1', ended: { why: 'merged', pr: 5 } })
})

test('R13: when a pass a failed cover wrote cannot be taken back, the failure line says the issue may still stand under the offer', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  w.logs.length = 0
  w.tctl.faultsOn = 'pass:'
  w.tctl.writeFailsAt = 2
  w.tctl.deleteFails = true
  const r = await tool($, COVER, { offer: 'o1', issues: [13, 14], path: FILE })
  expect(passesKept(w).map(p => [p.subject, p.offer])).toEqual([[`issue:${APP}#13`, 'o1']])
  expect(r.deny).toContain('so issue #13 may still stand under offer o1, since the pass written for it could not be taken back, and no other issue was covered')
  expect(w.logs.filter(l => l.startsWith(FAILED))).toHaveLength(2)
  expect(w.logs.some(l => l.startsWith(`${FAILED}take back the pass this cover wrote for issue #13 (the store could not remove the entry), so it may still stand under offer o1`))).toBe(true)
  expect(w.decisions().filter(l => l.kind === 'covered')).toEqual([])
})

test('what a failed cover left is said issue by issue: put back, not put back, and not taken back', () => {
  expect(uncovered('o2', { restored: [], unrestored: [], untaken: [] })).toBe('no issue was covered')
  expect(uncovered('o2', { restored: [12, 13], unrestored: [], untaken: [] })).toBe('no issue was covered and issues #12 and #13 keep the pass each had before')
  expect(uncovered('o2', { restored: [], unrestored: [], untaken: [14] })).toBe('issue #14 may still stand under offer o2, since the pass written for it could not be taken back, and no other issue was covered')
  expect(uncovered('o2', { restored: [12], unrestored: [13], untaken: [14, 15] })).toBe(
    'issue #13 may still stand under offer o2, since the pass it had before could not be put back, issues #14 and #15 may still stand under offer o2, since the pass written for each could not be taken back, and no other issue was covered and issue #12 keeps the pass it had before',
  )
})

test('what a failed cover left names an issue whose write the store could not say it kept', () => {
  expect(uncovered('o2', { restored: [], unrestored: [], untaken: [], unread: [] })).toBe('no issue was covered')
  expect(uncovered('o2', { restored: [], unrestored: [], untaken: [], unread: [14] })).toBe('issue #14 may still stand under offer o2, since the guard could not read whether the pass written for it was kept, and no other issue was covered')
  expect(uncovered('o2', { restored: [12], unrestored: [], untaken: [13], unread: [14, 15] })).toBe(
    'issue #13 may still stand under offer o2, since the pass written for it could not be taken back, issues #14 and #15 may still stand under offer o2, since the guard could not read whether the pass written for each was kept, and no other issue was covered and issue #12 keeps the pass it had before',
  )
})

test('R13: when the pass an issue had before a failed cover cannot be put back either, the failure line says the issue may still stand under the new offer', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  expect((await tool($, COVER, { offer: 'o1', issues: [12], path: FILE })).deny).toBeUndefined()
  await answered($, w, 'o2')
  w.logs.length = 0
  w.tctl.faultsOn = 'pass:'
  w.tctl.writesLeft = 2
  const r = await tool($, COVER, { offer: 'o2', issues: [12, 13, 14], path: FILE })
  expect(r.deny).toContain('so issue #12 may still stand under offer o2, since the pass it had before could not be put back, and no other issue was covered')
  expect(passesKept(w).map(p => [p.subject, p.offer])).toEqual([[`issue:${APP}#12`, 'o2']])
  expect(w.logs.filter(l => l.startsWith(FAILED))).toHaveLength(2)
  expect(w.decisions().filter(l => l.kind === 'covered')).toHaveLength(1)
})

// The issues the store still holds a live pass for under `offer`, and whether a failed cover's answer names each.
const standing = (w: TW, offer: string) => passesKept(w).flatMap(p => (p.offer === offer && p.ended === undefined ? [Number(String(p.subject).split('#').pop())] : []))
const namesEach = (r: R, w: TW, offer: string) => standing(w, offer).every(n => new RegExp(`#${n}\\b[^.]*may still stand under offer ${offer}`).test(r.deny ?? ''))

test('R13: a pass a cover wrote and could not read back is taken back when the cover fails, so no issue is covered', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  w.logs.length = 0
  // The fourth read of a pass is the one that reads issue #14's write back.
  w.tctl.faultsOn = 'pass:'
  w.tctl.readFailsAt = 4
  const r = await tool($, COVER, { offer: 'o1', issues: [13, 14], path: FILE })
  expect(r.deny).toContain(`${FAILED}keep the passes for this cover (the store could not be read), so no issue was covered;`)
  expect(passesKept(w)).toEqual([])
  expect(w.logs.filter(l => l.startsWith(FAILED))).toHaveLength(1)
  expect(w.decisions().filter(l => l.kind === 'covered')).toEqual([])
})

test('R13: a failed cover puts back the pass an issue had before a write it could not read back', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  expect((await tool($, COVER, { offer: 'o1', issues: [12], path: FILE })).deny).toBeUndefined()
  const before = JSON.parse(JSON.stringify(passesKept(w)))
  await answered($, w, 'o2')
  await w.clock.advance(5000)
  w.tctl.faultsOn = 'pass:'
  w.tctl.readFailsAt = 2
  const r = await tool($, COVER, { offer: 'o2', issues: [12, 13], path: FILE })
  expect(r.deny).toContain('so no issue was covered and issue #12 keeps the pass it had before')
  expect(passesKept(w)).toEqual(before)
  expect(standing(w, 'o2')).toEqual([])
})

test('R13: when a pass a cover could not read back cannot be taken back either, the failure line names that issue', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  w.logs.length = 0
  w.tctl.faultsOn = 'pass:'
  w.tctl.readFailsAt = 4
  w.tctl.deleteFails = true
  const r = await tool($, COVER, { offer: 'o1', issues: [13, 14, 15], path: FILE })
  expect(standing(w, 'o1')).toEqual([13, 14])
  expect(r.deny).toContain('so issues #13 and #14 may still stand under offer o1, since the pass written for each could not be taken back, and no other issue was covered')
  expect(namesEach(r, w, 'o1')).toBe(true)
})

test('R13: when the store cannot say whether a pass a failed cover wrote was kept, the failure line names that issue', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  w.logs.length = 0
  // Three reads of a pass are answered: the fourth, which reads issue #14's write back, and every one after it are refused.
  w.tctl.faultsOn = 'pass:'
  w.tctl.readsLeft = 3
  const r = await tool($, COVER, { offer: 'o1', issues: [13, 14, 15], path: FILE })
  expect(standing(w, 'o1')).toEqual([14])
  expect(r.deny).toContain('so issue #14 may still stand under offer o1, since the guard could not read whether the pass written for it was kept, and no other issue was covered')
  expect(namesEach(r, w, 'o1')).toBe(true)
  expect(w.logs.some(l => l.startsWith(`${FAILED}read whether the pass this cover wrote for issue #14 was kept (the store could not be read), so it may still stand under offer o1`))).toBe(true)
  expect(w.logs.filter(l => l.startsWith(FAILED))).toHaveLength(2)
})

test('a failed cover leaves alone a pass another writer put where its own write had been, and does not name that issue', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  const theirs = { ...PASS, subject: `issue:${APP}#13`, offer: 'o9', session: 's7', at: '2026-12-02T16:00:00.000Z' }
  w.tctl.faultsOn = 'pass:'
  w.tctl.over = { value: theirs }
  const r = await tool($, COVER, { offer: 'o1', issues: [13, 14], path: FILE })
  expect(r.deny).toContain(`${FAILED}keep the passes for this cover (the store did not keep it), so no issue was covered;`)
  expect(passesKept(w)).toEqual([theirs])
})

test('after a cover fails, every issue that still has a pass under its offer is named in the failure line, however the store failed', KIT, async ($, on) => {
  const w = await app($, on)
  w.tctl.faultsOn = 'pass:'
  let n = 0
  for (const breakIt of [
    () => void (w.tctl.writeFailsAt = 2),
    () => void ((w.tctl.writeFailsAt = 2), (w.tctl.deleteFails = true)),
    () => void (w.tctl.readFailsAt = 4),
    () => void ((w.tctl.readFailsAt = 4), (w.tctl.deleteFails = true)),
    () => void (w.tctl.readFailsAt = 2),
    () => void (w.tctl.readsLeft = 3),
    () => void (w.tctl.readsLeft = 1),
    () => void (w.tctl.writesLeft = 1),
    () => void (w.ctl.setLost = true),
  ]) {
    const id = `o${++n}`
    await answered($, w, id)
    breakIt()
    const r = await tool($, COVER, { offer: id, issues: [20 + 3 * n, 21 + 3 * n, 22 + 3 * n], path: FILE })
    w.tctl.writeFailsAt = w.tctl.readFailsAt = w.tctl.readsLeft = w.tctl.writesLeft = w.tctl.deleteFails = w.ctl.setLost = undefined
    expect(r.deny).toContain(`${FAILED}keep the passes for this cover`)
    expect([id, namesEach(r, w, id)]).toEqual([id, true])
  }
})

test('R13: a store read that comes back with no version is the guard’s own failure, and nothing is claimed'.replace('’', "'"), KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  w.tctl.noVersions = true
  const r = await tool($, CLAIM, { offer: 'o1', path: FILE })
  expect(r.deny).toContain(`${FAILED}keep the pass for this claim (`)
  expect(r.deny).toContain('no version')
  expect(passesKept(w)).toEqual([])
  expect(w.errors()).toHaveLength(1)
})

test('R13: a branch git cannot read refuses the claim in the guard’s own failure line'.replace('’', "'"), KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  w.tctl.unreadable.push(APP)
  const r = await tool($, CLAIM, { offer: 'o1', path: FILE })
  expect(r.deny).toContain(`${FAILED}read which branch`)
  expect(passesKept(w)).toEqual([])
})

const PASS = { v: 1, subject: 'issue:/w/app#12', kind: 'claimed', from: 'dan', at: '2026-12-02T15:00:00.000Z', session: 's1', headless: false, agent: null, lasting: true, used: '2026-12-02T15:00:00.000Z', kindOfWork: 'bug fix', whatItIsFor: 'background job', offer: 'o1', picked: 'asked' }
test('a stored pass is read back whole, by the format that wrote it, and never cast', () => {
  expect(readPass('issue:/w/app#12', PASS)).toEqual({ pass: PASS })
  for (const [change, words] of [
    [{ v: 2 }, 'format 2'],
    [{ v: undefined }, 'names no format'],
    [{ subject: 'issue:/w/app#13' }, 'another subject'],
    [{ kind: 'granted' }, 'kind'],
    [{ from: 'session' }, 'who wrote it'],
    [{ lasting: 'yes' }, 'lasts'],
    [{ used: 'yesterday' }, 'last used'],
    [{ offer: undefined }, 'offer'],
    [{ picked: 'look-again' }, 'pick'],
    [{ kindOfWork: 'refactor' }, 'kind of work'],
    [{ ended: { at: 'x', why: 'merged' } }, 'ended'],
    [{ ended: { at: '2026-12-03T15:00:00.000Z', why: 'bored' } }, 'ended'],
  ] as const) {
    const read = readPass('issue:/w/app#12', { ...PASS, ...change })
    expect('unread' in read ? read.unread : 'read').toContain(words)
  }
  expect('unread' in readPass('s', { ...PASS, subject: 's', kind: 'exempt', from: 'tool', offer: undefined, picked: undefined })).toBe(true)
  const exempt = { ...PASS, subject: 's', kind: 'exempt', from: 'tool', offer: undefined, picked: undefined, exempt: { reason: 'notes or docs only', why: 'two typos in the guide', files: ['docs/guide.md'], lines: 2 } }
  expect('pass' in readPass('s', exempt)).toBe(true)
  for (const kind of ['released', 'pairing', 'predates-guard']) expect('pass' in readPass('s', { ...PASS, subject: 's', kind, from: 'tool', offer: undefined, picked: undefined, kindOfWork: undefined, whatItIsFor: undefined })).toBe(true)
})

test('what the guard reads as docs, and how many lines a call changes', () => {
  for (const f of ['README.md', 'docs/guide.mdx', 'notes/plan.txt', 'docs/api.rst', 'CHANGELOG.MD']) expect(isDocs(f)).toBe(true)
  for (const f of ['src/report.ts', 'docs/build.sh', 'md', 'package.json', 'docs/readme.md.ts']) expect(isDocs(f)).toBe(false)
  expect(changedLines('Write', { content: 'a\nb\nc\n' })).toBe(3)
  expect(changedLines('Edit', { old_string: 'a', new_string: 'a\nb' })).toBe(2)
  expect(changedLines('MultiEdit', { edits: [{ old_string: 'a\nb\nc', new_string: 'x' }, { old_string: 'y', new_string: 'z' }] })).toBe(4)
  expect(changedLines('NotebookEdit', { new_source: 'a\nb' })).toBe(2)
  expect(changedLines('mcp__files__put', { path: '/w/app/x' })).toBeNull()
})

// ---- What ends a stored offer and a pass ----

const sweepLine = (w: TW) => w.events().filter(l => l.kind === 'swept')

test('a session start moves out an offer nothing builds under once it is past the days kept, and leaves a bigger pick with no result, an offer a pass names, one still waiting and a young one', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'old', TWO, 'As asked')
  await answered($, w, 'big')
  await answered($, w, 'held')
  await tool($, COVER, { offer: 'held', issues: [12], path: APP })
  await offer($, TWO, 'waiting')
  await w.clock.advance((KEEP_DAYS + 1) * DAY)
  await answered($, w, 'young')
  await start($, w)
  expect(Object.keys(w.store).filter(k => k.startsWith('offer:')).sort()).toEqual(['offer:big', 'offer:held', 'offer:waiting', 'offer:young'])
  expect(w.archive().map(l => l.key)).toEqual(['offer:old'])
  expect(passesKept(w).map(p => p.subject)).toEqual([`issue:${APP}#12`])
  expect(sweepLine(w)).toHaveLength(1)
  expect(sweepLine(w)[0]).toMatchObject({ offers: 1, passes: 0, unread: 0, idle: 1 })
  expect(typeof sweepLine(w)[0]?.chars).toBe('number')
  expect(w.events().filter(l => l.kind === 'pass-idle')).toHaveLength(1)
  expect(w.events().find(l => l.kind === 'pass-idle')).toMatchObject({ count: 1, days: PASS_IDLE_DAYS, subjects: [`issue:${APP}#12`] })
  expect(passesKept(w)[0]?.ended).toBeUndefined()
})

test('the sweep moves out a pass that ended and a session pass left behind, once past the days kept, with the offer they named, each written to the archive first', KIT, async ($, on) => {
  const w = await app($, on, 'main', [])
  await answered($, w, 'o1', TWO, 'As asked')
  await tool($, CLAIM, { offer: 'o1', path: FILE })
  await tool($, COVER, { offer: 'o1', issues: [12], path: APP })
  const ended = Object.entries(w.store).find(([, v]) => (v as { subject?: string }).subject === `issue:${APP}#12`) as [string, Record<string, unknown>]
  w.store[ended[0]] = { ...ended[1], ended: { at: new Date(T0).toISOString(), why: 'merged', pr: 34 } }
  await w.clock.advance((KEEP_DAYS - 1) * DAY)
  await start($, w)
  expect(passesKept(w)).toHaveLength(2)
  expect(sweepLine(w).at(-1)).toMatchObject({ offers: 0, passes: 0, kept: 3 })
  await w.clock.advance(2 * DAY)
  await start($, w)
  expect(passesKept(w)).toEqual([])
  expect(Object.keys(w.store).filter(k => k.startsWith('offer:'))).toEqual([])
  expect(sweepLine(w).at(-1)).toMatchObject({ offers: 1, passes: 2, kept: 0 })
  expect(w.archive().map(l => String(l.key).split(':')[0])).toEqual(['pass', 'pass', 'claimed', 'offer'])
  expect(w.archive().find(l => l.key === 'offer:o1')).toMatchObject({ kind: 'archived', value: { id: 'o1', state: 'picked' } })
})

test('#5555: a pass claimed under a pick of the bigger version, and its offer, stay at any age while no result is recorded, ended or left behind', KIT, async ($, on) => {
  const w = await app($, on, 'main', [])
  await answered($, w, 'o1')
  await tool($, CLAIM, { offer: 'o1', path: FILE })
  await tool($, COVER, { offer: 'o1', issues: [12], path: APP })
  const ended = Object.entries(w.store).find(([, v]) => (v as { subject?: string }).subject === `issue:${APP}#12`) as [string, Record<string, unknown>]
  w.store[ended[0]] = { ...ended[1], ended: { at: new Date(T0).toISOString(), why: 'merged', pr: 34 } }
  await w.clock.advance((KEEP_DAYS + 30) * DAY)
  await start($, w)
  expect(passesKept(w)).toHaveLength(2)
  expect(Object.keys(w.store).filter(k => k.startsWith('offer:'))).toEqual(['offer:o1'])
  expect(w.archive()).toEqual([])
  expect(sweepLine(w).at(-1)).toMatchObject({ offers: 0, passes: 0 })
})

test('a start with nothing in the store clears nothing out and writes no line for it', KIT, async ($, on) => {
  const w = await app($, on)
  await w.clock.advance(SWEEP_EVERY_MS + 1)
  await start($, w)
  expect(sweepLine(w)).toEqual([])
  expect(Object.keys(w.store)).toEqual([])
  w.store['offer:odd'] = { v: 9 }
  await start($, w)
  expect(sweepLine(w)).toHaveLength(1)
})

test('the store is cleared out once a day, and what cannot be read is left where it is, counted', KIT, async ($, on) => {
  const w = await app($, on)
  w.store['pass:zz'] = { v: 9 }
  w.store['offer:odd'] = { v: 1, id: 'other' }
  await start($, w)
  expect(sweepLine(w)).toHaveLength(1)
  expect(sweepLine(w)[0]).toMatchObject({ offers: 0, passes: 0, unread: 2 })
  expect(w.store['pass:zz']).toEqual({ v: 9 })
  expect(w.store['offer:odd']).toEqual({ v: 1, id: 'other' })
  await w.clock.advance(SWEEP_EVERY_MS - 1000)
  await start($, w)
  expect(sweepLine(w)).toHaveLength(1)
  await w.clock.advance(2000)
  await start($, w)
  expect(sweepLine(w)).toHaveLength(2)
})

test('a store past four fifths of what it can hold is said once to a session when it is cleared out, whatever kind of record fills it, and one under it is not', KIT, async ($, on) => {
  const w = await app($, on)
  w.store['offer:odd'] = { v: 9 }
  await start($, w)
  expect(sweepLine(w)).toHaveLength(1)
  expect(w.logs).toEqual([])
  expect(sweepLine(w)[0]).toMatchObject({ limit: STORE_LIMIT, chars: JSON.stringify({ 'offer:odd': { v: 9 } }).length })
  w.store['dispatch:big'] = { v: 9, filler: 'x'.repeat(Math.ceil(STORE_LIMIT * STORE_WARN_SHARE)) }
  await w.clock.advance(SWEEP_EVERY_MS + 1)
  await start($, w)
  const filling = () => w.logs.filter(l => l.includes('store is filling'))
  expect(filling()).toHaveLength(1)
  expect(filling()[0]).toContain("The bigger is better guard's store is filling: it holds about 3,355,")
  expect(filling()[0]).toContain('of the 4,194,304 characters it can (80%)')
  expect(filling()[0]).toContain('2 records in it do not read')
  await w.clock.advance(SWEEP_EVERY_MS + 1)
  await start($, w)
  expect(filling()).toHaveLength(1)
  expect(sweepLine(w)).toHaveLength(3)
})

test('R13: a sweep that cannot read the store says so and removes nothing', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  await w.clock.advance((KEEP_DAYS + 2) * DAY)
  w.ctl.getFails = true
  await start($, w)
  expect(w.logs.filter(l => l.startsWith(`${FAILED}clear out`))).toHaveLength(1)
  expect(Object.keys(w.store)).toContain('offer:o1')
})

test('R13: a sweep that fails part way runs again at the next start the same day', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', TWO, 'As asked')
  await w.clock.advance((KEEP_DAYS + 2) * DAY)
  w.tctl.noVersions = true
  await start($, w)
  expect(w.logs.filter(l => l.startsWith(`${FAILED}clear out`))).toHaveLength(1)
  expect(Object.keys(w.store)).toContain('offer:o1')
  w.tctl.noVersions = false
  await start($, w)
  expect(Object.keys(w.store)).not.toContain('offer:o1')
  expect(sweepLine(w)).toHaveLength(1)
  await start($, w)
  expect(sweepLine(w)).toHaveLength(1)
})

test('a field named as a part every object has is refused like any other the tool has no place for', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  for (const [name, input] of [
    [CLAIM, { offer: 'o1', path: FILE }],
    [COVER, { offer: 'o1', issues: [12], path: APP }],
    [EXEMPT, SMALL],
  ] as const) {
    const r = await tool($, name, { ...input, constructor: 'x' })
    expect(r.deny).toContain('has no place for "constructor"')
  }
  expect(passesKept(w)).toEqual([])
  expect(w.logs).toEqual([])
})

test('every refusal of the exempt tool is logged under one kind, a path in no checkout among them', KIT, async ($, on) => {
  const w = await app($, on)
  const r = await tool($, EXEMPT, { ...SMALL, path: '/tmp/notes.txt' })
  expect(r.deny).toContain('is in no git checkout')
  await tool($, EXEMPT, { ...SMALL, reason: 'urgent patch' })
  expect(w.events().map(l => l.kind).filter(k => String(k).endsWith('-refused'))).toEqual(['exempt-refused', 'exempt-refused'])
})

// A worktree's folder before the worktree is made: inside the main checkout, and not on disk.
const UNMADE = `${APP}/.claude/worktrees/5835-alert`
const NOT_THERE = `${UNMADE} is not on disk yet, so the guard cannot tell which checkout and branch this job is built in.`

test('a claim and an exemption refuse a path that is not on disk, with nothing kept for the checkout above it, and a cover still takes one', KIT, async ($, on) => {
  const w = await app($, on)
  w.tctl.gone = [UNMADE]
  await answered($, w, 'o1')
  w.logs.length = 0
  const claim = await tool($, CLAIM, { offer: 'o1', path: UNMADE })
  expect(claim.deny).toBe(`${NOT_THERE} Nothing was claimed. Make the worktree, then send the claim again with its folder as the path.`)
  const exempt = await tool($, EXEMPT, { ...SMALL, path: UNMADE })
  expect(exempt.deny).toBe(`${NOT_THERE} Nothing was recorded. Make the worktree, then send the exemption again with its folder as the path.`)
  expect(passesKept(w)).toEqual([])
  expect(w.logs).toEqual([])
  expect(w.decisions().filter(l => l.kind === 'claimed' || l.kind === 'exempt')).toEqual([])
  expect(w.events().filter(l => String(l.kind).endsWith('-refused')).map(l => [l.kind, l.why])).toEqual([
    ['claim-refused', 'path-not-there'],
    ['exempt-refused', 'path-not-there'],
  ])
  const cover = await tool($, COVER, { offer: 'o1', issues: [21], path: UNMADE })
  expect(cover.deny).toBeUndefined()
  expect(passesKept(w).map(p => p.subject)).toEqual([issueSubject(APP, 21)])
})

test("R13: a disk that cannot say whether a claim's path is there is the guard's own failure, never a path that is not there, and nothing is claimed", KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  w.tctl.existsFails = [FILE]
  const r = await tool($, CLAIM, { offer: 'o1', path: FILE })
  expect(r.deny).toContain(`${FAILED}look whether the path of this claim is on disk`)
  expect(r.deny).not.toContain('is not on disk yet')
  expect(passesKept(w)).toEqual([])
  expect(w.events().filter(l => l.kind === 'claim-refused')).toEqual([])
  expect(w.errors()).toHaveLength(1)
  w.tctl.existsFails = []
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toBeUndefined()
})

test('a claim written over a live claim under another offer says so in its answer, and one over the same offer or over an exemption does not', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, EXEMPT, SMALL)
  await answered($, w, 'o1')
  expect(said(await tool($, CLAIM, { offer: 'o1', path: FILE }))).not.toContain('It replaces')
  expect(said(await tool($, CLAIM, { offer: 'o1', path: FILE }))).not.toContain('It replaces')
  await answered($, w, 'o2')
  const r = await tool($, CLAIM, { offer: 'o2', path: FILE })
  expect(r.deny).toBeUndefined()
  expect(said(r)).toContain('It replaces the claim under offer o1 that 12-faster-report in app was built under.')
  expect(passesKept(w).map(p => p.offer)).toEqual(['o2'])
})

const SEARCHED = 5_000

test('a claim that replaces a live claim under another offer and a pass that does not read names the claim in its answer, and Dan is shown the pass once it is removed', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  await tool($, CLAIM, { offer: 'o1', path: FILE })
  const elsewhere = await passKey(`${APP}@12-faster-report`, false, 's9')
  w.store[elsewhere] = { ...passesKept(w)[0], kind: 'mislaid' }
  await answered($, w, 'o2')
  const r = await tool($, CLAIM, { offer: 'o2', path: FILE })
  expect(r.deny).toBeUndefined()
  expect(r.result).toMatch(/ It lasts until the guard sees this branch's pull request merge, or until it has gone 14 days without use\. It replaces the claim under offer o1 that 12-faster-report in app was built under\.$/)
  w.logs.length = 0
  await w.clock.advance(SEARCHED)
  expect(w.store[elsewhere]).toBeUndefined()
  expect(w.logs).toEqual([
    "The bigger is better guard replaced 1 pass it kept that did not read as one (its kind is none a pass has) with a claim under Dan's pick; its shape is kept in ~/.claude-bigger-is-better/errors.jsonl, and none of its text.",
  ])
})

// ---- A Claude Code older than the store's versions ----

const TOO_OLD =
  'The bigger is better guard cannot judge changes in this session: this Claude Code is 2.1.328, too old for it, and the guard needs 2.1.333 or newer. No claim, cover or exemption is kept, and nothing is held. This is said once a session; the error is kept in ~/.claude-bigger-is-better/errors.jsonl.'
const TOLD_BEFORE = 'The bigger is better guard recorded nothing: this Claude Code is too old for it, as its earlier line in this session says.'
const THREE_TOOLS = [
  ['claim', CLAIM, { offer: 'o1', path: FILE }],
  ['cover', COVER, { offer: 'o1', issues: [12, 13], path: APP }],
  ['exemption', EXEMPT, SMALL],
] as const
/** The app on main with offer o1 answered, on a Claude Code older than the store's versions. */
const onOld = async ($: T$, on: Parameters<typeof treeWorld>[1]) => {
  const w = await app($, on, 'main', [])
  await answeredUnread($, w, 'o1')
  w.logs.length = 0
  // His pick was written over a version, so the store's versioned calls are counted from here.
  w.counts.atVersion = 0
  w.ctl.release = OLD_RELEASE
  return w
}

for (const [what, name, input] of THREE_TOOLS)
  test(`on a Claude Code too old for the guard, a first ${what} is refused in the one line Dan is shown, with no advice to send it again, and nothing is kept`, KIT, async ($, on) => {
    const w = await onOld($, on)
    const r = await tool($, name, input)
    expect(r.deny).toBe(TOO_OLD)
    expect(w.logs).toEqual([TOO_OLD])
    expect(passesKept(w)).toEqual([])
    expect(w.errors()).toHaveLength(1)
    expect(w.events().filter(l => l.kind === 'too-old')).toHaveLength(1)
    expect(w.counts.atVersion).toBe(0)
  })

test('on a Claude Code too old for the guard, every claim, cover and exemption after the one telling is refused in a few words that point back to it, and Dan is shown nothing more', KIT, async ($, on) => {
  const w = await onOld($, on)
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toBe(TOO_OLD)
  for (const [, name, input] of [...THREE_TOOLS, ...THREE_TOOLS]) {
    const r = await tool($, name, input)
    expect(r.deny).toBe(TOLD_BEFORE)
    expect(r.result).toBeUndefined()
  }
  expect(w.logs).toEqual([TOO_OLD])
  expect(w.errors()).toHaveLength(1)
  expect(w.events().filter(l => l.kind === 'too-old')).toHaveLength(1)
  expect(passesKept(w)).toEqual([])
})

test('on a Claude Code too old for the guard, a session start with an offer in the store says the one line and no failure to clear the store, and the next start says nothing', KIT, async ($, on) => {
  const w = await onOld($, on)
  await start($, w)
  expect(w.logs).toEqual([TOO_OLD])
  await w.clock.advance(SWEEP_EVERY_MS + 1)
  await start($, w)
  expect(w.logs).toEqual([TOO_OLD])
  expect(Object.keys(w.store)).toContain('offer:o1')
  expect(w.errors()).toHaveLength(1)
})

// ---- The jobs claimed under each offer ----

const jobsKept = (w: TW) => w.kept('claimed:')
const BRANCH_SUBJECT = `${APP}@12-faster-report`

test('a claim and a cover each keep their job under the offer, and a stored record of an offer is read back whole or not at all', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  expect((await tool($, COVER, { offer: 'o1', issues: [13], path: APP })).deny).toBeUndefined()
  const kept = jobsKept(w)[0] as Record<string, unknown>
  expect(jobsKept(w)).toHaveLength(1)
  expect(kept).toMatchObject({
    v: 1,
    offer: 'o1',
    jobs: [
      { subject: BRANCH_SUBJECT, at: new Date(T0).toISOString(), session: 's1', agent: null, lasting: true, picked: 'bigger', kindOfWork: TWO.kindOfWork, whatItIsFor: TWO.whatItIsFor },
      { subject: `issue:${APP}#13`, lasting: true, picked: 'bigger' },
    ],
  })
  expect(readClaimed('o1', kept)).toEqual({ claimed: kept })
  const job = (kept.jobs as Record<string, unknown>[])[0]
  for (const [bad, why] of [
    ['a pass', 'it is not a record'],
    [{ ...kept, v: 2 }, 'it was written under format 2, and this version of the guard reads only format 1'],
    [{ ...kept, offer: 'o2' }, 'it is the record of another offer'],
    [{ ...kept, jobs: 'none' }, 'it holds no list of jobs'],
    [{ ...kept, jobs: [{ ...job, picked: 'largest' }] }, 'one of its jobs does not read as one'],
    [{ ...kept, jobs: [{ ...job, at: 'yesterday' }] }, 'one of its jobs does not read as one'],
    [{ ...kept, jobs: [{ ...job, over: { kind: 'claimed' } }] }, 'one of its jobs does not read as one'],
    [{ ...kept, jobs: [job, job] }, 'it holds one subject twice'],
  ] as const)
    expect(readClaimed('o1', bad)).toEqual({ unread: why })
})

test('a claim whose pass the store does not keep leaves no job under its offer', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  w.tctl.lost = 'pass:'
  const r = await tool($, CLAIM, { offer: 'o1', path: FILE })
  expect(r.deny).toContain(`${FAILED}keep the pass for this claim (the store did not keep it)`)
  expect(jobsKept(w)).toEqual([])
  expect(passesKept(w)).toEqual([])
})

test('a claim whose job the store does not keep under its offer is refused, and no pass is written for it', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  w.tctl.faultsOn = 'claimed:'
  w.tctl.writesLeft = 0
  const r = await tool($, CLAIM, { offer: 'o1', path: FILE })
  expect(r.deny).toContain(`${FAILED}keep the pass for this claim (the store could not be written)`)
  expect(passesKept(w)).toEqual([])
  expect(jobsKept(w)).toEqual([])
  w.tctl.writesLeft = undefined
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  expect(jobsKept(w)).toMatchObject([{ offer: 'o1', jobs: [{ subject: BRANCH_SUBJECT }] }])
})

test('a claim whose job the store keeps under its offer and cannot read back is refused, and leaves neither the job nor a pass', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  w.tctl.faultsOn = 'claimed:'
  w.tctl.readFailsAt = 2
  const r = await tool($, CLAIM, { offer: 'o1', path: FILE })
  expect(r.deny).toContain(`${FAILED}keep the pass for this claim (the store could not be read)`)
  expect(passesKept(w)).toEqual([])
  expect(jobsKept(w)).toEqual([])
})

test('a claim that fails over a job of another offer leaves that job with no mark of being written over', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  await answered($, w, 'o2')
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  const before = JSON.parse(JSON.stringify(jobsKept(w)))
  await w.clock.advance(5000)
  w.tctl.lost = 'pass:'
  expect((await tool($, CLAIM, { offer: 'o2', path: FILE })).deny).toContain(`${FAILED}keep the pass for this claim (the store did not keep it)`)
  expect(jobsKept(w)).toEqual(before)
  expect(passesKept(w).map(p => p.offer)).toEqual(['o1'])
})

test('when the mark a failed claim put on a job of another offer cannot be taken off, the failure line says the job is still marked', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  await answered($, w, 'o2')
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  await w.clock.advance(5000)
  w.tctl.lost = 'pass:'
  // The writes of a record of claimed jobs, in order: the claim's own job, the mark, and the mark taken off.
  w.tctl.faultsOn = 'claimed:'
  w.tctl.writeFailsAt = 3
  const r = await tool($, CLAIM, { offer: 'o2', path: FILE })
  expect(r.deny).toContain(`${FAILED}keep the pass for this claim (the store did not keep it, and the job kept under offer o1 is still marked written over (the store could not be written))`)
  expect(jobsKept(w)).toMatchObject([{ offer: 'o1', jobs: [{ subject: BRANCH_SUBJECT, over: { kind: 'claimed', offer: 'o2' } }] }])
  expect(passesKept(w).map(p => p.offer)).toEqual(['o1'])
})

test('an exemption refused for a claim that landed while it was being written leaves no mark of its own on the job of the ended claim it had read', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  const [key, claim] = Object.entries(w.store).find(([k]) => k.startsWith('pass:')) as [string, object]
  w.store[key] = { ...claim, ended: { at: '2026-12-02T16:00:00.000Z', why: 'merged', pr: 5 } }
  await w.clock.advance(2 * 60 * 60 * 1000)
  w.tctl.race = { key, value: claim }
  expect((await tool($, EXEMPT, SMALL)).deny).toContain("already being built under Dan's pick (offer o1)")
  expect(w.store[key]).toEqual(claim)
  const job = (jobsKept(w)[0]?.jobs as Record<string, unknown>[])[0]
  expect(job).toMatchObject({ subject: BRANCH_SUBJECT })
  expect(job?.over).toBeUndefined()
})

test('a cover that fails part way takes the mark of being written over off the job of an issue whose earlier pass it put back', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  await answered($, w, 'o2')
  expect((await tool($, COVER, { offer: 'o1', issues: [12], path: APP })).deny).toBeUndefined()
  const before = JSON.parse(JSON.stringify(jobsKept(w)))
  await w.clock.advance(5000)
  w.tctl.lost = await passKey(`issue:${APP}#14`, true, 's1')
  expect((await tool($, COVER, { offer: 'o2', issues: [12, 14], path: APP })).deny).toContain(`${FAILED}keep the passes for this cover (the store did not keep it)`)
  expect(jobsKept(w)).toEqual(before)
  expect(passesKept(w).map(p => [p.subject, p.offer])).toEqual([[`issue:${APP}#12`, 'o1']])
})

test('a claim that fails over a job of the same offer puts that job back as it was', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  const before = JSON.parse(JSON.stringify(jobsKept(w)))
  await w.clock.advance(5000)
  w.tctl.lost = 'pass:'
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toContain(`${FAILED}keep the pass for this claim`)
  expect(jobsKept(w)).toEqual(before)
})

test('a cover that fails part way leaves no job under its offer for an issue whose pass it took back', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  w.tctl.lost = await passKey(`issue:${APP}#14`, true, 's1')
  const r = await tool($, COVER, { offer: 'o1', issues: [13, 14], path: FILE })
  expect(r.deny).toContain(`${FAILED}keep the passes for this cover (the store did not keep it)`)
  expect(passesKept(w)).toEqual([])
  expect(jobsKept(w)).toEqual([])
})

test('a claim written over by another offer is kept under its own offer first, with the offer that replaced it, and a cover says in its decisions line which offers it replaced', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  await answered($, w, 'o2')
  expect((await tool($, COVER, { offer: 'o1', issues: [12], path: APP })).deny).toBeUndefined()
  await w.clock.advance(5000)
  expect((await tool($, COVER, { offer: 'o2', issues: [12, 13], path: APP })).deny).toBeUndefined()
  expect(jobsKept(w).find(j => j.offer === 'o1')).toMatchObject({
    jobs: [{ subject: `issue:${APP}#12`, at: new Date(T0).toISOString(), over: { at: new Date(T0 + 5000).toISOString(), kind: 'claimed', offer: 'o2' } }],
  })
  expect(w.decisions().filter(l => l.kind === 'covered').at(-1)).toMatchObject({ offer: 'o2', issues: [12, 13], replaced: [{ issue: 12, kind: 'claimed', offer: 'o1' }] })
  expect(w.decisions().filter(l => l.kind === 'covered')[0]?.replaced).toBeUndefined()
})

test('the jobs kept under an offer go with the offer, and an offer stays while a branch claimed under it still has a pass', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  await answered($, w, 'o2')
  expect((await tool($, CLAIM, { offer: 'o2', path: FILE })).deny).toBeUndefined()
  await answered($, w, 'gone', TWO, 'As asked')
  w.store['claimed:gone'] = {
    v: 1,
    offer: 'gone',
    jobs: [{ subject: `${APP}@9-long-merged`, at: new Date(T0).toISOString(), session: 's1', agent: null, lasting: true, picked: 'asked', kindOfWork: TWO.kindOfWork, whatItIsFor: TWO.whatItIsFor }],
  }
  w.store['claimed:orphan'] = { v: 1, offer: 'orphan', jobs: [] }
  await w.clock.advance((KEEP_DAYS + 1) * DAY)
  await start($, w)
  expect(passesKept(w).map(p => [p.subject, p.offer])).toEqual([[BRANCH_SUBJECT, 'o2']])
  expect(Object.keys(w.store).filter(k => k.startsWith('offer:')).sort()).toEqual(['offer:o1', 'offer:o2'])
  expect(Object.keys(w.store).filter(k => k.startsWith('claimed:')).sort()).toEqual(['claimed:o1', 'claimed:o2'])
  expect(sweepLine(w).at(-1)).toMatchObject({ offers: 1, passes: 0, jobs: 2, unread: 0 })
})

test('a record of claimed jobs the sweep cannot read is left where it is and counted, and its offer is not cleared out', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  w.store['claimed:o1'] = { v: 9, offer: 'o1', jobs: [] }
  await w.clock.advance((KEEP_DAYS + 1) * DAY)
  await start($, w)
  expect(Object.keys(w.store).filter(k => k.startsWith('offer:') || k.startsWith('claimed:')).sort()).toEqual(['claimed:o1', 'offer:o1'])
  expect(sweepLine(w).at(-1)).toMatchObject({ offers: 0, jobs: 0, unread: 1 })
})

// ---- What a cover says it replaced (#4768) ----

test('#4768: a cover written over a claim under another offer and over a pass that did not read says both in its answer, each by its issue, and one that replaced nothing says nothing of it', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  await answered($, w, 'o2')
  const plain = await tool($, COVER, { offer: 'o1', issues: [12], path: APP })
  expect(plain.deny).toBeUndefined()
  expect(said(plain)).not.toContain('It replaces')
  expect(said(plain)).not.toContain('did not read as one')
  w.store[await passKey(`issue:${APP}#13`, true, 's1')] = { ...passesKept(w)[0], subject: `issue:${APP}#13`, kind: 'mislaid' }
  const r = await tool($, COVER, { offer: 'o2', issues: [12, 13], path: APP })
  expect(r.deny).toBeUndefined()
  expect(said(r)).toContain(
    " Each issue's pass lasts until the guard sees its pull request merge, or until it has gone 14 days without use. It replaces the claim under offer o1 that issue #12 was built under. The guard kept 1 pass for issue #13 that did not read as one (its kind is none a pass has), and this cover replaces it: its shape is kept in ~/.claude-bigger-is-better/errors.jsonl, and none of its text.",
  )
  expect(w.decisions().filter(l => l.kind === 'covered').at(-1)).toMatchObject({
    offer: 'o2',
    replaced: [
      { what: 'pass', kind: 'claimed', offer: 'o1', issue: 12 },
      { what: 'unread', why: 'its kind is none a pass has', issue: 13 },
    ],
  })
  expect(passesKept(w).map(p => [p.subject, p.offer])).toEqual([
    [`issue:${APP}#12`, 'o2'],
    [`issue:${APP}#13`, 'o2'],
  ])
})

test('#4768: every decisions line that says a pass was replaced says it as a list of what was replaced, a claim, an exemption and a cover alike', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, EXEMPT, SMALL)
  await tool($, EXEMPT, { ...SMALL, reason: 'notes or docs only' })
  await answered($, w, 'o1')
  await tool($, CLAIM, { offer: 'o1', path: FILE })
  const elsewhere = await passKey(`${APP}@12-faster-report`, false, 's9')
  w.store[elsewhere] = { ...passesKept(w)[0], kind: 'mislaid' }
  await answered($, w, 'o2')
  await tool($, CLAIM, { offer: 'o2', path: FILE })
  const replaced = w.decisions().map(l => [l.kind, l.replaced])
  expect(replaced.filter(([kind]) => kind === 'exempt')).toEqual([
    ['exempt', undefined],
    ['exempt', [{ what: 'pass', kind: 'exempt' }]],
  ])
  expect(replaced.filter(([kind]) => kind === 'claimed')).toEqual([
    ['claimed', [{ what: 'pass', kind: 'exempt' }]],
    ['claimed', [{ what: 'pass', kind: 'claimed', offer: 'o1' }]],
  ])
  await w.clock.advance(SEARCHED)
  expect(w.events().filter(l => l.kind === 'damaged-passes-removed')).toMatchObject([{ subject: `${APP}@12-faster-report`, replaced: [{ what: 'unread', why: 'its kind is none a pass has' }] }])
  for (const l of w.decisions()) expect(Object.keys(l)).not.toContain('replacedOffer')
})

test('where a subject stands is read only from a subject the guard writes: its branch, or its issue as the guard numbers it, and no other spelling of a number', () => {
  expect(placedIn(`${APP}@12-faster-export`, APP)).toEqual({ branch: '12-faster-export', issue: null, shown: '12-faster-export in app' })
  for (const n of [5, 13, 4767, 1234567]) expect(placedIn(issueSubject(APP, n), APP)).toEqual({ branch: null, issue: n, shown: `issue ${n} in app` })
  // Another repository's, and one whose folder only starts with this one's.
  expect(placedIn(issueSubject('/w/tools', 13), APP)).toBeUndefined()
  expect(placedIn(issueSubject(`${APP}-old`, 13), APP)).toBeUndefined()
  expect(placedIn(`tree:${APP}`, APP)).toBeUndefined()
  // A number the guard never writes names no issue, and is never read as the one it resembles.
  for (const odd of ['', '0', '007', '+7', '7.0', '1e3', ' 7', '7 ', '12abc', '-7', '99999999999999999999', '0x10']) expect(placedIn(`issue:${APP}#${odd}`, APP)).toBeUndefined()
})
