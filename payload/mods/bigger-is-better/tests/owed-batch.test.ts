import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { CHOOSE } from '../hooks/batch.ts'
import { NONE_OF_THEM, TICKED_ONLY } from '../hooks/mod-kit/morningpicker.ts'
import { OWED_SOURCE } from '../hooks/owed.ts'
import { handedKey } from '../hooks/handed.ts'
import { APP, KIT_SCOPE_LIVE, T0, ask, batchInFormat1, batched as batch, end, night, onBranch, said, type R, type TW } from './world.ts'

const BATCH = 'mcp__bigger-is-better__batch'
const WHY = 'Each was a small fix.'
type Question = { question: string; header: string; multiSelect: boolean; options: { label: string; description: string }[] }
type Call = { questions: Question[]; metadata: { source: string } }

const jsonAfter = <T>(text: string, mark: string): T => {
  const line = text.split('\n').find(l => l.includes(mark))
  if (line === undefined) throw new Error(`no "${mark}" in: ${text}`)
  return JSON.parse(line.slice(line.indexOf(mark) + mark.length).trim()) as T
}
const callIn = (r: R) => jsonAfter<Call>(said(r), 'exactly this input:')
const inputIn = (r: R) => {
  const text = said(r)
  const from = text.indexOf('{', text.lastIndexOf('exactly this input:'))
  return JSON.parse(text.slice(from, text.indexOf('}', from) + 1)) as { bigger: string[]; why?: string; choose?: boolean }
}
const kept = (w: TW, id: string) => w.store[`owed:${id}`] as Record<string, unknown> & { answer?: { chose: string; recommended?: string; wording?: number } }
const answers = (w: TW) => w.decisions().filter(l => l.kind === 'owed-answered')

test('the batch tool words the keep or build bigger questions waiting here as one question of ticks, and each tick is recorded on its own question as a single pick is', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 3)
  const made = await batch($, { bigger: ['t2'], why: WHY })
  expect(made.deny).toBeUndefined()
  const call = callIn(made)
  expect(call.metadata).toEqual({ source: `${OWED_SOURCE}:b1` })
  expect(call.questions).toHaveLength(1)
  expect(call.questions[0]?.options.map(o => o.label)).toEqual(['Making report 2 faster (Recommended)', 'Making the report page faster', 'Making report 3 faster', 'None of these: leave each as it stands'])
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

test('the answer that ticks none leaves every row as it stands, and a turn end is held with the batch tool where more than one such question waits', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  const held = await end($, w)
  expect(held.block).toContain(`ask them together: call ${BATCH}`)
  expect(held.block).toContain('t1: ')
  expect(held.block).toContain('t2: ')
  const call = callIn(await batch($, { bigger: [], why: WHY }))
  w.ctl.answer = 'None of these: leave each as it stands (Recommended)'
  const told = await ask($, call)
  expect(kept(w, 't1').answer).toMatchObject({ chose: 'keep', recommended: 'keep' })
  expect(kept(w, 't2').answer).toMatchObject({ chose: 'keep', recommended: 'keep' })
  expect(said(told)).toContain('Dan left both as they stand: no bigger version is built. Recorded on t1 and t2.')
  expect((await end($, w)).block).toBeUndefined()
})

const claimedOn = async (w: TW, k: number, tree: object) => {
  const branch = `agent-${k}`
  const subject = `${APP}@${branch}`
  w.store[await handedKey(subject)] = { v: 1, subject, main: APP, branch, lasting: true, session: 's1', at: new Date(T0).toISOString(), released: `o${k}` }
  w.trees[`${APP}/.claude/worktrees/${branch}`] = onBranch(branch, [], tree)
}

test("#5792: each row of a batch says how far its own job got when the batch is made: merged, committed, started, or not known where another released job shares the branch that holds commits, or GitHub did not answer", KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 5)
  const commits = [new Date(T0).toISOString()]
  await claimedOn(w, 2, { commits })
  w.tctl.lists['agent-2'] = [{ number: 31, mergedAt: new Date(T0).toISOString() }]
  untouched(w, 3)
  await claimedOn(w, 3, { status: ' M src/report.ts' })
  await claimedOn(w, 4, { status: ' M src/report.ts' })
  await claimedOn(w, 5, { commits })
  w.tctl.lists['agent-5'] = 'HTTP 502'
  const lines = String(callIn(await batch($, { bigger: [], why: WHY })).questions[0]?.question).split('\n')
  expect(lines.slice(0, 6)).toEqual([
    '5 jobs went ahead as you asked while you were gone, each with a bigger version on offer:',
    '1. Making the report page faster (committed, not merged)',
    '2. Making report 2 faster (merged)',
    '3. Making report 3 faster (started, not committed)',
    '4. Making report 4 faster (how far it got is not known)',
    '5. Making report 5 faster (how far it got is not known)',
  ])
  expect(lines.at(-1)).toBe('Recommended: leave all 5 as they stand. Each was a small fix.')
})

