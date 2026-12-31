import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { RECOMMEND_TOOL } from '../hooks/owed.ts'
import { lineOf } from '../hooks/records.ts'
import { reviewLines, tally, type Source } from '../hooks/review.ts'
import { standingTakes, whosePick } from '../hooks/standing-answers.ts'
import { NONE, TWO, TWO_AS_SENT, withPath } from './fixtures.ts'
import { FORMAT_1_PICKED } from './stored-format-1.ts'
import { FORMAT_2_PICKED } from './stored-format-2.ts'
import { FORMAT_3_PICKED } from './stored-format-3.ts'
import { FORMAT_4_JUDGE } from './stored-format-4.ts'
import { FORMAT_4_PICKED } from './stored-offer-format-4.ts'
import { APP, KIT, OFFER_TOOL, ask, handed, offer, onBranch, said, start, treeWorld, type R, type T$ } from './world.ts'

const CLAIM = 'mcp__bigger-is-better__claim'
const ENTRY = { said: 'always take what you recommend', on: '2026-12-01' }
const standing = (...choices: string[]) => JSON.stringify({ choices: Object.fromEntries(choices.map(c => [c, ENTRY])) })
const PLAIN = [
  ['bigger.removes', []],
  ['bigger.recurringCost', 'none'],
].reduce((o, [path, value]) => withPath(o, path as string, value), TWO as Record<string, unknown>)
const ALERT = { ...PLAIN, whatItIsFor: 'alert or automated message', sentTo: 'our own Slack' }
const both = (asked: string[], bigger: string[]) => withPath(withPath(PLAIN, 'asked.removes', asked), 'bigger.removes', bigger)
type Kept = { state: string; offer: Record<string, unknown>; picked?: Record<string, unknown> }

const opened = async ($: T$, on: Parameters<typeof treeWorld>[1], file: string | undefined = standing('versions')) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('12-faster-report')
  w.tctl.standing = file
  await start($, w)
  return w
}
const tool = async ($: T$, name: string, input: object) => (await $.tool.call({ tool: name, tool_use_id: 't1', ...input } as never)) as R
const kept = (w: { store: Record<string, unknown> }, id = 'o1') => w.store[`offer:${id}`] as Kept

test('an offer that can be undone takes the recommended version under his standing answer, and Dan is not asked', KIT, async ($, on) => {
  const w = await opened($, on)
  const r = await offer($, PLAIN)
  expect(r.deny).toBeUndefined()
  expect(kept(w).state).toBe('picked')
  expect(kept(w).picked).toMatchObject({ picked: 'bigger', recommended: 'bigger', by: 'standing', on: '2026-12-01' })
  expect(said(r)).toContain("Dan's standing answer of 2026-12-01 chose Bigger (Recommended)")
  expect(said(r)).toContain('Decided for you')
  expect(said(r)).not.toContain('AskUserQuestion')
  expect(said(r)).not.toContain('Dan chose')
  expect(w.asked).toEqual([])
})

test('the version he asked for is taken where that is the one recommended', KIT, async ($, on) => {
  const w = await opened($, on)
  await offer($, withPath(TWO, 'recommended', 'asked'))
  expect(kept(w).picked).toMatchObject({ picked: 'asked', by: 'standing' })
})

test('an offer of no bigger version is settled too, and nothing says he agreed to it', KIT, async ($, on) => {
  const w = await opened($, on)
  const r = await offer($, NONE)
  expect(kept(w).picked).toMatchObject({ picked: 'none-bigger-confirmed', by: 'standing' })
  expect(said(r)).not.toContain('He agrees')
})

for (const [what, input] of [
  ['both versions take the same things away', both(['The hourly line', 'The daily total'], ['The hourly line', 'The daily total'])],
  ['both take the same things away, listed in another order and case', both(['The hourly line', 'The daily total'], ['the daily total.', 'The hourly line'])],
  ['the job is an alert in our own Slack', ALERT],
  ['the job is a Slack alert and both take the same things away', { ...both(['The hourly line'], ['The hourly line']), whatItIsFor: ALERT.whatItIsFor, sentTo: ALERT.sentTo }],
] as const)
  test(`the recommended version is taken and Dan is not asked where ${what}`, KIT, async ($, on) => {
    const w = await opened($, on)
    await offer($, input)
    expect(kept(w).picked?.picked).toBe('bigger')
  })

test('Dan is shown one line naming what was decided for him, and the version not taken', KIT, async ($, on) => {
  const w = await opened($, on)
  await offer($, PLAIN)
  expect(w.logs).toEqual([
    'Decided for you under your standing answer: the bigger version of making the report page faster. Precompute the report nightly and serve it from a table. Say so to have the version you asked for instead. Offer o1.',
  ])
})

for (const [what, sentTo, says] of [
  ['says nothing of where it is sent', undefined, 'missing "sentTo"'],
  ['says where it is sent in words of its own', 'Slack and email', '"sentTo" is outside its list'],
] as const)
  test(`an offer of an alert that ${what} is refused, and nothing is stored`, KIT, async ($, on) => {
    const w = await opened($, on)
    const r = await offer($, { ...ALERT, sentTo })
    expect(r.deny).toContain(says)
    expect(r.deny).toContain('our own Slack; anywhere else')
    expect(r.deny).toContain('Nothing was stored')
    expect(w.store['offer:o1']).toBeUndefined()
    expect(w.events().filter(l => l.kind === 'refused')).toHaveLength(1)
  })

test('an offer of an alert with other faults too is told of every one at once', KIT, async ($, on) => {
  await opened($, on)
  const r = await offer($, { ...withPath(ALERT, 'bigger.ceilingBasis', undefined), sentTo: undefined })
  expect(r.deny).toContain('missing "sentTo"')
  expect(r.deny).toContain('missing "bigger.ceilingBasis"')
  expect(r.deny?.match(/refused this offer/g)).toHaveLength(1)
  expect(r.deny).toContain('Put each of those right')
})

test('where a message is sent is on the decisions line and never in the stored offer', KIT, async ($, on) => {
  const w = await opened($, on)
  await offer($, ALERT)
  expect(kept(w).offer).not.toHaveProperty('sentTo')
  expect(w.decisions().find(l => l.kind === 'offered')).toMatchObject({ offer: 'o1', sentTo: 'our own Slack' })
})

