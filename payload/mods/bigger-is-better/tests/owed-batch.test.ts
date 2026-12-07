import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { ON_PAGE, RECORD } from '../hooks/batch.ts'
import { OWED_SOURCE } from '../hooks/owed.ts'
import { TWO } from './fixtures.ts'
import { APP, KIT, KIT_SCOPE_LIVE, T0, ask, offer, onBranch, said, start, treeWorld, type R, type T$, type TW } from './world.ts'

// The keep or build bigger questions of a night asked as one picker (#4561): the batch tool words
// them together, the guard asks only its own wording, and each row's answer is recorded on its own
// question exactly as a single pick is, from the dialog's own result and from nothing else.

const BATCH = 'mcp__bigger-is-better__batch'
const RELEASE = 'mcp__bigger-is-better__release'
const FILE = `${APP}/src/report.ts`
const WHY = 'Each was a small fix.'
type Question = { question: string; header: string; multiSelect: boolean; options: { label: string; description: string }[] }
type Call = { questions: Question[]; metadata: { source: string; parts?: string[] } }
type Beside = { source: string; question: Question; rows?: { key: string; label: string }[] }

const end = async ($: T$, w: TW) => {
  const r = (await ($ as unknown as { classic: { Stop: (e: never) => Promise<unknown> } }).classic.Stop({ hook_event_name: 'Stop', stop_hook_active: false } as never)) as { block?: string }
  await w.clock.settle()
  return r
}
const jsonAfter = <T>(text: string, mark: string): T => {
  const line = text.split('\n').find(l => l.includes(mark))
  if (line === undefined) throw new Error(`no "${mark}" in: ${text}`)
  return JSON.parse(line.slice(line.indexOf(mark) + mark.length).trim()) as T
}
const callIn = (r: R) => jsonAfter<Call>(said(r), 'exactly this input:')
const besideIn = (r: R) => jsonAfter<Beside>(said(r), 'as "beside":')
const batch = async ($: T$, input: object, id = 'b1', extra: object = {}) => (await $.tool.call({ tool: BATCH, tool_use_id: id, ...input, ...extra } as never)) as R
const kept = (w: TW, id: string) => w.store[`owed:${id}`] as Record<string, unknown> & { answer?: { chose: string; recommended?: string; wording?: number } }
const answers = (w: TW) => w.decisions().filter(l => l.kind === 'owed-answered')

/** A night that built `n` jobs as asked, each with a bigger version kept: one released through the tools, the rest kept as that one was. */
const night = async ($: T$, on: Parameters<typeof treeWorld>[1], n: number) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('12-faster-report', [12])
  await start($, w)
  w.tctl.place = 'away'
  expect((await offer($, TWO, 'o1')).deny).toBeUndefined()
  expect(((await $.tool.call({ tool: RELEASE, tool_use_id: 't1', offer: 'o1', path: FILE } as never)) as R).deny).toBeUndefined()
  w.trees[APP] = onBranch('12-faster-report', [12], { commits: [new Date(T0).toISOString()] })
  w.tctl.place = undefined
  await end($, w)
  const first = w.store['owed:t1'] as { parts: { about: { what: string } } }
  const made = w.store['offer:o1'] as { offer: Record<string, unknown> }
  for (let k = 2; k <= n; k++) {
    w.store[`offer:o${k}`] = { ...made, id: `o${k}`, offer: { ...made.offer, subject: `making report ${k} faster` } }
    w.store[`owed:t${k}`] = { ...first, id: `t${k}`, offer: `o${k}`, parts: { ...first.parts, about: { ...first.parts.about, what: `The bigger version of making report ${k} faster` } } }
  }
  return w
}

