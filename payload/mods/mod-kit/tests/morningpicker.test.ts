import { expect } from 'claude-code/testing'
import { test } from './hang-ceiling.ts'
import { MORNING_SOURCE, TICK_ROWS, morningId, sameCall, sameQuestion, ticksIn, type MorningCall, type MorningQuestion } from '../hooks/morningpicker.ts'

const q = (question: string, labels: string[], multiSelect = true): MorningQuestion => ({ question, header: 'Morning', multiSelect, options: labels.map(label => ({ label, description: 'What it does.' })) })
const MERGE = q('Tick the pull requests to merge.', ['3.1 Merge #41', '3.2 Merge #42', 'None: hold each one'])
const BIGGER = q('Tick any bigger version to build next.', ['Faster report', 'Much faster report', 'None: keep each as built'])
const CALL: MorningCall = { questions: [MERGE], metadata: { source: `${MORNING_SOURCE}:m1` } }

test('the morning picker is told by its source, which carries its id after a colon', () => {
  expect(MORNING_SOURCE).toBe('scope-modes-morning')
  expect(morningId('scope-modes-morning:m1')).toBe('m1')
  for (const other of ['scope-modes-morning', 'scope-modes-morning:', 'xscope-modes-morning:m1', 'bigger-is-better-owed:b1', undefined, 7]) expect(morningId(other)).toBeUndefined()
})

test('a question sent is the one a mod built only to the letter, with nothing beside it', () => {
  expect(sameQuestion(JSON.parse(JSON.stringify(MERGE)), MERGE)).toBe(true)
  // The order a session writes the fields in is not a difference.
  expect(sameQuestion({ options: MERGE.options.map(o => ({ description: o.description, label: o.label })), multiSelect: true, header: 'Morning', question: MERGE.question }, MERGE)).toBe(true)
  expect(sameQuestion({ ...MERGE, question: `${MERGE.question} ` }, MERGE)).toBe(false)
  expect(sameQuestion({ ...MERGE, header: 'Merge' }, MERGE)).toBe(false)
  expect(sameQuestion({ ...MERGE, multiSelect: false }, MERGE)).toBe(false)
  expect(sameQuestion({ ...MERGE, options: MERGE.options.slice(0, 2) }, MERGE)).toBe(false)
  expect(sameQuestion({ ...MERGE, options: [...MERGE.options].reverse() }, MERGE)).toBe(false)
  expect(sameQuestion({ ...MERGE, options: MERGE.options.map(o => ({ ...o, preview: 'x' })) }, MERGE)).toBe(false)
  expect(sameQuestion({ ...MERGE, description: 'More words.' }, MERGE)).toBe(false)
  expect(sameQuestion('x', MERGE)).toBe(false)
})

test('a call is the one kept only when it holds that one question under that source, no answer is filled in and no agent sent it', () => {
  const sent = (over: Record<string, unknown> = {}) => ({ tool: 'AskUserQuestion', tool_use_id: 'q1', ...JSON.parse(JSON.stringify(CALL)), ...over })
  expect(sameCall(CALL, sent())).toBe(true)
  expect(sameCall(CALL, sent({ answers: {} }))).toBe(true)
  expect(sameCall(CALL, sent({ consent: { by: 'dan' }, requestMeta: {} }))).toBe(true)
  expect(sameCall(CALL, sent({ answers: { [MERGE.question]: '3.1 Merge #41' } }))).toBe(false)
  expect(sameCall(CALL, sent({ agentId: 'a1' }))).toBe(false)
  expect(sameCall(CALL, sent({ title: 'More words.' }))).toBe(false)
  for (const questions of [[MERGE, BIGGER], [MERGE, MERGE], [BIGGER], [], 'x', undefined]) expect(sameCall(CALL, sent({ questions }))).toBe(false)
  expect(sameCall(CALL, sent({ metadata: { ...CALL.metadata, source: 'scope-modes-morning:m2' } }))).toBe(false)
  expect(sameCall(CALL, sent({ metadata: { ...CALL.metadata, parts: [CALL.metadata.source] } }))).toBe(false)
  expect(sameCall(CALL, sent({ metadata: { ...CALL.metadata, note: 'x' } }))).toBe(false)
  for (const kept of [undefined, null, {}, { questions: CALL.questions }, { ...CALL, metadata: { source: 'next-issue' } }, { ...CALL, questions: [MERGE, MERGE] }, { ...CALL, questions: [{ question: MERGE.question }] }]) expect(sameCall(kept, sent())).toBe(false)
})

test('what Dan ticked is read from the dialog result by whole labels, given as a list or as one string of them', () => {
  expect(TICK_ROWS).toBe(3)
  const read = (given: unknown, of: MorningQuestion = MERGE) => ticksIn(of, { [of.question]: given })
  expect(read(['3.1 Merge #41', '3.2 Merge #42'])).toEqual({ state: 'picked', labels: ['3.1 Merge #41', '3.2 Merge #42'] })
  expect(read('3.1 Merge #41, 3.2 Merge #42')).toEqual({ state: 'picked', labels: ['3.1 Merge #41', '3.2 Merge #42'] })
  expect(read('None: hold each one')).toEqual({ state: 'picked', labels: ['None: hold each one'] })
  // One label inside another is never read as both.
  expect(read('Much faster report', BIGGER)).toEqual({ state: 'picked', labels: ['Much faster report'] })
  expect(read('Faster report, Much faster report', BIGGER)).toEqual({ state: 'picked', labels: ['Faster report', 'Much faster report'] })
})

test('a question with no answer is unanswered, and words that are not its labels are words Dan typed, never a tick', () => {
  const read = (answers: unknown, of: MorningQuestion = MERGE) => ticksIn(of, answers)
  for (const none of [undefined, null, 'x', {}, { [MERGE.question]: '' }, { [MERGE.question]: '  ' }, { [MERGE.question]: [] }, { 'Another question': '3.1 Merge #41' }]) expect(read(none)).toEqual({ state: 'unanswered' })
  expect(read({ [MERGE.question]: 'You tell me' })).toEqual({ state: 'typed', words: 'You tell me' })
  expect(read({ [MERGE.question]: ['3.1 Merge #41', 'and the rest later'] })).toEqual({ state: 'typed', words: '3.1 Merge #41, and the rest later' })
  expect(read({ [MERGE.question]: '3.1 Merge #41, and the rest later' })).toEqual({ state: 'typed', words: '3.1 Merge #41, and the rest later' })
  expect(read({ [MERGE.question]: 7 })).toEqual({ state: 'unanswered' })
  // A question that takes one answer takes one label.
  const one = q('Run it now?', ['4.1 Run it now', 'None: leave it'], false)
  expect(read({ [one.question]: '4.1 Run it now' }, one)).toEqual({ state: 'picked', labels: ['4.1 Run it now'] })
  expect(read({ [one.question]: ['4.1 Run it now', 'None: leave it'] }, one)).toEqual({ state: 'typed', words: '4.1 Run it now, None: leave it' })
})