test('Dan is told what is taken away where both versions take it away', KIT, async ($, on) => {
  const w = await opened($, on)
  const r = await offer($, both(['The hourly line.', 'The daily total'], ['The hourly line.', 'The daily total']))
  expect(w.logs).toEqual([
    'Decided for you under your standing answer: the bigger version of making the report page faster. Precompute the report nightly and serve it from a table. Both versions take away: The hourly line; The daily total. Say so to have the version you asked for instead. Offer o1.',
  ])
  expect(said(r)).toContain('with the version not taken and what both versions take away')
})

test('the decisions line says the pick was his standing answer and never a picker he read', KIT, async ($, on) => {
  const w = await opened($, on)
  await offer($, PLAIN)
  const line = w.decisions().find(l => l.kind === 'picked') as Record<string, unknown>
  expect(line).toMatchObject({ offer: 'o1', picked: 'bigger', recommended: 'bigger', by: 'standing', standingSince: '2026-12-01' })
  expect(line.shown).toBeUndefined()
  expect(line.question).toBeUndefined()
})

for (const [what, input] of [
  ['takes something away', withPath(PLAIN, 'bigger.removes', ['the live query path'])],
  ['deletes a file', withPath(PLAIN, 'bigger.removesPaths', ['src/old.ts'])],
  ['costs something new each month', withPath(PLAIN, 'bigger.recurringCost', 'a paid plan')],
  ['touches a safety control', withPath(PLAIN, 'bigger.safetyControls', 'the sign in check')],
  ['is a visual design', withPath(PLAIN, 'kindOfWork', 'visual design')],
  ['says it deletes rows for good', withPath(PLAIN, 'bigger.risk', 'It deletes production rows for good.')],
  ['says it could destroy data', withPath(PLAIN, 'bigger.risk', 'A wrong filter could destroy data.')],
  ['says it is not reversible', withPath(PLAIN, 'bigger.risk', 'The change is not reversible.')],
  ['says it empties a table', withPath(PLAIN, 'bigger.what', 'Truncates the runs table each night.')],
  ['says it cannot be undone, with a curly apostrophe', withPath(PLAIN, 'bigger.breaks', 'a sent report can\u2019t be undone')],
  ['says it cannot be undone', withPath(PLAIN, 'bigger.breaks', "a sent report can't be undone")],
] as const)
  test(`Dan is still asked where the recommended version ${what}`, KIT, async ($, on) => {
    const w = await opened($, on)
    const r = await offer($, input)
    expect(kept(w).state).toBe('pending')
    expect(handed(r).metadata.source).toBe('bigger-is-better:o1')
  })

for (const [what, file] of [
  ['there is no standing answers file', undefined],
  ['the file does not read', '{'],
  ['the file holds an answer only for another choice', standing('lessons')],
] as const)
  test(`Dan is asked where ${what}`, KIT, async ($, on) => {
    const w = await opened($, on, '')
    w.tctl.standing = file
    const r = await offer($, PLAIN)
    expect(kept(w).state).toBe('pending')
    expect(handed(r).metadata.source).toBe('bigger-is-better:o1')
  })

test("an agent's offer is settled the same way, and the agent is told to hand the id back and start no work", KIT, async ($, on) => {
  const w = await opened($, on)
  const r = await offer($, PLAIN, 'o1', { agentId: 'a1' })
  expect(kept(w).picked).toMatchObject({ by: 'standing' })
  expect(said(r)).toContain('hand the id o1 back in your report')
  expect(said(r)).toContain('start no work')
})

test('a job claimed under a standing answer says so, never that he picked it', KIT, async ($, on) => {
  const w = await opened($, on)
  await offer($, PLAIN)
  w.logs.length = 0
  const r = await tool($, CLAIM, { offer: 'o1', path: `${APP}/src/report.ts` })
  expect(r.deny).toBeUndefined()
  expect(w.logs[0]).toContain('Building under your standing answer, the bigger version (chosen just now)')
})

test('a picker sent for a settled offer is refused naming the standing answer', KIT, async ($, on) => {
  const w = await opened($, on, '')
  const call = handed(await offer($, PLAIN))
  w.tctl.standing = standing('versions')
  await offer($, PLAIN)
  const r = await ask($, call)
  expect(r.deny).toContain("Dan's standing answer of 2026-12-01 chose Bigger (Recommended)")
  expect(w.asked).toEqual([])
})

const { recommend: _r, typed: _t, wording: _w, lastAsked: _l, ...BARE_PARTS } = FORMAT_4_JUDGE.parts
const BARE = { ...FORMAT_4_JUDGE, parts: BARE_PARTS }
const GIVEN = { question: 'r4', why: '1.4 seconds is over the 1 second promised.', recommend: 'not-met' }
const recommend = async ($: T$, input: object) => (await $.tool.call({ tool: RECOMMEND_TOOL, tool_use_id: 'c1', ...input } as never)) as R
const answerOf = (w: { store: Record<string, unknown> }) => (w.store['owed:r4'] as { answer?: Record<string, unknown> }).answer

test("a result's question takes the session's recommendation under his standing answer, and Dan is not asked", KIT, async ($, on) => {
  const w = await opened($, on, standing('results'))
  w.store['owed:r4'] = BARE
  const r = await recommend($, GIVEN)
  expect(r.deny).toBeUndefined()
  expect(answerOf(w)).toMatchObject({ chose: 'not-met', recommended: 'not-met', by: 'standing' })
  expect(said(r)).toContain("Dan's standing answer of 2026-12-01 chose Partly or no")
  expect(said(r)).not.toContain('Ask him now')
  expect(w.asked).toEqual([])
  expect(w.decisions().find(l => l.kind === 'owed-answered')).toMatchObject({ owed: 'r4', chose: 'not-met', by: 'standing' })
})

test("a result's question is asked where he gave no standing answer for results", KIT, async ($, on) => {
  const w = await opened($, on)
  w.store['owed:r4'] = BARE
  const r = await recommend($, GIVEN)
  expect(answerOf(w)).toBeUndefined()
  expect(said(r)).toContain('AskUserQuestion')
})

