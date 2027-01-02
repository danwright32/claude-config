import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { CHOOSE, LISTED_ROWS, batchChoices, batchOf, namedRows, readBatch, type BatchRow, type LeftRows } from '../hooks/batch.ts'
import { askFault } from '../hooks/mod-kit/shown.ts'
import { NONE_OF_THEM, TICKED_ONLY, ticksIn } from '../hooks/mod-kit/morningpicker.ts'

const row = (n: number): BatchRow => ({ id: `t${n}`, wording: 0, job: `making report ${n} faster`, gets: `report ${n} loads in 0.4 seconds`, reached: 'merged' })
const rows = (n: number) => Array.from({ length: n }, (_, i) => row(i + 1))
const batch = (n: number, recommended: string[] = [], left?: LeftRows) => batchOf({ id: 'b1', at: '2026-12-06T12:00:00.000Z', session: 's1', rows: rows(n), recommended, why: 'Each was a small fix.', ...(left ? { left } : {}) })
const answered = (b: ReturnType<typeof batch>, given: unknown) => batchChoices(b, ticksIn(b.question, { [b.question.question]: given }))

test('up to three rows are asked as tick boxes, each row an answer that says what its bigger version gets, with an answer that ticks none', () => {
  const b = batch(3)
  expect(b.form).toBe('ticks')
  expect(b.question).toEqual({
    question: ['3 jobs went ahead as you asked while you were gone, each with a bigger version on offer. Tick each bigger version to build next. One left unticked is left as it stands.', '', 'Recommended: tick None, and leave each as it stands. Each was a small fix.'].join('\n'),
    header: 'On return',
    multiSelect: true,
    options: [
      { label: 'None of these: leave each as it stands (Recommended)', description: 'No bigger version is built.' },
      { label: 'Making report 1 faster', description: 'Merged. You get: report 1 loads in 0.4 seconds' },
      { label: 'Making report 2 faster', description: 'Merged. You get: report 2 loads in 0.4 seconds' },
      { label: 'Making report 3 faster', description: 'Merged. You get: report 3 loads in 0.4 seconds' },
    ],
  })
  expect(askFault({ questions: [b.question] })).toBeUndefined()
})

test('the rows the session recommends come first and say so, and one row alone takes one answer', () => {
  const b = batch(3, ['t2'])
  expect(b.question.options.map(o => o.label)).toEqual(['Making report 2 faster (Recommended)', 'Making report 1 faster', 'Making report 3 faster', 'None of these: leave each as it stands'])
  expect(b.question.question).toContain('Recommended: tick Making report 2 faster. Each was a small fix.')
  const one = batch(1)
  expect(one.question.multiSelect).toBe(false)
  expect(one.question.question.startsWith('1 job went ahead as you asked while you were gone, with a bigger version on offer. ')).toBe(true)
  expect(one.question.options.map(o => o.label)).toEqual(['None: leave it as it stands (Recommended)', 'Making report 1 faster'])
})

test('a tick chooses the bigger version of its row and keep for every other, None keeps each, and anything else chooses nothing', () => {
  const b = batch(3, ['t2'])
  expect(answered(b, ['Making report 2 faster (Recommended)', 'Making report 3 faster'])).toEqual({ chose: { t1: 'keep', t2: 'bigger', t3: 'bigger' } })
  expect(answered(b, 'Making report 1 faster')).toEqual({ chose: { t1: 'bigger', t2: 'keep', t3: 'keep' } })
  expect(answered(b, 'None of these: leave each as it stands')).toEqual({ chose: { t1: 'keep', t2: 'keep', t3: 'keep' } })
  expect(answered(b, ['None of these: leave each as it stands', 'Making report 1 faster'])).toEqual({ none: 'mixed', ticked: ['t1'] })
  expect(answered(b, 'You pick')).toEqual({ none: 'typed', words: 'You pick' })
  expect(answered(b, undefined)).toEqual({ none: 'unanswered' })
  expect(answered(b, [])).toEqual({ none: 'unanswered' })
})

