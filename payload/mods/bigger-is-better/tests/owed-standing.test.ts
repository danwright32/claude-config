import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { BATCH_DESCRIPTION, OWED_SOURCE, RECOMMEND_DESCRIPTION, readOwed } from '../hooks/owed.ts'
import { reviewLines, tally } from '../hooks/review.ts'
import { NONE, TWO, withPath } from './fixtures.ts'
import { APP, KIT_SCOPE_LIVE, T0, ask, batchInFormat1, batched, end, night, offer, onBranch, said, start, treeWorld, type R, type T$, type TW } from './world.ts'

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
const batchedBefore = (w: TW) => none(w).filter(e => e.why === 'batched').map(e => e.owed)
const decided = (w: TW) => w.logs.filter(l => l.startsWith(DECIDED))
const callIn = (r: R) => {
  const line = said(r)
    .replace('exactly this input: ', 'exactly this input:\n')
    .split('\n')
    .find(l => l.startsWith('{') && l.includes(`"${OWED_SOURCE}:`))
  if (line === undefined) throw new Error(`no call for a question in: ${said(r)}`)
  return JSON.parse(line) as { questions: { options: { label: string }[] }[]; metadata: { source: string } }
}

const back = async ($: T$, on: On, input: object, at: { commits?: string[]; status?: string; merges?: unknown[] | string; file?: string; unreadable?: boolean } = {}) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('12-faster-report', [12])
  await start($, w)
  w.tctl.asleep = true
  expect((await offer($, input, 'o1')).deny).toBeUndefined()
  expect((await tool($, RELEASE, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  w.trees[APP] = onBranch('12-faster-report', [12], { commits: at.commits ?? BUILT, ...(at.status === undefined ? {} : { status: at.status }) })
  if (at.merges !== undefined) w.tctl.lists['12-faster-report'] = at.merges as never
  w.tctl.asleep = false
  w.tctl.standing = at.file ?? standing('versions')
  if (at.unreadable) w.tctl.revListOutOfTime = true
  await end($, w)
  return w
}
const offeredAs = (w: TW, change: (line: Record<string, unknown>) => Record<string, unknown> | undefined) => {
  const file = `${w.dir}/decisions.jsonl`
  w.appended[file] = (w.appended[file] ?? '')
    .split('\n')
    .filter(Boolean)
    .map(l => JSON.parse(l) as Record<string, unknown>)
    .map(l => (l.kind === 'offered' ? change(l) : l))
    .filter(l => l !== undefined)
    .map(l => `${JSON.stringify(l)}\n`)
    .join('')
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
  ['the job is no alert and still says it sends a message anywhere but our own Slack, with stopping recommended', { ...PLAIN, whatItIsFor: 'background job', sentTo: 'anywhere else' }, 'keep'],
  ['the job is no alert and still says it sends a message anywhere but our own Slack, with the bigger version recommended', { ...PLAIN, whatItIsFor: 'background job', sentTo: 'anywhere else' }, 'bigger'],
  ['the version asked for, which stopping keeps, costs something new each month', withPath(PLAIN, 'asked.recurringCost', 'a paid plan'), 'keep'],
] as const)
  test(`#5958: Dan is still asked where ${what}`, KIT_SCOPE_LIVE, async ($, on) => {
    const w = await back($, on, input)
    asksHim(w, await recommend($, 't1', chose), 'conditions')
  })

test('#5972: an alert job whose messages go only to our own Slack is settled like any other, where its offered line says so', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await back($, on, { ...ALERT, sentTo: 'our own Slack' })
  const r = await recommend($, 't1', 'keep')
  expect(said(r)).toContain(`Dan's standing answer of ${ON} chose ${STOP}, as you recommended, so he is not asked.`)
  expect(kept(w).answer).toMatchObject({ chose: 'keep', by: 'standing', on: ON })
  expect(decided(w)).toHaveLength(1)
  expect(none(w)).toEqual([])
  expect(w.asked).toEqual([])
})

test('#5958: an alert whose offered line does not say where its messages go is still asked, as the lines written before the field was are', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await back($, on, { ...ALERT, sentTo: 'our own Slack' })
  offeredAs(w, ({ sentTo: _sentTo, ...line }) => line)
  expect(w.decisions().find(l => l.kind === 'offered')).not.toHaveProperty('sentTo')
  asksHim(w, await recommend($, 't1', 'keep'), 'conditions')
})

const CHECKS = 'About 3 min of check time per gate run'
const costing = (cost: string, kind: string, version = 'bigger') => withPath(withPath(PLAIN, `${version}.recurringCost`, cost), `${version}.recurringCostKind`, kind)

