import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { RECOMMEND_TOOL } from '../hooks/owed.ts'
import { lineOf } from '../hooks/records.ts'
import { reviewLines, tally, type Source } from '../hooks/review.ts'
import { whosePick } from '../hooks/standing-answers.ts'
import { NONE, TWO, withPath } from './fixtures.ts'
import { FORMAT_4_JUDGE } from './stored-format-4.ts'
import { APP, KIT, ask, handed, offer, onBranch, said, start, treeWorld, type R, type T$ } from './world.ts'

const CLAIM = 'mcp__bigger-is-better__claim'
const ENTRY = { said: 'always take what you recommend', on: '2026-12-01' }
const standing = (...choices: string[]) => JSON.stringify({ choices: Object.fromEntries(choices.map(c => [c, ENTRY])) })
const PLAIN = [
  ['bigger.removes', []],
  ['bigger.recurringCost', 'none'],
].reduce((o, [path, value]) => withPath(o, path as string, value), TWO as Record<string, unknown>)
const ALERT = { ...PLAIN, whatItIsFor: 'alert or automated message', subject: 'the Slack alert for a failed job' }
const both = (asked: string[], bigger: string[]) => withPath(withPath(PLAIN, 'asked.removes', asked), 'bigger.removes', bigger)
type Kept = { state: string; picked?: Record<string, unknown> }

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
  ['the job is a Slack alert', ALERT],
  ['the job is an alert and the offer speaks of the text it shows', withPath(ALERT, 'bigger.what', 'Shorten the text the alert shows, and name the page the reader opens.')],
  ['the job is an alert about customers that is sent to nobody outside', withPath(ALERT, 'bigger.what', 'Post the count of customers whose call failed.')],
  ['the job is a Slack alert and both take the same things away', { ...ALERT, ...both(['The hourly line'], ['The hourly line']), whatItIsFor: ALERT.whatItIsFor, subject: ALERT.subject }],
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
  ['is an alert sent by email', withPath(ALERT, 'bigger.what', 'Email the team lead when the nightly job fails.')],
  ['is an alert sent as a text message', withPath(ALERT, 'asked.what', 'Send a text message when the nightly job fails.')],
  ['is an alert sent by text', withPath(ALERT, 'asked.plan', 'When the job fails, whoever is on call is told by text.')],
  ['is an alert that texts whoever is on call', withPath(ALERT, 'bigger.what', 'Text the on-call person when the nightly job fails.')],
  ['is an alert that is a text', withPath(ALERT, 'bigger.what', 'Send whoever is on call a text when the nightly job fails.')],
  ['is an alert that pages somebody', withPath(ALERT, 'bigger.what', 'Page the on-call person when the nightly job fails.')],
  ['is an alert made as a phone call', withPath(ALERT, 'bigger.what', 'Make a phone call when the nightly job fails.')],
  ['is an alert posted to Teams', withPath(ALERT, 'bigger.what', 'Post to Microsoft Teams when the nightly job fails.')],
  ['is an automated message to a customer, with no channel named', withPath(ALERT, 'bigger.what', 'Send an automated message to the customer when the job fails.')],
  ['is a reminder that tells customers something', withPath(ALERT, 'bigger.what', 'Remind each customer the day before.')],
  ['is an alert whose subject says it is an SMS', withPath(ALERT, 'subject', 'the SMS and Slack reminder')],
  ['is an alert that never says where it is sent', withPath(ALERT, 'subject', 'the alert for a failed job')],
  ['is an alert sent some way no list names', { ...withPath(ALERT, 'bigger.what', 'Call the on-call person when the nightly job fails.'), subject: 'the alert for a failed job' }],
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