const NOW = Date.UTC(2026, 11, 20, 15, 0, 0)
const MISSING: Source = { state: 'missing' }
const picked = (id: string, rest: object = {}) =>
  JSON.stringify(lineOf('picked', NOW - 3_600_000, 's1', false, { offer: id, kindOfWork: 'new feature', whatItIsFor: 'customer screen', picked: 'bigger', recommended: 'bigger', ...rest }))
const review = (decisions: string[]) =>
  reviewLines(tally({ decisions: { state: 'read', texts: [`${decisions.join('\n')}\n`] }, events: MISSING, errors: MISSING }, { pairings: [] }, { now: NOW })).join('\n')

test('the weekly review counts a pick his standing answer made apart from the ones he read', () => {
  const out = review([...['p1', 'p2', 'p3', 'p4', 'p5', 'p6', 'p7', 'p8'].map(id => picked(id)), picked('s1', { by: 'standing' }), picked('s2', { by: 'standing' })])
  expect(out).toContain('8 picks. Asked for 0, bigger 8, no bigger version confirmed 0. Followed the recommendation in 8 of 8')
  expect(out).toContain('Decided by his standing answer: 2.')
})

for (const [what, input] of [
  ['is labeled a background job and says it sends messages anywhere but our own Slack', { ...PLAIN, whatItIsFor: 'background job', sentTo: 'anywhere else' }],
  ['is an alert sent anywhere but our own Slack', { ...ALERT, sentTo: 'anywhere else' }],
  ['takes away something the other version keeps', both(['The hourly line'], ['The hourly line', 'The daily total'])],
  ['takes away something else than the other version does', both(['The daily total'], ['The hourly line'])],
  ['takes something away and has no bigger version', withPath(NONE, 'asked.removes', ['The hourly line'])],
  ['says in what it takes away that the loss is for good', both(['Deletes the old rows for good'], ['Deletes the old rows for good'])],
  ['takes the same things away and deletes a file', withPath(both(['The hourly line'], ['The hourly line']), 'bigger.removesPaths', ['src/old.ts'])],
  ['is a visual design whose versions take the same things away', withPath(both(['The hourly line'], ['The hourly line']), 'kindOfWork', 'visual design')],
  ['drops a table', withPath(PLAIN, 'bigger.what', 'Drops the old runs table once the new one is filled.')],
  ['overwrites data', withPath(PLAIN, 'bigger.risk', 'A wrong key overwrites customer records.')],
] as const)
  test(`Dan is still asked where the job ${what}`, KIT, async ($, on) => {
    const w = await opened($, on)
    await offer($, input)
    expect(kept(w).state).toBe('pending')
  })

test('an offer just settled is never named back as an earlier pick nothing was built under, and one settled before it is', KIT, async ($, on) => {
  await opened($, on)
  expect(said(await offer($, PLAIN))).not.toContain('This session holds')
  const second = said(await offer($, { ...PLAIN, subject: 'exporting rows faster' }, 'o2'))
  expect(second).toContain("This session holds the pick Dan's standing answer of 2026-12-01 made of the bigger version of making the report page faster (offer o1")
  expect(second).not.toContain('exporting rows faster (offer o2')
  expect(second).not.toContain("Dan's pick")
})

for (const recommended of ['bigger', 'asked'] as const)
  test(`where Dan wants the other version, the offer sent again with replaces is asked of him, the ${recommended} one having been taken and claimed`, KIT, async ($, on) => {
    const w = await opened($, on)
    const input = withPath(PLAIN, 'recommended', recommended)
    expect(said(await offer($, input))).toContain('send the whole offer again with replaces set to o1')
    expect((await tool($, CLAIM, { offer: 'o1', path: `${APP}/src/report.ts` })).deny).toBeUndefined()
    const again = await offer($, { ...input, replaces: 'o1' }, 'o2')
    expect(again.deny).toBeUndefined()
    expect(kept(w, 'o2').state).toBe('pending')
    expect(handed(again).metadata.source).toBe('bigger-is-better:o2')
    expect(said(again)).toContain("It is offered in place of the pick Dan's standing answer of 2026-12-01 made")
    expect(w.logs.at(-1)).toContain('in place of the pick your standing answer made')
    expect(w.logs.join('\n')).not.toContain('your pick')
  })

test('the line on a settled result promises no change the guard has no way to make', KIT, async ($, on) => {
  const w = await opened($, on, standing('results'))
  w.store['owed:r4'] = BARE
  const r = await recommend($, GIVEN)
  expect(w.logs.at(-1)).toContain('Decided for you under your standing answer')
  expect(w.logs.at(-1)).not.toContain('Say so to change it')
  expect(said(r)).not.toContain('reverse')
})

test('who made a pick is said as unknown where its offer does not read, never as his', () => {
  expect(whosePick(undefined)).toEqual({ his: "Dan's pick", yours: 'your pick' })
  expect(whosePick(null)).toEqual({ his: 'the pick on record', yours: 'the pick on record' })
})

const MERGE = 'gh pr merge 34 --squash'
const PULL = { number: 34, state: 'OPEN', headRefName: '12-faster-report', closingIssuesReferences: [], additions: 300, deletions: 40, changedFiles: 1, files: [{ path: 'src/report.ts', additions: 300, deletions: 40, changeType: 'MODIFIED' }] }

for (const claimed of [true, false])
  for (const [how, pull, command] of [
    ['is read', PULL, MERGE],
    ['is not read', 'HTTP 502: bad gateway', MERGE],
    ['is not named', PULL, 'gh pr merge --squash'],
    ['is named by a variable', PULL, 'H=~/.claude/hooks/lib/merge-when-ready.sh; bash "$H" 34 --squash'],
  ] as const)
    test(`a merge held for a version his standing answer chose, ${claimed ? 'claimed' : 'not claimed'}, whose pull request ${how}, never calls it his pick`, KIT, async ($, on) => {
      const w = await opened($, on)
      await offer($, PLAIN)
      if (claimed) await tool($, CLAIM, { offer: 'o1', path: `${APP}/src/report.ts` })
      w.tctl.prs['34'] = pull as never
      if (how === 'is named by a variable') w.tctl.helper[command] = { sub: 'pr', act: 'merge', flags: [], positionals: [], named: null, unreadable: true }
      w.tctl.lists['*'] = [{ number: 34, headRefName: '12-faster-report', closingIssuesReferences: [] }]
      const r = await w.call($, 'Bash', { command })
      expect(r.deny).toContain('guard is holding this')
      const card = JSON.stringify(w.drawn.at(-1))
      expect(card).toContain('your standing answer')
      expect(card).not.toContain('your pick')
      expect(r.deny).toContain("Dan's standing answer")
      expect(r.deny).not.toContain("Dan's pick")
    })

