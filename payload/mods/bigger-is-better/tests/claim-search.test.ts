import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { issueSubject, passFor, passKey, treeSubject, type Pass } from '../hooks/passes.ts'
import { APP, KIT, T0, answered, engine, onBranch, said, start, treeWorld, type R, type T$, type TW } from './world.ts'

const CLAIM = 'mcp__bigger-is-better__claim'
const DISPATCH = 'mcp__bigger-is-better__dispatch'
const FAILED = 'The bigger is better guard could not '
const REPLACED = 'The bigger is better guard replaced '
const AFTER_THE_ANSWER = 5_000
const KEPT = 500
const MOST_WAITED_FOR = 12
const iso = (ms: number) => new Date(ms).toISOString()

type On = Parameters<typeof treeWorld>[1]
const tool = async ($: T$, name: string, input: object, extra: object = {}) => (await $.tool.call({ tool: name, tool_use_id: 't1', ...input, ...extra } as never)) as R
const treeOf = (n: number) => `${APP}/.claude/worktrees/agent-a${n}`
const branchOf = (n: number) => `worktree-agent-a${n}`
const subjectOf = (n: number) => `${APP}@${branchOf(n)}`

const passOf = (subject: string, over: Partial<Pass> = {}): Pass => ({
  v: 1,
  subject,
  kind: 'claimed',
  from: 'dan',
  at: iso(T0),
  session: 's9',
  headless: false,
  agent: null,
  lasting: true,
  used: iso(T0),
  kindOfWork: 'upkeep',
  whatItIsFor: 'config and tooling',
  offer: 'o9',
  picked: 'bigger',
  ...over,
})
const damaged = (subject: string) => ({ ...passOf(subject), kind: 'mislaid' })

const app = async ($: T$, on: On) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('main', [])
  for (const n of [1, 2, 3]) w.trees[treeOf(n)] = onBranch(branchOf(n), [], { gitdir: `${APP}/.git/worktrees/agent-a${n}` })
  await start($, w)
  return w
}
const fill = async (w: TW, count = KEPT): Promise<string[]> => {
  const keys: string[] = []
  for (let i = 0; i < count; i++) {
    const subject = `${APP}@${1000 + i}-earlier-work`
    const key = await passKey(subject, true, 's9')
    w.store[key] = passOf(subject)
    keys.push(key)
  }
  return keys
}
const dispatched = async ($: T$, w: TW, n: number) => {
  await answered($, w, `o${n}`)
  expect((await tool($, DISPATCH, { issue: 20 + n, offer: `o${n}`, path: APP })).deny).toBeUndefined()
  for (const key of Object.keys(w.storeAsks.gets)) delete w.storeAsks.gets[key]
}
const claim = ($: T$, n: number) => tool($, CLAIM, { issue: 20 + n, path: `${treeOf(n)}/src/a.ts` }, { agentId: `a${n}`, tool_use_id: `c${n}` })
const asks = (w: TW) => Object.values(w.storeAsks.gets).reduce((sum, n) => sum + n, 0) + w.storeAsks.keys + w.storeAsks.writes
const readsOf = (w: TW, keys: readonly string[]) => keys.map(k => w.storeAsks.gets[k] ?? 0)
const searchesEnded = async (w: TW, count: number) => {
  const mostTurnsWaited = 200
  const ended = () => w.stateSets.filter(s => s.key === 'passSubjects').length
  await w.clock.advance(AFTER_THE_ANSWER)
  for (let i = 0; i < mostTurnsWaited && ended() < count; i++) await w.clock.settle()
  expect(ended()).toBe(count)
}
const claimLines = (w: TW) => w.decisions().filter(l => l.kind === 'claimed')

test('#6165: a builder waits for at most twelve reads and writes of the store before its claim is answered, with 500 passes kept', KIT, async ($, on) => {
  const w = await app($, on)
  const earlier = await fill(w)
  await dispatched($, w, 1)
  const before = asks(w)
  const r = await claim($, 1)
  const waited = asks(w) - before
  expect(r.deny).toBeUndefined()
  expect(waited).toBeLessThanOrEqual(MOST_WAITED_FOR)
  expect(readsOf(w, earlier).every(n => n === 0)).toBe(true)
  expect(w.store[await passKey(subjectOf(1), false, 's1')]).toMatchObject({ kind: 'claimed', offer: 'o1', agent: 'a1' })
})