for (const [chose, version, label] of [
  ['bigger', 'bigger', TOO],
  ['keep', 'asked', STOP],
] as const)
  test(`#6071: the answer that stands for the ${version} version is taken where the only recurring cost of that version is machine time already paid for`, KIT_SCOPE_LIVE, async ($, on) => {
    const w = await back($, on, costing(CHECKS, 'machine time', version))
    expect(w.decisions().find(l => l.kind === 'offered')).toMatchObject({ costKinds: { [version]: 'machine time' } })
    const r = await recommend($, 't1', chose)
    expect(said(r)).toContain(`Dan's standing answer of ${ON} chose ${label}, as you recommended, so he is not asked.`)
    expect(kept(w).answer).toMatchObject({ chose, by: 'standing', on: ON })
    expect(none(w)).toEqual([])
    expect(w.asked).toEqual([])
  })

for (const [chose, version] of [
  ['bigger', 'bigger'],
  ['keep', 'asked'],
] as const)
  test(`#6071: the weekly review counts an answer settled after a sleep for the ${version} version whose recurring cost is machine time`, KIT_SCOPE_LIVE, async ($, on) => {
    const w = await back($, on, costing(CHECKS, 'machine time', version))
    await recommend($, 't1', chose)
    const t = tally({ decisions: { state: 'read', texts: [`${w.decisions().map(l => JSON.stringify(l)).join('\n')}\n`] }, events: { state: 'missing' }, errors: { state: 'missing' } }, { pairings: [] }, { now: T0 + 60 * 60 * 1000 })
    expect(t.standing).toMatchObject({ afterSleep: 1, afterSleepMachineTime: 1 })
    expect(reviewLines(t).join('\n')).toContain('Questions after a sleep, on whether to build the bigger version too, decided by his standing answer: 1, 1 of them for a version whose recurring cost is machine time.')
  })

test('#6071: an answer settled after a sleep for the version that costs nothing is not counted as machine time, whatever the other version costs', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await back($, on, costing(CHECKS, 'machine time', 'asked'))
  await recommend($, 't1', 'bigger')
  const t = tally({ decisions: { state: 'read', texts: [`${w.decisions().map(l => JSON.stringify(l)).join('\n')}\n`] }, events: { state: 'missing' }, errors: { state: 'missing' } }, { pairings: [] }, { now: T0 + 60 * 60 * 1000 })
  expect(t.standing).toMatchObject({ afterSleep: 1, afterSleepMachineTime: 0 })
  expect(reviewLines(t).join('\n')).toContain('decided by his standing answer: 1.')
})

const JOB = 'the bigger version of making the report page faster'

for (const [chose, version, other, outcome, costs, whose] of [
  ['bigger', 'bigger', STOP, 'is taken up as a new job, with an offer of its own first', 'Its recurring cost', 'the bigger version'],
  ['keep', 'asked', TOO, 'is not built', 'The recurring cost of the version built', 'the version built'],
] as const)
  test(`#6071: Dan is shown the machine time the ${version} version costs where the answer that stands for it is taken for him after a sleep, in the words of the offer, and the session is told to list it`, KIT_SCOPE_LIVE, async ($, on) => {
    const w = await back($, on, costing(`${CHECKS}.`, 'machine time', version))
    const r = await recommend($, 't1', chose)
    expect(decided(w)).toEqual([`${DECIDED}${JOB} ${outcome}. ${costs} is machine time already paid for: ${CHECKS}. Say so for the other answer, ${other}. Question t1.`])
    expect(said(r)).toContain(`List it under "Decided for you" in your reply, with the answer not taken, ${other}, and the machine time ${whose} costs, ${CHECKS}. Recorded on t1.`)
  })

for (const [chose, version, other, outcome] of [
  ['bigger', 'asked', STOP, 'is taken up as a new job, with an offer of its own first'],
  ['keep', 'bigger', TOO, 'is not built'],
] as const)
  test(`#6071: a question after a sleep names no machine time where it is the ${version} version that costs it and the other that is taken`, KIT_SCOPE_LIVE, async ($, on) => {
    const w = await back($, on, costing(CHECKS, 'machine time', version))
    const r = await recommend($, 't1', chose)
    expect(decided(w)).toEqual([`${DECIDED}${JOB} ${outcome}. Say so for the other answer, ${other}. Question t1.`])
    expect(said(r)).toContain(`List it under "Decided for you" in your reply, with the answer not taken, ${other}. Recorded on t1.`)
    expect(`${said(r)} ${w.logs.join(' ')}`).not.toContain(CHECKS)
  })