const CHECKS = 'About 3 min of check time per gate run'
const costing = (cost: string, kind: unknown, version = 'bigger', from: Record<string, unknown> = PLAIN) => withPath(withPath(from, `${version}.recurringCost`, cost), `${version}.recurringCostKind`, kind)
const offered = (w: { decisions: () => Record<string, unknown>[] }) => w.decisions().find(l => l.kind === 'offered') as Record<string, unknown>

test('#6071: a recommended version whose only recurring cost is machine time already paid for is taken under his standing answer, and Dan is not asked', KIT, async ($, on) => {
  const w = await opened($, on)
  const r = await offer($, costing(CHECKS, 'machine time'))
  expect(r.deny).toBeUndefined()
  expect(kept(w).picked).toMatchObject({ picked: 'bigger', recommended: 'bigger', by: 'standing', on: '2026-12-01' })
  expect(said(r)).not.toContain('AskUserQuestion')
  expect(w.asked).toEqual([])
})

test('#6071: Dan is shown the machine time a version taken for him costs, in the words of the offer, and the session is told to list it', KIT, async ($, on) => {
  const w = await opened($, on)
  const r = await offer($, costing(`${CHECKS}.`, 'machine time'))
  expect(w.logs).toEqual([
    `Decided for you under your standing answer: the bigger version of making the report page faster. Precompute the report nightly and serve it from a table. Its recurring cost is machine time already paid for: ${CHECKS}. Say so to have the version you asked for instead. Offer o1.`,
  ])
  expect(said(r)).toContain('with the version not taken and the machine time it costs. Where he wants')
})

test('#6071: a version with no bigger one whose cost is machine time is taken, and its line says the cost', KIT, async ($, on) => {
  const w = await opened($, on)
  await offer($, costing(CHECKS, 'machine time', 'asked', NONE))
  expect(kept(w).picked).toMatchObject({ picked: 'none-bigger-confirmed', by: 'standing' })
  expect(w.logs[0]).toContain(`Retry the nightly export once when the file server refuses it. Its recurring cost is machine time already paid for: ${CHECKS}. Say so to have a bigger version looked for.`)
})

for (const [kind, cost] of [
  ['new spending', 'A few more minutes of checks billed by the minute'],
  ['new spending', 'One more scheduled job on the hosting plan'],
  ['upkeep', 'A list somebody must keep current'],
  ['upkeep', 'One more scheduled job to monitor'],
  ['new spending', 'About 4 min of CI per push on the 8 core runner'],
] as const)
  test(`#6071: Dan is still asked where the cost of the recommended version is ${kind}: ${cost}`, KIT, async ($, on) => {
    const w = await opened($, on)
    const r = await offer($, costing(cost, kind))
    expect(kept(w).state).toBe('pending')
    expect(handed(r).metadata.source).toBe('bigger-is-better:o1')
  })

for (const cost of [
  'About 3 min of checks, about $2 a month',
  'A few billed CI minutes per push',
  'A few GitHub Actions minutes per pull request',
  'About 14 GitHub min a day',
  'One paid agent per merge',
  'A few more requests, not priced yet',
  'Under 5 cents per load run',
  'One more seat on the plan',
  'About the same replay spend',
  'A subscription to the hosted checker',
  'A key to renew by hand each quarter',
  'One more pull request a week to review',
  'Hand copying the list at every reset',
  'Ops time settling the reports each morning',
  'A person checking the report weekly',
  'An upgrade to the Pro plan',
  '20 euros a month',
  'No fee this year',
  'One more monitor on the dashboard service',
  'One more scheduled job to babysit',
  'Two minutes per failed build for the author',
  'About 20 more runs a day against the budget',
  'One more nightly job, extra RAM',
])
  test(`#6071: an offer whose cost is labeled machine time and does not read as machine time goes back to the session, nothing is stored and Dan is not asked: ${cost}`, KIT, async ($, on) => {
    const w = await opened($, on)
    const r = await tool($, OFFER_TOOL, { tool_use_id: 'o1', ...costing(cost, 'machine time') })
    expect(r.deny).toContain('"bigger.recurringCost" is labeled machine time and does not read as machine time alone')
    expect(r.deny).toContain('Nothing was stored')
    expect(w.store['offer:o1']).toBeUndefined()
    expect(w.events().filter(l => l.kind === 'refused')).toMatchObject([{ offer: 'o1', why: 'cost-kind' }])
    expect(w.decisions()).toEqual([])
    expect(w.asked).toEqual([])
  })

for (const [cost, unread] of [
  ['One more scheduled job to monitor', '"to monitor" (it stops at "monitor")'],
  ['About 4 min of CI per push on the 8 core runner', '"on the 8 core runner" (it stops at "8")'],
  ['One more nightly job, extra RAM', '"extra RAM" (it stops at "RAM")'],
  ['About 40 more builds a week on the plan above ours', '"on the plan above ours" (it stops at "above")'],
  ['One more check per release plus QA sign-off, and a pager rule', '"QA sign-off" (it stops at "QA") and "a pager rule" (it stops at "pager")'],
  ['A dedicated test database', '"A dedicated test database" (it stops at "dedicated")'],
  ['Two hours a week', '"Two hours a week" (it names no machine work: say whose time it is, as in "3 s of check time")'],
  ['About 3 min of check time per money gate run until it is on', '"per money gate run until it is on" (it stops at "money")'],
  ['A few more Claude readings on each pull request over 150 KB, on the plan these checks already use', '"A few more Claude readings on each pull request over 150 KB" (it stops at "Claude")'],
  ['One more nightly job on the plan', '"on the plan" (it wants more words after these)'],
  ['One more check per release, half an hour a week', '"half an hour a week" (it names no machine work: say whose time it is, as in "3 s of check time")'],
] as const)
  test(`#6071: the refusal of a cost labeled machine time says which of its words do not read as machine time and the two ways on, and never to leave the cost out: ${cost}`, KIT, async ($, on) => {
    await opened($, on)
    const r = await tool($, OFFER_TOOL, { tool_use_id: 'o1', ...costing(cost, 'machine time') })
    expect(r.deny).toContain(`these words of it: ${unread}.`)
    expect(r.deny).toContain('read word by word against a fixed list that holds no name of a thing, a service or a person, in the bigger-is-better skill under "Wording a cost of machine time"')
    expect(r.deny).toContain('word it as the amount of time or the count of runs, checks or readings it is, such as "About 3 min of check time per gate run"')
    expect(r.deny).toContain('leaving out a name that only says which run, check or test it is')
    expect(r.deny).toContain('say its true kind, "new spending" or "upkeep", which Dan is then asked about')
    expect(r.deny).toContain("a price, a paid service, a bigger machine and a person's work are never names")
    expect(r.deny).toContain('Never leave a cost out, or word it as less than it is, to get past this')
  })

