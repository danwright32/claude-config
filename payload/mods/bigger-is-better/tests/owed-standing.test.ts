import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { OWED_SOURCE } from '../hooks/owed.ts'
import { NONE, TWO, withPath } from './fixtures.ts'
import { APP, KIT_SCOPE_LIVE, T0, ask, batched, end, night, offer, onBranch, said, start, treeWorld, type R, type T$, type TW } from './world.ts'

const RELEASE = 'mcp__bigger-is-better__release'
const RECOMMEND = 'mcp__bigger-is-better__recommend'
const FILE = `${APP}/src/report.ts`
const ON = '2026-12-01'
const WHY = 'The cache already hides the wait.'
const BUILT = [new Date(T0).toISOString()]
const standing = (...choices: string[]) => JSON.stringify({ choices: Object.fromEntries(choices.map(c => [c, { said: 'always take what you recommend', on: ON }])) })
const PLAIN = [
  ['bigger.removes', []],
  ['bigger.recurringCost', 'none'],
].reduce((o, [path, value]) => withPath(o, path as string, value), TWO as Record<string, unknown>)
const ALERT = { ...PLAIN, whatItIsFor: 'alert or automated message' }
const TOO = 'Build the bigger version too'
const STOP = 'Stop at what was built'
const DECIDED = 'Decided for you under your standing answer: '

type On = Parameters<typeof treeWorld>[1]
type Answer = { chose: string; recommended?: string; by?: string; on?: string }
const tool = async ($: T$, name: string, input: object, id = 't1') => (await $.tool.call({ tool: name, tool_use_id: id, ...input } as never)) as R
const recommend = async ($: T$, id: string, chose: string, reply?: string) => tool($, RECOMMEND, { question: id, why: WHY, recommend: chose, ...(reply !== undefined ? { reply } : {}) }, `rec-${id}`)
const kept = (w: TW, id = 't1') => w.store[`owed:${id}`] as { answer?: Answer; parts: { typed: unknown[] } }
const answers = (w: TW) => w.decisions().filter(l => l.kind === 'owed-answered')
const none = (w: TW) => w.events().filter(e => e.kind === 'owed-standing-none')
const decided = (w: TW) => w.logs.filter(l => l.startsWith(DECIDED))
const callIn = (r: R) => {
  const line = said(r)
    .replace('exactly this input: ', 'exactly this input:\n')
    .split('\n')
    .find(l => l.startsWith('{') && l.includes(`"${OWED_SOURCE}:`))
  if (line === undefined) throw new Error(`no call for a question in: ${said(r)}`)
  return JSON.parse(line) as { questions: { options: { label: string }[] }[]; metadata: { source: string } }
}