const untouched = (w: TW, k: number) => {
  const branch = `quiet-${k}`
  w.store[`owed:t${k}`] = { ...(w.store[`owed:t${k}`] as object), subject: `${APP}@${branch}`, main: APP, branch }
  w.trees[`${APP}/.claude/worktrees/${branch}`] = onBranch(branch, [])
}

test('#5841: a job nothing was built for is no row of the batch, and its own question is handed back beside it, so every job is asked about once', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 3)
  untouched(w, 3)
  const made = await batch($, { bigger: [], why: WHY })
  const call = callIn(made)
  expect(call.questions[0]?.options.map(o => o.label)).toEqual(['None of these: leave each as it stands (Recommended)', 'Making the report page faster', 'Making report 2 faster'])
  expect(JSON.stringify(call)).not.toMatch(/report 3|not built|nothing/i)
  const beside = said(made).split('\n').slice(1).join('\n')
  expect(beside).toContain('t3 is not in this batch')
  expect(beside).toContain('"question": "t3"')
  expect(beside).toContain('No version of making report 3 faster was built: build which?')
  expect(beside).not.toMatch(/"question": "t[12]"/)
  w.ctl.answer = 'None of these: leave each as it stands (Recommended)'
  expect((await ask($, call)).deny).toBeUndefined()
  const own = (await $.tool.call({ tool: 'mcp__bigger-is-better__recommend', tool_use_id: 'r3', question: 't3', why: WHY, recommend: 'asked' } as never)) as R
  w.ctl.answer = callIn(own).questions[0]?.options.find(o => o.label.endsWith('(Recommended)'))?.label
  expect((await ask($, callIn(own))).deny).toBeUndefined()
  expect(answers(w).map(l => l.owed)).toEqual(['t1', 't2', 't3'])
  expect((await end($, w)).block).toBeUndefined()
})

test('#5841: where every job waiting had nothing built, or a recommended id is one that had nothing built, the batch asks nothing and hands back each question to ask by itself', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 3)
  untouched(w, 3)
  const stray = (await batch($, { bigger: ['t3'], why: WHY })).deny
  expect(stray).toContain('"bigger" names t3, which is no keep or build bigger question waiting here')
  expect(stray).toContain('No version of making report 3 faster was built: build which?')
  untouched(w, 1)
  untouched(w, 2)
  const none = (await batch($, { bigger: [], why: WHY }, 'b2')).deny
  expect(none).toContain('No keep or build bigger question waits on Dan here')
  for (const [id, job] of [['t1', 'the report page'], ['t2', 'report 2'], ['t3', 'report 3']] as const) {
    expect(none).toContain(`"question": "${id}"`)
    expect(none).toContain(`No version of making ${job} faster was built: build which?`)
  }
})

test('#5841: a question Dan typed at, and one he was shown whose job now holds no work, are each handed back by themselves too', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 4)
  const at = new Date(T0).toISOString()
  const t2 = w.store['owed:t2'] as { parts: object }
  w.store['owed:t2'] = { ...t2, parts: { ...t2.parts, typed: [{ at, day: '2026-12-03', words: 'what does it cost?' }] } }
  const t3 = w.store['owed:t3'] as { parts: { wording: number } }
  w.store['owed:t3'] = { ...t3, parts: { ...t3.parts, lastAsked: { at, session: 's1', wording: t3.parts.wording } } }
  untouched(w, 3)
  const made = await batch($, { bigger: [], why: WHY })
  expect(callIn(made).questions[0]?.options.map(o => o.label)).toEqual(['None of these: leave each as it stands (Recommended)', 'Making the report page faster', 'Making report 4 faster'])
  const beside = said(made).split('\n').slice(1).join('\n')
  expect(beside).toContain('t2 and t3 are not in this batch')
  expect(beside).toContain('"question": "t2"')
  expect(beside).toContain('"question": "t3"')
})

test('#5841: a batch whose reason could not be drawn is refused with the questions left out of it still handed over', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 3)
  untouched(w, 3)
  const refused = (await batch($, { bigger: [], why: 'Each was a <b>small</b> fix.' })).deny
  expect(refused).toContain('Give a shorter "why".')
  expect(refused).toContain('t3 is not in this batch')
  expect(refused).toContain('"question": "t3"')
})

