import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { CUT_MARK, asked, askedPicker, dialogText } from '../hooks/asked.ts'
import { handedKey } from '../hooks/handed.ts'
import { askFault, rowsAt } from '../hooks/mod-kit/shown.ts'
import { ROWS_ABOVE_QUESTION, pickerRows } from '../hooks/offer.ts'
import { OWED_SOURCE, releasedParts, urgentParts, type Owed } from '../hooks/owed.ts'
import { tally } from '../hooks/review.ts'
import settledQuestions from './bigger-is-better-questions.fixture.ts'
import { NONE, TWO, TWO_APART } from './fixtures.ts'
import { APP, KIT, KIT_SCOPE_LIVE, T0, T0_DAY, ask, atRest, daysMeasured, offer, onBranch, said, start, treeWorld, type R, type T$, type TW } from './world.ts'

daysMeasured()

// The deeper fix question and the on return questions, each built from parts out of the record of
// the job it is about. An invented app checked out at /w/app; every name, day and figure is made up.

const URGENT = 'mcp__bigger-is-better__urgent'
const RELEASE = 'mcp__bigger-is-better__release'
const RECOMMEND = 'mcp__bigger-is-better__recommend'
const OFFER = 'mcp__bigger-is-better__offer'
const CLAIM = 'mcp__bigger-is-better__claim'
const HOUR = 60 * 60 * 1000
const FAILED = 'The bigger is better guard could not '
const FILE = `${APP}/src/signin.ts`
const BROKEN = 'Sign in fails for every agent since the 2 PM deploy.'
const PATCH = { broken: BROKEN, path: FILE }
const NEEDS = 'It is not asked yet: it needs your recommendation first.'
const COULD_NOT_TELL = 'The guard could not tell whether it was built.'
const iso = (ms: number) => new Date(ms).toISOString()

type Call = { questions: Record<string, unknown>[]; metadata: { source: string } }
const tool = async ($: T$, name: string, input: object, extra: object = {}) => (await $.tool.call({ tool: name, tool_use_id: 't1', ...input, ...extra } as never)) as R
/** A turn's end, with what the guard does off its path settled. */
const end = async ($: T$, w: TW, active = false) => {
  const r = (await ($ as unknown as { classic: { Stop: (e: never) => Promise<unknown> } }).classic.Stop({ hook_event_name: 'Stop', stop_hook_active: active } as never)) as { block?: string }
  await w.clock.settle()
  return r
}
/** A world with the invented app checked out on a branch, and a session started. */
const app = async ($: T$, on: Parameters<typeof treeWorld>[1], branch = 'hotfix-signin', issues: number[] = []) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch(branch, issues)
  await start($, w)
  return w
}
/** The merge of the patch's pull request, run by the session and seen by the watcher. */
const merged = async ($: T$, w: TW, branch = 'hotfix-signin', pr = 31) => {
  w.tctl.prs[String(pr)] = { number: pr, state: 'MERGED', headRefName: branch, closingIssuesReferences: [] }
  await w.call($, 'Bash', { command: `gh pr merge ${pr} --squash` })
}
/** The call for a question the guard owes, read out of what it said. */
const callIn = (text: string): Call => {
  const line = text
    .replace('exactly this input: ', 'exactly this input:\n')
    .split('\n')
    .find(l => l.startsWith('{') && l.includes(`"${OWED_SOURCE}:`))
  if (line === undefined) throw new Error(`no call for a question in: ${text}`)
  return JSON.parse(line)
}
/** The session's recommendation on question `id`, as the tool answers it. */
const recommend = async ($: T$, id: string, chose: string, why: string, reply?: string) =>
  (await $.tool.call({ tool: RECOMMEND, tool_use_id: `rec-${id}`, question: id, why, ...(reply !== undefined ? { reply } : {}), recommend: chose } as never)) as R
/** The session's recommendation on question `id`, and the call the guard then hands over. */
const recommended = async ($: T$, id: string, chose: string, why: string, reply?: string): Promise<Call> => {
  const r = await recommend($, id, chose, why, reply)
  expect(r.deny).toBeUndefined()
  return callIn(said(r))
}
const textOf = (call: Call) => String(call.questions[0]?.question)
const labelsOf = (call: Call) => (call.questions[0]?.options as { label: string }[]).map(o => o.label)
const pick = async ($: T$, w: TW, call: object, label: string) => {
  w.ctl.answer = label
  const r = await ask($, call)
  expect(r.deny).toBeUndefined()
  return r
}
/** A call for question `id` that the guard never handed over. */
const unhanded = (id: string) => ({ questions: [{ question: 'Build it?', header: 'Deeper fix', options: [{ label: 'Start the deeper fix', description: '' }, { label: 'Keep the patch', description: '' }], multiSelect: false }], metadata: { source: `${OWED_SOURCE}:${id}` } })
const lines = (w: TW, kind: string) => w.events().filter(l => l.kind === kind)
const kept = (w: TW, id: string) => w.store[`owed:${id}`] as Record<string, unknown> & { parts: { wording: number; facts: string[]; recommend?: object; answers: { chose: string }[] } }
/** Everything the guard wrote to a record file. */
const files = (w: TW) => JSON.stringify([w.decisions(), w.events(), w.errors()])

// ---- The deeper fix ----

test('R1, R2, R3, R4: once the guard sees the patch merge, the deeper fix question is built from parts in the write that marks it due, opens with the patch and the day it merged, and is asked only once the session recommends', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  expect(kept(w, 't1')).toMatchObject({ v: 1 })
  await merged($, w)
  const held = await end($, w)
  expect(held.block).toContain('The bigger is better guard owes Dan 1 question before this turn ends.')
  expect(held.block).toContain(NEEDS)
  expect(kept(w, 't1')).toMatchObject({ v: 4, id: 't1', kind: 'urgent', broken: BROKEN, due: { by: 'merged', pr: 31 }, called: 'the deeper fix after the urgent patch for hotfix-signin in app' })
  expect(lines(w, 'owed-converted')).toMatchObject([{ owed: 't1', from: 1, to: 4 }])
  expect(w.decisions().find(l => l.kind === 'owed-due')).toMatchObject({ owed: 't1', by: 'merged', pr: 31 })
  // R4: with no recommendation no call is handed over, and one made up opens no dialog.
  expect(() => callIn(held.block ?? '')).toThrow()
  const dialogs = w.asked.length
  expect((await ask($, unhanded('t1'))).deny).toContain(NEEDS)
  expect(w.asked).toHaveLength(dialogs)
  const call = await recommended($, 't1', 'deeper', 'The patch only raised the limit.')
  expect(call.questions[0]).toEqual({
    question: [
      'The urgent patch for hotfix-signin in app: build the deeper fix, now that it is merged?',
      '',
      `The patch merged on ${T0_DAY}, as pull request #31.`,
      '',
      'What broke: Sign in fails for every agent since the 2 PM deploy.',
      '',
      'Recommended: Start the deeper fix. The patch only raised the limit.',
    ].join('\n'),
    header: 'Deeper fix',
    options: [
      { label: 'Start the deeper fix (Recommended)', description: '' },
      { label: 'Keep the patch', description: '' },
    ],
    multiSelect: false,
  })
  // R2: one question, and nothing in it words a decision of his.
  expect(textOf(call).match(/\?/g)).toHaveLength(1)
  expect(textOf(call)).not.toMatch(/you (picked|chose|decided)/i)
  const told = await pick($, w, call, 'Keep the patch')
  expect(said(told)).toContain('Dan chose Keep the patch: nothing more is built for it. Recorded on t1.')
  expect(w.decisions().at(-1)).toMatchObject({ kind: 'owed-answered', owed: 't1', owedKind: 'urgent', chose: 'patch', recommended: 'deeper' })
  expect((await end($, w)).block).toBeUndefined()
})

test('choosing the deeper fix tells the session it is a new job that gets its own offer, and is never a pick', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  await merged($, w)
  await end($, w)
  const told = await pick($, w, await recommended($, 't1', 'patch', 'The patch covers it all.'), 'Start the deeper fix')
  expect(said(told)).toContain(`Dan chose Start the deeper fix: it is a new job: work out the fix under the patch, make the offer for it with ${OFFER} and ask him, before its first change. Recorded on t1.`)
  expect(w.decisions().map(l => l.kind)).not.toContain('picked')
})

test('a deeper fix question asked before its patch is seen to merge says so, and is worded again, at a new wording number and with no recommendation, once the merge is seen', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  const early = await ask($, unhanded('t1'))
  expect(early.deny).toContain(NEEDS)
  expect(early.deny).toContain('The urgent patch for hotfix-signin in app: build the deeper fix, before the guard has seen it merge?')
  expect(early.deny).toContain(`The patch was declared on ${T0_DAY}, and the guard has not seen it merge.`)
  expect(kept(w, 't1')).toMatchObject({ v: 4 })
  expect(kept(w, 't1').due).toBeUndefined()
  await recommended($, 't1', 'patch', 'Nothing else is broken.')
  const before = kept(w, 't1').parts.wording
  await merged($, w)
  const held = await end($, w)
  expect(held.block).toContain(NEEDS)
  expect(held.block).toContain('now that it is merged?')
  expect(kept(w, 't1').parts.wording).toBe(before + 1)
  expect(kept(w, 't1').parts.recommend).toBeUndefined()
  expect(lines(w, 'owed-converted')).toHaveLength(1)
})

// ---- On return ----

/** The Mac asleep, an offer made and released as asked, and Dan back. `commits` holds when each commit on the branch was made. */
const released = async ($: T$, on: Parameters<typeof treeWorld>[1], input: object, commits: string[] = [], over: object = {}) => {
  const w = await app($, on, '12-faster-report', [12])
  w.tctl.asleep = true
  expect((await offer($, input, 'o1')).deny).toBeUndefined()
  expect((await tool($, RELEASE, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  w.trees[APP] = onBranch('12-faster-report', [12], { commits, ...over })
  w.tctl.asleep = false
  return w
}
const BUILT = [iso(T0)]

test('R1, R2, R3, R4: back after a job was built with a bigger version kept, Dan is asked one question that opens with the job, how far it got and the day it went ahead, with what the bigger version risks, costs and gets, once the session recommends', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, TWO, BUILT)
  const held = await end($, w)
  expect(held.block).toContain(NEEDS)
  expect(() => callIn(held.block ?? '')).toThrow()
  expect(kept(w, 't1')).toMatchObject({ v: 4, kind: 'released', offer: 'o1', called: 'what was built as asked while you were asleep for 12-faster-report in app' })
  expect(lines(w, 'owed-converted')).toMatchObject([{ owed: 't1', from: 1, to: 4 }])
  const call = await recommended($, 't1', 'bigger', 'It removes the slow query.')
  expect(call.questions[0]).toEqual({
    question: [
      'The bigger version of making the report page faster: build it as well?',
      '',
      `What you asked for is committed but not merged. It went ahead on ${T0_DAY}, while you slept.`,
      '',
      "Risk: a failed nightly run leaves yesterday's figures",
      '',
      'Recurring cost: one scheduled job a night',
      '',
      'You get: the page loads in 0.4 seconds',
      '',
      'Recommended: Build the bigger version too. It removes the slow query.',
    ].join('\n'),
    header: 'On return',
    options: [
      { label: 'Build the bigger version too (Recommended)', description: '' },
      { label: 'Stop at what was built', description: '' },
    ],
    multiSelect: false,
  })
  expect(textOf(call).match(/\?/g)).toHaveLength(1)
  const told = await pick($, w, call, 'Build the bigger version too (Recommended)')
  expect(said(told)).toContain(`Dan chose Build the bigger version too: it is a new job, and this answer is no pick the claim tool reads: make the offer for it with ${OFFER} and ask him, before its first change.`)
  expect(said(told)).toContain('The bigger version: Precompute the report nightly and serve it from a table. Recorded on t1.')
  expect(w.decisions().at(-1)).toMatchObject({ kind: 'owed-answered', owedKind: 'released', chose: 'bigger', recommended: 'bigger', offer: 'o1' })
  expect(w.decisions().map(l => l.kind)).not.toContain('picked')
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
})

test('stopping at what was built closes the question and builds nothing more', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, TWO, BUILT)
  await end($, w)
  const told = await pick($, w, await recommended($, 't1', 'bigger', 'It removes the slow query.'), 'Stop at what was built')
  expect(said(told)).toContain('Dan chose Stop at what was built: the bigger version is not built. Recorded on t1.')
  expect(kept(w, 't1')).toMatchObject({ answer: { chose: 'keep', recommended: 'bigger' } })
  expect((await end($, w)).block).toBeUndefined()
})

