import { expect } from 'claude-code/testing'
import { test } from './hang-ceiling.ts'
import { takesUnder } from './fastest-times.ts'
import { MORNING_SOURCE, NONE_OF_THEM, TICKED_ONLY, TICK_ROWS, morningId, noneLabel, rowsTicked, sameCall, sameQuestion, settleQuestion, ticksIn, type MorningCall, type MorningQuestion, type Ticks } from '../hooks/morningpicker.ts'
import { askFault } from '../hooks/shown.ts'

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

test('a ticked label the dialog put in double quotes is read as that label, alone and beside others, in whatever order they come (#5720)', () => {
  const COMMA = '3.7 The same line height question, noted twic... (Recommended)'
  const PLAIN = '3.8 The referral credit design: you said Skip... (Recommended)'
  const QUOTED = '3.9 Fix "carries on" line'
  const of = q('Tick each to have looked into now.', [COMMA, PLAIN, QUOTED, 'None of these: leave each as reported'])
  const read = (given: unknown) => ticksIn(of, { [of.question]: given })
  expect(read('"3.7 The same line height question, noted twic... (Recommended)", 3.8 The referral credit design: you said Skip... (Recommended)')).toEqual({ state: 'picked', labels: [COMMA, PLAIN] })
  expect(read(`"${COMMA}"`)).toEqual({ state: 'picked', labels: [COMMA] })
  expect(read(COMMA)).toEqual({ state: 'picked', labels: [COMMA] })
  expect(read(`${PLAIN}, "3.9 Fix \\"carries on\\" line", "${COMMA}"`)).toEqual({ state: 'picked', labels: [COMMA, PLAIN, QUOTED] })
  expect(read(QUOTED)).toEqual({ state: 'picked', labels: [QUOTED] })
  expect(read([`"${COMMA}"`, PLAIN])).toEqual({ state: 'picked', labels: [COMMA, PLAIN] })
  expect(read(`"${COMMA}", "and tell me more, please"`)).toEqual({ state: 'typed', words: `"${COMMA}", "and tell me more, please"` })
  expect(read(`"${COMMA}", "${COMMA}"`).state).toBe('typed')
})

test('the answer that ticks none says it means none of the rows, and one given beside a tick is told from either alone (#5794)', () => {
  expect(noneLabel(3, 'keep each as built')).toBe('None of these: keep each as built')
  expect(noneLabel(1, 'keep it as built')).toBe('None: keep it as built')
  const none = noneLabel(2, 'hold each one')
  const NAMES = ['3.1 Merge #41', '3.2 Merge #42', 'None: of the old flags are removed']
  expect(rowsTicked(NAMES, ['3.1 Merge #41 (Recommended)', none])).toEqual({ rows: ['3.1 Merge #41'], mixed: true })
  expect(rowsTicked(NAMES, [`${none} (Recommended)`])).toEqual({ rows: [], mixed: false })
  expect(rowsTicked(NAMES, ['3.1 Merge #41', '3.2 Merge #42'])).toEqual({ rows: ['3.1 Merge #41', '3.2 Merge #42'], mixed: false })
  expect(rowsTicked(NAMES, ['None: of the old flags are removed (Recommended)'])).toEqual({ rows: ['None: of the old flags are removed'], mixed: false })
  expect(rowsTicked(NAMES, ['None: of the old flags are removed', none])).toEqual({ rows: ['None: of the old flags are removed'], mixed: true })
})