test('#6071: a batch row settled for a version whose recurring cost is machine time names that cost, in the line Dan is shown and in the row the session lists, and a row that costs nothing names none', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  const made = w.store['offer:o2'] as { offer: Record<string, unknown> }
  w.store['offer:o2'] = { ...made, offer: withPath(made.offer, 'asked.recurringCost', CHECKS) }
  offeredAs(w, line => (line.offer === 'o2' ? { ...line, costKinds: { ...(line.costKinds as object), asked: 'machine time' } } : line))
  w.tctl.standing = standing('versions')
  const r = await batched($, { bigger: [], why: WHY })
  expect(r.deny).toBeUndefined()
  expect(said(r)).toContain(`t1: ${STOP}, with the answer not taken, ${TOO}, so the bigger version is not built.`)
  expect(said(r)).toContain(`t2: ${STOP}, with the answer not taken, ${TOO}, and the machine time the version built costs, ${CHECKS}, so the bigger version is not built.`)
  expect(said(r)).toContain('List each under "Decided for you" in your reply, with its answer not taken and the machine time its row names.')
  expect(decided(w)).toEqual([
    `${DECIDED}${JOB} is not built. Say so for the other answer, ${TOO}. Question t1.`,
    `${DECIDED}the bigger version of making report 2 faster is not built. The recurring cost of the version built is machine time already paid for: ${CHECKS}. Say so for the other answer, ${TOO}. Question t2.`,
  ])
  expect(w.asked).toEqual([])
})

for (const [what, input, chose] of [
  ['the cost of its bigger version is new spending', costing('A few more minutes of checks billed by the minute', 'new spending'), 'bigger'],
  ['the cost of its bigger version is upkeep a person must do', costing('A list somebody must keep current', 'upkeep'), 'bigger'],
  ['the cost of the version asked for, which stopping keeps, is new spending', costing('A few more minutes of checks billed by the minute', 'new spending', 'asked'), 'keep'],
] as const)
  test(`#6071: Dan is still asked where ${what}`, KIT_SCOPE_LIVE, async ($, on) => {
    const w = await back($, on, input)
    asksHim(w, await recommend($, 't1', chose), 'conditions')
  })

for (const cost of [
  'About 3 min of checks, about $2 a month',
  'One more scheduled job to monitor',
  'About 4 min of CI per push on the 8 core runner',
  'One more approval gate per release',
  'About 20 minutes per planning session',
  'One more hourly check, no charge until it is live',
])
  test(`#6071: Dan is still asked where an offer already on record says machine time for a cost that does not read as machine time: ${cost}`, KIT_SCOPE_LIVE, async ($, on) => {
    const w = await back($, on, costing(cost, 'new spending'))
    offeredAs(w, line => ({ ...line, costKinds: { asked: 'none', bigger: 'machine time' } }))
    expect(w.decisions().find(l => l.kind === 'offered')).toMatchObject({ costKinds: { bigger: 'machine time' } })
    asksHim(w, await recommend($, 't1', 'bigger'), 'conditions')
  })

test('#6071: an offer whose offered line says no kind for a cost, as the lines written before the field was do, is still asked about', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await back($, on, costing(CHECKS, 'machine time'))
  offeredAs(w, ({ costKinds: _costKinds, ...line }) => line)
  expect(w.decisions().find(l => l.kind === 'offered')).not.toHaveProperty('costKinds')
  asksHim(w, await recommend($, 't1', 'bigger'), 'conditions')
})

test('#6071: an offer whose offered line says no kind and whose cost is none is settled as it was before costs had kinds', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await back($, on, PLAIN)
  offeredAs(w, ({ costKinds: _costKinds, ...line }) => line)
  const r = await recommend($, 't1', 'bigger')
  expect(said(r)).toContain(`Dan's standing answer of ${ON} chose ${TOO}, as you recommended, so he is not asked.`)
  expect(kept(w).answer).toMatchObject({ chose: 'bigger', by: 'standing', on: ON })
  expect(none(w)).toEqual([])
})

for (const [what, costKinds] of [
  ['a kind outside the list', { asked: 'none', bigger: 'free' }],
  ['a kind for a version no offer has', { asked: 'none', bigger: 'machine time', other: 'none' }],
  ['its kinds as something other than a kind for each version', 'machine time'],
] as const)
  test(`#6071: he is asked where the offered line says ${what}`, KIT_SCOPE_LIVE, async ($, on) => {
    const w = await back($, on, costing(CHECKS, 'machine time'))
    offeredAs(w, line => ({ ...line, costKinds }))
    asksHim(w, await recommend($, 't1', 'bigger'), 'offered-line-unread')
  })