test('R1, R4: back after a job with no bigger version was built, Dan is asked whether to look for one, and the session may recommend either answer', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, NONE, BUILT)
  await end($, w)
  const call = await recommended($, 't1', 'look-again', 'It would check the other exports.')
  expect(call.questions[0]).toEqual({
    question: [
      'The job on 12-faster-report in app: look for a bigger version of it?',
      '',
      `What you asked for is committed but not merged. It went ahead on ${T0_DAY}, while you slept: Retry the nightly export once when the file server refuses it.`,
      '',
      'No bigger version was offered then: one retry covers every refusal in 90 days of the export log, all of which cleared within a minute.',
      '',
      'Recommended: Look for a bigger version. It would check the other exports.',
    ].join('\n'),
    header: 'On return',
    options: [
      { label: 'Look for a bigger version (Recommended)', description: '' },
      { label: 'Leave it as built', description: '' },
    ],
    multiSelect: false,
  })
  const told = await pick($, w, call, 'Leave it as built')
  expect(said(told)).toContain('Dan chose Leave it as built: no bigger version is looked for. Recorded on t1.')
})

test('R4: back after a job with no bigger version was built, the session may as well recommend leaving it as built', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, NONE, BUILT)
  await end($, w)
  expect(labelsOf(await recommended($, 't1', 'keep', 'One retry has covered every refusal so far.'))).toEqual(['Leave it as built (Recommended)', 'Look for a bigger version'])
})

// What the record of the nothing built question says an answer that names a version does: where it is his pick, and where the job is offered again.
const PICK_DOES = 'recorded as your pick on its offer'
const AGAIN_DOES = 'offered to you again first, for your pick'
/** What the record of his answer on t1 says each answer came to: the answers' lines of its one owed-answered line. */
const answeredAs = (w: TW) => {
  const line = w.decisions().filter(l => l.kind === 'owed-answered' && l.owed === 't1')
  expect(line).toHaveLength(1)
  return String(line[0]?.question)
    .split('\n')
    .filter(l => /^(Build|Look) /.test(l))
}
/** No record file says a pick was recorded. */
const noPickSaid = (w: TW) => expect(JSON.stringify(w.decisions())).not.toMatch(/recorded as (your|his) pick/)

test('where nothing was built under a release, the question says so, offers both versions as a choice still to make with the day it was offered as its first fact, and his answer is recorded as his pick on the offer', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, TWO_APART)
  const held = await end($, w)
  expect(held.block).toContain(NEEDS)
  expect(kept(w, 't1')).toMatchObject({ called: 'what was to be built as asked while you were asleep for 12-faster-report in app' })
  const call = await recommended($, 't1', 'bigger', 'It removes the slow query.')
  const text = textOf(call).split('\n')
  expect(text[0]).toBe('No version of making the report page faster was built: build which?')
  expect(text.filter(l => l !== '')[1]).toBe(`It was offered on ${T0_DAY}, while you slept.`)
  for (const row of ['Risk', 'As asked: a stale figure for up to ten minutes', "Bigger: a failed nightly run leaves yesterday's figures", 'Recurring cost', 'Bigger: one scheduled job a night', 'You get (now 3.4 s)', 'As asked: Loads in 3.1 s (9% faster)', 'Bigger: the page loads in 0.4 seconds (88% faster)'])
    expect(text).toContain(row)
  expect(text.at(-1)).toBe('Recommended: Build the bigger version. It removes the slow query.')
  expect(textOf(call)).not.toMatch(/was built on|what was built|built as you asked/i)
  expect(labelsOf(call)).toEqual(['Build the bigger version (Recommended)', 'Build it as asked'])
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
  expect(kept(w, 't1').parts.answers).toMatchObject([{ chose: 'bigger', does: PICK_DOES }, { chose: 'asked', does: PICK_DOES }])
  const told = await pick($, w, call, 'Build it as asked')
  // Rule 1: his answer is his pick on the offer, from him, under the offer's id, in the session he answered in.
  expect(w.store['offer:o1']).toMatchObject({ id: 'o1', state: 'picked', picked: { picked: 'asked', recommended: 'bigger', session: 's1' } })
  expect(said(told)).toContain('Dan chose Build it as asked: it is his pick on offer o1, recorded there from this answer, so that offer is not asked again.')
  expect(said(told)).toContain(`Claim it with ${CLAIM} before the first change, and build the version he asked for (Cache the report query for ten minutes).`)
  expect(said(told)).toContain('Recorded on t1.')
  expect(kept(w, 't1')).toMatchObject({ answer: { chose: 'asked', recommended: 'bigger' } })
  expect(w.decisions().filter(l => l.kind === 'owed-answered')).toMatchObject([{ owedKind: 'released', chose: 'asked', recommended: 'bigger', offer: 'o1' }])
  // The record of his answer is written once the pick is, and says what came of it: the version he chose is his pick, and the other was not chosen.
  const came = ['Build the bigger version: not chosen', `Build it as asked: ${PICK_DOES}`]
  expect(w.decisions().slice(-2).map(l => l.kind)).toEqual(['picked', 'owed-answered'])
  expect(answeredAs(w)).toEqual(came)
  // The line for the pick names the question it came from, and holds the label and the words he read there.
  const line = w.decisions().filter(l => l.kind === 'picked')
  expect(line).toMatchObject([{ offer: 'o1', owed: 't1', picked: 'asked', recommended: 'bigger', label: 'Build it as asked', kindOfWork: 'number goal', whatItIsFor: 'internal tool screen' }])
  expect(String(line[0]?.question)).toContain('No version of making the report page faster was built: build which?')
  expect(String(line[0]?.question).split('\n').slice(-2)).toEqual(came)
})

test('rule 2: once the nothing built answer is recorded as the pick, nothing tells the session to offer again, the offer is refused a second asking, and the claim tool passes the job under it', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, TWO_APART)
  await end($, w)
  const call = await recommended($, 't1', 'asked', 'The cache is enough for now.')
  const told = await pick($, w, call, 'Build the bigger version')
  expect(w.store['offer:o1']).toMatchObject({ state: 'picked', picked: { picked: 'bigger', session: 's1' } })
  expect(said(told)).toContain('build the bigger version (Precompute the report nightly and serve it from a table). It promises: the page loads in 0.4 seconds.')
  expect(said(told)).not.toContain(OFFER)
  expect(said(told)).not.toMatch(/offer for it again|picks once more/)
  // The offer's own picker is not asked again, with whatever words it is sent.
  const dialogs = w.asked.length
  const again = await ask($, { questions: call.questions, metadata: { source: 'bigger-is-better:o1' } })
  expect(again.deny).toContain('Offer o1 was already answered: Dan chose Bigger')
  expect(again.deny).toContain('It is not asked again')
  expect((await offer($, TWO_APART, 'o1')).deny).toContain('Offer o1 was already answered')
  expect(w.asked).toHaveLength(dialogs)
  // The guard holds the job under his pick: the claim passes, and no turn end is held for the question.
  const claimed = await tool($, CLAIM, { offer: 'o1', path: FILE })
  expect(claimed.deny).toBeUndefined()
  expect(said(claimed)).toContain('are now built under offer o1')
  expect(w.decisions().filter(l => l.kind === 'claimed')).toMatchObject([{ offer: 'o1', picked: 'bigger', replaced: [{ what: 'pass', kind: 'released' }] }])
  expect((await end($, w)).block).toBeUndefined()
})

test('where nothing was built and no bigger version was offered, the question asks whether to build it as asked, and Build it as asked is recorded as his pick that the one version goes ahead', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, NONE)
  await end($, w)
  const call = await recommended($, 't1', 'asked', 'The export still fails each night.')
  expect(textOf(call).split('\n')[0]).toBe('The job on 12-faster-report in app was not built: build it as asked?')
  expect(textOf(call)).toContain(`It was offered on ${T0_DAY}, while you slept: Retry the nightly export once when the file server refuses it.`)
  expect(labelsOf(call)).toEqual(['Build it as asked (Recommended)', 'Look for a bigger version'])
  const told = await pick($, w, call, 'Build it as asked (Recommended)')
  expect(w.store['offer:o1']).toMatchObject({ state: 'picked', picked: { picked: 'none-bigger-confirmed', recommended: 'none-bigger', session: 's1' } })
  expect(said(told)).toContain('it is his pick on offer o1')
  expect(said(told)).toContain('build the version he asked for (Retry the nightly export once when the file server refuses it).')
  expect(answeredAs(w)).toEqual([`Build it as asked: ${PICK_DOES}`, 'Look for a bigger version: a new job, offered to you once worked out'])
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toBeUndefined()
})

test('where nothing was built and no bigger version was offered, Look for a bigger version is no pick: the offer still waits, the session is told it is a new job, and the record of his answer says no pick was recorded', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, NONE)
  await end($, w)
  expect(kept(w, 't1').parts.answers).toMatchObject([{ chose: 'asked', does: PICK_DOES }, { chose: 'look-again' }])
  const told = await pick($, w, await recommended($, 't1', 'asked', 'The export still fails each night.'), 'Look for a bigger version')
  expect(said(told)).toContain('Dan chose Look for a bigger version: he does not accept that there is none. It is a new job')
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
  expect(w.decisions().map(l => l.kind)).not.toContain('picked')
  expect(answeredAs(w)).toEqual(['Build it as asked: not chosen', 'Look for a bigger version: a new job, offered to you once worked out'])
  noPickSaid(w)
})

// ---- Rule 3: a pick is written from nothing but Dan's own answer in the dialog ----