const back = async ($: T$, on: On, input: object, at: { commits?: string[]; file?: string; unreadable?: boolean } = {}) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('12-faster-report', [12])
  await start($, w)
  w.tctl.asleep = true
  expect((await offer($, input, 'o1')).deny).toBeUndefined()
  expect((await tool($, RELEASE, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  w.trees[APP] = onBranch('12-faster-report', [12], { commits: at.commits ?? BUILT })
  w.tctl.asleep = false
  w.tctl.standing = at.file ?? standing('versions')
  if (at.unreadable) w.tctl.revListOutOfTime = true
  await end($, w)
  return w
}
const asksHim = (w: TW, r: R, why: string) => {
  expect(r.deny).toBeUndefined()
  expect(callIn(r).metadata).toEqual({ source: `${OWED_SOURCE}:t1` })
  expect(said(r)).not.toContain('standing answer')
  expect(kept(w).answer).toBeUndefined()
  expect(answers(w)).toEqual([])
  expect(decided(w)).toEqual([])
  expect(none(w).map(e => [e.owed, e.why])).toEqual([['t1', why]])
}

test('#5958: back after a job was built as asked, stopping at what was built is taken under his standing answer where the session recommends it: no picker, his answer recorded as the standing answer and never as his, one line shown, and the session told to list it', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await back($, on, TWO)
  const r = await recommend($, 't1', 'keep')
  expect(r.deny).toBeUndefined()
  expect(said(r)).toContain(`Dan's standing answer of ${ON} chose ${STOP}, as you recommended, so he is not asked. So the bigger version is not built.`)
  expect(said(r)).toContain(`List it under "Decided for you" in your reply, with the answer not taken, ${TOO}. Recorded on t1.`)
  expect(said(r)).not.toContain('AskUserQuestion')
  expect(said(r)).not.toContain('Dan chose')
  expect(kept(w).answer).toMatchObject({ chose: 'keep', recommended: 'keep', by: 'standing', on: ON })
  expect(answers(w)).toMatchObject([{ owed: 't1', owedKind: 'released', chose: 'keep', label: `${STOP} (Recommended)`, recommended: 'keep', offer: 'o1', by: 'standing', standingSince: ON }])
  expect(decided(w)).toEqual([`${DECIDED}the bigger version of making the report page faster is not built. Say so for the other answer, ${TOO}. Question t1.`])
  expect(none(w)).toEqual([])
  expect(w.asked).toEqual([])
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
  expect((await end($, w)).block).toBeUndefined()
})

test('#5958: one whose bigger version adds a recurring cost is still asked where the session recommends building it, and his own answer is recorded as his', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await back($, on, TWO)
  const r = await recommend($, 't1', 'bigger')
  asksHim(w, r, 'conditions')
  w.ctl.answer = `${TOO} (Recommended)`
  const told = await ask($, callIn(r))
  expect(said(told)).toContain(`Dan chose ${TOO}:`)
  expect(kept(w).answer).toMatchObject({ chose: 'bigger', recommended: 'bigger' })
  expect(kept(w).answer?.by).toBeUndefined()
})

test('#5958: building the bigger version too is taken where that version can be undone, and the session is sent to make the offer for it', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await back($, on, PLAIN)
  const r = await recommend($, 't1', 'bigger')
  expect(said(r)).toContain(`Dan's standing answer of ${ON} chose ${TOO}, as you recommended, so he is not asked. So it is a new job`)
  expect(said(r)).toContain(`with the answer not taken, ${STOP}. Recorded on t1.`)
  expect(said(r)).not.toContain('AskUserQuestion')
  expect(kept(w).answer).toMatchObject({ chose: 'bigger', recommended: 'bigger', by: 'standing', on: ON })
  expect(decided(w)).toEqual([`${DECIDED}the bigger version of making the report page faster is taken up as a new job, with an offer of its own first. Say so for the other answer, ${STOP}. Question t1.`])
  expect(w.decisions().map(l => l.kind)).not.toContain('picked')
  expect(w.asked).toEqual([])
})

for (const [what, input, chose] of [
  ['its bigger version takes away something the version asked for keeps', withPath(PLAIN, 'bigger.removes', ['the live query path']), 'bigger'],
  ['its bigger version deletes a file', withPath(PLAIN, 'bigger.removesPaths', ['src/old.ts']), 'bigger'],
  ['its bigger version touches a safety control', withPath(PLAIN, 'bigger.safetyControls', 'the sign in check'), 'bigger'],
  ['its bigger version says it is not reversible', withPath(PLAIN, 'bigger.risk', 'The change is not reversible.'), 'bigger'],
  ['the job is a visual design', withPath(PLAIN, 'kindOfWork', 'visual design'), 'keep'],
  ['the job is an alert sent anywhere but our own Slack', { ...ALERT, sentTo: 'anywhere else' }, 'keep'],
  ['the job is an alert, whose place the store does not keep', { ...ALERT, sentTo: 'our own Slack' }, 'keep'],
  ['the version asked for, which stopping keeps, costs something new each month', withPath(PLAIN, 'asked.recurringCost', 'a paid plan'), 'keep'],
] as const)
  test(`#5958: Dan is still asked where ${what}`, KIT_SCOPE_LIVE, async ($, on) => {
    const w = await back($, on, input)
    asksHim(w, await recommend($, 't1', chose), 'conditions')
  })