test('#5958: an offer sent with replaces is always asked at the offer tool, so the question of its job is his too', KIT_SCOPE_LIVE, async ($, on) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('12-faster-report', [12])
  await start($, w)
  w.tctl.standing = standing('versions')
  expect(said(await offer($, PLAIN, 'o1'))).toContain('send the whole offer again with replaces set to o1')
  w.tctl.asleep = true
  const again = await offer($, { ...PLAIN, replaces: 'o1' }, 'o2')
  expect(again.deny).toBeUndefined()
  expect(w.store['offer:o2']).toMatchObject({ state: 'pending' })
  expect(w.decisions().findLast(l => l.kind === 'offered')).toMatchObject({ offer: 'o2', replaces: 'o1' })
  expect((await tool($, RELEASE, { offer: 'o2', path: FILE })).deny).toBeUndefined()
  w.trees[APP] = onBranch('12-faster-report', [12], { commits: BUILT })
  w.tctl.asleep = false
  await end($, w)
  const r = await recommend($, 't1', 'keep')
  expect(callIn(r).metadata).toEqual({ source: `${OWED_SOURCE}:t1` })
  expect(said(r)).not.toContain('standing answer')
  expect(kept(w).answer).toBeUndefined()
  expect(answers(w)).toEqual([])
  expect(decided(w).filter(l => l.includes('Question t1'))).toEqual([])
  expect(none(w).map(e => [e.owed, e.why])).toEqual([['t1', 'offer-replaces']])
})

test('#5958: an offer whose offered line shows a pick it took the place of is asked, though the line names no replaces', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await back($, on, PLAIN)
  offeredAs(w, l => ({ ...l, replaced: [{ what: 'pick', offer: 'o0' }] }))
  asksHim(w, await recommend($, 't1', 'keep'), 'offer-replaces')
})

test('#5958: he is asked where the decision log holds no offered line for the offer', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await back($, on, PLAIN)
  offeredAs(w, () => undefined)
  asksHim(w, await recommend($, 't1', 'keep'), 'offered-line-missing')
})

test('#5958: he is asked where the offered line says its messages go somewhere outside the list', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await back($, on, PLAIN)
  offeredAs(w, l => ({ ...l, sentTo: 'a customer' }))
  asksHim(w, await recommend($, 't1', 'keep'), 'offered-line-unread')
})

test('#5958: he is asked, and the failure is kept, where the decision log cannot be searched', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await back($, on, PLAIN)
  w.ctl.offerLinesFail = 'Permission denied'
  const r = await recommend($, 't1', 'keep')
  expect(callIn(r).metadata).toEqual({ source: `${OWED_SOURCE}:t1` })
  expect(kept(w).answer).toBeUndefined()
  expect(decided(w)).toEqual([])
  expect(JSON.stringify(w.errors())).toContain("read whether Dan's standing answer takes the answer recommended on t1")
  expect(JSON.stringify(w.errors())).toContain('decisions.jsonl could not be searched: Permission denied')
})

test('#5958: the weekly review counts a question after a sleep his standing answer decided apart from a question on a result', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await back($, on, TWO)
  await recommend($, 't1', 'keep')
  const t = tally({ decisions: { state: 'read', texts: [`${w.decisions().map(l => JSON.stringify(l)).join('\n')}\n`] }, events: { state: 'missing' }, errors: { state: 'missing' } }, { pairings: [] }, { now: T0 + 60 * 60 * 1000 })
  expect(t.standing).toMatchObject({ results: 0, afterSleep: 1 })
  const out = reviewLines(t).join('\n')
  expect(out).toContain('Questions after a sleep, on whether to build the bigger version too, decided by his standing answer: 1.')
  expect(out).not.toContain('Questions on a result decided by his standing answer')
})