/** A release nothing was built under, back, with the session's recommendation given: the call that asks, and what stands as no pick. */
const toPick = async ($: T$, on: Parameters<typeof treeWorld>[1], recommend = 'bigger') => {
  const w = await released($, on, TWO_APART)
  await end($, w)
  const call = await recommended($, 't1', recommend, 'It removes the slow query.')
  const unpicked = () => {
    expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
    expect((w.store['offer:o1'] as { picked?: unknown }).picked).toBeUndefined()
    expect(w.decisions().map(l => l.kind)).not.toContain('picked')
  }
  /** The control: his own answer in the dialog is then recorded as the pick, so the pick was there to be written. */
  const thenPicked = async (from: Call = call, label = 'Build the bigger version (Recommended)') => {
    await pick($, w, from, label)
    expect(w.store['offer:o1']).toMatchObject({ state: 'picked', picked: { picked: 'bigger', session: 's1' } })
  }
  return { w, call, unpicked, thenPicked }
}
const REFUSED_CLAIM = "Offer o1 still waits on Dan's choice"

test("rule 3: the session's recommendation of a version is no pick, and the claim tool refuses the job until Dan answers", KIT_SCOPE_LIVE, async ($, on) => {
  const { w, unpicked, thenPicked } = await toPick($, on)
  expect(kept(w, 't1').parts.recommend).toMatchObject({ chose: 'bigger' })
  unpicked()
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toContain(REFUSED_CLAIM)
  await thenPicked()
})

test('rule 3: words Dan typed at the nothing built question are no pick, a version named in them included', KIT_SCOPE_LIVE, async ($, on) => {
  const { w, call, unpicked, thenPicked } = await toPick($, on)
  for (const typed of ['Build the bigger version', 'build the bigger version (recommended) please', 'the bigger one', 'bigger']) {
    w.store['owed:t1'] = { ...kept(w, 't1'), parts: { ...kept(w, 't1').parts, typed: [] } }
    w.ctl.answer = typed
    expect((await ask($, call)).deny).toBeUndefined()
    expect(kept(w, 't1').answer).toBeUndefined()
    unpicked()
  }
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toContain(REFUSED_CLAIM)
  await thenPicked(await recommended($, 't1', 'bigger', 'It removes the slow query.', 'Yes, the bigger one is the nightly table.'))
})

test('rule 3: a call under the question that carries other words, answers already filled in, or comes from a subagent is refused before Dan is asked, and records no pick', KIT_SCOPE_LIVE, async ($, on) => {
  const { w, call, unpicked, thenPicked } = await toPick($, on)
  const dialogs = w.asked.length
  w.ctl.answer = 'Build the bigger version (Recommended)'
  const question = call.questions[0] as { question: string; options: { label: string; description: string }[] }
  const reworded = { ...call, questions: [{ ...question, question: question.question.replace('build which?', 'build the bigger one?') }] }
  const relabeled = { ...call, questions: [{ ...question, options: question.options.map(o => ({ ...o, label: o.label.replace(' (Recommended)', '') })) }] }
  for (const sent of [reworded, relabeled]) expect((await ask($, sent)).deny).toContain('This is not the question the bigger is better guard worded for t1')
  expect((await ask($, { ...call, answers: { [question.question]: 'Build the bigger version (Recommended)' } })).deny).toContain('without answers already filled in')
  expect((await ask($, call, { agentId: 'a1' })).deny).toContain('Only the main session asks Dan a question the guard owes him')
  expect(w.asked).toHaveLength(dialogs)
  expect(kept(w, 't1').answer).toBeUndefined()
  unpicked()
  await thenPicked()
})

test("rule 3: the same words asked outside the guard's source, where a session can fill in any answer, record no pick", KIT_SCOPE_LIVE, async ($, on) => {
  const { w, call, unpicked, thenPicked } = await toPick($, on)
  w.ctl.answer = 'Build the bigger version (Recommended)'
  for (const metadata of [undefined, { source: 'bigger-is-better-owed' }, { source: 'area-check:t1' }]) expect((await ask($, { questions: call.questions, ...(metadata !== undefined ? { metadata } : {}) })).deny).toBeUndefined()
  expect(kept(w, 't1').answer).toBeUndefined()
  unpicked()
  await thenPicked()
})

test('rule 3: a dialog that answers for other words than the guard sent, or closes by itself, records no answer and no pick', KIT_SCOPE_LIVE, async ($, on) => {
  const { w, call, unpicked, thenPicked } = await toPick($, on)
  w.ctl.drawnAs = 'No version of making the report page faster was built: build the bigger one?'
  const other = await pick($, w, call, 'Build the bigger version (Recommended)')
  expect(said(other)).toContain('the dialog answered for other words than the guard sent')
  w.ctl.drawnAs = undefined
  expect(kept(w, 't1').answer).toBeUndefined()
  unpicked()
  w.ctl.answer = 'afk'
  expect(said(await ask($, call))).toContain('Dan did not answer')
  unpicked()
  await thenPicked()
})

test('rule 3: an answer to a question worded from an offer that has since changed is recorded on the question and is no pick, and the session is told to make the offer again', KIT_SCOPE_LIVE, async ($, on) => {
  const { w, call, unpicked } = await toPick($, on)
  w.ctl.whileOpen = () => {
    const s = w.store['offer:o1'] as { offer: { bigger: { risk: string } } }
    w.store['offer:o1'] = { ...s, offer: { ...s.offer, bigger: { ...s.offer.bigger, risk: 'every figure on the page is a day old' } } }
    w.ctl.whileOpen = undefined
  }
  const told = await pick($, w, call, 'Build the bigger version (Recommended)')
  expect(kept(w, 't1')).toMatchObject({ answer: { chose: 'bigger' } })
  unpicked()
  expect(said(told)).toContain(`Dan chose Build the bigger version: nothing was built for it, and this answer could not be recorded as his pick on offer o1: make the offer for it again with ${OFFER} and ask him, before its first change.`)
  expect(said(told)).not.toContain('it is his pick')
  expect(lines(w, 'owed-pick-none')).toMatchObject([{ owed: 't1', offer: 'o1', why: 'other-words' }])
  // The question said his answer would be his pick, and the record of his answer says what came of it instead.
  expect(kept(w, 't1').parts.answers).toMatchObject([{ chose: 'bigger', does: PICK_DOES }, { chose: 'asked', does: PICK_DOES }])
  expect(answeredAs(w)).toEqual([`Build the bigger version: ${AGAIN_DOES}`, 'Build it as asked: not chosen'])
  noPickSaid(w)
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toContain(REFUSED_CLAIM)
})

test('rule 3: a question worded while its offer was gone says in its record that the job is offered again, and an answer to it is no pick even once an offer stands under that id', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, TWO_APART)
  const offered = w.store['offer:o1']
  delete w.store['offer:o1']
  await end($, w)
  expect(kept(w, 't1').parts.answers).toMatchObject([{ chose: 'bigger', does: AGAIN_DOES }, { chose: 'asked', does: AGAIN_DOES }])
  const call = await recommended($, 't1', 'bigger', 'It removes the slow query.')
  // He is shown it once, so its words stand from here on.
  w.ctl.answer = 'afk'
  await ask($, call)
  w.store['offer:o1'] = offered
  const told = await pick($, w, call, 'Build the bigger version (Recommended)')
  expect(said(told)).toContain(`this answer is no pick the claim tool reads: make the offer for it again with ${OFFER} and ask him, before its first change.`)
  expect(w.store['offer:o1']).toEqual(offered)
  expect(w.decisions().map(l => l.kind)).not.toContain('picked')
  expect(lines(w, 'owed-pick-none')).toMatchObject([{ owed: 't1', offer: 'o1', why: 'other-words' }])
  expect(answeredAs(w)).toEqual([`Build the bigger version: ${AGAIN_DOES}`, `Build it as asked: ${AGAIN_DOES}`])
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
})

test('a nothing built answer whose offer is gone from the store is recorded on the question, is no pick, and is said as no failure', KIT_SCOPE_LIVE, async ($, on) => {
  const { w, call } = await toPick($, on)
  w.ctl.whileOpen = () => {
    delete w.store['offer:o1']
    w.ctl.whileOpen = undefined
  }
  const told = await pick($, w, call, 'Build the bigger version (Recommended)')
  expect(kept(w, 't1')).toMatchObject({ answer: { chose: 'bigger' } })
  expect(said(told)).toContain(`could not be recorded as his pick on offer o1: make the offer for it again with ${OFFER} and ask him`)
  expect(w.store['offer:o1']).toBeUndefined()
  expect(lines(w, 'owed-pick-none')).toMatchObject([{ owed: 't1', offer: 'o1', why: 'gone' }])
  expect(answeredAs(w)).toEqual([`Build the bigger version: ${AGAIN_DOES}`, 'Build it as asked: not chosen'])
  noPickSaid(w)
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
})

// A stored offer answered Look for a bigger version at its own picker: only an offer of one version reads so.
const declinedSince = (s: object) => ({ ...s, state: 'declined', declined: { at: iso(T0), session: 's0' } })
for (const [what, why, input, since, came] of [
  [
    'comes to take something away',
    'removes',
    TWO_APART,
    (s: { offer: { bigger: object } }) => ({ ...s, offer: { ...s.offer, bigger: { ...s.offer.bigger, removes: ['the refresh button'] } } }),
    ['Build the bigger version: not chosen', `Build it as asked: ${AGAIN_DOES}`],
  ],
  ['comes to hold what the guard cannot read', 'unread', TWO_APART, declinedSince, ['Build the bigger version: not chosen', `Build it as asked: ${AGAIN_DOES}`]],
  ['is answered Look for a bigger version at its own picker', 'declined', NONE, declinedSince, [`Build it as asked: ${AGAIN_DOES}`, 'Look for a bigger version: a new job, offered to you once worked out']],
] as const)
  test(`a nothing built answer on an offer that ${what} while the dialog is open is no pick: the session is told to make the offer again, and the record of his answer says so`, KIT_SCOPE_LIVE, async ($, on) => {
    const w = await released($, on, input)
    await end($, w)
    const call = await recommended($, 't1', 'asked', 'The cache is enough for now.')
    expect(kept(w, 't1').parts.answers.find(a => a.chose === 'asked')).toMatchObject({ does: PICK_DOES })
    w.ctl.whileOpen = () => {
      w.store['offer:o1'] = since(w.store['offer:o1'] as never)
      w.ctl.whileOpen = undefined
    }
    const told = await pick($, w, call, 'Build it as asked (Recommended)')
    expect(kept(w, 't1')).toMatchObject({ answer: { chose: 'asked' } })
    expect((w.store['offer:o1'] as { picked?: unknown }).picked).toBeUndefined()
    expect(w.decisions().map(l => l.kind)).not.toContain('picked')
    expect(said(told)).toContain(`Dan chose Build it as asked: nothing was built for it, and this answer could not be recorded as his pick on offer o1: make the offer for it again with ${OFFER} and ask him, before its first change.`)
    expect(lines(w, 'owed-pick-none')).toMatchObject([{ owed: 't1', offer: 'o1', why }])
    expect(answeredAs(w)).toEqual([...came])
    noPickSaid(w)
  })