test('#6071: a cost labeled machine time on the version asked for is read the same way as one on the bigger version', KIT, async ($, on) => {
  const w = await opened($, on)
  const r = await tool($, OFFER_TOOL, { tool_use_id: 'o1', ...costing('One more scheduled job to monitor', 'machine time', 'asked') })
  expect(r.deny).toContain('"asked.recurringCost" is labeled machine time and does not read as machine time alone, for these words of it: "to monitor" (it stops at "monitor").')
  expect(w.store['offer:o1']).toBeUndefined()
})

for (const cost of [
  'A few more readings, on a plan already paid for',
  'A few more short runs each morning, no new bill',
  'A few more queries, no paid service',
  'About 24 s more processor time each time that test runs',
  'About 1 minute more of check time per hand back',
  'About 3 min of check time per gate run until it is on',
  'A few more readings on each pull request over 150 KB, on the plan these checks already use',
])
  test(`#6071: a cost labeled machine time whose words say machine time and name no price is taken: ${cost}`, KIT, async ($, on) => {
    const w = await opened($, on)
    await offer($, costing(cost, 'machine time'))
    expect(kept(w).picked).toMatchObject({ picked: 'bigger', by: 'standing' })
  })

test('#6071: the cost of the version not taken is not what the standing answer goes by', KIT, async ($, on) => {
  const w = await opened($, on)
  await offer($, costing('about 20 dollars a month', 'new spending', 'asked'))
  expect(kept(w).picked).toMatchObject({ picked: 'bigger', by: 'standing' })
})

for (const [what, cost, kind, says] of [
  ['names a cost and says no kind for it', CHECKS, undefined, 'it is missing "bigger.recurringCostKind"'],
  ['says a kind outside the list', CHECKS, 'free', '"bigger.recurringCostKind" is "free"'],
  ['says its kind in something other than words', CHECKS, 3, '"bigger.recurringCostKind" is 3'],
  ['names a cost and says its kind is none', CHECKS, 'none', '"bigger.recurringCostKind" is "none" and "bigger.recurringCost" names a cost'],
  ['says there is no cost and that its kind is machine time', 'none', 'machine time', '"bigger.recurringCostKind" is "machine time" and "bigger.recurringCost" says there is none'],
  ['says there is no cost, with a full stop, and that its kind is upkeep', 'None.', 'upkeep', '"bigger.recurringCostKind" is "upkeep" and "bigger.recurringCost" says there is none'],
] as const)
  test(`#6071: an offer whose version ${what} is refused naming the field and its list, and nothing is stored`, KIT, async ($, on) => {
    const w = await opened($, on)
    const r = await tool($, OFFER_TOOL, { tool_use_id: 'o1', ...costing(cost, kind) })
    expect(r.deny).toContain(says)
    expect(r.deny).toContain('none; machine time; new spending; upkeep')
    expect(r.deny).toContain('Nothing was stored')
    expect(w.store['offer:o1']).toBeUndefined()
    expect(w.events().filter(l => l.kind === 'refused')).toMatchObject([{ offer: 'o1', why: 'cost-kind' }])
    expect(w.decisions()).toEqual([])
    expect(w.asked).toEqual([])
  })

test('#6071: an offer with a cost of no kind and other faults too is told of every one at once', KIT, async ($, on) => {
  await opened($, on)
  const r = await tool($, OFFER_TOOL, { tool_use_id: 'o1', ...withPath(costing(CHECKS, undefined), 'bigger.ceilingBasis', undefined), whatItIsFor: 'alert or automated message' })
  expect(r.deny).toContain('missing "sentTo"')
  expect(r.deny).toContain('it is missing "bigger.recurringCostKind"')
  expect(r.deny).toContain('missing "bigger.ceilingBasis"')
  expect(r.deny?.match(/refused this offer/g)).toHaveLength(1)
  expect(r.deny).not.toContain('is not a field')
})

test('#6071: a cost of none needs no kind, and one said beside it is taken', KIT, async ($, on) => {
  const w = await opened($, on)
  expect((await tool($, OFFER_TOOL, { tool_use_id: 'o1', ...PLAIN })).deny).toBeUndefined()
  expect(kept(w).picked).toMatchObject({ picked: 'bigger', by: 'standing' })
  expect((await tool($, OFFER_TOOL, { tool_use_id: 'o2', ...costing('none', 'none'), subject: 'exporting rows faster' })).deny).toBeUndefined()
  expect(kept(w, 'o2').picked).toMatchObject({ picked: 'bigger', by: 'standing' })
})

test('#6071: the offer of two versions the proofs send says a kind for each version, so the tool takes it as sent and he is asked about its new spending, and the same offer with no kind is refused', KIT, async ($, on) => {
  await opened($, on)
  const r = await tool($, OFFER_TOOL, { tool_use_id: 'o1', ...TWO_AS_SENT })
  expect(r.deny).toBeUndefined()
  expect(handed(r).questions).toHaveLength(1)
  expect((await tool($, OFFER_TOOL, { tool_use_id: 'o2', ...TWO })).deny).toContain('it is missing "bigger.recurringCostKind"')
})

test('#6071: the kind of each cost is on the decisions line and never in the stored offer', KIT, async ($, on) => {
  const w = await opened($, on)
  await offer($, costing(CHECKS, 'machine time'))
  expect(kept(w).offer.bigger).not.toHaveProperty('recurringCostKind')
  expect(kept(w).offer.asked).not.toHaveProperty('recurringCostKind')
  expect(offered(w)).toMatchObject({ offer: 'o1', costKinds: { asked: 'none', bigger: 'machine time' } })
  expect((offered(w).fields as { bigger: object }).bigger).not.toHaveProperty('recurringCostKind')
})