test('a batch asked in the words of the format before is recorded from his answer', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  const asked = '2 jobs were built as you asked while you were gone, each with a bigger version on offer. Tick each bigger version to build next. One left unticked is kept as built.\n\nRecommended: tick Making report 2 faster. Each was a small fix.'
  const questions: Question[] = []
  w.ctl.stateWritten = {
    key: 'owedBatch',
    change: v => {
      const before = batchInFormat1(v, asked)
      questions.push(before.question)
      return before
    },
  }
  const call = callIn(await batch($, { bigger: ['t2'], why: WHY }))
  w.ctl.answer = 'Making report 2 faster (Recommended)'
  const told = await ask($, { ...call, questions })
  expect(told.deny).toBeUndefined()
  expect(said(told)).toContain('Recorded on t1 and t2.')
  expect(kept(w, 't1').answer).toMatchObject({ chose: 'keep' })
  expect(kept(w, 't2').answer).toMatchObject({ chose: 'bigger' })
})

test('#5841: a job whose branch only took in a default branch that moved after the release is no row of the batch', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 3)
  untouched(w, 3)
  w.trees[`${APP}/.claude/worktrees/quiet-3`] = onBranch('quiet-3', [], { fromMain: [new Date(T0 + 1000).toISOString()] })
  const made = await batch($, { bigger: [], why: WHY })
  expect(JSON.stringify(callIn(made))).not.toContain('report 3')
  expect(said(made)).toContain('t3 is not in this batch')
})

test('#5841: with more than five jobs left out of the batch, the session is handed the question of every one', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 9)
  const left = [2, 3, 4, 5, 6, 7, 8, 9]
  for (const k of left) untouched(w, k)
  const beside = said(await batch($, { bigger: [], why: WHY }))
  expect(left.filter(k => !beside.includes(`"question": "t${k}"`))).toEqual([])
  expect(left.filter(k => !beside.includes(`No version of making report ${k} faster was built: build which?`))).toEqual([])
  expect(beside).not.toContain('handed over once')
})

test('#5792: a turn end and a batch call each ask GitHub about at most eight jobs, the rest read as not known, and the next one asks about those', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 20)
  const commits = [new Date(T0).toISOString()]
  for (let k = 2; k <= 20; k++) await claimedOn(w, k, { commits })
  const asks = () => w.counts.gh.filter(a => a[1] === 'pr' && a[2] === 'list').length
  const unknown = async (id: string) => {
    expect((await batch($, { bigger: [], why: WHY }, id)).deny).toBeUndefined()
    return Object.entries(w.store).filter(([key, held]) => key.startsWith('owed:t') && JSON.stringify(held).includes('The guard could not tell whether it was merged.')).length
  }
  let before = asks()
  await end($, w)
  expect(asks() - before).toBe(8)
  before = asks()
  expect(await unknown('b1')).toBe(3)
  expect(asks() - before).toBe(8)
  before = asks()
  expect(await unknown('b2')).toBe(0)
  expect(asks() - before).toBe(3)
})

test('#5792: a batch asked after GitHub\'s answers have aged is asked as it was worded, and asks GitHub nothing more', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 3)
  const commits = [new Date(T0).toISOString()]
  for (const k of [2, 3]) {
    await claimedOn(w, k, { commits })
    w.tctl.lists[`agent-${k}`] = [{ number: 30 + k, mergedAt: new Date(T0).toISOString() }]
  }
  const call = callIn(await batch($, { bigger: [], why: WHY }))
  await w.clock.advance(60 * 60 * 1000)
  const asks = w.counts.gh.length
  w.ctl.answer = 'None of these: leave each as it stands (Recommended)'
  expect((await ask($, call)).deny).toBeUndefined()
  expect(w.counts.gh.length).toBe(asks)
})