test('a None ticked beside rows is settled by one question that names the rows and takes one answer (#5794)', () => {
  const NAMES = ['3.1 Merge #41', '3.2 Merge #42']
  const of = { ...MERGE, options: MERGE.options.map(o => (o.label.startsWith('None') ? { ...o, description: 'Nothing is merged.' } : o)) }
  const settle = settleQuestion(of, NAMES, NAMES)
  expect(settle).toEqual({
    question: 'You ticked None as well as the 2 rows below, so nothing is recorded yet. Which did you mean?\n\n3.1 Merge #41\n3.2 Merge #42',
    header: 'Morning',
    multiSelect: false,
    options: [
      { label: TICKED_ONLY, description: 'Each row named above is ticked, and no other.' },
      { label: NONE_OF_THEM, description: 'Nothing is merged.' },
    ],
  })
  expect(settleQuestion(of, NAMES, ['3.1 Merge #41']).question).toContain('as well as the row below')
  expect(settleQuestion(of, NAMES, ['3.1 Merge #41'], ['3.1: ticked records "Yes".', '3.2: ticked records "No".']).question).toBe('You ticked None as well as the row below, so nothing is recorded yet. Which did you mean?\n\n3.1 Merge #41\n\n3.1: ticked records "Yes".\n3.2: ticked records "No".')
  const odd = { ...of, options: [{ label: 'None: of the old flags are removed', description: 'You get: tidier code' }, ...of.options.slice(2)] }
  expect(settleQuestion(odd, ['None: of the old flags are removed'], ['None: of the old flags are removed']).options[1]?.description).toBe('Nothing is merged.')
  expect(askFault({ questions: [settle] })).toBeUndefined()
  expect(ticksIn(settle, { [settle.question]: `${TICKED_ONLY}, ${NONE_OF_THEM}` }).state).toBe('typed')
})