type Judged = Parameters<typeof standingTakes>[0]
const cleared = (stored: { offer: object }, cost: string) =>
  withPath(withPath(withPath(stored.offer as Record<string, unknown>, 'bigger.removes', []), 'bigger.removesPaths', []), 'bigger.recurringCost', cost) as never as Judged

for (const [format, stored] of [
  [2, FORMAT_2_PICKED],
  [3, FORMAT_3_PICKED],
  [4, FORMAT_4_PICKED],
] as const)
  test(`#6071: an offer stored under format ${format}, which says no kind for a cost, is judged as it was: taken where the cost says none, and never where it names one`, () => {
    expect(standingTakes(cleared(stored, 'none'), 'bigger')).toBe(true)
    expect(standingTakes(cleared(stored, 'None.'), 'bigger')).toBe(true)
    expect(standingTakes(cleared(stored, 'one scheduled job a night'), 'bigger')).toBe(false)
    expect(standingTakes(cleared(stored, CHECKS), 'bigger')).toBe(false)
    expect(standingTakes(cleared(stored, CHECKS), 'bigger', undefined, {})).toBe(false)
    expect(standingTakes(cleared(stored, CHECKS), 'bigger', undefined, { asked: 'machine time' })).toBe(false)
    expect(standingTakes(cleared(stored, CHECKS), 'asked')).toBe(true)
  })

test('#6071: an offer stored under format 1, which lists no files it deletes, is still never taken', () => {
  const offer = withPath(withPath(FORMAT_1_PICKED.offer as Record<string, unknown>, 'bigger.removes', []), 'bigger.recurringCost', 'none') as never as Judged
  expect(standingTakes(offer, 'bigger')).toBe(false)
  expect(standingTakes(offer, 'bigger', undefined, { bigger: 'machine time' })).toBe(false)
})

test('#6071: a kind beside a cost it contradicts is never taken, whatever wrote the line', () => {
  expect(standingTakes(cleared(FORMAT_4_PICKED, CHECKS), 'bigger', undefined, { bigger: 'machine time' })).toBe(true)
  expect(standingTakes(cleared(FORMAT_4_PICKED, CHECKS), 'bigger', undefined, { bigger: 'none' })).toBe(false)
  expect(standingTakes(cleared(FORMAT_4_PICKED, 'none'), 'bigger', undefined, { bigger: 'machine time' })).toBe(false)
  expect(standingTakes(cleared(FORMAT_4_PICKED, CHECKS), 'bigger', undefined, { bigger: 'new spending' })).toBe(false)
  expect(standingTakes(cleared(FORMAT_4_PICKED, CHECKS), 'bigger', undefined, { bigger: 'upkeep' })).toBe(false)
  expect(standingTakes(cleared(FORMAT_4_PICKED, 'About $2 a month of checks'), 'bigger', undefined, { bigger: 'machine time' })).toBe(false)
})

const labeledMachineTime = (cost: string) => standingTakes(cleared(FORMAT_4_PICKED, cost), 'bigger', undefined, { bigger: 'machine time' })
const taken = (costs: readonly string[]) => costs.filter(labeledMachineTime)
const asked = (costs: readonly string[]) => costs.filter(cost => !labeledMachineTime(cost))

test('#6071: a cost labeled machine time is taken where its words say an amount of time, or a count of runs, checks or readings, by a machine', () => {
  expect(
    asked([
      'About 3 min of check time',
      'About 3 min of check time per gate run until it is on',
      'A few more readings on each pull request over 150 KB, on the plan these checks already use',
      'Three more readings per pull request on the plan we already pay for',
      'About 30 s more processor time of this Mac per push',
      'About 30 s more of this Mac per push',
      'One more nightly job on this Mac, about 2 minutes',
      'One more hook on every tool call, about 15 ms',
      'One more daily job, under a second',
      'Two more test files, about 6 s per suite run',
      'One more hourly job on the existing cron',
      'About 90 ms more of hook time on each tool call for the push check',
      'A nightly scan of about 4 minutes',
    ]),
  ).toEqual([])
  expect(
    taken([
      'About 3 min of check time per money gate run until it is on',
      'A few more Claude readings on each pull request over 150 KB, on the plan these checks already use',
      'One more daily launchd job, under a second',
      'About 90 ms more on each tool call for the path check',
    ]),
  ).toEqual([])
})

test('#6071: plain check minutes labeled machine time are taken on the label, since their words cannot say whether they are billed', () => {
  expect(asked(['About 2 min more CI per push', 'A little CI time per run', 'A few seconds of CI', 'About 1 min of checks per pull request'])).toEqual([])
})

test('#6071: check minutes labeled machine time whose words name where they are billed are asked about', () => {
  expect(
    taken([
      'About 3 min of CI time per push on the private repo',
      'About 3 min of checks per pull request on the private repository',
      'About 3 more minutes on the hosted runner per push',
      'About 3 workflow minutes per push',
      'Three more minutes of Actions per push',
      'About 2 min per run on a larger machine',
    ]),
  ).toEqual([])
})

test('#6071: a cost labeled machine time whose words say no time and no count of machine work is asked about', () => {
  expect(
    taken([
      'A larger runner for the build',
      'One more monitor on Datadog',
      'A second database instance',
      'More storage as the logs grow',
      'Extra bandwidth each month',
      'About 40 credits a day',
      'A few hundred requests a day against the rate limited maps key',
      'One text message per alert through Twilio',
      'About 3 to 5 more credit file pulls a day',
      'Token use roughly doubles',
      'A changelog line per merge',
      'A wider retention window on the log store',
      'About 10 minutes each Friday',
      'An hour every Monday morning',
      'Two hours a week',
    ]),
  ).toEqual([])
})

test('#6071: a cost labeled machine time that adds a second thing to its machine time is asked about', () => {
  expect(
    taken([
      'One more nightly job, and a spreadsheet kept in step with it',
      'About 2 min of checks per push, and a list of exceptions that grows',
      'One nightly run, with a weekly look at what it flagged',
      'One daily 1 minute check run, one small table',
      'About 4 s per run plus a wider retention window',
    ]),
  ).toEqual([])
})