for (const [label, same] of [['Build the bigger version (Recommended)', true], ['Build it as asked', false]] as const)
  test(`a nothing built answer given after the offer's own picker was answered changes nothing on the offer: ${same ? 'the same version is said as the pick it already holds' : 'another version is said with both answers'}`, KIT_SCOPE_LIVE, async ($, on) => {
    const { w, call } = await toPick($, on)
    const before = w.decisions().length
    w.ctl.whileOpen = () => {
      const s = w.store['offer:o1'] as object
      w.store['offer:o1'] = { ...s, state: 'picked', picked: { picked: 'bigger', recommended: 'bigger', at: iso(T0), session: 's0' } }
      w.ctl.whileOpen = undefined
    }
    const told = await pick($, w, call, label)
    expect(w.store['offer:o1']).toMatchObject({ state: 'picked', picked: { picked: 'bigger', session: 's0' } })
    expect(w.decisions().slice(before).map(l => l.kind)).toEqual(['owed-answered'])
    if (same) expect(said(told)).toContain('Dan chose Build the bigger version: offer o1 already holds this pick of his')
    else {
      expect(said(told)).toContain('Dan chose Build it as asked, and offer o1 was already answered: Dan chose Bigger (Recommended).')
      expect(said(told)).toContain('Nothing is changed on the offer and no pick is recorded from this answer.')
    }
    expect(lines(w, 'owed-pick-none').at(-1)).toMatchObject({ owed: 't1', offer: 'o1', why: same ? 'already-picked' : 'answered-otherwise' })
    expect(kept(w, 't1')).toMatchObject({ answer: { chose: same ? 'bigger' : 'asked' } })
    // The record of his answer says what the offer already held, and never that this answer was recorded as his pick.
    expect(answeredAs(w)).toEqual(
      same ? ['Build the bigger version: already your pick on its offer', 'Build it as asked: not chosen'] : ['Build the bigger version: not chosen', 'Build it as asked: no pick, as its offer holds another pick of yours'],
    )
    noPickSaid(w)
  })

// The offer's own picker answered in another session between the read that finds the offer waiting
// and the write of this pick: the first read after the dialog opens is that read, and every later
// one finds the offer as that session left it. `writes` counts what is written over it after.
const pickedBetween = (w: TW, picked: 'bigger' | 'asked') => {
  const seen = { writes: 0 }
  w.ctl.whileOpen = () => {
    const waiting = w.store['offer:o1'] as object
    const answered = { ...waiting, state: 'picked', picked: { picked, recommended: 'bigger', at: iso(T0), session: 's0' } }
    // One read of the store can look at the key more than once, so the offer is answered once that read is over.
    let read: 'none' | 'first' | 'over' = 'none'
    const first = () => {
      if (read === 'none') {
        read = 'first'
        void Promise.resolve().then(() => {
          read = 'over'
        })
      }
      return read !== 'over'
    }
    Object.defineProperty(w.store, 'offer:o1', {
      configurable: true,
      enumerable: true,
      get: () => (first() ? waiting : answered),
      set: () => {
        seen.writes += 1
      },
    })
    w.ctl.whileOpen = undefined
  }
  return seen
}

test('#4553 R1 R3: a nothing built answer the question came to hold while its dialog was open is said as recorded, and where its offer still waits the pick is written from this dialog, once', KIT_SCOPE_LIVE, async ($, on) => {
  const { w, call } = await toPick($, on)
  const before = w.decisions().length
  let after: unknown
  w.ctl.whileOpen = () => {
    // Another session's dialog stored his answer, which takes the record of an open dialog off with it, and was cut before it wrote the pick.
    const q = kept(w, 't1')
    after = { ...atRest(q), answer: { at: iso(T0), session: 's2', chose: 'bigger', wording: q.parts.wording, recommended: 'bigger' } }
    w.store['owed:t1'] = after
    w.ctl.whileOpen = undefined
  }
  const told = await pick($, w, call, 'Build the bigger version (Recommended)')
  expect(w.store['owed:t1']).toEqual(after)
  expect(w.store['offer:o1']).toMatchObject({ state: 'picked', picked: { picked: 'bigger', session: 's1' } })
  expect(w.decisions().slice(before).map(l => l.kind)).toEqual(['picked'])
  expect(said(told)).toContain('Dan chose Build the bigger version: it is his pick on offer o1, recorded there from this answer, so that offer is not asked again.')
  expect(said(told)).toContain('Recorded on t1. The question already held this answer of his when this dialog was answered, so nothing was written to it and it is not asked again.')
  expect(lines(w, 'owed-answer-stood')).toMatchObject([{ owed: 't1', chose: 'bigger' }])
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
})

for (const [held, same] of [['bigger', true], ['asked', false]] as const)
  test(`#4553 ${same ? 'R1' : 'R2'} R3: a nothing built answer whose offer comes to hold ${same ? 'that same pick' : 'another pick'} between the read and the write of his pick writes nothing over it, and ${same ? 'is said as the pick the offer already holds' : 'is said as no pick recorded'}`, KIT_SCOPE_LIVE, async ($, on) => {
    const { w, call } = await toPick($, on)
    const before = w.decisions().length
    const seen = pickedBetween(w, held)
    const logged = w.logs.length
    const told = await pick($, w, call, 'Build the bigger version (Recommended)')
    expect(seen.writes).toBe(0)
    expect(w.store['offer:o1']).toMatchObject({ state: 'picked', picked: { picked: held, session: 's0' } })
    expect(kept(w, 't1')).toMatchObject({ answer: { chose: 'bigger' } })
    expect(w.decisions().slice(before).map(l => l.kind)).toEqual(['owed-answered'])
    if (same) {
      expect(w.logs).toHaveLength(logged)
      expect(said(told)).toContain('Dan chose Build the bigger version: offer o1 already holds this pick of his, so it is not asked again.')
      expect(said(told)).not.toMatch(/not recorded|no pick is recorded/)
      expect(lines(w, 'owed-pick-none').at(-1)).toMatchObject({ owed: 't1', offer: 'o1', why: 'already-picked' })
      expect(answeredAs(w)).toEqual(['Build the bigger version: already your pick on its offer', 'Build it as asked: not chosen'])
    } else {
      expect(said(told)).toContain(`${FAILED}record Dan's pick on offer o1 from his answer on t1 (the offer was answered while his answer was being recorded (Offer o1 was already answered: Dan chose As asked. The answer refused here is Bigger (Recommended).)), so his answer stands on the question and no pick is recorded`)
      expect(said(told)).toContain('Tell him in one line that his pick was not recorded.')
      expect(said(told)).not.toContain('already holds this pick of his')
    }
    noPickSaid(w)
  })

for (const [held, same] of [['asked', false], ['bigger', true]] as const)
  test(`#4581 ${same ? 'R3' : 'R1 R2'}: a nothing built answer whose offer the offer's own picker answers ${same ? 'the same' : 'As asked'} between the read of the offer and the write of his pick ${same ? 'is said as the pick the offer already holds, and that first write stands' : 'is refused as a conflict: the first pick stands and no pick is said as recorded'}`, KIT_SCOPE_LIVE, async ($, on) => {
    const { w, call } = await toPick($, on)
    const before = w.decisions().length
    // Another session's pick lands after this hook has read the offer as waiting, right before its own write.
    const first = { ...(w.store['offer:o1'] as object), state: 'picked', picked: { picked: held, recommended: 'bigger', at: iso(T0), session: 's0' } }
    w.tctl.race = { key: 'offer:o1', value: first }
    const logged = w.logs.length
    const told = await pick($, w, call, 'Build the bigger version (Recommended)')
    // The pick that landed first is the one the store holds, by the session that wrote it.
    expect((w.store['offer:o1'] as { picked?: unknown }).picked).toEqual(first.picked)
    expect(w.store['offer:o1']).toEqual(first)
    expect(w.tctl.race === undefined).toBe(true)
    expect(kept(w, 't1')).toMatchObject({ answer: { chose: 'bigger' } })
    expect(w.decisions().slice(before).map(l => l.kind)).toEqual(['owed-answered'])
    if (same) {
      expect(w.logs).toHaveLength(logged)
      expect(said(told)).toContain('Dan chose Build the bigger version: offer o1 already holds this pick of his, so it is not asked again.')
      expect(said(told)).not.toMatch(/not recorded|no pick is recorded/)
      expect(lines(w, 'owed-pick-none').at(-1)).toMatchObject({ owed: 't1', offer: 'o1', why: 'already-picked' })
    } else {
      expect(said(told)).toContain(`${FAILED}record Dan's pick on offer o1 from his answer on t1 (the offer was answered while his answer was being recorded (Offer o1 was already answered: Dan chose As asked. The answer refused here is Bigger (Recommended).)), so his answer stands on the question and no pick is recorded`)
      expect(said(told)).toContain('Tell him in one line that his pick was not recorded.')
      expect(said(told)).not.toMatch(/already holds this pick of his|it is his pick on offer o1/)
    }
    noPickSaid(w)
  })

test('a pick the store does not keep is said as a failure: the answer stands on the question, no pick is recorded, and the session is told to make the offer again', KIT_SCOPE_LIVE, async ($, on) => {
  const { w, call, unpicked } = await toPick($, on)
  // The store takes the write of the offer and does not keep it.
  const waiting = w.store['offer:o1']
  Object.defineProperty(w.store, 'offer:o1', { get: () => waiting, set: () => undefined, enumerable: true, configurable: true })
  const told = await pick($, w, call, 'Build the bigger version (Recommended)')
  expect(kept(w, 't1')).toMatchObject({ answer: { chose: 'bigger' } })
  unpicked()
  expect(w.logs.filter(l => l.startsWith(`${FAILED}record Dan's pick on offer o1 from his answer on t1`))).toHaveLength(1)
  expect(said(told)).toContain(`this answer could not be recorded as his pick on offer o1: make the offer for it again with ${OFFER} and ask him`)
  expect(said(told)).not.toContain('it is his pick')
  expect(answeredAs(w)).toEqual([`Build the bigger version: ${AGAIN_DOES}`, 'Build it as asked: not chosen'])
  noPickSaid(w)
})

// ---- Rule 4: a pick is written from an on return answer only when no version offered takes away or deletes anything ----

const NO_PICK_READ = `nothing was built for it, and this answer is no pick the claim tool reads: make the offer for it again with ${OFFER} and ask him, before its first change. He picks once more there.`
/** What stands once an answer that names a version was given on an offer a version of which takes something away: his answer on the question, and no pick. */
const answeredNoPick = async ($: T$, w: TW, told: R, chose: string) => {
  expect(kept(w, 't1')).toMatchObject({ answer: { chose } })
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
  expect((w.store['offer:o1'] as { picked?: unknown }).picked).toBeUndefined()
  expect(w.decisions().map(l => l.kind)).not.toContain('picked')
  expect(said(told)).toContain(NO_PICK_READ)
  expect(said(told)).not.toMatch(/it is his pick|recorded there|already holds this pick|not asked again/)
  expect(lines(w, 'owed-pick-none')).toMatchObject([{ owed: 't1', offer: 'o1', why: 'removes' }])
  expect(JSON.stringify([w.decisions(), w.store['owed:t1']])).not.toMatch(/recorded as (your|his) pick/)
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toContain(REFUSED_CLAIM)
}