test('words Dan typed, no answer, the dialog closing by itself and a row ticked beside None record nothing, and every row is still owed', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 3)
  const call = callIn(await batch($, { bigger: [], why: WHY }))
  for (const [answer, says] of [
    ['You decide', 'Dan typed "You decide" in place of choosing'],
    [undefined, 'Dan gave no answer'],
    ['afk', 'the dialog closed by itself'],
    ['None of these: leave each as it stands (Recommended), Making report 2 faster', 'Dan ticked None as well as Making report 2 faster'],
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
  w.ctl.answer = 'None of these: leave each as it stands (Recommended)'
  const reworded = { ...call, questions: [{ ...call.questions[0], question: 'Keep both?' }] }
  expect((await ask($, reworded)).deny).toContain('This is not the question the bigger is better guard worded for batch b1')
  expect((await ask($, { ...call, answers: { [String(call.questions[0]?.question)]: 'None of these: leave each as it stands (Recommended)' } })).deny).toContain('without answers already filled in')
  expect((await ask($, call, { agentId: 'a1' })).deny).toContain('Only the main session asks Dan')
  expect((await ask($, { ...call, metadata: { source: `${OWED_SOURCE}:b9` } })).deny).toContain('names no question')
  expect(w.asked).toEqual([])
  for (const id of ['t1', 't2']) expect(kept(w, id).answer).toBeUndefined()
})

test('more than three rows are asked as one stated answer with every row named on screen first, and choosing the rows himself asks them in pickers of up to three tick boxes until none is left (#5123)', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 8)
  const made = await batch($, { bigger: ['t5'], why: WHY })
  expect(said(made)).not.toContain('beside')
  const call = callIn(made)
  expect(call.questions[0]?.options.map(o => o.label)).toEqual(['Build the bigger version of 1 (Recommended)', 'Leave all 8 as they stand', CHOOSE])
  w.ctl.answer = CHOOSE
  const told = await ask($, call)
  expect(answers(w)).toEqual([])
  expect(said(told)).toContain('Dan chose to pick the rows himself, so nothing is recorded')
  const first = inputIn(told)
  expect(first).toEqual({ bigger: ['t5'], why: WHY, choose: true })
  const one = callIn(await batch($, first, 'b2'))
  expect(one.questions).toHaveLength(1)
  expect(one.questions[0]?.question).toContain('3 jobs went ahead as you asked while you were gone, with 5 more to choose after these.')
  expect(one.questions[0]?.options.map(o => o.label)).toEqual(['Making report 5 faster (Recommended)', 'Making the report page faster', 'Making report 2 faster', 'None of these: leave each as it stands'])
  expect((await ask($, call)).deny).toContain('names no question')
  w.ctl.answer = 'Making report 2 faster'
  const second = await ask($, one)
  expect(said(second)).toContain('He still has 5 more questions to choose.')
  expect(inputIn(second)).toEqual({ bigger: [], choose: true })
  expect(said(second)).toContain('a new "why" (one line) for the rows left')
  const two = callIn(await batch($, { bigger: [], why: WHY, choose: true }, 'b3'))
  w.ctl.answer = 'None of these: leave each as it stands (Recommended)'
  const third = await ask($, two)
  expect(inputIn(third)).toEqual({ bigger: [], why: WHY, choose: true })
  const three = callIn(await batch($, inputIn(third), 'b4'))
  expect(three.questions[0]?.question).toContain('2 jobs went ahead as you asked while you were gone. Tick each')
  const last = await ask($, three)
  expect(said(last)).not.toContain('more question')
  expect(answers(w)).toHaveLength(8)
  expect(kept(w, 't2').answer).toMatchObject({ chose: 'bigger', recommended: 'keep' })
  expect(kept(w, 't5').answer).toMatchObject({ chose: 'keep', recommended: 'bigger' })
  expect((await batch($, { bigger: [], why: WHY }, 'b5')).deny).toContain('No keep or build bigger question waits on Dan here')
})

test('#5792: a batch too long to list names every job on his screen before it is asked, each with how far it got', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 9)
  await claimedOn(w, 9, { commits: [new Date(T0).toISOString()] })
  w.tctl.lists['agent-9'] = [{ number: 39, mergedAt: new Date(T0).toISOString() }]
  const call = callIn(await batch($, { bigger: [], why: WHY }))
  w.ctl.answer = CHOOSE
  await ask($, call)
  const named = w.logs.filter(l => l.includes('the 9 jobs its question is about'))
  expect(named).toHaveLength(1)
  for (let k = 2; k <= 8; k++) expect(named[0]).toContain(`${k}. Making report ${k} faster (committed, not merged)`)
  expect(named[0]).toContain('9. Making report 9 faster (merged)')
})

test('a picker of rows he chooses himself that he closes records nothing, and is asked again as tick boxes (#5123)', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 5)
  const call = callIn(await batch($, { bigger: [], why: WHY, choose: true }))
  w.ctl.answer = undefined
  expect(said(await ask($, call))).toContain('with "choose": true still in it')
  expect(answers(w)).toEqual([])
  expect((await batch($, { bigger: [], why: WHY, choose: 'yes' })).deny).toContain('"choose" must be true or false')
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
  w.ctl.answer = 'None of these: leave each as it stands (Recommended)'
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
  w.ctl.answer = 'None of these: leave each as it stands (Recommended)'
  await ask($, call)
  expect((await batch($, { bigger: [], why: WHY }, 'b2')).deny).toContain('No keep or build bigger question waits on Dan here')
})