test('#6071: a time that is not said to be of a machine is not machine time, whatever machine word stands elsewhere in the cost', () => {
  expect(taken(['Five minutes of a nurse per failed run', 'A second pair of eyes on each merge', 'One nightly job, and ten minutes to tidy up after it', 'Ten minutes of tidying after each run'])).toEqual([])
  expect(asked(['Half a minute of CPU each night', 'About 6 minutes more per full suite run', 'A few seconds added to each CI run', 'A few seconds of test time per push'])).toEqual([])
})

test('#6071: a cost labeled machine time that names a service charged by use is asked about', () => {
  expect(taken(['A nightly export to the warehouse, about 4 minutes', 'About 9 s per run plus an SMS on failure', 'One credit file pull per nightly run', 'One more Lambda invocation per check run', 'About 12 phone lookups per nightly run'])).toEqual([])
})

test('#6071: a cost labeled machine time that names a person or a role as the one doing the work is asked about', () => {
  expect(
    taken([
      'A person checking the report weekly',
      'Someone checks the dashboard every Monday',
      'Dan reads the weekly digest and files what it finds',
      'A human signs off each release',
      'Requires approval from a manager every time',
      'A weekly review of the flagged rows',
      'An on call rotation for the new alert',
      'Rotating the API key every 90 days',
      'A teammate updates the list when a vendor changes',
      'Ten minutes of your time each week',
      'Maintenance of the allowlist as tools change',
      'Keeping the fixture current as the schema changes',
      'A weekly call with the vendor',
      'One more scheduled job to watch',
      'A daily run, and read the alert when it fires',
      'One more nightly run that someone must confirm by noon',
      'About 30 s per push, and the on call engineer is paged when it fails',
      'Fifteen minutes of the operator after each failed run',
      'A designer redraws the icons each release',
      'Priya reads the digest every Friday',
      'Priya looks at each failed run for 5 minutes',
      'An hour a week watching the nightly job',
      '30 minutes a week reading CI logs',
      'About 2 hours for each manual test',
    ]),
  ).toEqual([])
})

test('#6071: a cost labeled machine time that names a plan or tier change, an amount by the month or year, credits or tokens, or a currency is asked about', () => {
  expect(
    taken([
      'An upgrade to the Pro plan',
      'A higher plan on the database host',
      'The next tier of the logging service',
      'One more nightly job, on a bigger plan',
      'About 12 a month for the hosted checker',
      'Costs 12 a month',
      'About 1k a year',
      '20 euros a month',
      '15 pounds a year for the domain',
      'Pennies per run',
      'Two runs a day at 3 rupees each',
      'A few more runs a day, at 2 kr each',
      '$.50 per run',
      '5$ a month',
      '0.5c per call',
      'A few thousand API tokens per review',
      'About 10 s a run plus 3 credits a run',
      'More API calls to the model on each merge',
      'One more model call per message, at the API rate',
      'A second model reading per pull request through the API key',
      'Usage based compute on the hosting account',
      'A quota increase on the maps API',
      'An add on for the error tracker',
      'Rent of one more server',
      'One run a night on a rented GPU',
      'A few more runs a day, each one metered',
      'One more cron on the hosting provider',
    ]),
  ).toEqual([])
})

test('#6071: a no charge that is conditional or limited counts as a price beside a cost labeled machine time', () => {
  expect(
    taken([
      'No fee this year',
      'No charge for the first 1000 calls',
      'No bill until the free tier runs out',
      'Zero cost now, grows with usage',
      'Without any paid plan for now',
      'no extra cost except storage',
      'No new spend beyond the model calls',
      'no cost to us; the client pays',
      'Free for 30 days, then the trial ends',
      'About 4 s per run, no charge up to 500 runs',
      'About 4 s per run, at no cost while it stays under the cap',
      'One check a day, free until the trial ends',
      'One hourly check, no paid service until the pilot is over',
      'About 3 s per run; the first 100 runs a day are free',
      'One more check per push, free during the beta',
    ]),
  ).toEqual([])
})

test('#6071: a no charge with no condition, and a plan already paid for, are not prices beside a cost labeled machine time', () => {
  expect(
    asked([
      'About 1 minute of CPU per suite run, free of charge',
      'A scheduled job every hour, nothing billed',
      'Three more test files, about 9 s per run, at no cost',
      'About 15 s more check time per merge, free of charge',
      'One more check per push, at no cost',
      'One hourly check, no paid service',
      'A few more readings on a plan already paid for',
    ]),
  ).toEqual([])
})

test('#6071: a test, page or table is said by what it is and never by its name, so a name that holds a price word is not read beside a cost labeled machine time', () => {
  expect(
    taken([
      'About 5 s more each time the pricing page test runs',
      'About 2 s more per billing page test',
      'About 6 s per run of the license header scan',
      'About 8 s more per merge for the spending guard test',
      'The fee table test takes 3 s longer',
      'About 2 s more per run of the paid scan',
      'One more seat on the pricing page test account',
      'About 6 s per run, and a fee per seat on the pricing page',
    ]),
  ).toEqual([])
  expect(asked(['About 5 s more each time that test runs', 'About 2 s more test time per test', 'About 6 s per run of the scan', 'About 8 s more check time per merge for the test', 'The test takes 3 s longer'])).toEqual([])
})

test('#6071: each part of a cost labeled machine time is read whole, so words left over after its time or its count mean it is not machine time', () => {
  expect(
    taken([
      'One more scheduled job to monitor',
      'One more nightly job to debug when it breaks',
      'A few more flaky tests to chase',
      'One more check to remember before each release',
      'About 5 minutes after each failed run to rebaseline the snapshots',
      'Two minutes per failed build for the author',
      'A minute per failed run for whoever merged',
      'About 4 min of CI per push on the 8 core runner',
      'About 2 more minutes per build on the 4x machine',
      'One nightly job on its own small server',
      'One read replica for the nightly job',
      'A dedicated test database',
      'About 20 more runs a day against the budget',
      'About 20 more runs a day on the premium model',
      'About 40 more build minutes a week, over the free allowance',
      'About 50 more build minutes a week from the prepaid pack',
      'About 6 more minutes per build past the free limit',
      'A few more model runs per pull request, each costing a little',
      'A few more model runs per pull request, cheap but not free',
      'About 3 min of checks per push, free, while the repo stays public',
      'One more hourly job to keep an eye on',
      'About 30 s per push on the fast lane runners',
      'Three more tests for the intern to maintain',
      'About 2 min per build beyond what the allowance covers',
      'One more nightly job in the queue we share with billing',
      'Ten minutes a week tuning the threshold of the check',
      'Priya skims each failed run for 5 minutes',
      'About 20 s more for the model to review each diff',
    ]),
  ).toEqual([])
})