for (const [which, input] of [
  ['the bigger version takes something away', TWO],
  ['the bigger version deletes a file and takes nothing else away', { ...TWO_APART, bigger: { ...TWO_APART.bigger, removesPaths: ['src/legacy/query.ts'] } }],
  ['the version asked for takes something away', { ...TWO_APART, asked: { ...TWO_APART.asked, removes: ['the refresh button'] } }],
] as const)
  test(`rule 4: where ${which}, the nothing built question is asked in the same words, its record does not say an answer is his pick, and his answer writes no pick: the session makes the full offer again`, KIT_SCOPE_LIVE, async ($, on) => {
    const w = await released($, on, input)
    await end($, w)
    const call = await recommended($, 't1', 'bigger', 'It removes the slow query.')
    // The question is the one asked of an offer that takes nothing away: three facts, the same labels.
    const text = textOf(call).split('\n')
    expect(text[0]).toBe('No version of making the report page faster was built: build which?')
    expect(text.filter(l => /^(Risk|Recurring cost|You get|Takes away|Deletes)/.test(l))).toEqual(['Risk', 'Recurring cost', 'You get (now 3.4 s)'])
    expect(labelsOf(call)).toEqual(['Build the bigger version (Recommended)', 'Build it as asked'])
    expect(kept(w, 't1').parts.answers).toMatchObject([{ chose: 'bigger', does: AGAIN_DOES }, { chose: 'asked', does: AGAIN_DOES }])
    const told = await pick($, w, call, 'Build the bigger version (Recommended)')
    expect(said(told)).toContain('Dan chose Build the bigger version: nothing was built for it')
    await answeredNoPick($, w, told, 'bigger')
  })

test('rule 4: Build it as asked at the one version question is no pick where that version takes something away', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, { ...NONE, asked: { ...NONE.asked, removes: ['the export of the archived accounts'] } })
  await end($, w)
  const call = await recommended($, 't1', 'asked', 'The export still fails each night.')
  expect(textOf(call).split('\n')[0]).toBe('The job on 12-faster-report in app was not built: build it as asked?')
  expect(labelsOf(call)).toEqual(['Build it as asked (Recommended)', 'Look for a bigger version'])
  expect(kept(w, 't1').parts.answers).toMatchObject([{ chose: 'asked', does: AGAIN_DOES }, { chose: 'look-again' }])
  await answeredNoPick($, w, await pick($, w, call, 'Build it as asked (Recommended)'), 'asked')
})

test('work on the branch that is not committed yet is work built: a checkout of the branch with a changed file is not said to hold nothing', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, TWO, [], { status: ' M src/report.ts' })
  expect((await end($, w)).block).toContain('The bigger version of making the report page faster: build it as well?')
})

const UNREADABLE: [string, (w: TW) => void][] = [
  ['git cannot list the checkouts', w => void (w.tctl.worktreesFail = true)],
  ['the branch is gone', w => void (w.trees[APP] = onBranch('main'))],
  ['the reading ran out of time, which is also said', w => void (w.tctl.revListOutOfTime = true)],
]
for (const [why, set] of UNREADABLE)
  test(`where the guard cannot read whether anything was built, the question says it could not tell and is never worded as built: ${why}`, KIT_SCOPE_LIVE, async ($, on) => {
    const w = await released($, on, TWO)
    set(w)
    const held = await end($, w)
    expect(`${why}: ${held.block}`).toContain(NEEDS)
    const call = await recommended($, 't1', 'keep', 'Find out first what stands.')
    const text = textOf(call).split('\n')
    expect(text[0]).toBe('The bigger version of making the report page faster: build it?')
    expect(text).toContain(`It went ahead as you asked on ${T0_DAY}, while you slept.`)
    expect(text).toContain(COULD_NOT_TELL)
    expect(`${why}: ${textOf(call)}`).not.toMatch(/was built on|No version|was not built/)
    expect(labelsOf(call)).toEqual(['Leave the job as it stands (Recommended)', 'Build the bigger version'])
    expect(kept(w, 't1')).toMatchObject({ called: 'what was to be built as asked while you were asleep for 12-faster-report in app' })
    expect(w.logs.filter(l => l.startsWith(`${FAILED}read whether anything was built`)).length > 0).toBe(why.startsWith('the reading ran out of time'))
  })

const JOB_BRANCH = '12-faster-report'
const MERGED_PR = [{ number: 31, mergedAt: iso(T0 + HOUR) }]
const wentAhead = (reached: string) => `${reached} It went ahead on ${T0_DAY}, while you slept.`
const worded = async ($: T$, w: TW, chose = 'keep') => {
  await end($, w)
  const call = await recommended($, 't1', chose, 'It is enough for now.')
  return { text: textOf(call).split('\n'), labels: labelsOf(call), called: kept(w, 't1').called }
}
const claimedBy = async (w: TW, branch: string, tree: object = {}) => {
  const subject = `${APP}@${branch}`
  w.store[await handedKey(subject)] = { v: 1, subject, main: APP, branch, lasting: true, session: 's1', at: iso(T0), released: 'o1' }
  w.trees[`${APP}/.claude/worktrees/${branch}`] = onBranch(branch, [], tree)
}

test('#5792: a released job whose pull request merged is said to be merged, also once its branch is gone, and one that merged before the release is not', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, TWO, BUILT)
  w.tctl.lists[JOB_BRANCH] = [{ number: 31, mergedAt: iso(T0 - HOUR) }]
  expect((await worded($, w)).text).toContain(wentAhead('What you asked for is committed but not merged.'))
  await w.clock.advance(HOUR)
  w.tctl.lists[JOB_BRANCH] = MERGED_PR
  w.trees[APP] = onBranch('main')
  const now = await worded($, w)
  expect(now.text).toContain(wentAhead('What you asked for is merged.'))
  expect(now.labels).toEqual(['Stop at what was built (Recommended)', 'Build the bigger version too'])
  expect(now.called).toBe('what was built as asked while you were asleep for 12-faster-report in app')
})

test('#5792: a released job with only uncommitted work is said to be started, and nothing Dan reads says it was built', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, TWO, [], { status: ' M src/report.ts' })
  const now = await worded($, w)
  expect(now.text).toContain(wentAhead('What you asked for is started but not committed.'))
  expect(now.labels).toEqual(['Stop at what you asked for (Recommended)', 'Build the bigger version too'])
  expect(now.called).toBe('what was started as asked while you were asleep for 12-faster-report in app')
  expect(now.text.join('\n')).not.toMatch(/was built/)
})

test('#5792: with no bigger version offered, the question says how far the job got, and its second answer says built only where the work is committed', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, NONE, [], { status: ' M src/export.ts' })
  const now = await worded($, w)
  expect(now.text).toContain(`What you asked for is started but not committed. It went ahead on ${T0_DAY}, while you slept: Retry the nightly export once when the file server refuses it.`)
  expect(now.labels).toEqual(['Leave it as asked (Recommended)', 'Look for a bigger version'])
})

const NOT_KNOWN: [string, (w: TW) => void][] = [
  ['GitHub does not answer', w => void (w.tctl.lists[JOB_BRANCH] = 'HTTP 502')],
  ['GitHub lists a pull request without its merge time', w => void (w.tctl.lists[JOB_BRANCH] = [{ number: 31 }])],
  ['git keeps no name for the default branch', w => void (w.trees[APP] = onBranch(JOB_BRANCH, [12], { commits: BUILT, defaultBranch: null }))],
  ['every commit is on the default branch and no pull request says how', w => void (w.trees[APP] = onBranch(JOB_BRANCH, [12], { commits: BUILT, onMain: true }))],
]
for (const [why, set] of NOT_KNOWN)
  test(`#5792: work whose merge could not be read is never said to be merged, unmerged or started: ${why}`, KIT_SCOPE_LIVE, async ($, on) => {
    const w = await released($, on, TWO, BUILT)
    set(w)
    const now = await worded($, w)
    expect(now.text[0]).toBe('The bigger version of making the report page faster: build it?')
    expect(now.text).toContain('The guard could not tell whether it was merged.')
    expect(`${why}: ${now.text.join('\n')}`).not.toMatch(/is merged|not merged|is started|was built/)
    expect(now.labels).toEqual(['Leave the job as it stands (Recommended)', 'Build the bigger version'])
    expect(kept(w, 't1').parts.answers.map(a => (a as { tells?: string }).tells ?? '').filter(t => t.includes('could not tell whether what he asked for was merged, so find that first'))).toHaveLength(2)
    expect(lines(w, 'released-merge-unread')).toHaveLength(why.startsWith('GitHub') ? 1 : 0)
  })

test('#5792: a job an agent claimed and has nothing to show for is only started, and one built on two branches is merged only once both are', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, TWO)
  await claimedBy(w, 'agent-a')
  expect((await worded($, w)).text).toContain(wentAhead('What you asked for is started but not committed.'))
  await w.clock.advance(HOUR)
  await claimedBy(w, 'agent-b', { commits: BUILT })
  expect((await worded($, w)).text).toContain(wentAhead('What you asked for is committed but not merged.'))
  await w.clock.advance(HOUR)
  w.tctl.lists['agent-b'] = MERGED_PR
  expect((await worded($, w)).text).toContain(wentAhead('What you asked for is merged.'))
  await w.clock.advance(HOUR)
  await claimedBy(w, 'agent-a', { commits: [...BUILT, iso(T0 + 2 * HOUR)] })
  expect((await worded($, w)).text).toContain(wentAhead('What you asked for is committed but not merged.'))
})

for (const [what, tree] of [['has nothing to show for', {}], ['left only a changed file on', { status: ' M src/report.ts' }]] as const)
  test(`#5792: a job an agent claimed and ${what}, finished on the job's own branch, is said to be committed there, and merged once that branch is`, KIT_SCOPE_LIVE, async ($, on) => {
    const w = await released($, on, TWO, BUILT)
    await claimedBy(w, 'agent-a', tree)
    const committed = await worded($, w)
    expect(committed.text).toContain(wentAhead('What you asked for is committed but not merged.'))
    expect(committed.labels).toEqual(['Stop at what was built (Recommended)', 'Build the bigger version too'])
    await w.clock.advance(HOUR)
    w.tctl.lists[JOB_BRANCH] = MERGED_PR
    const text = (await worded($, w)).text
    if ('status' in tree) expect(text).toContain('The guard could not tell whether it was merged.')
    else expect(text).toContain(wentAhead('What you asked for is merged.'))
  })

test("#5792: a changed file on the job's own branch takes nothing from what its agents committed or merged", KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, TWO, [], { status: ' M notes.md' })
  await claimedBy(w, 'agent-a', { commits: BUILT })
  expect((await worded($, w)).text).toContain(wentAhead('What you asked for is committed but not merged.'))
  await w.clock.advance(HOUR)
  w.tctl.lists['agent-a'] = MERGED_PR
  expect((await worded($, w)).text).toContain(wentAhead('What you asked for is merged.'))
})

for (const [who, shared, says] of [
  ['the job alone uses that branch', false, wentAhead('What you asked for is merged.')],
  ['another released job shares that branch', true, 'The guard could not tell whether it was merged.'],
] as const)
  test(`#5792: a job merged from its own branch is not said to be only started for a file changed there afterwards, where its agents' branches hold nothing: ${who}`, KIT_SCOPE_LIVE, async ($, on) => {
    const w = await released($, on, TWO, BUILT, { status: ' M notes.md' })
    await claimedBy(w, 'agent-a')
    if (shared) w.store['owed:t2'] = { ...kept(w, 't1'), id: 't2', offer: 'o2' }
    w.tctl.lists[JOB_BRANCH] = MERGED_PR
    w.tctl.changedAt = { [`${APP}/notes.md`]: T0 + 2 * HOUR }
    expect((await worded($, w)).text).toContain(says)
  })