test('#5958: the two tools say what they do under his standing answer', () => {
  expect(BATCH_DESCRIPTION).not.toContain('from his choice in the dialog alone')
  expect(BATCH_DESCRIPTION).toContain('his standing answer')
  expect(BATCH_DESCRIPTION).toContain('no input')
  expect(RECOMMEND_DESCRIPTION).toContain('his standing answer')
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

test('#5792, #5958: a job the guard could not tell was merged is still asked under his standing answer', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await back($, on, PLAIN, { merges: 'HTTP 502' })
  const r = await recommend($, 't1', 'keep')
  expect(said(r)).toContain('The guard could not tell whether it was merged.')
  asksHim(w, r, 'merge-unknown')
})

for (const [how, at, label] of [
  ['merged', { merges: [{ number: 31, mergedAt: BUILT[0] }] }, STOP],
  ['only started', { commits: [], status: ' M src/report.ts' }, 'Stop at what you asked for'],
] as const)
  test(`#5792, #5958: a job that is ${how} is settled under his standing answer, with the answer its own question offers`, KIT_SCOPE_LIVE, async ($, on) => {
    const w = await back($, on, PLAIN, { ...at, commits: 'commits' in at ? [] : BUILT, merges: 'merges' in at ? [...at.merges] : undefined })
    expect(said(await recommend($, 't1', 'keep'))).toContain(`Dan's standing answer of ${ON} chose ${label}, as you recommended, so he is not asked.`)
    expect(kept(w).answer).toMatchObject({ chose: 'keep', by: 'standing', on: ON })
    expect(none(w)).toEqual([])
  })

const onOwnBranch = (w: TW, k: number, commits: string[]) => {
  const branch = `night-${k}`
  w.store[`owed:t${k}`] = { ...(w.store[`owed:t${k}`] as object), subject: `${APP}@${branch}`, main: APP, branch }
  w.trees[`${APP}/.claude/worktrees/${branch}`] = onBranch(branch, [], { commits })
  return branch
}

test('#5841, #5958: a job nothing was built for is handed over by itself, and never settled, where his standing answer takes every row of the batch', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 3)
  onOwnBranch(w, 3, [])
  w.tctl.standing = standing('versions')
  const r = await batched($, { bigger: [], why: WHY })
  expect(said(r)).toContain(`Dan's standing answer of ${ON} chose for 2 questions, as you recommended, so he is not asked them.`)
  expect(said(r)).toContain('No keep or build bigger question is left to ask.')
  expect(said(r)).toContain('t3 is not in this batch')
  expect(said(r)).toContain('No version of making report 3 faster was built: build which?')
  expect(answers(w).map(l => [l.owed, l.by])).toEqual([
    ['t1', 'standing'],
    ['t2', 'standing'],
  ])
  expect(kept(w, 't3').answer).toBeUndefined()
})

test('#5792, #5958: in a batch his standing answer settles the jobs the guard read, and he is asked the one it could not', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  w.tctl.lists[onOwnBranch(w, 2, BUILT)] = 'HTTP 502'
  w.tctl.standing = standing('versions')
  const r = await batched($, { bigger: [], why: WHY })
  expect(callIn(r).questions[0]?.options.map(o => o.label)).toEqual(['None: leave it as it stands (Recommended)', 'Making report 2 faster'])
  expect(answers(w).map(l => [l.owed, l.by])).toEqual([['t1', 'standing']])
  expect(none(w).map(e => [e.owed, e.why])).toEqual([['t2', 'merge-unknown']])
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
  expect(said(r)).toContain(`t1: ${STOP}, with the answer not taken, ${TOO}, so the bigger version is not built.`)
  expect(said(r)).toContain(`t3: ${STOP}, with the answer not taken, ${TOO}, so the bigger version is not built.`)
  expect(said(r)).toContain('List each under "Decided for you" in your reply, with its answer not taken.')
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
  expect(call.questions[0]?.options.map(o => o.label)).toEqual(['Making report 2 faster (Recommended)', 'None: leave it as it stands'])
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

test('#5958: a batch reads the decision log once for all its rows, however many there are', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 8)
  w.tctl.standing = standing('versions')
  const r = await batched($, { bigger: [], why: WHY })
  expect(said(r)).toContain('chose for 8 questions')
  expect(w.offersSought).toEqual([['o1', 'o2', 'o3', 'o4', 'o5', 'o6', 'o7', 'o8']])
})

test('#5958: a batch refused for its why after it settled rows names the rows it settled', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 3)
  w.tctl.standing = standing('versions')
  const r = await batched($, { bigger: ['t2'], why: 'The cache\u200b already hides the wait.' })
  expect(r.deny).toContain('would not reach Dan as written')
  expect(r.deny).toContain(`Dan's standing answer of ${ON} chose for 2 questions, as you recommended, so he is not asked them.`)
  expect(r.deny).toContain(`t1: ${STOP}, with the answer not taken, ${TOO}, so the bigger version is not built.`)
  expect(r.deny).toContain(`t3: ${STOP}, with the answer not taken, ${TOO}, so the bigger version is not built.`)
  expect(r.deny).toContain('List each under "Decided for you" in your reply, with its answer not taken.')
  expect(r.deny).toContain('Of the 1 question left, none was asked.')
  expect(r.deny).not.toContain('Nothing was asked.')
  expect(kept(w, 't1').answer).toMatchObject({ chose: 'keep', by: 'standing' })
  expect(kept(w, 't2').answer).toBeUndefined()
})