test('a label holding a double quote is read as that label however the dialog writes the quote inside the outer ones: escaped, doubled or as it is (#5720)', () => {
  const BOTH = '3.8 Say "yes, please" once'
  const QUOTED = '3.9 Fix "carries on" line'
  const of = q('Tick each to have looked into now.', [BOTH, QUOTED, '3.7 Plain', 'None of these: leave each as reported'])
  const read = (given: unknown) => ticksIn(of, { [of.question]: given })
  for (const said of [(l: string) => `"${l.replaceAll('"', '\\"')}"`, (l: string) => `"${l.replaceAll('"', '""')}"`, (l: string) => `"${l}"`]) {
    expect(read(said(BOTH))).toEqual({ state: 'picked', labels: [BOTH] })
    expect(read(`3.7 Plain, ${said(QUOTED)}, ${said(BOTH)}`)).toEqual({ state: 'picked', labels: [BOTH, QUOTED, '3.7 Plain'] })
    expect(read([said(BOTH), '3.7 Plain'])).toEqual({ state: 'picked', labels: [BOTH, '3.7 Plain'] })
    expect(read(`${said(BOTH)}, and tell me more`).state).toBe('typed')
  }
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

const NONE = 'None of these: leave each as reported'
const ISSUE = '3.1 If your Gmail signature is ever damaged,... (Recommended)'
const PLAIN = '3.2 Keep the weekly digest to one short page... (Recommended)'
const HALF = '3.3 Footer note: shorten the line that says "ca... (Recommended)'
const SPACED = '3.4 Say yes, then wait for the reply'
const ONE = '4.1 Merge the fix'
const TWO = '4.2 Run the check'
const BOTH = `${ONE}, ${TWO}`
const ENDS = '6.1 Ask first,'
const SENDS = '6.2 Then send it'
const TWICE = '6.3 Stop, look, listen'
const SAYS = '6.5 Say "yes, please" once'
const SHORT = '6.4 Send the note'
const LONG = `${SHORT}, then file it`
const HOLD = '6.6 Hold'
const HOLD_IN_QUOTES = `"${HOLD}"`
const PAIR = '7.1 Wait, 7.1 Wait'
const TRIPLE = `${PAIR}, 7.1 Wait`

const REPORT = q('Tick each to have looked into now.', [ISSUE, PLAIN, HALF, NONE])
const ROUTE = q('Tick each to have looked into now.', [SPACED, ISSUE, PLAIN, NONE])
const TWO_WAYS = q('Tick each to run now.', [ONE, TWO, BOTH, NONE])
const SHAPES = q('Tick each to send now.', [ENDS, SENDS, TWICE, SAYS])
const BEGINS = q('Tick each to send now.', [SHORT, LONG, NONE])
const HOLDS = q('Tick each to hold.', [HOLD_IN_QUOTES, HOLD, NONE])
const SAME = q('Tick each to wait on.', [PAIR, TRIPLE, NONE])
const ONE_ANSWER = q('Which one runs now?', [ONE, TWO, BOTH], false)

const ticked = (...labels: string[]): Ticks => ({ state: 'picked', labels })
const typedAs = (words: string): Ticks => ({ state: 'typed', words })

const COMMA_ROWS: readonly (readonly [string, MorningQuestion, string | string[], Ticks])[] = [
  ['the answer of the issue: its label bare and first, a plain label, and one the dialog quoted for the double quote in it', REPORT, `${ISSUE}, ${PLAIN}, "3.3 Footer note: shorten the line that says \\"ca... (Recommended)"`, ticked(ISSUE, PLAIN, HALF)],
  ['the label of the issue ticked alone, bare', REPORT, ISSUE, ticked(ISSUE)],
  ['the label of the issue ticked alone, in double quotes', REPORT, `"${ISSUE}"`, ticked(ISSUE)],
  ['the label of the issue bare before one other row', REPORT, `${ISSUE}, ${PLAIN}`, ticked(ISSUE, PLAIN)],
  ['the label of the issue in double quotes before one other row', REPORT, `"${ISSUE}", ${PLAIN}`, ticked(ISSUE, PLAIN)],
  ['the label of the issue bare after one other row', REPORT, `${PLAIN}, ${ISSUE}`, ticked(ISSUE, PLAIN)],
  ['a label with a comma and a space, bare and not last, as the route that quotes nothing writes it', ROUTE, `${SPACED}, ${PLAIN}`, ticked(SPACED, PLAIN)],
  ['two labels with commas, both bare', ROUTE, `${SPACED}, ${ISSUE}, ${PLAIN}`, ticked(SPACED, ISSUE, PLAIN)],
  ['one label with a comma in double quotes and one bare in the same answer', ROUTE, `"${SPACED}", ${ISSUE}, ${PLAIN}`, ticked(SPACED, ISSUE, PLAIN)],
  ['bare labels with commas in another order than the rows were offered in', ROUTE, `${PLAIN}, ${ISSUE}, ${SPACED}`, ticked(SPACED, ISSUE, PLAIN)],
  ['an answer that reads as two rows and also as one other row records nothing', TWO_WAYS, BOTH, typedAs(BOTH)],
  ['the row whose label is two other labels, in double quotes, reads one way', TWO_WAYS, `"${BOTH}"`, ticked(BOTH)],
  ['two rows that together spell a third, one of them in double quotes, read one way', TWO_WAYS, `${ONE}, "${TWO}"`, ticked(ONE, TWO)],
  ['an answer that reads two ways as the same rows is those rows', SAME, `${PAIR}, ${TRIPLE}`, ticked(PAIR, TRIPLE)],
  ['an answer that is one label bare and another label in double quotes records nothing', HOLDS, HOLD_IN_QUOTES, typedAs(HOLD_IN_QUOTES)],
  ['an answer whose only reading ticks one row twice records nothing', REPORT, `${ISSUE}, ${ISSUE}`, typedAs(`${ISSUE}, ${ISSUE}`)],
  ['words that open with a bare label holding a comma and go on are words he typed', REPORT, `${ISSUE}, and tell me more`, typedAs(`${ISSUE}, and tell me more`)],
  ['words that run on from such a label with no comma between are words he typed', REPORT, `${ISSUE} and more`, typedAs(`${ISSUE} and more`)],
  ['the start of a label, up to its comma, is words he typed', ROUTE, '3.4 Say yes', typedAs('3.4 Say yes')],
  ['the end of a label, from its comma on, after another label is words he typed', ROUTE, `${PLAIN}, then wait for the reply`, typedAs(`${PLAIN}, then wait for the reply`)],
  ['a label and then typed words that hold a comma are words he typed', REPORT, `${PLAIN}, yes, that one`, typedAs(`${PLAIN}, yes, that one`)],
  ['a label that ends in a comma, bare before another row', SHAPES, `${ENDS}, ${SENDS}`, ticked(ENDS, SENDS)],
  ['a label holding two commas, bare before another row', SHAPES, `${TWICE}, ${SENDS}`, ticked(SENDS, TWICE)],
  ['a label holding a double quote and a comma, bare before another row', SHAPES, `${SAYS}, ${SENDS}`, ticked(SENDS, SAYS)],
  ['a label written with its double quotes doubled beside a bare label holding two commas', SHAPES, `"6.5 Say ""yes, please"" once", ${TWICE}, ${SENDS}`, ticked(SENDS, TWICE, SAYS)],
  ['every row of a picker ticked, the three with commas bare', SHAPES, `${ENDS}, ${SENDS}, ${TWICE}, ${SAYS}`, ticked(ENDS, SENDS, TWICE, SAYS)],
  ['of two labels where one begins the other, the longer ticked alone and bare is the longer row only', BEGINS, LONG, ticked(LONG)],
  ['of two labels where one begins the other, the longer bare before the shorter', BEGINS, `${LONG}, ${SHORT}`, ticked(SHORT, LONG)],
  ['of two labels where one begins the other, the shorter before the longer', BEGINS, `${SHORT}, ${LONG}`, ticked(SHORT, LONG)],
  ['a question that takes one answer reads one whole label as that label, though it could be split into two others', ONE_ANSWER, BOTH, ticked(BOTH)],
  ['a question that takes one answer never takes two labels', ONE_ANSWER, `${ONE}, "${TWO}"`, typedAs(`${ONE}, "${TWO}"`)],
  ['an answer given as a list reads each whole entry as one label, bare with its comma', REPORT, [ISSUE, PLAIN], ticked(ISSUE, PLAIN)],
  ['a list of two labels that together spell a third is those two rows', TWO_WAYS, [ONE, TWO], ticked(ONE, TWO)],
  ['a list of one entry that is a whole label is that row', TWO_WAYS, [BOTH], ticked(BOTH)],
  ['a list of one entry that holds two labels, one bare with its comma, is both rows', REPORT, [`${ISSUE}, ${PLAIN}`], ticked(ISSUE, PLAIN)],
]

for (const [name, of, given, want] of COMMA_ROWS) {
  test(`#6043: ${name}`, () => {
    expect(ticksIn(of, { [of.question]: given })).toEqual(want)
  })
}

test('#6043: an answer that twelve pairs of rows could each be read two ways, with typed words at its end, is read in under 8 times as long as the same answer over rows that read one way', () => {
  const pairs = Array.from({ length: 12 }, (_, i) => [`${i + 1}.1 Left`, `${i + 1}.2 Right`] as const)
  const each = pairs.flat()
  const answer = `${each.join(', ')}, and tell me more`
  const reading = (of: MorningQuestion) => () => () => {
    for (let copy = 0; copy < 8; copy++) expect(ticksIn(of, { [of.question]: answer })).toEqual(typedAs(answer))
  }
  takesUnder({ times: 8, leastRounds: 7, yardstick: reading(q('Tick each.', each)), subject: reading(q('Tick each.', [...each, ...pairs.map(([left, right]) => `${left}, ${right}`)])) })
})

test('#6043: over four rows whose labels are one word said 2, 4, 8 and 16 times with commas between, twenty answers of 41 such words are read in under 4 times as long as forty answers of 21', () => {
  const said = (times: number): string => Array.from({ length: times }, () => 'w').join(', ')
  const of = q('Tick each.', [2, 4, 8, 16].map(said))
  const reading = (words: number, copies: number) => () => () => {
    for (let copy = 0; copy < copies; copy++) expect(ticksIn(of, { [of.question]: said(words) })).toEqual(typedAs(said(words)))
  }
  takesUnder({ times: 4, leastRounds: 7, yardstick: reading(21, 40), subject: reading(41, 20) })
})