test('#6165: the claim after the first one of a session reads none of the passes the first search found to be another branch and sound', KIT, async ($, on) => {
  const w = await app($, on)
  const earlier = await fill(w)
  await dispatched($, w, 1)
  await dispatched($, w, 2)
  expect((await claim($, 1)).deny).toBeUndefined()
  await searchesEnded(w, 1)
  expect(readsOf(w, earlier).every(n => n === 1)).toBe(true)
  const before = asks(w)
  expect((await claim($, 2)).deny).toBeUndefined()
  await searchesEnded(w, 2)
  expect(readsOf(w, earlier).every(n => n === 1)).toBe(true)
  expect(asks(w) - before).toBeLessThanOrEqual(2 * MOST_WAITED_FOR)
})

test('#6165: three builders that claim at once start one search of every pass, and a damaged pass of each of their branches is removed', KIT, async ($, on) => {
  const w = await app($, on)
  const earlier = await fill(w, 60)
  const lost = await Promise.all([1, 2, 3].map(n => passKey(subjectOf(n), false, 's8')))
  for (const n of [1, 2, 3]) {
    await dispatched($, w, n)
    w.store[lost[n - 1] as string] = damaged(subjectOf(n))
  }
  w.logs.length = 0
  const answers = await Promise.all([1, 2, 3].map(n => claim($, n)))
  expect(answers.map(r => r.deny)).toEqual([undefined, undefined, undefined])
  await w.clock.advance(AFTER_THE_ANSWER)
  expect(readsOf(w, earlier).every(n => n === 1)).toBe(true)
  expect(lost.map(k => w.store[k])).toEqual([undefined, undefined, undefined])
  expect(w.logs.filter(l => l.startsWith(REPLACED))).toHaveLength(3)
})

const replacedOne = (why: string) => `${REPLACED}1 pass it kept that did not read as one (${why}) with a claim under Dan's pick; its shape is kept in ~/.claude-bigger-is-better/errors.jsonl, and none of its text.`

test('#6165: Dan is told of the damaged pass a claim was written over before the claim is answered, and of the other one of its branch once the search has removed it, and the answer says nothing of either', KIT, async ($, on) => {
  const w = await app($, on)
  await dispatched($, w, 1)
  const key = await passKey(subjectOf(1), false, 's1')
  const elsewhere = await passKey(subjectOf(1), false, 's8')
  w.store[key] = 'not a pass'
  w.store[elsewhere] = damaged(subjectOf(1))
  w.logs.length = 0
  const r = await claim($, 1)
  expect(r.deny).toBeUndefined()
  expect(said(r)).not.toContain('did not read')
  expect(w.store[elsewhere]).toEqual(damaged(subjectOf(1)))
  expect(w.logs.filter(l => l.startsWith(REPLACED))).toEqual([replacedOne('it names no subject')])
  await w.clock.advance(AFTER_THE_ANSWER)
  expect(w.store[elsewhere]).toBeUndefined()
  expect(w.store[key]).toMatchObject({ kind: 'claimed', offer: 'o1' })
  expect(w.logs.filter(l => l.startsWith(REPLACED))).toEqual([replacedOne('it names no subject'), replacedOne('its kind is none a pass has')])
  expect(w.errors().filter(e => 'shape' in e)).toHaveLength(2)
  expect(claimLines(w)).toHaveLength(1)
})

test('#6165: a search the store fails leaves the damaged pass where it is and says so to Dan, and the next claim finds it', KIT, async ($, on) => {
  const w = await app($, on)
  await dispatched($, w, 1)
  const elsewhere = await passKey(subjectOf(1), false, 's8')
  w.store[elsewhere] = damaged(subjectOf(1))
  expect((await claim($, 1)).deny).toBeUndefined()
  w.logs.length = 0
  w.ctl.readOfAnyKindFailsAt = 1
  await w.clock.advance(AFTER_THE_ANSWER)
  expect(w.store[elsewhere]).toEqual(damaged(subjectOf(1)))
  expect(w.logs).toHaveLength(1)
  expect(w.logs[0]).toContain(`${FAILED}remove the other passes it keeps for ${subjectOf(1)} that do not read (`)
  expect(w.logs[0]).toContain('so the claim stands, and a merge of that branch is held for such a pass until it is claimed again')
  expect((await claim($, 1)).deny).toBeUndefined()
  await w.clock.advance(AFTER_THE_ANSWER)
  expect(w.store[elsewhere]).toBeUndefined()
})