const TAKEN_IN = 'a'.repeat(40)
const MERGED_AT_HEAD = [{ ...MERGED_PR[0], headRefOid: TAKEN_IN }]
const UNSURE = 'The guard could not tell whether it was merged.'
for (const [how, tree, lists, contained, says] of [
  ['its tip is in what that branch merged, by a squash', {}, MERGED_AT_HEAD, ['agent-a'], wentAhead('What you asked for is merged.')],
  ['its tip is in what that branch merged, by a merge commit', { onMain: true }, MERGED_AT_HEAD, ['agent-a'], wentAhead('What you asked for is merged.')],
  ['its tip is not in what that branch merged', {}, MERGED_AT_HEAD, [], UNSURE],
  ['git does not hold what that branch merged', {}, MERGED_AT_HEAD, undefined, UNSURE],
  ['GitHub does not say what that branch merged', {}, MERGED_PR, ['agent-a'], UNSURE],
  ['its tip is a commit made after that merge', { later: true }, MERGED_AT_HEAD, [], wentAhead('What you asked for is committed but not merged.')],
] as const)
  test(`#5792: an agent's branch with no pull request of its own, taken into the job's branch that merged, is never said to be unmerged for work on main: ${how}`, KIT_SCOPE_LIVE, async ($, on) => {
    const w = await released($, on, TWO, BUILT)
    const { later, ...on_ } = { later: false, ...tree }
    await claimedBy(w, 'agent-a', { ...on_, commits: later ? [...BUILT, iso(T0 + 2 * HOUR)] : BUILT })
    w.tctl.lists[JOB_BRANCH] = [...lists]
    if (contained !== undefined) w.tctl.contained = { [TAKEN_IN]: [...contained] }
    expect((await worded($, w)).text).toContain(says)
  })

test('#5792: GitHub is asked once for a job while its question is worded, recommended on and held for, and once for a repository while it does not answer', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, TWO, BUILT)
  await worded($, w)
  await end($, w)
  const asks = () => w.counts.gh.filter(a => a[1] === 'pr' && a[2] === 'list').length
  expect(asks()).toBe(1)
  await w.clock.advance(HOUR)
  for (const branch of ['agent-a', 'agent-b']) {
    await claimedBy(w, branch, { commits: BUILT })
    w.tctl.lists[branch] = 'HTTP 502'
  }
  await end($, w)
  await end($, w)
  expect(asks()).toBe(2)
})

const LATER = [iso(T0 + HOUR)]
const NOTHING_BUILT = 'No version of making the report page faster was built: build which?'
for (const [how, moved] of [['fast forwarded to it', { fromMain: LATER }], ['with it merged in', { fromMain: LATER, mergesOfMain: LATER }]] as const)
  test(`#5792: commits that came from a default branch that moved after the release are no work of the job: ${how}, a changed file reads as started and a clean checkout as nothing built`, KIT_SCOPE_LIVE, async ($, on) => {
    const w = await released($, on, TWO, [], { ...moved, status: ' M src/report.ts' })
    expect((await worded($, w)).text).toContain(wentAhead('What you asked for is started but not committed.'))
    w.trees[APP] = onBranch(JOB_BRANCH, [12], moved)
    expect((await worded($, w, 'asked')).text[0]).toBe(NOTHING_BUILT)
    w.trees[APP] = onBranch(JOB_BRANCH, [12], { ...moved, commits: BUILT })
    expect((await worded($, w)).text).toContain(wentAhead('What you asked for is committed but not merged.'))
  })

test('#5792: where commits stand on the default branch and git does not say where they were made, or GitHub does not answer, the job is never said to have nothing built', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, TWO, [], { fromMain: LATER })
  for (const reflog of [null, 'fatal: unable to read the reflog']) {
    w.tctl.reflogFirst = { [JOB_BRANCH]: reflog }
    expect((await worded($, w)).text).toContain('The guard could not tell whether it was merged.')
  }
  w.tctl.reflogFirst = {}
  await w.clock.advance(HOUR)
  w.tctl.lists[JOB_BRANCH] = 'HTTP 502'
  expect((await worded($, w)).text).toContain('The guard could not tell whether it was merged.')
})

test('#5792: a branch that cannot be read never hides work found on another: the question says the guard could not tell whether it was merged', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, TWO)
  await claimedBy(w, 'agent-a')
  delete w.trees[`${APP}/.claude/worktrees/agent-a`]
  expect((await worded($, w)).text).toContain(COULD_NOT_TELL)
  await claimedBy(w, 'agent-b', { commits: BUILT })
  const now = (await worded($, w)).text
  expect(now).toContain('The guard could not tell whether it was merged.')
  expect(now).not.toContain(COULD_NOT_TELL)
})

test('#5792: a merged pull request with work on the branch since is not said to be merged: a later commit reads as committed, a file changed later as started, and one changed before the merge or a merge of the default branch as merged', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, TWO, [...BUILT, iso(T0 + 2 * HOUR)])
  w.tctl.lists[JOB_BRANCH] = MERGED_PR
  expect((await worded($, w)).text).toContain(wentAhead('What you asked for is committed but not merged.'))
  const file = `${APP}/src/report.ts`
  w.trees[APP] = onBranch(JOB_BRANCH, [12], { commits: BUILT, status: ' M src/report.ts' })
  for (const [at, says] of [
    [T0 + 2 * HOUR, wentAhead('What you asked for is started but not committed.')],
    [T0, wentAhead('What you asked for is merged.')],
    [undefined, 'The guard could not tell whether it was merged.'],
  ] as const) {
    w.tctl.changedAt = at === undefined ? {} : { [file]: at }
    expect((await worded($, w)).text).toContain(says)
  }
  const since = [iso(T0 + 2 * HOUR)]
  w.trees[APP] = onBranch(JOB_BRANCH, [12], { commits: BUILT, fromMain: since, mergesOfMain: since })
  expect((await worded($, w)).text).toContain(wentAhead('What you asked for is merged.'))
})

test('#5792: GitHub\'s answer is used where it could not be kept for the next question, and that failure is never logged as GitHub not answering', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, TWO, BUILT)
  w.tctl.lists[JOB_BRANCH] = MERGED_PR
  w.ctl.stateUnkept = ['owedMerges']
  expect((await worded($, w)).text).toContain(wentAhead('What you asked for is merged.'))
  expect(lines(w, 'released-merge-unread')).toEqual([])
  expect(lines(w, 'released-merge-unkept')[0]).toMatchObject({ main: APP, branch: JOB_BRANCH })
})

test('the release tool says the question asks about the bigger version, and never that the job was built', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on, JOB_BRANCH, [12])
  w.tctl.asleep = true
  await offer($, TWO, 'o1')
  const told = said(await tool($, RELEASE, { offer: 'o1', path: FILE }))
  expect(told).toContain('as question t1, whether to go on to a bigger version.')
  expect(told).not.toContain('was built')
})

// ---- The list at a session start ----

/** A later session in the same checkout and the same store, and what its start logged. */
const startedAgain = async ($: T$, w: TW, session: string) => {
  const logged = w.logs.length
  w.tctl.session = session
  await start($, w)
  return w.logs.slice(logged)
}
const WAITING = 'The bigger is better guard has 1 question waiting on you in app: '
const ASKS = ' The session asks at the end of its first turn.'

test('at a session start a release not yet put into words is measured before the list names it: with nothing built the list never says it was built, and it is measured once', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, TWO)
  await w.clock.advance(9 * HOUR)
  const measured = w.counts.revList
  expect(await startedAgain($, w, 's2')).toEqual([`${WAITING}what was to be built as asked while you were asleep for 12-faster-report in app (made 9 hours ago).${ASKS}`])
  expect(w.counts.revList).toBe(measured + 1)
  expect(kept(w, 't1')).toMatchObject({ v: 4, called: 'what was to be built as asked while you were asleep for 12-faster-report in app' })
  expect(kept(w, 't1').parts.facts[0]).toBe(`It was offered on ${T0_DAY}, while you slept.`)
  expect(lines(w, 'owed-converted')).toMatchObject([{ owed: 't1', from: 1, to: 4 }])
})

test('at a session start a release with work built on its branch is named as what was built, and one worded while nothing was built is measured again at the next start', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, TWO)
  expect((await startedAgain($, w, 's2'))[0]).toContain('what was to be built as asked')
  w.trees[APP] = onBranch('12-faster-report', [12], { commits: [iso(T0 + HOUR)] })
  expect(await startedAgain($, w, 's3')).toEqual([`${WAITING}what was built as asked while you were asleep for 12-faster-report in app (made just now).${ASKS}`])
  expect(kept(w, 't1').parts.wording).toBe(1)
})

for (const [why, set] of UNREADABLE)
  test(`at a session start a release the guard cannot measure is never listed as built: ${why}`, KIT_SCOPE_LIVE, async ($, on) => {
    const w = await released($, on, TWO)
    set(w)
    const said = (await startedAgain($, w, 's2')).filter(l => l.startsWith(WAITING))
    expect(`${why}: ${said}`).toBe(`${why}: ${WAITING}what was to be built as asked while you were asleep for 12-faster-report in app (made just now).${ASKS}`)
  })

test('at a session start a release whose words the store does not keep is listed without saying it was built, and the failure is said', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, TWO, BUILT)
  w.tctl.lost = 'owed:'
  const said = await startedAgain($, w, 's2')
  expect(said.filter(l => l.startsWith(WAITING))).toEqual([`${WAITING}what was to be built as asked while you were asleep for 12-faster-report in app (made just now).${ASKS}`])
  expect(said.some(l => l.startsWith(`${FAILED}word the question on t1 from its record`))).toBe(true)
  expect(kept(w, 't1').parts).toBeUndefined()
})

test('where the guard cannot read whether anything was built and no bigger version was offered, the question says it could not tell and asks whether to look for one', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, NONE)
  w.tctl.worktreesFail = true
  await end($, w)
  const call = await recommended($, 't1', 'keep', 'Find out first what stands.')
  expect(textOf(call).split('\n')[0]).toBe('The job on 12-faster-report in app: look for a bigger version of it?')
  expect(textOf(call)).toContain(COULD_NOT_TELL)
  expect(textOf(call)).not.toMatch(/was built as you asked|was not built/)
  expect(labelsOf(call)).toEqual(['Leave the job as it stands (Recommended)', 'Look for a bigger version'])
})