test('more than three rows are asked as one stated answer: the rows are listed, the recommendation is the first answer, and he may choose the rows himself instead', () => {
  const b = batch(16)
  expect(b.form).toBe('stated')
  expect(b.question.multiSelect).toBe(false)
  const lines = b.question.question.split('\n')
  expect(lines[0]).toBe('16 jobs went ahead as you asked while you were gone, each with a bigger version on offer:')
  expect(lines.slice(1, 1 + LISTED_ROWS)).toEqual(Array.from({ length: LISTED_ROWS }, (_, i) => `${i + 1}. Making report ${i + 1} faster (merged)`))
  expect(lines[1 + LISTED_ROWS]).toBe(`and ${16 - LISTED_ROWS} more, named in the guard's line above.`)
  expect(lines.at(-1)).toBe('Recommended: leave all 16 as they stand. Each was a small fix.')
  expect(b.question.options.map(o => o.label)).toEqual(['Leave all 16 as they stand (Recommended)', CHOOSE])
  expect(askFault({ questions: [b.question] })).toBeUndefined()
  expect(answered(b, 'Leave all 16 as they stand (Recommended)')).toEqual({ chose: Object.fromEntries(rows(16).map(r => [r.id, 'keep'])) })
  expect(answered(b, CHOOSE)).toEqual({ none: 'choose' })
  expect(answered(b, 'Later')).toEqual({ none: 'typed', words: 'Later' })
})

test('a stated answer that recommends bigger versions lists those rows first and offers them as the first answer, beside keeping all', () => {
  const b = batch(5, ['t4', 't2'])
  expect(b.question.question.split('\n').slice(1, 6)).toEqual(['1. Making report 2 faster (merged)', '2. Making report 4 faster (merged)', '3. Making report 1 faster (merged)', '4. Making report 3 faster (merged)', '5. Making report 5 faster (merged)'])
  expect(b.question.question).toContain('Recommended: build the bigger version of 1 and 2, and leave the other 3 as they stand. Each was a small fix.')
  expect(b.question.options.map(o => o.label)).toEqual(['Build the bigger version of 1 and 2 (Recommended)', 'Leave all 5 as they stand', CHOOSE])
  expect(answered(b, 'Build the bigger version of 1 and 2 (Recommended)')).toEqual({ chose: { t1: 'keep', t2: 'bigger', t3: 'keep', t4: 'bigger', t5: 'keep' } })
  expect(answered(b, 'Leave all 5 as they stand')).toEqual({ chose: { t1: 'keep', t2: 'keep', t3: 'keep', t4: 'keep', t5: 'keep' } })
  expect(askFault({ questions: [b.question] })).toBeUndefined()
})

test('a stated answer that recommends every bigger version names no rows left as they stand, since none is', () => {
  const b = batch(4, ['t1', 't2', 't3', 't4'])
  expect(b.question.question.split('\n').at(-1)).toBe('Recommended: build the bigger version of 1, 2, 3 and 4. Each was a small fix.')
  expect(b.question.options[0]).toEqual({ label: 'Build the bigger version of 1, 2, 3 and 4 (Recommended)', description: 'Each is a new job, offered to you first.' })
  expect(askFault({ questions: [b.question] })).toBeUndefined()
})

test('rows he chooses himself are asked as tick boxes that say how many come after, and a tick there chooses as any other (#5123)', () => {
  const b = batch(3, ['t2'], { ids: ['t4', 't5'], bigger: ['t5'] })
  expect(b.form).toBe('ticks')
  expect(b.question.question.split('\n')[0]).toBe('3 jobs went ahead as you asked while you were gone, with 2 more to choose after these. Tick each bigger version to build next. One left unticked is left as it stands.')
  expect(answered(b, 'Making report 1 faster')).toEqual({ chose: { t1: 'bigger', t2: 'keep', t3: 'keep' } })
  expect(batch(1, [], { ids: [], bigger: [] }).question.question.split('\n')[0]).toBe('1 job went ahead as you asked while you were gone. Build its bigger version next?')
  expect(askFault({ questions: [b.question] })).toBeUndefined()
  expect(readBatch(JSON.parse(JSON.stringify(b)))).toEqual(b)
  expect(readBatch({ ...b, left: { ids: ['t4'] } })).toBeUndefined()
})

test('two rows that would read the same are told apart, and a long job is cut to one row of the dialog', () => {
  const same = batchOf({ id: 'b1', at: '2026-12-06T12:00:00.000Z', session: 's1', rows: [row(1), { ...row(1), id: 't2' }], recommended: [], why: 'Small.' })
  const labels = same.question.options.map(o => o.label)
  expect(new Set(labels).size).toBe(labels.length)
  const long = batchOf({ id: 'b1', at: '2026-12-06T12:00:00.000Z', session: 's1', rows: [{ ...row(1), job: `making ${'the report '.repeat(20)}faster` }, row(2)], recommended: [], why: 'Small.' })
  expect(Math.max(...long.question.options.map(o => o.label.length))).toBeLessThanOrEqual(60)
})

test('a batch is read back from what was kept only where it reads as one', () => {
  const b = batch(3, ['t2'])
  expect(readBatch(JSON.parse(JSON.stringify(b)))).toEqual(b)
  for (const bad of [undefined, null, {}, { ...b, v: 1 }, { ...b, rows: b.rows.map(({ reached: _, ...r }) => r) }, { ...b, rows: b.rows.map(r => ({ ...r, reached: 'built' })) }, { ...b, rows: [] }, { ...b, rows: [{ id: 't1' }] }, { ...b, question: 'x' }, { ...b, form: 'other' }, { ...b, recommended: ['t9'] }]) expect(readBatch(bad)).toBeUndefined()
})