test('#6071: a short second part of a cost labeled machine time gets no pass for being short', () => {
  expect(
    taken([
      'One more nightly job, extra RAM',
      'One more nightly job and extra RAM',
      'One more nightly job with extra RAM',
      'One more check per release plus QA sign-off',
      'One more hourly check plus runbook updates',
      'One nightly job plus weekly cleanup',
      'One more nightly job, bigger disk',
      'One more nightly job and Sentry',
      'One more nightly job, Pro',
      'One more nightly job plus overtime',
      'One more nightly job, free',
    ]),
  ).toEqual([])
})

test('#6071: the words about a plan are set aside only where they say the plan is already paid for or already used by this work', () => {
  expect(
    taken([
      'About 40 more builds a week on the plan above ours',
      'One more nightly job on the plan we would move to',
      'One more nightly job within the plan for bigger teams',
      'One more nightly job under our plan',
      'One more nightly job on our plan B',
      'One more nightly job on the plan',
      'One more nightly job on the plan above ours, which we already have',
      'One more nightly job on the plan a bigger team already uses',
    ]),
  ).toEqual([])
  expect(
    asked([
      'A few more readings on a plan already paid for',
      'Three more readings per pull request on the plan we already pay for',
      'A few more readings on each pull request over 150 KB, on the plan these checks already use',
      'One more reading per merge, on the plan already paid for',
    ]),
  ).toEqual([])
})

test('#6071: no name for a thing is read in a cost labeled machine time, before a word for machine work or anywhere else', () => {
  expect(asked(['About 3 min of check time per gate run until it is on', 'About 2 s more test time per browser test', 'One more build per merge', 'About 1 minute more of run time per database run'])).toEqual([])
  expect(
    taken([
      'About 3 min of check time per money gate run until it is on',
      'About 2 s more per billing page test',
      'One more lessons index build per merge',
      'About 1 minute more per DB replay run',
      'One paid check per merge',
      'About 2 hours for each manual test',
      'One more hosted scan per push',
      'About 5 minutes of QA checks per release build',
      'One more premium model run per pull request',
      'One more dedicated runner job per push',
      'About 3 min of check time per money gate run for the money team',
      'About 2 s more each time the refund fee table test runs',
      'One more seats table row count check per push',
      'One more 4x build per push',
      'One more pull request a week',
      'One more deploy a week',
    ]),
  ).toEqual([])
})

test('#6071: a part of a cost labeled machine time reads as machine time with the qualifiers of the fixed set after its time or its count', () => {
  expect(
    asked([
      'About 10 more seconds of CI per pull request on the public repository',
      'Slightly longer test runs, about 4 s',
      'A third reading per pull request',
      'A few more readings on each pull request over 150 KB',
      'One more job in the nightly cron, about a minute',
      'About 8 s more hook time per session start, measured',
      'Up to 2 minutes more per full suite run',
      'An hourly check, a few seconds each',
      'About 10 more build minutes per push',
      'A few CI minutes per merge',
      'none (a few seconds of build time)',
    ]),
  ).toEqual([])
  expect(
    taken([
      'About 10 more seconds of CI per pull request on the private repository',
      'About 3 min of check time per gate run until the trial ends',
      'A few more readings on each pull request over 150 dollars',
      'About 8 s more hook time per session start, billed',
      'An hourly sync check, a few seconds each',
      'none (a seat on the plan)',
    ]),
  ).toEqual([])
})

test('#6071: a cost labeled machine time that runs past 300 characters is not read, and the refusal says how long one may be', KIT, async ($, on) => {
  const cost = `About 3 s per run${', one more check per push'.repeat(12)}`
  expect(cost.length).toBeGreaterThan(300)
  expect(taken([cost])).toEqual([])
  await opened($, on)
  const r = await tool($, OFFER_TOOL, { tool_use_id: 'o1', ...costing(cost, 'machine time') })
  expect(r.deny).toContain('a cost of machine time is said in at most 300 characters')
})

test('#6071: a part of a cost labeled machine time that says a time and how often, and names no machine work, is not machine time, whatever stands in the other parts', () => {
  expect(
    taken([
      'Two hours a week',
      'An hour a week on the nightly job',
      'Ten minutes a week for the weekly full suite',
      'Two hours a week on this Mac',
      'About 10 minutes each morning',
      'A few minutes a day, under an hour a week',
      'About 40 s more per merge',
      'One more check per release, half an hour a week',
      'One more nightly job, 20 minutes per session',
    ]),
  ).toEqual([])
  expect(asked(['One more nightly job, about 2 minutes', 'Two more test files, about 6 s per run', 'About 40 s more check time per merge', 'About 40 s more per push', 'About 8 s more per session start, measured', 'One more check per release of half an hour a week'])).toEqual([])
})

const offeredLine = (id: string, costKinds: object) =>
  JSON.stringify(lineOf('offered', NOW - 7_200_000, 's1', false, { offer: id, kindOfWork: 'new feature', whatItIsFor: 'customer screen', recommended: 'bigger', costKinds }))

test('#6071: the weekly review counts the picks his standing answer made of a version that costs machine time', () => {
  const out = review([
    offeredLine('s1', { asked: 'none', bigger: 'machine time' }),
    offeredLine('s2', { asked: 'machine time', bigger: 'none' }),
    offeredLine('s3', { asked: 'machine time', bigger: 'none' }),
    offeredLine('p1', { asked: 'none', bigger: 'machine time' }),
    picked('s1', { by: 'standing' }),
    picked('s2', { by: 'standing' }),
    picked('s3', { by: 'standing', picked: 'asked', recommended: 'asked' }),
    picked('s4', { by: 'standing' }),
    picked('p1'),
  ])
  expect(out).toContain('Decided by his standing answer: 4, 2 of them for a version whose recurring cost is machine time. Of 3 bigger ones')
})