test('#6165: a search that fails part way through says so for every claim it served, and still removes what it had found', KIT, async ($, on) => {
  const w = await app($, on)
  await dispatched($, w, 1)
  await dispatched($, w, 2)
  const found = await passKey(subjectOf(1), false, 's8')
  w.store[found] = damaged(subjectOf(1))
  await fill(w, 20)
  await Promise.all([claim($, 1), claim($, 2)])
  w.logs.length = 0
  w.ctl.readOfAnyKindFailsAt = 15
  await w.clock.advance(AFTER_THE_ANSWER)
  expect(w.store[found]).toBeUndefined()
  expect(w.logs.filter(l => l.startsWith(`${FAILED}remove the other passes it keeps for ${subjectOf(1)}`))).toHaveLength(1)
  expect(w.logs.filter(l => l.startsWith(REPLACED))).toHaveLength(1)
})

test('#6165: where the line on what a search removed cannot be written, every search in line is still served, and the failure is said for each', KIT, async ($, on) => {
  const w = await app($, on)
  const lost = await Promise.all([1, 2, 3].map(n => passKey(subjectOf(n), false, 's8')))
  for (const n of [1, 2, 3]) {
    await dispatched($, w, n)
    w.store[lost[n - 1] as string] = damaged(subjectOf(n))
  }
  await Promise.all([1, 2, 3].map(n => claim($, n)))
  w.logs.length = 0
  w.ctl.appendFails = ['events.jsonl']
  await w.clock.advance(AFTER_THE_ANSWER)
  expect(lost.map(k => w.store[k])).toEqual([undefined, undefined, undefined])
  expect(w.logs.filter(l => l.startsWith(`${FAILED}write its damaged-passes-removed line`))).toHaveLength(3)
  expect(w.logs.filter(l => l.startsWith(REPLACED))).toHaveLength(3)
})

test('#6165: a pass another session writes after the search remembered the rest is read and removed by the next claim of its branch', KIT, async ($, on) => {
  const w = await app($, on)
  const earlier = await fill(w, 40)
  await dispatched($, w, 1)
  await claim($, 1)
  await w.clock.advance(AFTER_THE_ANSWER)
  const fromAnother = await passKey(subjectOf(1), false, 's8')
  w.land(fromAnother, damaged(subjectOf(1)))
  await claim($, 1)
  await w.clock.advance(AFTER_THE_ANSWER)
  expect(w.store[fromAnother]).toBeUndefined()
  expect(readsOf(w, earlier).every(n => n === 1)).toBe(true)
})

test('#6165: a pass that does not read, or names no branch, or is kept under a key its branch does not make, is read again by every search', KIT, async ($, on) => {
  const w = await app($, on)
  await dispatched($, w, 1)
  await dispatched($, w, 2)
  const ofTwo = await passKey(subjectOf(2), false, 's8')
  const nameless = await passKey('nameless', true, 's8')
  const misplaced = await passKey('misplaced', true, 's8')
  w.store[ofTwo] = damaged(subjectOf(2))
  w.store[nameless] = { v: 1 }
  w.store[misplaced] = passOf(`${APP}@7-other`)
  await claim($, 1)
  await w.clock.advance(AFTER_THE_ANSWER)
  expect(w.store[ofTwo]).toEqual(damaged(subjectOf(2)))
  const readOnce = readsOf(w, [ofTwo, nameless, misplaced])
  await claim($, 1)
  await w.clock.advance(AFTER_THE_ANSWER)
  expect(readsOf(w, [ofTwo, nameless, misplaced])).toEqual(readOnce.map(n => n + 1))
  w.land(nameless, damaged(subjectOf(2)))
  w.land(misplaced, damaged(subjectOf(2)))
  w.logs.length = 0
  await claim($, 2)
  await w.clock.advance(AFTER_THE_ANSWER)
  expect([ofTwo, nameless, misplaced].map(k => w.store[k])).toEqual([undefined, undefined, undefined])
  expect(w.logs.filter(l => l.startsWith(REPLACED))).toHaveLength(1)
})