const keptBefore = (n: number, recommended: string[], form: 'ticks' | 'stated', question: { question: string; options: { label: string; description: string }[] }) => ({
  v: 1,
  id: 'b1',
  at: '2026-12-06T12:00:00.000Z',
  session: 's1',
  form,
  rows: rows(n).map(({ reached: _, ...r }) => r),
  recommended,
  why: 'Each was a small fix.',
  question: { question: question.question, header: 'On return', multiSelect: form === 'ticks', options: question.options },
})
const TICKS_BEFORE = keptBefore(3, ['t2'], 'ticks', {
  question: '3 jobs were built as you asked while you were gone, each with a bigger version on offer. Tick each bigger version to build next. One left unticked is kept as built.\n\nRecommended: tick Making report 2 faster. Each was a small fix.',
  options: [
    { label: 'Making report 2 faster (Recommended)', description: 'You get: report 2 loads in 0.4 seconds' },
    { label: 'Making report 1 faster', description: 'You get: report 1 loads in 0.4 seconds' },
    { label: 'Making report 3 faster', description: 'You get: report 3 loads in 0.4 seconds' },
    { label: 'None of these: keep each as built', description: 'No bigger version is built.' },
  ],
})
const STATED_BEFORE = keptBefore(4, ['t1'], 'stated', {
  question:
    '4 jobs were built as you asked while you were gone, each with a bigger version on offer:\n1. Making report 1 faster\n2. Making report 2 faster\n3. Making report 3 faster\n4. Making report 4 faster\n\nRecommended: build the bigger version of 1, and keep the other 3 as built. Each was a small fix.',
  options: [
    { label: 'Build the bigger version of 1 (Recommended)', description: 'Each is a new job, offered to you first. The rest are kept as built.' },
    { label: 'Keep all 4 as built', description: 'No bigger version is built.' },
    { label: CHOOSE, description: 'Nothing is recorded yet. They are asked next, up to three at a time.' },
  ],
})

test('a batch kept in the format before still reads, in the words Dan was asked in, and his answer to it is taken', () => {
  const ticks = readBatch(TICKS_BEFORE)
  expect(ticks?.question).toEqual(TICKS_BEFORE.question)
  expect(ticks?.rows.map(r => [r.id, r.reached])).toEqual([['t1', 'unknown'], ['t2', 'unknown'], ['t3', 'unknown']])
  if (ticks === undefined) throw new Error('the ticks kept before were not read')
  expect(answered(ticks, 'Making report 2 faster (Recommended), Making report 3 faster')).toEqual({ chose: { t1: 'keep', t2: 'bigger', t3: 'bigger' } })
  expect(answered(ticks, 'None of these: keep each as built')).toEqual({ chose: { t1: 'keep', t2: 'keep', t3: 'keep' } })
  const settle = batchOf({ ...ticks, settles: ['t3'] })
  expect(readBatch(JSON.parse(JSON.stringify(settle)))).toEqual(settle)
  const stated = readBatch(STATED_BEFORE)
  expect(stated?.question).toEqual(STATED_BEFORE.question)
  if (stated === undefined) throw new Error('the stated answer kept before was not read')
  expect(answered(stated, 'Keep all 4 as built')).toEqual({ chose: { t1: 'keep', t2: 'keep', t3: 'keep', t4: 'keep' } })
  expect(answered(stated, 'Build the bigger version of 1 (Recommended)')).toEqual({ chose: { t1: 'bigger', t2: 'keep', t3: 'keep', t4: 'keep' } })
  expect(answered(stated, CHOOSE)).toEqual({ none: 'choose' })
  expect(readBatch({ ...TICKS_BEFORE, question: batch(3, ['t2']).question })).toBeUndefined()
  expect(readBatch({ ...TICKS_BEFORE, v: 3 })).toBeUndefined()
})

test('a batch settling a None ticked beside rows asks one question of two answers, and is read back as kept (#5794)', () => {
  const b = batchOf({ ...batch(3, ['t2'], { ids: ['t4'], bigger: [] }), settles: ['t1', 't2'] })
  expect(b.question.multiSelect).toBe(false)
  expect(b.question.question).toContain('\n\nMaking report 1 faster\nMaking report 2 faster')
  expect(askFault({ questions: [b.question] })).toBeUndefined()
  expect(answered(b, TICKED_ONLY)).toEqual({ chose: { t1: 'bigger', t2: 'bigger', t3: 'keep' } })
  expect(answered(b, NONE_OF_THEM)).toEqual({ chose: { t1: 'keep', t2: 'keep', t3: 'keep' } })
  expect(answered(b, 'neither')).toEqual({ none: 'typed', words: 'neither' })
  expect(readBatch(JSON.parse(JSON.stringify(b)))).toEqual(b)
  for (const settles of [[], ['t9'], 'x']) expect(readBatch({ ...b, settles })).toBeUndefined()
})