test('#5958: a batch that fails after it settled rows says which rows his standing answer settled', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 3)
  w.tctl.standing = standing('versions')
  w.ctl.stateFails = true
  const r = await batched($, { bigger: ['t2'], why: WHY })
  expect(r.deny).toContain('word the keep or build bigger questions as one')
  expect(r.deny).toContain('what his standing answer chose on t1 and t3 stands')
  expect(kept(w, 't3').answer).toMatchObject({ chose: 'keep', by: 'standing' })
})

test('#5958: rows he was shown in a batch and left unanswered are his, and a later batch call settles none of them', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 3)
  const first = callIn(await batched($, { bigger: [], why: WHY }))
  w.ctl.answer = undefined
  await ask($, first)
  for (const id of ['t1', 't2', 't3']) expect(kept(w, id).answer).toBeUndefined()
  w.tctl.standing = standing('versions')
  const r = await batched($, { bigger: [], why: WHY }, 'b2')
  expect(r.deny).toBeUndefined()
  expect(said(r)).toContain('worded 3 questions as one')
  expect(said(r)).not.toContain('standing answer')
  expect(callIn(r).questions).toHaveLength(1)
  for (const id of ['t1', 't2', 't3']) expect(kept(w, id).answer).toBeUndefined()
  expect(decided(w)).toEqual([])
  expect(batchedBefore(w)).toEqual(['t1', 't2', 't3'])
  expect(w.offersSought).toEqual([])
})

test('#5958: a row he was shown in a batch and left unanswered is still his where the session then recommends on it alone', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  const first = callIn(await batched($, { bigger: [], why: WHY }))
  w.ctl.answer = undefined
  await ask($, first)
  w.tctl.standing = standing('versions')
  const r = await recommend($, 't1', 'keep')
  expect(callIn(r).metadata).toEqual({ source: `${OWED_SOURCE}:t1` })
  expect(said(r)).not.toContain('standing answer')
  expect(kept(w).answer).toBeUndefined()
  expect(decided(w)).toEqual([])
  expect(batchedBefore(w)).toEqual(['t1'])
})


test('#5958: rows he chose to tick himself that wait past the first three are his too, and a later batch call without choose settles none of them', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 5)
  w.tctl.standing = standing('versions')
  const state: { kept?: unknown } = {}
  w.ctl.stateWritten = { key: 'owedBatch', change: v => (state.kept = v) }
  const first = await batched($, { bigger: [], why: WHY, choose: true })
  expect(first.deny).toBeUndefined()
  expect(state.kept).toMatchObject({ rows: [{ id: 't1' }, { id: 't2' }, { id: 't3' }], left: { ids: ['t4', 't5'] } })
  const r = await batched($, { bigger: [], why: WHY }, 'b2')
  expect(r.deny).toBeUndefined()
  expect(said(r)).toContain('worded 5 questions as one')
  expect(said(r)).not.toContain('standing answer')
  for (const id of ['t1', 't2', 't3', 't4', 't5']) expect(kept(w, id).answer).toBeUndefined()
  expect(decided(w)).toEqual([])
  expect(batchedBefore(w)).toEqual(['t1', 't2', 't3', 't4', 't5'])
})

test('#5958: the rows of a batch kept in the format before are his too, and a later batch call settles none of them', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 5)
  w.tctl.standing = standing('versions')
  const asked = `3 jobs built as you asked while you were gone, with 2 more to choose after these. Tick each bigger version to build next. One left unticked is kept as built.\n\nRecommended: tick None, and keep each as built. ${WHY}`
  w.ctl.stateWritten = { key: 'owedBatch', change: v => batchInFormat1(v, asked) }
  expect((await batched($, { bigger: [], why: WHY, choose: true })).deny).toBeUndefined()
  const r = await batched($, { bigger: [], why: WHY }, 'b2')
  expect(said(r)).toContain('worded 5 questions as one')
  expect(decided(w)).toEqual([])
  expect(batchedBefore(w)).toEqual(['t1', 't2', 't3', 't4', 't5'])
})

const BATCH_STATE = ['owedBatch', 'owedBatchEnded']
const row = (w: TW, id: string) => w.store[`owed:${id}`] as { askedInBatch?: { batch: string; typed?: true }; parts: { lastAsked?: unknown; recommend?: unknown } }
const askedBefore = (w: TW, why: string) => none(w).filter(e => e.why === why).map(e => e.owed)