test('#5958: with no standing answer for versions on file he is asked, though one for results is there', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await back($, on, TWO, { file: standing('results') })
  asksHim(w, await recommend($, 't1', 'keep'), 'no-standing-answer')
})

test('#5958: a job with no bigger version is left as built under his standing answer, and looking for one is still asked', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await back($, on, NONE)
  const r = await recommend($, 't1', 'keep')
  expect(said(r)).toContain(`Dan's standing answer of ${ON} chose Leave it as built, as you recommended, so he is not asked. So no bigger version is looked for.`)
  expect(kept(w).answer).toMatchObject({ chose: 'keep', by: 'standing', on: ON })
  expect(decided(w)).toEqual([`${DECIDED}no bigger version of the job on 12-faster-report in app is looked for. Say so for the other answer, Look for a bigger version. Question t1.`])
  expect(w.asked).toEqual([])
})

test('#5958: looking for a bigger version stands for no version of the offer, so it is asked', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await back($, on, NONE)
  asksHim(w, await recommend($, 't1', 'look-again'), 'answer')
})

test('#5958: a job nothing was built for is still asked, since its answer is his pick on the offer', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await back($, on, PLAIN, { commits: [] })
  asksHim(w, await recommend($, 't1', 'asked'), 'answer')
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
})

test('#5958: a job the guard could not tell was built is still asked, whichever answer is recommended', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await back($, on, PLAIN, { unreadable: true })
  const r = await recommend($, 't1', 'keep')
  expect(said(r)).toContain('The guard could not tell whether it was built.')
  asksHim(w, r, 'built-unknown')
})

for (const [what, change, why] of [
  ['is gone from the store', (w: TW) => delete w.store['offer:o1'], 'offer-unread'],
  ['holds a pick of his', (w: TW) => (w.store['offer:o1'] = { ...(w.store['offer:o1'] as object), state: 'picked', picked: { picked: 'bigger', recommended: 'bigger', at: BUILT[0], session: 's1' } }), 'offer-answered'],
  ['was sent again as another job', (w: TW) => (w.store['offer:o1'] = withPath(w.store['offer:o1'] as Record<string, unknown>, 'offer.bigger.what', 'Rebuild the report from the ground up.')), 'offer-changed'],
] as const)
  test(`#5958: he is asked where the offer the job was released from ${what}`, KIT_SCOPE_LIVE, async ($, on) => {
    const w = await back($, on, PLAIN)
    change(w)
    const first = await recommend($, 't1', 'keep')
    asksHim(w, first.deny?.includes('was worded again just now') ? await recommend($, 't1', 'keep') : first, why)
  })

test('#5958: where the store cannot keep what his standing answer chose he is asked, and the failure is kept and said', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  w.tctl.standing = standing('versions')
  w.ctl.setFails = true
  const r = await batched($, { bigger: [], why: WHY })
  w.ctl.setFails = false
  expect(r.deny).toBeUndefined()
  expect(callIn(r).questions[0]?.options).toHaveLength(3)
  for (const id of ['t1', 't2']) expect(kept(w, id).answer).toBeUndefined()
  expect(decided(w)).toEqual([])
  expect(answers(w)).toEqual([])
  expect(said(r)).not.toContain('so he is not asked')
  expect(JSON.stringify(w.errors())).toContain("record what Dan's standing answer chose on t1")
})

test('#5958: a question Dan typed at is his to answer, with his standing answer on file by the time the session replies', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await back($, on, TWO, { file: standing() })
  const first = await recommend($, 't1', 'keep')
  w.ctl.answer = 'which page is this about'
  await ask($, callIn(first))
  expect(kept(w).parts.typed).toHaveLength(1)
  w.tctl.standing = standing('versions')
  const r = await recommend($, 't1', 'keep', 'The report page under Reports.')
  expect(callIn(r).metadata).toEqual({ source: `${OWED_SOURCE}:t1` })
  expect(kept(w).answer).toBeUndefined()
  expect(decided(w)).toEqual([])
  expect(none(w).map(e => e.why)).toEqual(['no-standing-answer', 'typed'])
})