test('a job whose name begins as the answer that ticks none does is read as that job, and None as the question\'s own answer (#5794)', () => {
  const named = [{ ...row(1), job: 'none: of the old flags are removed' }, row(2)]
  const b = batchOf({ id: 'b1', at: '2026-12-06T12:00:00.000Z', session: 's1', rows: named, recommended: [], why: 'Each was a small fix.' })
  const NAME = 'None: of the old flags are removed'
  expect(answered(b, NAME)).toEqual({ chose: { t1: 'bigger', t2: 'keep' } })
  expect(answered(b, [NAME, 'Making report 2 faster'])).toEqual({ chose: { t1: 'bigger', t2: 'bigger' } })
  expect(answered(b, 'None of these: leave each as it stands (Recommended)')).toEqual({ chose: { t1: 'keep', t2: 'keep' } })
  expect(answered(b, ['None of these: leave each as it stands (Recommended)', NAME])).toEqual({ none: 'mixed', ticked: ['t1'] })
  expect(batchOf({ ...b, settles: ['t1'] }).question.options.map(o => o.description)).toEqual(['The row named above is ticked, and no other.', 'No bigger version is built.'])
})

test('a job whose name holds a comma is read as the one row it is, ticked alone, beside another row and beside None (#5720)', () => {
  const named = [{ ...row(1), job: 'sorting names, dates and totals' }, row(2)]
  const b = batchOf({ id: 'b1', at: '2026-12-06T12:00:00.000Z', session: 's1', rows: named, recommended: ['t1'], why: 'Each was a small fix.' })
  const QUOTED = '"Sorting names, dates and totals (Recommended)"'
  const NONE = 'None of these: leave each as it stands'
  expect(b.question.options.map(o => o.label)).toEqual(['Sorting names, dates and totals (Recommended)', 'Making report 2 faster', NONE])
  expect(answered(b, QUOTED)).toEqual({ chose: { t1: 'bigger', t2: 'keep' } })
  expect(answered(b, `${QUOTED}, Making report 2 faster`)).toEqual({ chose: { t1: 'bigger', t2: 'bigger' } })
  expect(answered(b, `Making report 2 faster, ${QUOTED}`)).toEqual({ chose: { t1: 'bigger', t2: 'bigger' } })
  expect(answered(b, 'Sorting names, dates and totals (Recommended), Making report 2 faster')).toEqual({ chose: { t1: 'bigger', t2: 'bigger' } })
  expect(answered(b, `${QUOTED}, "${NONE}"`)).toEqual({ none: 'mixed', ticked: ['t1'] })
})

const FAR = [
  ['merged', 'merged', 'Merged.'],
  ['committed', 'committed, not merged', 'Committed, not merged.'],
  ['started', 'started, not committed', 'Started, not committed.'],
  ['unknown', 'how far it got is not known', 'How far it got is not known.'],
] as const

test('#5792: every row says how far its job got, in the tick boxes and in the list, and no batch says a job was built', () => {
  const at = { id: 'b1', at: '2026-12-06T12:00:00.000Z', session: 's1', recommended: [], why: 'Each was a small fix.' }
  for (const [reached, listed, ticked] of FAR) {
    const ticks = batchOf({ ...at, rows: [{ ...row(1), reached }, row(2)] })
    expect(ticks.question.options[1]).toEqual({ label: 'Making report 1 faster', description: `${ticked} You get: report 1 loads in 0.4 seconds` })
    const stated = batchOf({ ...at, rows: [{ ...row(1), job: `making ${'the report '.repeat(20)}faster`, reached }, ...rows(16).slice(1)] })
    const line = stated.question.question.split('\n')[1] ?? ''
    expect(line.endsWith(`... (${listed})`)).toBe(true)
    expect(line.length).toBeLessThanOrEqual(76)
    for (const b of [ticks, stated]) {
      expect(JSON.stringify(b.question)).not.toMatch(/\bbuilt as|were built|was built/)
      expect(askFault({ questions: [b.question] })).toBeUndefined()
      expect(readBatch(JSON.parse(JSON.stringify(b)))).toEqual(b)
    }
    expect(namedRows(stated).find(r => r.key === 't1')?.reached).toBe(listed)
  }
})