test('a released question is measured again until Dan is first shown it: work that lands after it was worded words it again, at a new wording number, and a recommendation given for the older words is refused with the question as it now stands', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, TWO)
  expect((await end($, w)).block).toContain('No version of making the report page faster was built: build which?')
  expect(kept(w, 't1').parts.wording).toBe(0)
  // The same reading at the next turn end writes nothing.
  await end($, w)
  expect(lines(w, 'owed-reworded')).toEqual([])
  w.trees[APP] = onBranch('12-faster-report', [12], { commits: BUILT })
  const stale = await recommend($, 't1', 'bigger', 'It removes the slow query.')
  expect(stale.deny).toContain('The question on t1 was worded again just now')
  expect(stale.deny).toContain('The bigger version of making the report page faster: build it as well?')
  expect(kept(w, 't1').parts.wording).toBe(1)
  expect(kept(w, 't1').parts.recommend).toBeUndefined()
  expect(lines(w, 'owed-reworded')).toMatchObject([{ owed: 't1', wording: 1 }])
  expect(lines(w, 'owed-converted')).toHaveLength(1)
  // Once he has been shown it, its words stand whatever the branch then holds.
  const call = await recommended($, 't1', 'bigger', 'It removes the slow query.')
  w.ctl.answer = 'afk'
  await ask($, call)
  w.trees[APP] = onBranch('12-faster-report', [12])
  const revs = w.counts.revList
  const shownAt = kept(w, 't1').parts.wording
  expect((await end($, w)).block).toContain(JSON.stringify(call))
  expect(w.counts.revList).toBe(revs)
  expect(kept(w, 't1').parts.wording).toBe(shownAt)
  expect(lines(w, 'owed-reworded')).toHaveLength(1)
})

// ---- A question already waiting ----

const AT = iso(T0 - HOUR)
const OLDER = { kind: 'urgent', subject: `${APP}@hotfix-signin`, main: APP, branch: 'hotfix-signin', lasting: false, shown: 'hotfix-signin in app', at: AT, session: 's0', headless: false, broken: BROKEN }
const DUE = { due: { at: AT, by: 'merged', pr: 31 } }
const TIE = { issue: 7, subject: `issue:${APP}#7`, at: AT }

test('R9: a question waiting, due, in each older format is rewritten in place under the same id the first time a turn end is held for it, keeps what its format held, and is converted once however many turn ends follow', KIT, async ($, on) => {
  const w = await app($, on)
  w.store['owed:a1'] = { v: 1, id: 'a1', ...OLDER, ...DUE }
  w.store['owed:a3'] = { v: 3, id: 'a3', ...OLDER, remoteless: { at: AT, why: 'no-remote' }, ...DUE }
  w.store['owed:a5'] = { v: 5, id: 'a5', ...OLDER, dispatched: TIE, ...DUE }
  w.store['owed:r1'] = { v: 1, id: 'r1', ...OLDER, kind: 'released', broken: undefined, offer: 'o9', absent: 'asleep', asked: 'Cache the report query for ten minutes.', bigger: 'Precompute the report nightly.', promises: 'the page loads in 0.4 seconds', due: { at: AT, by: 'released' } }
  const keys = Object.keys(w.store).filter(k => k.startsWith('owed:')).sort()
  const held = await end($, w)
  expect(held.block).toContain('owes Dan 4 questions before this turn ends.')
  expect((await end($, w)).block).toContain('owes Dan 4 questions')
  expect(Object.keys(w.store).filter(k => k.startsWith('owed:')).sort()).toEqual(keys)
  expect(lines(w, 'owed-converted').map(l => [l.owed, l.from, l.to]).sort()).toEqual([['a1', 1, 4], ['a3', 3, 4], ['a5', 5, 6], ['r1', 1, 4]])
  expect(kept(w, 'a1')).toMatchObject({ v: 4, id: 'a1', at: AT, session: 's0', ...DUE })
  expect(kept(w, 'a3')).toMatchObject({ v: 4, remoteless: { at: AT, why: 'no-remote' } })
  expect(kept(w, 'a5')).toMatchObject({ v: 6, dispatched: TIE })
  // The day is the day the guard marked it due, the one day an older record holds.
  expect(kept(w, 'a1').parts.facts[0]).toBe(`The guard saw the patch merged on ${T0_DAY}, as pull request #31.`)
  // The offer is gone, so the release is worded from what its record holds.
  expect(kept(w, 'r1')).toMatchObject({ v: 4, kind: 'released', offer: 'o9', bigger: 'Precompute the report nightly.' })
  expect(kept(w, 'r1').parts.facts).toContain('The bigger version: Precompute the report nightly.')
  for (const id of ['a1', 'a3', 'a5']) {
    await pick($, w, await recommended($, id, 'patch', 'The patch covers it.'), 'Keep the patch (Recommended)')
    expect(kept(w, id)).toMatchObject({ answer: { chose: 'patch', recommended: 'patch' } })
  }
  await pick($, w, await recommended($, 'r1', 'asked', 'It is still slow.'), 'Build the bigger version')
  expect(kept(w, 'r1')).toMatchObject({ answer: { chose: 'bigger', recommended: 'asked' } })
  expect((await end($, w)).block).toBeUndefined()
  expect(w.logs).toEqual([])
})

for (const [what, v, more, to] of [['a checkout with no remote', 3, { remoteless: { at: AT, why: 'no-remote' } }, 4], ['a tie to its issue', 5, { dispatched: TIE }, 6]] as const)
  test(`R9: a patch waiting in an older format that comes due after the change is worded in the write that marks it due, once, and ${what} stays on it`, KIT, async ($, on) => {
    const w = await app($, on)
    await tool($, URGENT, PATCH)
    w.store['owed:t1'] = { ...kept(w, 't1'), v, ...more }
    await merged($, w)
    expect((await end($, w)).block).toContain(NEEDS)
    expect((await end($, w)).block).toContain(NEEDS)
    expect(kept(w, 't1')).toMatchObject({ v: to, ...more, due: { by: 'merged', pr: 31 } })
    expect(lines(w, 'owed-converted')).toMatchObject([{ owed: 't1', from: v, to }])
    expect(w.decisions().filter(l => l.kind === 'owed-due')).toHaveLength(1)
  })

test('a waiting question whose words the store does not keep is not held for or asked, and the failure is said', KIT, async ($, on) => {
  const w = await app($, on)
  w.store['owed:a1'] = { v: 1, id: 'a1', ...OLDER, ...DUE }
  w.tctl.lost = 'owed:'
  expect((await end($, w)).block).toBeUndefined()
  expect(w.logs.filter(l => l.startsWith(`${FAILED}word the question on a1 from its record`))).toHaveLength(1)
  expect(kept(w, 'a1')).toMatchObject({ v: 1 })
  const dialogs = w.asked.length
  expect((await ask($, unhanded('a1'))).deny).toContain('could not be put into words')
  expect(w.asked).toHaveLength(dialogs)
})

// ---- Typed words, the night note and the wording number ----

test('R6, R7, R11: at an on return question, typed words are no choice, open the next asking with a reply, reach no record file and no night note, and an answer to a replaced wording is not recorded', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, TWO, BUILT)
  await end($, w)
  const call = await recommended($, 't1', 'bigger', 'It removes the slow query.')
  const TYPED = 'how long would the nightly job take to run'
  const REPLY = 'About four minutes on the current table.'
  w.ctl.answer = TYPED
  const typed = await ask($, call)
  expect(typed.deny).toBeUndefined()
  expect(kept(w, 't1').answer).toBeUndefined()
  expect(w.decisions().filter(l => l.kind === 'owed-answered')).toEqual([])
  // The call he typed at is spent: nothing opens until the session replies and recommends.
  const dialogs = w.asked.length
  expect((await ask($, call)).deny).toContain('Dan typed in place of choosing, so it needs your reply and your recommendation')
  expect(w.asked).toHaveLength(dialogs)
  const next = await recommended($, 't1', 'keep', 'Four minutes a night is too much.', REPLY)
  expect(textOf(next).split('\n').slice(0, 2)).toEqual([`You typed on ${T0_DAY}: "${TYPED}"`, `Reply: ${REPLY}`])
  expect(labelsOf(next)).toEqual(['Stop at what was built (Recommended)', 'Build the bigger version too'])
  // Asleep, the question is noted for the morning by what a record keeps of it.
  w.tctl.asleep = true
  expect((await end($, w)).block).toBeUndefined()
  w.tctl.asleep = false
  expect(w.tctl.notes).toHaveLength(1)
  expect(String(w.tctl.notes[0]?.text)).toContain('The bigger version of making the report page faster: build it as well?')
  expect(w.tctl.notes[0]).toMatchObject({ kind: 'question', cwd: APP, options: ['Build the bigger version too', 'Stop at what was built'] })
  // R11: the wording he was shown is the only one an answer is recorded against.
  w.ctl.whileOpen = () => {
    const q = kept(w, 't1')
    w.store['owed:t1'] = { ...q, parts: { ...q.parts, wording: q.parts.wording + 1, recommend: { ...q.parts.recommend, chose: 'bigger', why: 'On reflection it is worth it.' } } }
    w.ctl.whileOpen = undefined
  }
  const stale = await pick($, w, next, 'Stop at what was built (Recommended)')
  expect(said(stale)).toContain('the question was worded again while this dialog was open')
  expect(kept(w, 't1').answer).toBeUndefined()
  await pick($, w, callIn(said(stale)), 'Build the bigger version too (Recommended)')
  expect(w.decisions().filter(l => l.kind === 'owed-answered')).toMatchObject([{ owed: 't1', chose: 'bigger', recommended: 'bigger', typed: 1 }])
  const records = `${files(w)}${JSON.stringify(w.tctl.notes)}`
  for (const words of [TYPED, REPLY, 'Four minutes a night', 'It removes the slow query.', 'On reflection']) expect(records).not.toContain(words)
  // The control: the record files do hold the question, so they were read.
  expect(records).toContain('The bigger version of making the report page faster')
  // His words stand in the store alone.
  expect(JSON.stringify(kept(w, 't1'))).toContain(TYPED)
})

test('R7: a question that comes due while the Mac is asleep is put into words for the night note, which holds its record text and no recommendation', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  await merged($, w)
  w.tctl.asleep = true
  expect((await end($, w)).block).toBeUndefined()
  expect((await end($, w)).block).toBeUndefined()
  expect(w.tctl.notes).toHaveLength(1)
  expect(w.tctl.notes[0]).toMatchObject({ kind: 'question', cwd: APP, options: ['Start the deeper fix', 'Keep the patch'] })
  expect(String(w.tctl.notes[0]?.text)).toContain('The urgent patch for hotfix-signin in app: build the deeper fix, now that it is merged?')
  expect(String(w.tctl.notes[0]?.text)).not.toContain('Recommended')
})

// ---- The dialog's limit ----

const long = (n: number) => 'the nightly table is rebuilt from every row the report reads and '.repeat(8).slice(0, n).trim()
const RELEASED: Owed = { v: 1, id: 'r1', kind: 'released', subject: `${APP}@12-faster-report`, main: APP, branch: '12-faster-report', lasting: true, shown: '12-faster-report in app', at: new Date(2026, 11, 3, 12).toISOString(), session: 's1', headless: false, offer: 'o1', absent: 'asleep', asked: 'Cache the report query for ten minutes.', due: { at: AT, by: 'released' } }
const URGENT_DUE: Owed = { v: 1, id: 'u1', kind: 'urgent', subject: `${APP}@fix-export`, main: APP, branch: 'fix-export', lasting: false, shown: 'fix-export in app', at: new Date(2026, 11, 4, 9).toISOString(), session: 's1', headless: false, broken: 'the export dropped every row past 1,000', due: { at: new Date(2026, 11, 4, 12).toISOString(), by: 'merged' } }