test('the batch tool words the keep or build bigger questions waiting here as one question of ticks, and each tick is recorded on its own question as a single pick is', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 3)
  const made = await batch($, { bigger: ['t2'], why: WHY })
  expect(made.deny).toBeUndefined()
  const call = callIn(made)
  expect(call.metadata).toEqual({ source: `${OWED_SOURCE}:b1` })
  expect(call.questions).toHaveLength(1)
  expect(call.questions[0]?.options.map(o => o.label)).toEqual(['Making report 2 faster (Recommended)', 'Making the report page faster', 'Making report 3 faster', 'None: keep each as built'])
  w.ctl.answer = 'Making report 2 faster (Recommended), Making report 3 faster'
  const told = await ask($, call)
  expect(told.deny).toBeUndefined()
  expect(kept(w, 't1').answer).toMatchObject({ chose: 'keep', recommended: 'keep', wording: 0 })
  expect(kept(w, 't2').answer).toMatchObject({ chose: 'bigger', recommended: 'bigger', wording: 0 })
  expect(kept(w, 't3').answer).toMatchObject({ chose: 'bigger', recommended: 'keep', wording: 0 })
  expect(answers(w).map(l => [l.owed, l.chose, l.recommended, l.label])).toEqual([
    ['t1', 'keep', 'keep', 'Stop at what was built'],
    ['t2', 'bigger', 'bigger', 'Build the bigger version too'],
    ['t3', 'bigger', 'keep', 'Build the bigger version too'],
  ])
  expect(said(told)).toContain('Dan chose Build the bigger version too for Making report 2 faster: it is a new job, and this answer is no pick the claim tool reads')
  expect(said(told)).not.toContain('still missing')
  expect(said(told)).toContain('Recorded on t1, t2 and t3.')
  expect(w.decisions().map(l => l.kind)).not.toContain('picked')
  expect((await end($, w)).block).toBeUndefined()
})

test('the answer that ticks none keeps every row as built, and a turn end is held with the batch tool where more than one such question waits', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  const held = await end($, w)
  expect(held.block).toContain(`ask them together: call ${BATCH}`)
  expect(held.block).toContain('t1: ')
  expect(held.block).toContain('t2: ')
  const call = callIn(await batch($, { bigger: [], why: WHY }))
  w.ctl.answer = 'None: keep each as built (Recommended)'
  const told = await ask($, call)
  expect(kept(w, 't1').answer).toMatchObject({ chose: 'keep', recommended: 'keep' })
  expect(kept(w, 't2').answer).toMatchObject({ chose: 'keep', recommended: 'keep' })
  expect(said(told)).toContain('Dan kept both as built: no bigger version is built. Recorded on t1 and t2.')
  expect((await end($, w)).block).toBeUndefined()
})

test('words Dan typed, no answer, the dialog closing by itself and a row ticked beside None record nothing, and every row is still owed', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 3)
  const call = callIn(await batch($, { bigger: [], why: WHY }))
  for (const [answer, says] of [
    ['You decide', 'Dan typed "You decide" in place of choosing'],
    [undefined, 'Dan gave no answer'],
    ['afk', 'the dialog closed by itself'],
    ['None: keep each as built (Recommended), Making report 2 faster', 'Dan ticked a row beside the answer that ticks none'],
  ] as const) {
    w.ctl.answer = answer
    const told = await ask($, call)
    expect(said(told)).toContain(says)
    expect(said(told)).toContain('nothing is recorded')
  }
  for (const id of ['t1', 't2', 't3']) expect(kept(w, id).answer).toBeUndefined()
  expect(answers(w)).toEqual([])
})

test('under the batch source only the call the guard handed is asked: other words, an answer filled in, a subagent and a batch never made are refused', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  const call = callIn(await batch($, { bigger: [], why: WHY }))
  w.ctl.answer = 'None: keep each as built (Recommended)'
  const reworded = { ...call, questions: [{ ...call.questions[0], question: 'Keep both?' }] }
  expect((await ask($, reworded)).deny).toContain('This is not the question the bigger is better guard worded for batch b1')
  expect((await ask($, { ...call, answers: { [String(call.questions[0]?.question)]: 'None: keep each as built (Recommended)' } })).deny).toContain('without answers already filled in')
  expect((await ask($, call, { agentId: 'a1' })).deny).toContain('Only the main session asks Dan')
  expect((await ask($, { ...call, metadata: { source: `${OWED_SOURCE}:b9` } })).deny).toContain('names no question')
  expect(w.asked).toEqual([])
  for (const id of ['t1', 't2']) expect(kept(w, id).answer).toBeUndefined()
})