test('a keep or build bigger question due while Dan slept is asked once, in the guard\'s own picker: answered there it is recorded and never asked again, at a turn end, through the batch tool or by itself (#4594, #5123)', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  w.tctl.asleep = true
  expect((await end($, w)).block).toBeUndefined()
  w.tctl.asleep = false
  w.ctl.answer = 'Making report 2 faster'
  expect((await ask($, callIn(await batch($, { bigger: [], why: WHY })))).deny).toBeUndefined()
  expect(w.asked).toHaveLength(1)
  expect(answers(w).map(l => [l.owed, l.chose])).toEqual([
    ['t1', 'keep'],
    ['t2', 'bigger'],
  ])
  expect((await end($, w)).block).toBeUndefined()
  expect((await batch($, { bigger: [], why: WHY }, 'b2')).deny).toContain('No keep or build bigger question waits on Dan here')
  const single: Question = { question: 'Build the bigger version too?', header: 'Bigger', multiSelect: false, options: [{ label: 'Build the bigger version too', description: '' }, { label: 'Stop at what was built', description: '' }] }
  for (const id of ['t1', 't2']) expect((await ask($, { questions: [single], metadata: { source: `${OWED_SOURCE}:${id}` } })).deny).toContain(`The question on ${id} was already answered`)
  expect(w.asked).toHaveLength(1)
})

test('a batch row whose decisions line could not be written is said as missing that line, never listed as recorded whole', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  const call = callIn(await batch($, { bigger: [], why: WHY }))
  w.ctl.answer = 'None of these: leave each as it stands (Recommended)'
  w.ctl.appendFails = ['decisions.jsonl']
  const told = await ask($, call)
  expect(told.deny).toBeUndefined()
  expect(kept(w, 't1').answer).toMatchObject({ chose: 'keep' })
  expect(kept(w, 't2').answer).toMatchObject({ chose: 'keep' })
  expect(said(told)).toContain("Recorded on t1 and t2. The decisions.jsonl line for t1 and t2 is still missing: those answers stand in the guard's store.")
})

test('None ticked beside a job records nothing and hands back one question that settles it, whichever way he then answers (#5794)', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 5)
  const call = callIn(await batch($, { bigger: [], why: WHY, choose: true }))
  w.ctl.answer = 'None of these: leave each as it stands (Recommended), Making report 2 faster'
  const settle = callIn(await ask($, call))
  expect(answers(w)).toEqual([])
  expect(settle.questions[0]?.options.map(o => o.label)).toEqual([TICKED_ONLY, NONE_OF_THEM])
  w.ctl.answer = TICKED_ONLY
  const told = await ask($, settle)
  expect(told.deny).toBeUndefined()
  expect(answers(w).map(l => [l.owed, l.chose])).toEqual([
    ['t1', 'keep'],
    ['t2', 'bigger'],
    ['t3', 'keep'],
  ])
  expect(inputIn(told)).toMatchObject({ bigger: [], choose: true })
  const rest = callIn(await batch($, inputIn(told), 'b2'))
  w.ctl.answer = String(rest.questions[0]?.options.slice(0, 2).map(o => o.label).join(', '))
  const again = callIn(await ask($, rest))
  w.ctl.answer = NONE_OF_THEM
  await ask($, again)
  expect(answers(w).slice(3).map(l => l.chose)).toEqual(['keep', 'keep'])
})

test('where the question that settles None ticked beside a job cannot be kept, none is handed over: nothing is recorded and the batch is asked again (#5794)', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 3)
  const call = callIn(await batch($, { bigger: [], why: WHY }))
  w.ctl.answer = 'None of these: leave each as it stands (Recommended), Making report 2 faster'
  w.ctl.whileOpen = () => void (w.ctl.stateFails = true)
  const told = said(await ask($, call))
  w.ctl.whileOpen = undefined
  w.ctl.stateFails = false
  expect(told).toContain('Dan ticked None as well as Making report 2 faster, so nothing is recorded')
  expect(told).toContain('Tell him the two cannot both stand, then ')
  expect(told).not.toContain('Ask him now which he meant')
  expect(answers(w)).toEqual([])
  expect((await end($, w)).block).toContain(`ask them together: call ${BATCH}`)
})