test('R8: each of the questions, at its longest and asked again after he typed, passes the limit of the dialog with every row in a window 24 rows tall, with what was cut marked as cut', () => {
  const at = '2026-12-03T15:00:00.000Z'
  const again = { typed: [{ at, day: '2026-12-04', words: long(300), reply: { at, text: long(60) } }] }
  const shown = `${long(60).replaceAll(' ', '-')} in app`
  const two = { ...RELEASED, shown, asked: long(300), bigger: long(300), promises: long(300) }
  const none = { ...RELEASED, shown, asked: long(300), basis: long(300) }
  const offer = { subject: long(120), versions: [{ field: 'risk' as const, label: 'Risk', asked: long(200), bigger: long(200) }, { field: 'recurringCost' as const, label: 'Recurring cost', asked: long(120), bigger: long(120) }, { field: 'gets' as const, label: `You get (now ${long(40)})`, asked: long(160), bigger: long(160) }] }
  const cases: [string, ReturnType<typeof urgentParts>, string][] = [
    ['deeper fix', urgentParts({ ...URGENT_DUE, shown, broken: long(160), due: { at, by: 'merged', pr: 123456 } }, at), 'deeper'],
    ['deeper fix, live', urgentParts({ ...URGENT_DUE, shown, broken: long(160), due: { at, by: 'live', pr: 123456 } }), 'patch'],
    ['deeper fix, not seen to merge', urgentParts({ ...URGENT_DUE, shown, broken: long(160), due: undefined }), 'patch'],
    ...(['merged', 'committed', 'started', 'nothing', 'unknown', 'merge-unknown'] as const).flatMap((built): [string, ReturnType<typeof releasedParts>, string][] => [
      [`bigger kept, ${built}`, releasedParts(two, { built, offer }), 'bigger'],
      [`bigger kept, ${built}, its offer gone`, releasedParts(two, { built }), 'bigger'],
      [`none offered, ${built}`, releasedParts(none, { built }), 'look-again'],
    ]),
  ]
  expect(cases).toHaveLength(21)
  for (const [name, parts, chose] of cases) {
    const made = asked({ ...parts, ...again, recommend: { chose, why: long(40), at, session: 's1' } })
    if ('fault' in made) throw new Error(`${name}: ${made.fault}`)
    const picker = askedPicker(made.asked)
    expect(`${name}: ${askFault({ questions: [picker] })?.fault}`).toBe(`${name}: undefined`)
    expect(pickerRows(picker).hidden).toBeLessThanOrEqual(ROWS_ABOVE_QUESTION)
    expect(`${name}: ${dialogText(made.asked)}`).toContain(CUT_MARK)
    expect(dialogText(made.asked)).not.toMatch(/exempt|\bpass\b|release|record|dispatch/i)
    expect(parts.question.match(/\?/g)).toHaveLength(1)
    for (const a of parts.answers) expect(a.label.length).toBeGreaterThan(0)
  }
  // A long promise is cut and marked, never dropped.
  const promise = asked({ ...releasedParts({ ...RELEASED, bigger: 'Precompute the report nightly.', promises: `${long(500)} ${long(500)}` }, { built: 'merged' }), recommend: { chose: 'keep', why: 'It is fast enough.', at, session: 's1' } })
  if ('fault' in promise) throw new Error(promise.fault)
  expect(dialogText(promise.asked)).toMatch(/You get: the nightly table .* \(cut\)/)
})

// ---- The weekly review ----

const owedAt = (w: TW, now: number) => {
  const read = (lines: Record<string, unknown>[]) => ({ state: 'read' as const, texts: [`${lines.map(l => JSON.stringify(l)).join('\n')}\n`] })
  return tally({ decisions: read(w.decisions()), events: read(w.events()), errors: read(w.errors()) }, { pairings: [] }, { now })
}

test('R12, R14: an on return question left a day shows in the weekly review as unanswered for over a day, and once he answers against the recommendation it is counted as answered and not followed', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await released($, on, TWO, BUILT)
  expect(owedAt(w, T0 + HOUR).owed).toEqual({ unanswered: 1, overdue: 0, notDue: 0 })
  expect(owedAt(w, T0 + 25 * HOUR).owed).toEqual({ unanswered: 1, overdue: 1, notDue: 0 })
  await end($, w)
  await pick($, w, await recommended($, 't1', 'bigger', 'It removes the slow query.'), 'Stop at what was built')
  const t = owedAt(w, T0 + 25 * HOUR)
  expect(t.owed).toEqual({ unanswered: 0, overdue: 0, notDue: 0 })
  expect(t.recommended).toMatchObject({ answered: 1, followed: 0 })
  expect(kept(w, 't1')).toMatchObject({ answer: { chose: 'keep', recommended: 'bigger' } })
})

test('R12, R14: a deeper fix question is not yet due in the weekly review until its patch merges, overdue a day after, and counted as followed when he takes the recommendation', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  expect(owedAt(w, T0 + 25 * HOUR).owed).toEqual({ unanswered: 0, overdue: 0, notDue: 1 })
  await merged($, w)
  await end($, w)
  expect(owedAt(w, T0 + 25 * HOUR).owed).toEqual({ unanswered: 1, overdue: 1, notDue: 0 })
  await pick($, w, await recommended($, 't1', 'deeper', 'The patch only raised the limit.'), 'Start the deeper fix (Recommended)')
  const t = owedAt(w, T0 + 25 * HOUR)
  expect(t.owed).toEqual({ unanswered: 0, overdue: 0, notDue: 0 })
  expect(t.recommended).toMatchObject({ answered: 1, followed: 1 })
})

// ---- The settled design ----

const SETTLED_AT = '2026-12-03T15:00:00.000Z'

/** The parts the guard builds for each of the four samples, the answer its sample recommends, and the sample. */
const settledCases = () => {
  const q = settledQuestions.questions
  const offer = {
    subject: 'the faster report page',
    versions: [
      { field: 'risk' as const, label: 'Risk', asked: 'a stale figure for up to a minute', bigger: 'the new query may get a figure wrong (checked against the old page)' },
      { field: 'recurringCost' as const, label: 'Recurring cost', asked: 'none', bigger: 'none' },
      { field: 'gets' as const, label: 'You get (now 4.1 s)', asked: 'Loads in 3.7 s (10% faster)', bigger: 'Loads in 0.6 s (85% faster)' },
    ],
  }
  const two: Owed = { ...RELEASED, bigger: 'Read the report from a nightly table.', promises: 'Loads in 0.6 s, down from 3.7 s now' }
  const none: Owed = { ...RELEASED, shown: 'rename-export in app', absent: 'away', asked: 'Rename the export button to Download.', basis: 'the label is set in one place' }
  return [
    [urgentParts(URGENT_DUE, URGENT_DUE.due?.at), 'deeper', q.deeper],
    [releasedParts(two, { built: 'merged', offer }), 'bigger', q.returnBigger],
    [releasedParts(none, { built: 'merged' }), 'look-again', q.returnNone],
    [releasedParts(two, { built: 'nothing', offer }), 'bigger', q.returnNothing],
  ] as const
}

const settledAsked = (parts: ReturnType<typeof urgentParts>, chose: string, why: string) => {
  const made = asked({ ...parts, recommend: { chose, why, at: SETTLED_AT, session: 's1' } })
  if ('fault' in made) throw new Error(made.fault)
  return made.asked
}

test('the deeper fix question and the three on return questions of the settled design are what the guard draws for their samples, to the character', () => {
  for (const [parts, chose, sample] of settledCases()) {
    const made = settledAsked(parts, chose, sample.reason)
    expect(dialogText(made)).toBe(sample.question)
    // A sample marked closed is drawn with no blank line; every other holds one between each two parts.
    const between = 'closed' in sample && sample.closed ? '\n' : '\n\n'
    expect(sample.question).toBe([sample.sentence, ...sample.facts.map(f => f.join('\n')), `Recommended: ${sample.recommended}. ${sample.reason}`].join(between))
    const picker = askedPicker(made)
    expect(picker.header).toBe(sample.header)
    expect(picker.options.map(o => o.label)).toEqual([`${sample.recommended} (Recommended)`, ...sample.answers.filter(l => l !== sample.recommended)])
    expect(parts.answers.map(a => a.label)).toEqual(sample.answers)
  }
})

test('the nothing built question is drawn with no blank line between its parts, so its chip stays in view in a window 24 rows tall, and the other three questions keep a blank line between theirs', () => {
  for (const [parts, chose, sample] of settledCases()) {
    const made = settledAsked(parts, chose, sample.reason)
    const text = dialogText(made)
    const lines = 2 + sample.facts.flat().length
    if (sample.name !== 'on return, nothing built') {
      expect(`${sample.name}: ${text.split('\n\n').length}`).toBe(`${sample.name}: ${2 + sample.facts.length}`)
      continue
    }
    expect(text).not.toContain('\n\n')
    expect(text.split('\n')).toHaveLength(lines)
    expect(rowsAt(text)).toBe(11)
    expect(pickerRows(askedPicker(made)).hidden).toBe(0)
    // The stored record holds how it is drawn: read back from the store it is drawn the same.
    const again = asked(JSON.parse(JSON.stringify(made)))
    if ('fault' in again) throw new Error(again.fault)
    expect(dialogText(again.asked)).toBe(text)
  }
  // With its offer gone it is the same question, drawn the same way; the question of a job with no
  // bigger version that was not built is another, and keeps its blank lines.
  const two: Owed = { ...RELEASED, bigger: 'Read the report from a nightly table.', promises: 'Loads in 0.6 s, down from 3.7 s now' }
  expect(dialogText(settledAsked(releasedParts(two, { built: 'nothing' }), 'bigger', 'As fast as it can go.'))).not.toContain('\n\n')
  expect(dialogText(settledAsked(releasedParts({ ...RELEASED, basis: 'the label is set in one place' }, { built: 'nothing' }), 'asked', 'It is one line.')).split('\n\n')).toHaveLength(4)
})

test('the nothing built question reads "No version of <job> was built: build which?", lower case after the colon like the other three questions about something that happened', () => {
  const firsts = settledCases().map(([parts, chose, sample]) => dialogText(settledAsked(parts, chose, sample.reason)).split('\n')[0])
  for (const first of firsts) expect(first).toMatch(/^[^:]+: [a-z]/)
  expect(firsts.at(-1)).toBe('No version of the faster report page was built: build which?')
})

test('the deeper fix question offers Keep the patch as its second answer, short enough that a reason of 45 characters for recommending it is shown whole on its row', () => {
  const why = 'The limit of 5,000 covers every export today.'
  expect(why).toHaveLength(45)
  const parts = urgentParts(URGENT_DUE, URGENT_DUE.due?.at)
  expect(parts.answers.map(a => a.label)).toEqual(['Start the deeper fix', 'Keep the patch'])
  const made = settledAsked(parts, 'patch', why)
  expect(dialogText(made).split('\n').at(-1)).toBe(`Recommended: Keep the patch. ${why}`)
  expect(askedPicker(made).options.map(o => o.label)).toEqual(['Keep the patch (Recommended)', 'Start the deeper fix'])
})