test('more than three rows are asked as one stated answer with every row named on screen first, and choosing the rows himself records nothing until the read back is confirmed', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 12)
  const made = await batch($, { bigger: [], why: WHY })
  const call = callIn(made)
  expect(call.questions[0]?.options.map(o => o.label)).toEqual(['Keep all 12 as built (Recommended)', ON_PAGE])
  expect(besideIn(made).rows?.map(r => r.key)).toEqual(['t1', 't2', 't3', 't4', 't5', 't6', 't7', 't8', 't9', 't10', 't11', 't12'])
  w.ctl.answer = ON_PAGE
  const told = await ask($, call)
  expect(w.logs.join('\n')).toContain('12. Making report 12 faster')
  expect(said(told)).toContain(`call ${BATCH} again with "ticked"`)
  expect(answers(w)).toEqual([])
  const back = await batch($, { bigger: [], why: WHY, ticked: ['t3', 't9'] }, 'b2')
  const again = callIn(back)
  expect(again.metadata).toEqual({ source: `${OWED_SOURCE}:b2` })
  expect(again.questions[0]?.question).toContain('build the bigger version of 2:\n1. Making report 3 faster\n2. Making report 9 faster\nThe other 10 are kept as built.')
  // The batch asked before it is no longer the one kept.
  expect((await ask($, call)).deny).toContain('names no question')
  w.ctl.answer = RECORD
  await ask($, again)
  expect(answers(w)).toHaveLength(12)
  expect(kept(w, 't3').answer).toMatchObject({ chose: 'bigger', recommended: 'keep' })
  expect(kept(w, 't9').answer).toMatchObject({ chose: 'bigger' })
  expect(kept(w, 't12').answer).toMatchObject({ chose: 'keep' })
})

test('as a question of the morning picker scope modes keeps, the batch is recorded from its own question alone, and the same call scope modes does not keep is refused', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  const beside = besideIn(await batch($, { bigger: [], why: WHY }))
  expect(beside.source).toBe(`${OWED_SOURCE}:b1`)
  const merges: Question = { question: 'Tick the pull requests to merge.', header: 'Merge', multiSelect: true, options: [{ label: '3.1 Merge #41', description: 'Changes the Slack drafts gate.' }, { label: 'None: hold each one', description: 'Nothing is merged.' }] }
  const morning: Call = { questions: [merges, beside.question], metadata: { source: 'scope-modes-morning:m1', parts: ['scope-modes-morning:m1', beside.source] } }
  w.ctl.answers = { [merges.question]: 'None: keep each as built', [beside.question.question]: 'Making report 2 faster' }
  expect((await ask($, morning)).deny).toContain('is not the morning picker scope modes keeps')
  expect(w.asked).toEqual([])
  await $.command.run({ command: 'keep-morning', args: JSON.stringify({ id: 'm1', ...morning }) } as never)
  const told = await ask($, morning)
  expect(told.deny).toBeUndefined()
  expect(w.asked.at(-1)?.questions).toHaveLength(2)
  expect(kept(w, 't1').answer).toMatchObject({ chose: 'keep' })
  expect(kept(w, 't2').answer).toMatchObject({ chose: 'bigger' })
  expect(said(told)).toContain('Recorded on t1 and t2.')
})

test('a morning picker none of whose questions is the guard\'s is left alone, and one that names a batch with other words in its place is refused', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  const beside = besideIn(await batch($, { bigger: [], why: WHY }))
  const other: Question = { question: 'Run it now?', header: 'Held', multiSelect: false, options: [{ label: '4.1 Run it now', description: 'Runs the held command.' }, { label: 'None: leave it', description: 'Nothing runs.' }] }
  const own: Call = { questions: [other, other], metadata: { source: 'scope-modes-morning:m1', parts: ['scope-modes-morning:m1', 'scope-modes-morning:m1'] } }
  expect((await ask($, own)).deny).toBeUndefined()
  const swapped: Call = { questions: [other, { ...beside.question, question: 'Keep both?' }], metadata: { source: 'scope-modes-morning:m2', parts: ['scope-modes-morning:m2', beside.source] } }
  await $.command.run({ command: 'keep-morning', args: JSON.stringify({ id: 'm2', ...swapped }) } as never)
  expect((await ask($, swapped)).deny).toContain('This is not the question the bigger is better guard worded for batch b1')
  for (const id of ['t1', 't2']) expect(kept(w, id).answer).toBeUndefined()
})