test('#6165: a pass remembered as sound and damaged since is removed by the next claim of its own branch', KIT, async ($, on) => {
  const w = await app($, on)
  await dispatched($, w, 1)
  await dispatched($, w, 2)
  const ofTwo = await passKey(subjectOf(2), false, 's8')
  w.store[ofTwo] = passOf(subjectOf(2), { lasting: false, session: 's8' })
  await claim($, 1)
  await w.clock.advance(AFTER_THE_ANSWER)
  w.land(ofTwo, damaged(subjectOf(2)))
  await claim($, 2)
  await w.clock.advance(AFTER_THE_ANSWER)
  expect(w.store[ofTwo]).toBeUndefined()
})

test('#6165: a damaged pass is left where it is when the claim it was looked up for no longer stands by then, so its merge stays held', KIT, async ($, on) => {
  const w = await app($, on)
  await dispatched($, w, 1)
  const key = await passKey(subjectOf(1), false, 's1')
  const elsewhere = await passKey(subjectOf(1), false, 's8')
  for (const since of [undefined, { ...passOf(subjectOf(1)), ended: { at: iso(T0), why: 'merged', pr: 3 } }, { ...passOf(subjectOf(1)), kind: 'released', from: 'tool' }]) {
    w.store[elsewhere] = damaged(subjectOf(1))
    expect((await claim($, 1)).deny).toBeUndefined()
    if (since === undefined) delete w.store[key]
    else w.land(key, since)
    await w.clock.advance(AFTER_THE_ANSWER)
    expect(w.store[elsewhere]).toEqual(damaged(subjectOf(1)))
  }
})

test('#6165: with the memory neither read nor kept, every search reads every pass and still finds the damaged one', KIT, async ($, on) => {
  const w = await app($, on)
  const earlier = await fill(w, 30)
  await dispatched($, w, 1)
  w.ctl.stateUnread = ['passSubjects']
  w.ctl.stateUnkept = ['passSubjects']
  await claim($, 1)
  await w.clock.advance(AFTER_THE_ANSWER)
  const elsewhere = await passKey(subjectOf(1), false, 's8')
  w.land(elsewhere, damaged(subjectOf(1)))
  await claim($, 1)
  await w.clock.advance(AFTER_THE_ANSWER)
  expect(w.store[elsewhere]).toBeUndefined()
  expect(readsOf(w, earlier).every(n => n === 2)).toBe(true)
  expect(w.debug.filter(l => l.includes('which branch each pass belongs to'))).not.toEqual([])
})

const NO_BRANCH_TREE = treeOf(1)
const onNoBranch = treeSubject(NO_BRANCH_TREE, APP, `${APP}/.git/worktrees/agent-a1`)
const issueKey = (n: number) => passKey(issueSubject(APP, n), true, 's1')
const forIssue = (n: number, agent: string, over: Partial<Pass> = {}) => passOf(issueSubject(APP, n), { agent, session: 's1', offer: 'o1', ...over })

test("#6165: an agent's change in a checkout on no branch is under the pass that agent claimed, and its next change reads no pass of a branch again", async () => {
  const branches = await Promise.all(Array.from({ length: 50 }, (_, i) => passKey(`${APP}@${i}-work`, true, 's9')))
  const store: Record<string, unknown> = Object.fromEntries(branches.map((k, i) => [k, passOf(`${APP}@${i}-work`)]))
  store[await issueKey(15)] = forIssue(15, 'a1')
  store[await issueKey(16)] = forIssue(16, 'a2')
  const w = engine(store)
  const first = await passFor(w.$ as never, onNoBranch, 'a1')
  expect(first).toMatchObject({ key: await issueKey(15), pass: { agent: 'a1' } })
  expect(branches.every(k => w.gets.filter(g => g === k).length === 1)).toBe(true)
  w.gets.length = 0
  expect(await passFor(w.$ as never, onNoBranch, 'a1')).toEqual(first)
  expect(branches.some(k => w.gets.includes(k))).toBe(false)
  expect(w.gets.length).toBeLessThanOrEqual(5)
})