test('#5958: a question he was asked by itself and left unanswered stays his, so a later batch call settles the other row and asks him that one', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  const first = await recommend($, 't1', 'keep')
  w.ctl.answer = undefined
  await ask($, callIn(first))
  expect(row(w, 't1').parts.lastAsked).toBeDefined()
  expect(kept(w, 't1').parts.typed).toEqual([])
  w.tctl.standing = standing('versions')
  const r = await batched($, { bigger: [], why: WHY })
  expect(r.deny).toBeUndefined()
  expect(said(r)).toContain(`Dan's standing answer of ${ON} chose for 1 question, as you recommended, so he is not asked it.`)
  expect(said(r)).toContain('worded 1 question as one')
  expect(kept(w, 't1').answer).toBeUndefined()
  expect(kept(w, 't2').answer).toMatchObject({ chose: 'keep', by: 'standing' })
  expect(decided(w)).toHaveLength(1)
  expect(askedBefore(w, 'asked')).toEqual(['t1'])
})

test('#5958: a question he was shown by itself stays his where the session then recommends on it alone', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await back($, on, TWO, { file: standing() })
  const first = await recommend($, 't1', 'keep')
  w.ctl.answer = undefined
  await ask($, callIn(first))
  const shown = row(w, 't1')
  const { recommend: _given, ...parts } = shown.parts
  w.store['owed:t1'] = { ...shown, parts }
  w.tctl.standing = standing('versions')
  const r = await recommend($, 't1', 'keep')
  expect(r.deny).toBeUndefined()
  expect(callIn(r).metadata).toEqual({ source: `${OWED_SOURCE}:t1` })
  expect(said(r)).not.toContain('standing answer')
  expect(kept(w).answer).toBeUndefined()
  expect(decided(w)).toEqual([])
  expect(askedBefore(w, 'asked')).toEqual(['t1'])
})

for (const [what, answer, typed] of [
  ['typed at', 'which of these is the report page', true],
  ['was shown and left unanswered', undefined, false],
  ['was shown until its dialog closed by itself', 'afk', false],
] as const) {
  test(`#5958: the rows of a batch he ${what} are his in a later session too, which holds no record of that batch`, KIT_SCOPE_LIVE, async ($, on) => {
    const w = await night($, on, 3)
    const first = await batched($, { bigger: [], why: WHY })
    w.ctl.answer = answer
    await ask($, callIn(first))
    for (const id of ['t1', 't2', 't3']) {
      expect(row(w, id).askedInBatch).toBeDefined()
      expect(row(w, id).askedInBatch?.typed).toBe(typed ? true : undefined)
      expect(kept(w, id).parts.typed).toEqual([])
    }
    w.ctl.stateGone = BATCH_STATE
    w.tctl.standing = standing('versions')
    const r = await batched($, { bigger: [], why: WHY }, 'b2')
    expect(r.deny).toBeUndefined()
    expect(said(r)).toContain('worded 3 questions as one')
    expect(said(r)).not.toContain('standing answer')
    for (const id of ['t1', 't2', 't3']) expect(kept(w, id).answer).toBeUndefined()
    expect(decided(w)).toEqual([])
    expect(askedBefore(w, 'asked-in-batch')).toEqual(['t1', 't2', 't3'])
    expect(batchedBefore(w)).toEqual([])
    const alone = await recommend($, 't2', 'keep')
    expect(callIn(alone).metadata).toEqual({ source: `${OWED_SOURCE}:t2` })
    expect(kept(w, 't2').answer).toBeUndefined()
    expect(askedBefore(w, 'asked-in-batch')).toEqual(['t1', 't2', 't3', 't2'])
  })
}

test('#5958: the rows of a batch whose dialog he dismissed are his in a later session too', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  const first = await batched($, { bigger: [], why: WHY })
  w.ctl.askDenied = 'The user dismissed the question'
  const dismissed = await ask($, callIn(first))
  expect(dismissed.deny).toBe('The user dismissed the question')
  w.ctl.askDenied = undefined
  for (const id of ['t1', 't2']) expect(row(w, id).askedInBatch).toBeDefined()
  w.ctl.stateGone = BATCH_STATE
  w.tctl.standing = standing('versions')
  const r = await batched($, { bigger: [], why: WHY }, 'b2')
  expect(said(r)).toContain('worded 2 questions as one')
  for (const id of ['t1', 't2']) expect(kept(w, id).answer).toBeUndefined()
  expect(decided(w)).toEqual([])
  expect(askedBefore(w, 'asked-in-batch')).toEqual(['t1', 't2'])
})