test('the batch tool refuses what it cannot word: no such question waiting, an id it does not hold, no reason, a subagent, and a row answered meanwhile is left out of the record', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  expect((await batch($, { bigger: ['t7'], why: WHY })).deny).toContain('"bigger" names t7, which is no keep or build bigger question waiting here')
  expect((await batch($, { bigger: [] })).deny).toContain('"why"')
  expect((await batch($, { bigger: [], why: WHY }, 'b1', { agentId: 'a1' })).deny).toContain('Only the main session')
  const call = callIn(await batch($, { bigger: [], why: WHY }))
  // Another session's dialog answers one row while this batch is open.
  w.ctl.whileOpen = () => {
    w.store['owed:t1'] = { ...(w.store['owed:t1'] as object), answer: { at: new Date(T0).toISOString(), session: 's9', chose: 'bigger', wording: 0 } }
  }
  w.ctl.answer = 'None: keep each as built (Recommended)'
  const told = await ask($, call)
  expect(kept(w, 't1').answer).toMatchObject({ chose: 'bigger', session: 's9' })
  expect(kept(w, 't2').answer).toMatchObject({ chose: 'keep' })
  expect(said(told)).toContain('t1 was not recorded')
  expect(answers(w).map(l => l.owed)).toEqual(['t2'])
})

test('with no keep or build bigger question waiting the batch tool says so, and asleep each due question is noted for the morning as the guard\'s own, by its id', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  w.tctl.asleep = true
  await end($, w)
  expect(w.tctl.notes.map(n => [n.kind, n.guard, n.owed])).toEqual([
    ['question', 'bigger-is-better', 't1'],
    ['question', 'bigger-is-better', 't2'],
  ])
  w.tctl.asleep = false
  const call = callIn(await batch($, { bigger: [], why: WHY }))
  w.ctl.answer = 'None: keep each as built (Recommended)'
  await ask($, call)
  expect((await batch($, { bigger: [], why: WHY }, 'b2')).deny).toContain('No keep or build bigger question waits on Dan here')
})

test('without scope modes loaded a morning picker is never honored for the guard\'s question', KIT, async ($, on) => {
  const w = treeWorld($, on)
  await start($, w)
  const q: Question = { question: 'Keep both?', header: 'On return', multiSelect: false, options: [{ label: 'Yes', description: '' }, { label: 'No', description: '' }] }
  const r = await ask($, { questions: [q, q], metadata: { source: 'scope-modes-morning:m1', parts: ['scope-modes-morning:m1', `${OWED_SOURCE}:b1`] } })
  expect(r.deny).toContain('is not the morning picker scope modes keeps')
})

test('a morning picker scope modes keeps that cannot be read is said as unread, never as a call that differs from it, and is asked once the read answers', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  const beside = besideIn(await batch($, { bigger: [], why: WHY }))
  const merges: Question = { question: 'Tick the pull requests to merge.', header: 'Merge', multiSelect: true, options: [{ label: '3.1 Merge #41', description: 'Changes the Slack drafts gate.' }, { label: 'None: hold each one', description: 'Nothing is merged.' }] }
  const morning: Call = { questions: [merges, beside.question], metadata: { source: 'scope-modes-morning:m1', parts: ['scope-modes-morning:m1', beside.source] } }
  await $.command.run({ command: 'keep-morning', args: JSON.stringify({ id: 'm1', ...morning }) } as never)
  w.ctl.answers = { [merges.question]: 'None: hold each one', [beside.question.question]: 'Making report 2 faster' }
  w.ctl.stateUnread = ['morningPicker']
  const r = await ask($, morning)
  expect(r.deny).toContain('Whether this call is the morning picker scope modes keeps could not be read (')
  expect(r.deny).toContain("so the guard's question in it was not asked and nothing is recorded.")
  expect(r.deny).not.toContain('is not the morning picker')
  expect(w.asked).toEqual([])
  w.ctl.stateUnread = []
  expect((await ask($, morning)).deny).toBeUndefined()
  expect(kept(w, 't2').answer).toMatchObject({ chose: 'bigger' })
})

test('a batch row whose decisions line could not be written is said as missing that line, never listed as recorded whole', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  const call = callIn(await batch($, { bigger: [], why: WHY }))
  w.ctl.answer = 'None: keep each as built (Recommended)'
  w.ctl.appendFails = ['decisions.jsonl']
  const told = await ask($, call)
  expect(told.deny).toBeUndefined()
  expect(kept(w, 't1').answer).toMatchObject({ chose: 'keep' })
  expect(kept(w, 't2').answer).toMatchObject({ chose: 'keep' })
  expect(said(told)).toContain("Recorded on t1 and t2. The decisions.jsonl line for t1 and t2 is still missing: those answers stand in the guard's store.")
})