test('#5958: an answer of his own on the question is never written over by his standing answer', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await back($, on, TWO, { file: standing() })
  const first = await recommend($, 't1', 'keep')
  w.ctl.answer = TOO
  await ask($, callIn(first))
  w.tctl.standing = standing('versions')
  const r = await recommend($, 't1', 'keep')
  expect(r.deny).toBeDefined()
  expect(kept(w).answer).toMatchObject({ chose: 'bigger', recommended: 'keep' })
  expect(kept(w).answer?.by).toBeUndefined()
  expect(decided(w)).toEqual([])
})

test('#5958: the batch tool settles every row his standing answer takes and asks nothing where none is left', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 3)
  w.tctl.standing = standing('versions')
  const r = await batched($, { bigger: [], why: WHY })
  expect(r.deny).toBeUndefined()
  expect(said(r)).toContain(`Dan's standing answer of ${ON} chose for 3 questions, as you recommended, so he is not asked them.`)
  expect(said(r)).toContain(`t1: ${STOP}, so the bigger version is not built.`)
  expect(said(r)).toContain('List each under "Decided for you" in your reply, with the answer not taken.')
  expect(said(r)).not.toContain('AskUserQuestion')
  for (const id of ['t1', 't2', 't3']) expect(kept(w, id).answer).toMatchObject({ chose: 'keep', recommended: 'keep', by: 'standing', on: ON })
  expect(answers(w).map(l => [l.owed, l.chose, l.by])).toEqual([
    ['t1', 'keep', 'standing'],
    ['t2', 'keep', 'standing'],
    ['t3', 'keep', 'standing'],
  ])
  expect(decided(w)).toEqual([
    `${DECIDED}the bigger version of making the report page faster is not built. Say so for the other answer, ${TOO}. Question t1.`,
    `${DECIDED}the bigger version of making report 2 faster is not built. Say so for the other answer, ${TOO}. Question t2.`,
    `${DECIDED}the bigger version of making report 3 faster is not built. Say so for the other answer, ${TOO}. Question t3.`,
  ])
  expect(w.asked).toEqual([])
  expect((await end($, w)).block).toBeUndefined()
})

test('#5958: in a batch each row is judged by itself: the row whose bigger version costs something is asked alone, and the rows settled leave it', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 3)
  w.tctl.standing = standing('versions')
  const r = await batched($, { bigger: ['t2'], why: WHY })
  expect(r.deny).toBeUndefined()
  expect(said(r)).toContain(`Dan's standing answer of ${ON} chose for 2 questions, as you recommended, so he is not asked them.`)
  expect(kept(w, 't1').answer).toMatchObject({ chose: 'keep', by: 'standing' })
  expect(kept(w, 't3').answer).toMatchObject({ chose: 'keep', by: 'standing' })
  expect(kept(w, 't2').answer).toBeUndefined()
  expect(none(w).map(e => [e.owed, e.why])).toEqual([['t2', 'conditions']])
  const call = callIn(r)
  expect(call.questions[0]?.options.map(o => o.label)).toEqual(['Making report 2 faster (Recommended)', 'None: keep it as built'])
  w.ctl.answer = 'Making report 2 faster (Recommended)'
  expect((await ask($, call)).deny).toBeUndefined()
  expect(kept(w, 't2').answer).toMatchObject({ chose: 'bigger', recommended: 'bigger' })
  expect(kept(w, 't2').answer?.by).toBeUndefined()
})

test('#5958: rows Dan chose to tick himself are his, and his standing answer settles none of them', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 3)
  w.tctl.standing = standing('versions')
  const r = await batched($, { bigger: [], why: WHY, choose: true })
  expect(r.deny).toBeUndefined()
  expect(callIn(r).questions[0]?.options).toHaveLength(4)
  for (const id of ['t1', 't2', 't3']) expect(kept(w, id).answer).toBeUndefined()
  expect(decided(w)).toEqual([])
})