test('#5958: a row he answered in a batch whose answer could not be kept is his in a later session too', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  const first = await batched($, { bigger: [], why: WHY })
  w.ctl.answer = (callIn(first).questions as { options: { label: string }[] }[])[0]?.options[0]?.label
  w.ctl.whileOpen = () => {
    w.tctl.faultsOn = 'owed:t1'
    w.tctl.writeFailsAt = 1
  }
  const told = await ask($, callIn(first))
  w.ctl.whileOpen = undefined
  expect(said(told)).toContain('t1 was not recorded')
  expect(kept(w, 't1').answer).toBeUndefined()
  expect(kept(w, 't2').answer).toMatchObject({ chose: 'keep' })
  expect(row(w, 't1').askedInBatch).toBeDefined()
  w.ctl.stateGone = BATCH_STATE
  w.tctl.standing = standing('versions')
  const r = await recommend($, 't1', 'keep')
  expect(callIn(r).metadata).toEqual({ source: `${OWED_SOURCE}:t1` })
  expect(kept(w, 't1').answer).toBeUndefined()
  expect(decided(w)).toEqual([])
  expect(askedBefore(w, 'asked-in-batch')).toEqual(['t1'])
})

test('#5958: a question another session asks him between the read and the write of his standing answer stays his', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  w.tctl.standing = standing('versions')
  const mark = { at: new Date(T0).toISOString(), session: 's2', batch: 'b9' }
  w.tctl.race = { key: 'owed:t1', value: { ...(w.store['owed:t1'] as object), askedInBatch: mark } }
  await batched($, { bigger: [], why: WHY })
  expect(w.tctl.race).toBeUndefined()
  expect(row(w, 't1').askedInBatch).toEqual(mark)
  expect(kept(w, 't1').answer).toBeUndefined()
  expect(kept(w, 't2').answer).toMatchObject({ chose: 'keep', by: 'standing' })
})

test('#5958: rows waiting past the first three of a batch he ticks himself are his in a later session too, once he answered the first three', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 5)
  const first = await batched($, { bigger: [], why: WHY, choose: true })
  w.ctl.answer = 'None of these: leave each as it stands (Recommended)'
  const told = await ask($, callIn(first))
  expect(said(told)).toContain('He still has 2 more questions to choose.')
  for (const id of ['t1', 't2', 't3']) expect(kept(w, id).answer).toMatchObject({ chose: 'keep' })
  for (const id of ['t4', 't5']) expect(row(w, id).askedInBatch).toBeDefined()
  w.ctl.stateGone = BATCH_STATE
  w.tctl.standing = standing('versions')
  const r = await batched($, { bigger: [], why: WHY }, 'b2')
  expect(r.deny).toBeUndefined()
  expect(said(r)).toContain('worded 2 questions as one')
  expect(said(r)).not.toContain('standing answer')
  for (const id of ['t4', 't5']) expect(kept(w, id).answer).toBeUndefined()
  expect(decided(w)).toEqual([])
  expect(askedBefore(w, 'asked-in-batch')).toEqual(['t4', 't5'])
})

test('#5958: a stored question keeps its record of the batch he was asked it in when read, and one whose record does not read is no question', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 1)
  const stored = w.store['owed:t1'] as Record<string, unknown>
  const mark = { at: new Date(T0).toISOString(), session: 's1', batch: 'b1', typed: true }
  expect(readOwed('t1', { ...stored, askedInBatch: mark })).toMatchObject({ owed: { askedInBatch: mark } })
  expect(readOwed('t1', stored)).toMatchObject({ owed: { id: 't1' } })
  expect((readOwed('t1', stored) as { owed: Record<string, unknown> }).owed.askedInBatch).toBeUndefined()
  for (const bad of [{ ...mark, at: 'then' }, { ...mark, batch: '' }, { ...mark, typed: false }, 'yes'])
    expect(readOwed('t1', { ...stored, askedInBatch: bad })).toEqual({ unread: 'it says Dan was asked it in a batch and its record of that does not read' })
})

test('#5958: where the store cannot keep that he was asked a batch, the failure is kept, and this session still holds those rows his', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  const first = await batched($, { bigger: [], why: WHY })
  w.ctl.answer = 'which of these is the report page'
  w.ctl.setFails = true
  await ask($, callIn(first))
  w.ctl.setFails = false
  for (const id of ['t1', 't2']) expect(row(w, id).askedInBatch).toBeUndefined()
  expect(JSON.stringify(w.errors())).toContain('keep on t1 that Dan was asked it in batch')
  expect(JSON.stringify(w.errors())).toContain('keep on t2 that Dan was asked it in batch')
  w.tctl.standing = standing('versions')
  const r = await batched($, { bigger: [], why: WHY }, 'b2')
  expect(said(r)).toContain('worded 2 questions as one')
  for (const id of ['t1', 't2']) expect(kept(w, id).answer).toBeUndefined()
  expect(batchedBefore(w)).toEqual(['t1', 't2'])
})