test("#6165: an agent's change in a checkout on no branch finds a pass written, or taken over by it, after the rest were remembered, and none of another agent, session or repository", async () => {
  const w = engine({ [await issueKey(15)]: forIssue(15, 'a1') })
  expect(await passFor(w.$ as never, onNoBranch, 'a2')).toEqual({ none: 'no-pass' })
  w.store[await issueKey(15)] = forIssue(15, 'a2')
  expect(await passFor(w.$ as never, onNoBranch, 'a2')).toMatchObject({ key: await issueKey(15), pass: { agent: 'a2' } })
  expect(await passFor(w.$ as never, onNoBranch, 'a1')).toEqual({ none: 'no-pass' })
  w.store[await issueKey(17)] = forIssue(17, 'a3')
  expect(await passFor(w.$ as never, onNoBranch, 'a3')).toMatchObject({ key: await issueKey(17) })
  w.store[await issueKey(18)] = forIssue(18, 'a4', { session: 's9' })
  expect(await passFor(w.$ as never, onNoBranch, 'a4')).toEqual({ none: 'no-pass' })
  const other = issueSubject('/w/other', 19)
  w.store[await passKey(other, true, 's1')] = passOf(other, { agent: 'a5', session: 's1' })
  expect(await passFor(w.$ as never, onNoBranch, 'a5')).toEqual({ none: 'no-pass' })
})

test("#6165: a pass an agent holds for an issue that no longer reads is still the guard's own failure at a change on no branch, before and after the rest were remembered", async () => {
  const w = engine({ [await issueKey(15)]: { ...forIssue(15, 'a1'), kind: 'mislaid' } })
  await expect(passFor(w.$ as never, onNoBranch, 'a1')).rejects.toThrow('no longer reads as one')
  w.store[await issueKey(15)] = forIssue(15, 'a1')
  expect(await passFor(w.$ as never, onNoBranch, 'a1')).toMatchObject({ key: await issueKey(15) })
  w.store[await issueKey(15)] = { ...forIssue(15, 'a1'), kind: 'mislaid' }
  await expect(passFor(w.$ as never, onNoBranch, 'a1')).rejects.toThrow('no longer reads as one')
})

type Claiming = Record<string, { step: string; at: number }>
const claiming = (w: TW): Claiming[] => w.stateSets.filter(s => s.key === 'claiming').map(s => s.value as Claiming)
const stillClaiming = (w: TW): Claiming => claiming(w).at(-1) ?? {}

test("#6165: a builder's claim keeps which agent it is for, its step and when it last moved, and nothing once it has ended, whatever it came to", KIT, async ($, on) => {
  const w = await app($, on)
  await dispatched($, w, 1)
  w.stateSets.length = 0
  expect((await claim($, 1)).deny).toBeUndefined()
  const moves = claiming(w).slice(0, -1)
  expect(moves.map(k => k.a1?.at)).toEqual(moves.map(() => w.clock.now()))
  expect(moves.map(k => k.a1?.step)).toEqual(['finding the checkout', 'reading its dispatch', 'reading the offer', 'keeping the pass', 'writing its line'])
  expect(stillClaiming(w)).toEqual({})
  w.stateSets.length = 0
  expect((await claim($, 2)).deny).toContain('No dispatch is recorded')
  expect(claiming(w).some(k => k.a2 !== undefined)).toBe(true)
  expect(stillClaiming(w)).toEqual({})
  w.stateSets.length = 0
  w.ctl.getFails = true
  expect((await claim($, 1)).deny).toContain('nothing was claimed')
  expect(claiming(w).some(k => k.a1 !== undefined)).toBe(true)
  expect(stillClaiming(w)).toEqual({})
})

test('#6165: claims under way at once each keep their own line, and one ending takes away only its own', KIT, async ($, on) => {
  const w = await app($, on)
  for (const n of [1, 2, 3]) await dispatched($, w, n)
  w.stateSets.length = 0
  await Promise.all([1, 2, 3].map(n => claim($, n)))
  const kept = claiming(w)
  expect(Math.max(...kept.map(k => Object.keys(k).length))).toBeGreaterThan(1)
  const endedByEachWrite = kept.map((k, i) => Object.keys(kept[i - 1] ?? {}).filter(agent => k[agent] === undefined).length)
  expect(endedByEachWrite.filter(n => n > 0)).toEqual([1, 1, 1])
  expect(stillClaiming(w)).toEqual({})
})

test('#6165: a claim whose progress cannot be kept or read is taken as any other', KIT, async ($, on) => {
  const w = await app($, on)
  await dispatched($, w, 1)
  w.ctl.stateUnkept = ['claiming']
  expect((await claim($, 1)).deny).toBeUndefined()
  w.ctl.stateUnread = ['claiming']
  expect((await claim($, 1)).deny).toBeUndefined()
  expect(w.debug.filter(l => l.includes('which claims are under way'))).not.toEqual([])
})
