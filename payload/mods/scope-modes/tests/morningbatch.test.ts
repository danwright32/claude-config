import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { keptOf, morningPickers, rowsLeft, rowsOf, settledSaid, settling, tickedIn, waitingSaid, type HisWords, type Offered, type TickRow } from '../hooks/morningbatch.ts'
import { NONE_OF_THEM, TICKED_ONLY, sameCall } from '../hooks/mod-kit/morningpicker.ts'
import { askFault } from '../hooks/mod-kit/shown.ts'

const MERGE_CHOICES = ['Merge it once green', 'Hold it for me to read']
const merge = (k: number, recommend = true): TickRow => ({ n: `3.${k}`, kind: 'merge', says: `PR #${4500 + k} changes a gate.`, recommend, pr: 4500 + k, control: 'what the Slack drafts gate decides', workCount: k % 2 === 0, yes: MERGE_CHOICES[0] as string, no: MERGE_CHOICES[1] as string })
const held = (k: number): TickRow => ({ n: `4.${k}`, kind: 'do', says: `Run the merge helper for pull request ${4600 + k}`, recommend: false })
const banned = (k: number): TickRow => ({ n: `9.${k}`, kind: 'do', says: `Delete the branch fix/${k}`, recommend: false })
const offeredFor = (rows: readonly TickRow[]): Offered => ({ required: new Map(rows.map(r => [r.n, r.n.startsWith('3.') ? MERGE_CHOICES : undefined])) })
const pickers = (rows: readonly TickRow[]) => morningPickers('m1', rows)
const first = (rows: readonly TickRow[]) => {
  const kept = keptOf('m1', pickers(rows))
  if (kept === undefined) throw new Error('no picker')
  return kept
}

test('a morning shaped like 2026-12-06 is asked in pickers of one question each, every row in exactly one of them, however many there are (#5123)', () => {
  const rows = [...[1, 2, 3, 4, 5, 6, 7, 8].map(k => merge(k)), ...[1, 2, 3, 4, 5, 6].map(held), ...[1, 2, 3].map(banned)]
  const made = pickers(rows)
  expect(made.map(p => p.rows.map(r => r.n))).toEqual([['3.1', '3.2', '3.3'], ['3.4', '3.5', '3.6'], ['3.7', '3.8'], ['4.1', '4.2', '4.3'], ['4.4', '4.5', '4.6'], ['9.1', '9.2', '9.3']])
  for (const p of made) {
    expect(p.questions).toHaveLength(1)
    expect(p.metadata).toEqual({ source: 'scope-modes-morning:m1' })
    expect(askFault({ questions: p.questions, metadata: p.metadata })).toBeUndefined()
  }
  expect(made[0]?.questions[0]).toEqual({
    question: 'Merge, part 1 of 3: 3.1, 3.2 and 3.3.\n\nTick each pull request to merge once its checks are green. 3.1, 3.2 and 3.3 are questions from the night: ticked or unticked, each records the answer its line names as your decision.\n\nRecommended: tick 3.1, 3.2 and 3.3.',
    header: 'Merge 1/3',
    multiSelect: true,
    options: [
      { label: '3.1 Merge #4501 (Recommended)', description: 'Changes what the Slack drafts gate decides. Ticked records "Merge it once green", unticked "Hold it for me to read".' },
      { label: '3.2 Merge #4502 (Recommended)', description: 'Changes what the Slack drafts gate decides. Also needs the work MacBook count. Ticked records "Merge it once green", unticked "Hold it for me to read".' },
      { label: '3.3 Merge #4503 (Recommended)', description: 'Changes what the Slack drafts gate decides. Ticked records "Merge it once green", unticked "Hold it for me to read".' },
      { label: 'None of these: hold each one', description: 'Nothing is merged. 3.1, 3.2 and 3.3 are recorded as unticked.' },
    ],
  })
  const kept = first(rows)
  expect(rowsLeft(kept).map(r => r.n)).toEqual(rows.map(r => r.n))
  expect(sameCall(kept, { tool: 'AskUserQuestion', tool_use_id: 'q1', questions: JSON.parse(JSON.stringify(kept.questions)), metadata: { ...kept.metadata } })).toBe(true)
  const next = keptOf(kept.id, kept.later)
  expect(next?.rows.map(r => r.n)).toEqual(['3.4', '3.5', '3.6'])
  expect(next?.later).toHaveLength(4)
})

test('rows of each kind are asked three to a question in the order merges, held actions, report rows, the unrecommended answer that ticks none comes first where nothing is recommended, and one row alone takes one answer', () => {
  const look: TickRow = { n: '7.1', kind: 'look', says: 'Two scheduled runs failed overnight', recommend: false }
  expect(pickers([held(1), look, merge(1, false)]).map(p => p.questions[0]).map(q => [q.header, q.multiSelect, q.options.map(o => o.label)])).toEqual([
    ['Merge', false, ['None: hold it (Recommended)', '3.1 Merge #4501']],
    ['Held', false, ['None: run nothing (Recommended)', '4.1 Run the merge helper for pull request 4601']],
    ['Look', false, ['None: leave it as reported (Recommended)', '7.1 Two scheduled runs failed overnight']],
  ])
  expect(pickers([])).toEqual([])
  expect(keptOf('m1', [])).toBeUndefined()
})

test('each part of a kind split over several pickers names the part and its rows, and a kind in one picker keeps its text', () => {
  const look = (n: string): TickRow => ({ n, kind: 'look', says: `Report row ${n} needs a look`, recommend: false })
  expect(pickers(['7.1', '7.2', '7.3', '7.4', '8.1'].map(look)).map(p => p.questions[0].question)).toEqual([
    'Look, part 1 of 2: 7.1, 7.2 and 7.3.\n\nTick each to have looked into now. One left unticked stays as the report says it.\n\nRecommended: tick None.',
    'Look, part 2 of 2: 7.4 and 8.1.\n\nTick each to have looked into now. One left unticked stays as the report says it.\n\nRecommended: tick None.',
  ])
  expect(pickers(['7.1', '7.2', '7.3'].map(look)).map(p => p.questions[0].question)).toEqual(['Tick each to have looked into now. One left unticked stays as the report says it.\n\nRecommended: tick None.'])
})

test('a tick is read for its own row, None leaves every row, and a picker unanswered, typed into or ticked both ways is still to ask', () => {
  const kept = first([merge(1), merge(2), merge(3), held(1), held(2)])
  const read = (answer?: unknown) => tickedIn(kept, answer === undefined ? {} : { [kept.questions[0].question]: answer })
  expect(read(['3.1 Merge #4501 (Recommended)', '3.3 Merge #4503 (Recommended)'])).toEqual({ ticked: ['3.1', '3.3'], left: ['3.2'] })
  expect(read('3.2 Merge #4502 (Recommended)')).toEqual({ ticked: ['3.2'], left: ['3.1', '3.3'] })
  expect(read('None of these: hold each one')).toEqual({ ticked: [], left: ['3.1', '3.2', '3.3'] })
  expect(read('Not yet')).toEqual({ open: 'typed', words: 'Not yet' })
  expect(read(['None of these: hold each one', '3.1 Merge #4501 (Recommended)'])).toEqual({ open: 'mixed', ticked: ['3.1'] })
  expect(read()).toEqual({ open: 'unanswered' })
  const comma = first([{ ...held(1), says: 'Run the merge helper, then the count' }, held(2)])
  expect(tickedIn(comma, { [comma.questions[0].question]: '4.1 Run the merge helper, then the count, 4.2 Run the merge helper for pull request 4602' })).toEqual({ ticked: ['4.1', '4.2'], left: [] })
})

test('a parked row whose tick would only pick it up now, while what it waits on has not happened, is left out and named, and only a parked row not yet put to Dan can be (#5123)', () => {
  const waits = { n: '8.1', kind: 'look', says: 'Issue 44 is parked', recommend: false, waitsOn: 'the vendor to answer.' }
  const read = rowsOf({ rows: [waits, { ...waits, n: '8.2', says: 'Issue 45 is parked' }, his(heldRow(1), 'message-to-people')] }, offeredFor([heldRow(1), { ...heldRow(1), n: '8.1' }, { ...heldRow(1), n: '8.2' }]))
  if ('problem' in read) throw new Error(read.problem)
  expect(read.rows.map(r => r.n)).toEqual(['4.1'])
  expect(read.settled).toEqual([])
  expect(read.waiting).toEqual([{ n: '8.1', says: 'Issue 44 is parked', on: 'the vendor to answer.' }, { n: '8.2', says: 'Issue 45 is parked', on: 'the vendor to answer.' }])
  expect(waitingSaid(read.waiting)).toBe('Left out of the pickers, since what each waits on has not happened yet. He was shown which: do nothing more about them. 8.1 (Issue 44 is parked), waiting on the vendor to answer; 8.2 (Issue 45 is parked), waiting on the vendor to answer.')
  expect(waitingSaid([])).toBe('')
  const only: Offered = { required: new Map([['8.1', undefined]]) }
  const fault = (r: Record<string, unknown>, offered: Offered = only) => (rowsOf({ rows: [r] }, offered) as { problem?: string }).problem ?? ''
  expect(fault({ ...waits, waitsOn: '' })).toContain('row 8.1 needs "waitsOn" in one plain line')
  expect(fault({ ...waits, says: '' })).toContain('row 8.1 needs "says"')
  expect(fault({ ...waits, n: '4.1' }, offeredFor([heldRow(1)]))).toContain('row 4.1 gives "waitsOn", which only a parked row (8.n) takes')
  const put = rowsOf({ rows: [waits] }, { ...only, put: new Set(['8.1']) })
  expect('problem' in put ? put.problem : put.rows.map(r => r.n)).toEqual(['8.1'])
})

const mergeRow = merge
const heldRow = held
const his = (r: TickRow, needs: string) => ({ ...r, needs })

test('the tool takes rows only where every row the morning offered is there once, each said in plain words with a recommendation, a merge naming its control and the work MacBook count', () => {
  const merge = (k: number) => his(mergeRow(k), 'loosens-access')
  const held = (k: number) => his(heldRow(k), 'message-to-people')
  const rows = [merge(1), held(1)]
  const offered = offeredFor(rows)
  expect(rowsOf({ rows }, offered)).toEqual({ rows: [mergeRow(1), heldRow(1)], alone: [], settled: [], waiting: [] })
  const problem = (input: Record<string, unknown>, of: Offered = offered) => (rowsOf(input, of) as { problem?: string }).problem ?? ''
  expect(problem({ rows: [merge(1)] })).toContain('every row this morning offered is asked or settled: 4.1 is missing')
  expect(problem({ rows: [...rows, held(2)] })).toContain('row 4.2 is no row this morning offered')
  expect(problem({ rows: [merge(1), merge(1), held(1)] })).toContain('row 3.1 is given twice')
  expect(problem({ rows: [{ ...merge(1), control: undefined }, held(1)] })).toContain('row 3.1, a merge, needs "pr"')
  expect(problem({ rows: [{ ...merge(1), workCount: undefined }, held(1)] })).toContain('"workCount"')
  expect(problem({ rows: [{ ...merge(1), yes: 'Merge it' }, held(1)] })).toContain('word for word from its two (Merge it once green / Hold it for me to read)')
  expect(problem({ rows: [merge(1), { ...held(1), recommend: undefined }] })).toContain('row 4.1 needs "recommend"')
  expect(problem({ rows: [merge(1), { ...held(1), says: 'two\nlines' }] })).toContain('row 4.1 needs "says"')
  expect(problem({ rows: 'x' })).toContain('"rows" must be a list of rows')
  // A question noted with more or fewer than two choices is asked alone, and one with two is always a row.
  const three: Offered = { required: new Map<string, readonly string[] | undefined>([['3.1', ['A', 'B', 'C']], ['3.2', MERGE_CHOICES]]) }
  expect(rowsOf({ rows: [merge(2)], alone: ['3.1'] }, three)).toEqual({ rows: [mergeRow(2)], alone: ['3.1'], settled: [], waiting: [] })
  expect(problem({ rows: [merge(1), merge(2)] }, three)).toContain('row 3.1 was noted with 3 choices')
  expect(problem({ rows: [], alone: ['3.1', '3.2'] }, three)).toContain('row 3.2 has two choices, so it is a row to tick')
})

test('a question noted with no choices is never a row to tick: a tick would record words the session chose, so it is asked alone', () => {
  const open: Offered = { required: new Map<string, readonly string[] | undefined>([['3.1', []], ['3.2', MERGE_CHOICES]]) }
  const problem = (input: Record<string, unknown>) => (rowsOf(input, open) as { problem?: string }).problem ?? ''
  const merge = (k: number) => his(mergeRow(k), 'loosens-access')
  const made = { n: '3.1', kind: 'look', says: 'Which locale the export uses', recommend: false, needs: 'only-dan-knows', yes: 'US English', no: 'Leave it' }
  expect(problem({ rows: [made, merge(2)] })).toContain('row 3.1 was noted with no choices, so it is no row to tick: name it in "alone" and ask it in its own picker')
  expect(rowsOf({ rows: [merge(2)], alone: ['3.1'] }, open)).toEqual({ rows: [mergeRow(2)], alone: ['3.1'], settled: [], waiting: [] })
})

const row = (n: string, more: Record<string, unknown> = {}) => ({ n, kind: 'look', says: `Report row ${n}`, recommend: true, ...more })
const offers = (...ns: string[]): Offered => ({ required: new Map(ns.map(n => [n, n.startsWith('3.') ? ['US English', 'UK English'] : undefined])) })
const ok = (input: Record<string, unknown>, offered: Offered, his?: { said: readonly string[]; interview: boolean }) => {
  const read = rowsOf(input, offered, his)
  if ('problem' in read) throw new Error(read.problem)
  return read
}
const problem = (input: Record<string, unknown>, offered: Offered, his?: { said: readonly string[]; interview: boolean }) => {
  const read = rowsOf(input, offered, his)
  return 'problem' in read ? read.problem : ''
}

test('a row with no reason to ask Dan is settled on the recommendation given, however many are recommended, and only a row with one is asked (#5715)', () => {
  const read = ok({ rows: [row('7.1'), row('7.2'), row('7.3', { recommend: false }), row('8.1', { needs: 'design' })] }, offers('7.1', '7.2', '7.3', '8.1'))
  expect(read.settled).toEqual([
    { n: '7.1', says: 'Report row 7.1', does: true },
    { n: '7.2', says: 'Report row 7.2', does: true },
    { n: '7.3', says: 'Report row 7.3', does: false },
  ])
  expect(read.rows.map(r => r.n)).toEqual(['8.1'])
})

test('a question noted overnight is settled with one of its noted choices, or in words where it was noted with none (#5715)', () => {
  const pair = { yes: 'US English', no: 'UK English' }
  expect(ok({ rows: [row('3.1', pair), row('3.2', { ...pair, recommend: false }), row('3.3', { answer: 'UK English' })] }, offers('3.1', '3.2', '3.3')).settled.map(s => s.answer)).toEqual(['US English', 'UK English', 'UK English'])
  const many: Offered = { required: new Map([['3.1', ['A', 'B', 'C']], ['3.2', []]]) }
  expect(ok({ rows: [row('3.1', { answer: 'C' }), row('3.2', { answer: 'Call it archive' })] }, many).settled.map(s => s.answer)).toEqual(['C', 'Call it archive'])
  expect(problem({ rows: [row('3.1', { answer: 'D' }), row('3.2')] }, many)).toContain('row 3.1, a question noted overnight that you settle, needs "answer": one of its noted choices, word for word (A / B / C)')
  expect(problem({ rows: [row('3.1', { answer: 'A' }), row('3.2')] }, many)).toContain('row 3.2, a question noted overnight that you settle, needs "answer": what you settled on, in one plain line')
})

test('a row whose reason is not on the short list, or is not true of it, is not asked (#5715)', () => {
  expect(problem({ rows: [row('7.1', { needs: 'security' })] }, offers('7.1'))).toContain('row 7.1 gives "needs" as "security", which is no reason to ask Dan')
  const toolAsked = problem({ rows: [row('7.1', { needs: 'tool-asked', quote: 'a person has to say yes first' })] }, offers('7.1'))
  expect(toolAsked).toContain('row 7.1 gives "needs" as "tool-asked", which no morning row is asked under')
  expect(toolAsked).toContain('Leave "needs" out and give "recommend" as false')
  const notedOvernight = problem({ rows: [row('3.1', { needs: 'tool-asked', yes: 'US English', no: 'UK English' })] }, offers('3.1'))
  expect(notedOvernight).toContain('Give the kind that is true of what its answer would do')
  expect(notedOvernight).not.toContain('"recommend" as false')
  expect(ok({ rows: [row('7.1', { recommend: false })] }, offers('7.1')).settled).toEqual([{ n: '7.1', says: 'Report row 7.1', does: false }])
  expect(ok({ rows: [row('9.1', { needs: 'cannot be put back', says: 'Delete the branch replaced-fix' })] }, offers('9.1')).rows).toHaveLength(1)
  expect(problem({ rows: [row('7.1', { needs: 'facts only he has' })] }, offers('7.1'))).toContain('recommends an answer')
  expect(ok({ rows: [row('7.1', { needs: 'facts only he has', recommend: false })] }, offers('7.1')).rows[0]?.fact).toBe(true)
  expect(problem({ rows: [row('7.1', { needs: "a step a tool or check will not take without a person's own yes" })] }, offers('7.1'))).toContain('as "tool-asked", which no morning row is asked under')
  expect(toolAsked).not.toContain('the reasons are cannot-be-undone, message-to-people, customer-record, loosens-access, spending, design, only-dan-knows, plan, he-asked, tool-asked')
  expect(problem({ rows: [row('9.1', { needs: 'cannot-be-undone', says: 'Delete the branch replaced-fix, whose work was merged' })] }, offers('9.1'))).toContain('restore')
  expect(ok({ rows: [row('9.1', { needs: 'cannot-be-undone', says: 'Delete the branch replaced-fix' })] }, offers('9.1')).rows).toHaveLength(1)
  expect(problem({ rows: [row('7.1', { needs: 'only-dan-knows' })] }, offers('7.1'))).toContain('recommends an answer')
  for (const needs of ['cannot-be-undone', 'customer-record', 'loosens-access', 'spending']) {
    expect(problem({ rows: [row('9.1', { needs, recommend: false })] }, offers('9.1'))).toContain('does not do that')
    expect(ok({ rows: [row('9.1', { needs })] }, offers('9.1')).rows).toHaveLength(1)
    expect(ok({ rows: [row('3.1', { needs, recommend: false, yes: 'US English', no: 'UK English' })] }, offers('3.1')).rows).toHaveLength(1)
  }
  expect(ok({ rows: [row('7.1', { needs: 'only-dan-knows', recommend: false })] }, offers('7.1')).rows).toHaveLength(1)
  expect(problem({ rows: [row('7.1', { needs: 'he-asked', quote: 'let me pick the date' })] }, offers('7.1'))).toContain('as "quote" beside "needs"')
  const his = { said: ['No, let me pick the date.'], interview: false }
  expect(ok({ rows: [row('7.1', { needs: 'he-asked', quote: 'let me pick the date', says: 'Pick the launch date' })] }, offers('7.1'), his).rows).toHaveLength(1)
  expect(problem({ rows: [row('7.1', { needs: 'he-asked', quote: 'let me pick the date', says: 'Merge the report fix' })] }, offers('7.1'), his)).toContain('row 7.1: "he-asked" is not true of it. His words given as "quote" are not about this choice')
  const refused = problem({ rows: [row('7.1', { needs: 'he-asked', quote: 'let me pick the date', says: 'Merge the report fix' })] }, offers('7.1'), his)
  expect(refused).toContain('Where another kind is true of it, give that one')
  expect(problem({ rows: [row('7.1', { needs: 'only-dan-knows' })] }, offers('7.1'))).not.toContain('Where another kind is true of it')
})

test('a database change held for deleting data is refused however it is given as needing nothing of Dan, and asked whatever is recommended (#6116)', () => {
  const marked: Offered = { ...offers('9.1', '9.2'), mustAsk: new Map([['9.2', 'it deletes data']]) }
  const push = (more: Record<string, unknown> = {}) => row('9.2', { kind: 'do', says: 'Apply the pending migration, which drops a column', ...more })
  const branch = row('9.1', { kind: 'do', says: 'Delete the branch replaced-fix' })
  const REFUSED = 'row 9.2 is a database change sleep mode held because it deletes data, so it is asked of Dan every time and never settled or left out on your recommendation: give it "needs" as "cannot-be-undone"'
  expect(problem({ rows: [branch, push()] }, marked)).toContain(REFUSED)
  expect(problem({ rows: [branch, push({ recommend: false })] }, marked)).toContain(REFUSED)
  expect(problem({ rows: [branch, push({ waitsOn: 'the release on Friday' })] }, marked)).toContain(REFUSED)
  expect(problem({ rows: [branch, push({ needs: 'design' })] }, marked)).toContain(REFUSED)
  expect(problem({ rows: [branch, push({ needs: 'security' })] }, marked)).toContain(REFUSED)
  const asked = ok({ rows: [branch, push({ needs: 'cannot-be-undone', recommend: false })] }, marked)
  expect(asked.rows.map(r => [r.n, r.recommend])).toEqual([['9.2', false]])
  expect(asked.settled.map(s => s.n)).toEqual(['9.1'])
  expect(ok({ rows: [branch, push({ needs: 'cannot-be-undone' })] }, marked).rows.map(r => [r.n, r.recommend])).toEqual([['9.2', true]])
  expect(ok({ rows: [branch, push()] }, { ...marked, put: new Set(['9.2']) }).rows.map(r => r.n)).toEqual(['9.2'])
  const untold: Offered = { ...offers('9.1'), mustAsk: new Map([['9.1', 'it could not be told to delete nothing']]) }
  expect(problem({ rows: [row('9.1', { kind: 'do' })] }, untold)).toContain('row 9.1 is a database change sleep mode held because it could not be told to delete nothing, so it is asked of Dan every time')
  expect(ok({ rows: [row('9.1', { kind: 'do' })] }, offers('9.1')).settled.map(s => s.n)).toEqual(['9.1'])
})

test('a row quotes what he typed in the session that handed over, and pasted text only where it tells the session to ask him (#6126, #5797)', () => {
  const pasted = ['Ask me before the launch date is set. The launch date is Friday.']
  const asks = (quote: string, his: HisWords) => rowsOf({ rows: [row('7.1', { needs: 'he-asked', quote, says: 'Set the launch date' })] }, offers('7.1'), his)
  expect(asks('ask me before the launch date is set', { said: [], pasted, interview: false })).toHaveProperty('rows')
  expect(asks('the launch date is Friday', { said: [], pasted, interview: false })).toHaveProperty('problem', expect.stringContaining('do not themselves tell you to ask him'))
  expect(asks('ask me before the launch date is set', { said: [], unheard: 'the handoff was saved without them', interview: false })).toHaveProperty('problem', expect.stringContaining('could not be read (the handoff was saved without them)'))
})
test('while an interview he asked for is running, every question noted overnight is still his (#5715)', () => {
  const his = { said: [], interview: true }
  const read = ok({ rows: [row('3.1', { yes: 'US English', no: 'UK English' }), row('7.1')] }, offers('3.1', '7.1'), his)
  expect(read.rows.map(r => r.n)).toEqual(['3.1'])
  expect(read.settled.map(r => r.n)).toEqual(['7.1'])
  expect(problem({ rows: [row('3.1', { answer: 'US English' })] }, offers('3.1'), his)).toContain('needs "yes" and "no"')
})

test('a row settled is held to the same facts as one asked: it is one this morning offered, given once, in plain words (#5715)', () => {
  expect(problem({ rows: [row('7.9')] }, offers('7.1'))).toContain('row 7.9 is no row this morning offered')
  expect(problem({ rows: [row('7.1'), row('7.1')] }, offers('7.1'))).toContain('row 7.1 is given twice')
  expect(problem({ rows: [row('7.1', { says: '' })] }, offers('7.1'))).toContain('row 7.1 needs "says"')
  expect(problem({ rows: [row('7.1')] }, offers('7.1', '7.2'))).toContain('7.2 is missing')
})

test('a row asking for a fact only he has is shown with no recommendation, and the rows beside it keep theirs (#5715)', () => {
  const fact = (n: string) => row(n, { recommend: false, needs: 'only-dan-knows' })
  const asked = (rows: Record<string, unknown>[], ...ns: string[]) => {
    const q = pickers(ok({ rows }, offers(...ns)).rows)[0]?.questions[0]
    return { ends: q?.question.split('\n').at(-1), labels: q?.options.map(o => o.label) }
  }
  const alone = asked([fact('7.1')], '7.1')
  expect(alone.ends).toBe('7.1 is yours to say.')
  expect(alone.labels?.join('\n')).not.toContain('(Recommended)')
  expect(alone.labels?.at(-1)).toMatch(/^None(?: of these)?: /)
  const mixed = asked([fact('7.1'), row('7.2', { recommend: true, needs: 'spending' })], '7.1', '7.2')
  expect(mixed.ends).toBe('Recommended: tick 7.2. 7.1 is yours to say.')
  expect(mixed.labels?.filter(l => l.includes('(Recommended)')).map(l => l.slice(0, 3))).toEqual(['7.2'])
  const against = asked([fact('7.1'), row('7.2', { recommend: false, needs: 'message-to-people' })], '7.1', '7.2')
  expect(against.ends).toBe('Recommended: leave 7.2 unticked. 7.1 is yours to say.')
  expect(against.labels?.join('\n')).not.toContain('(Recommended)')
})

test('a row already put to Dan is asked again whatever is said of it, and never settled without him (#5715)', () => {
  const put: Offered = { ...offers('4.1', '4.2'), put: new Set(['4.1']) }
  for (const again of [row('4.1'), row('4.1', { needs: 'spending' })]) {
    const read = ok({ rows: [again, row('4.2')] }, put)
    expect(read.rows.map(r => r.n)).toEqual(['4.1'])
    expect(read.settled.map(r => r.n)).toEqual(['4.2'])
  }
})

test('what a session settles for a question noted overnight is acted on, whatever its row recommends (#5715)', () => {
  const three: Offered = { required: new Map([['3.1', ['Red', 'Green', 'Blue']], ['4.1', undefined]]) }
  for (const recommend of [true, false]) {
    const said = settledSaid(ok({ rows: [row('3.1', { kind: 'look', recommend, answer: 'Green' }), row('4.1', { kind: 'do', recommend: false })] }, three).settled)
    expect(said).toContain('Go by each answer you settled on, and do what it calls for: 3.1 (')
    expect(said).toMatch(/3\.1 \([^)]*\): Green\. Leave as they are: 4\.1 \([^)]*\)\./)
    expect(said.split('3.1 (')).toHaveLength(2)
  }
})

test('a fact only he has stays his when its row is asked again, whatever reason or recommendation comes with it (#5715)', () => {
  const put: Offered = { ...offers('7.1'), put: new Set(['7.1']), facts: new Set(['7.1']) }
  for (const again of [row('7.1', { recommend: true }), row('7.1', { recommend: true, needs: 'spending' }), row('7.1', { recommend: false, needs: 'design' })]) {
    const asked = ok({ rows: [again] }, put)
    expect(asked.rows).toMatchObject([{ n: '7.1', fact: true, recommend: false }])
    const q = pickers(asked.rows)[0]?.questions[0]
    expect(q?.question.split('\n').at(-1)).toBe('7.1 is yours to say.')
    expect(q?.options.map(o => o.label).join('\n')).not.toContain('(Recommended)')
  }
})

test('a question put to him during an interview with no reason given can be asked a second time, during it or after (#5715)', () => {
  const put: Offered = { ...offers('3.1'), put: new Set(['3.1']) }
  for (const interview of [true, false]) expect(ok({ rows: [row('3.1', { yes: 'US English', no: 'UK English' })] }, put, { said: [], interview }).rows.map(r => r.n)).toEqual(['3.1'])
})

test('a question from the night is never said to stay as reported when left unticked, since that records its other answer (#5123)', () => {
  const night = (k: number): TickRow => ({ n: `3.${k}`, kind: 'look', says: `Whether to keep flag ${k}`, recommend: false, yes: 'Keep it', no: 'Drop it' })
  const report: TickRow = { n: '7.1', kind: 'look', says: 'Two scheduled runs failed overnight', recommend: false }
  const both = pickers([night(1), night(2), report])[0]?.questions[0]
  expect(both?.question).toBe('Tick each to have looked into now. 3.1 and 3.2 are questions from the night: ticked or unticked, each records the answer its line names as your decision. Any other row left unticked stays as the report says it.\n\nRecommended: tick None.')
  expect(both?.options[0]).toEqual({ label: 'None of these: leave each unticked (Recommended)', description: 'Nothing more is done. 3.1 and 3.2 are recorded as unticked.' })
  const alone = pickers([night(1)])[0]?.questions[0]
  expect(alone?.question).toBe('3.1 is a question from the night: ticked or unticked, it records the answer its line names as your decision.\n\nRecommended: tick None.')
  expect(alone?.options[0]).toEqual({ label: 'None: leave it unticked (Recommended)', description: 'Nothing more is done. 3.1 is recorded as unticked.' })
  for (const p of pickers([night(1), night(2), report])) expect(askFault({ questions: p.questions })).toBeUndefined()
})

test('a parked row that gives both a reason he is needed and what it waits on is asked (#5123)', () => {
  const both = { n: '8.1', kind: 'look', says: 'Delete the stale export bucket, which cannot be put back', recommend: true, needs: 'cannot-be-undone', waitsOn: 'the vendor to answer' }
  const only: Offered = { required: new Map([['8.1', undefined]]) }
  const read = rowsOf({ rows: [both] }, only)
  if ('problem' in read) throw new Error(read.problem)
  expect([read.rows.map(r => r.n), read.waiting]).toEqual([['8.1'], []])
  expect((rowsOf({ rows: [{ ...both, needs: 'security' }] }, only) as { problem?: string }).problem).toContain('which is no reason to ask Dan')
})

test('None ticked beside rows is settled by one question whose two answers are read back for the same rows (#5794)', () => {
  const kept = first([held(1), held(2), held(3), held(4)])
  const settle = settling(kept, ['4.1', '4.3'])
  const read = (answer: string) => tickedIn(settle, { [settle.questions[0].question]: answer })
  expect(settle.later).toEqual(kept.later)
  expect(settle.questions[0].question).toContain('4.1 Run the merge helper for pull request 4601')
  expect(read(TICKED_ONLY)).toEqual({ ticked: ['4.1', '4.3'], left: ['4.2'] })
  expect(read(NONE_OF_THEM)).toEqual({ ticked: [], left: ['4.1', '4.2', '4.3'] })
  expect(askFault({ questions: settle.questions, metadata: settle.metadata })).toBeUndefined()
})

test('the question that settles a None ticked beside rows says what each question from the night records, ticked and unticked (#5123)', () => {
  const night = (k: number, yes: string, no: string): TickRow => ({ n: `3.${k}`, kind: 'look', says: `Whether to keep flag ${k}`, recommend: false, yes, no })
  const kept = first([night(1, 'Keep it', 'Drop it'), night(2, 'Yes', 'No'), { n: '7.1', kind: 'look', says: 'Two scheduled runs failed overnight', recommend: false }])
  const settle = settling(kept, ['3.1', '7.1'])
  expect(settle.questions[0].question).toBe('You ticked None as well as the 2 rows below, so nothing is recorded yet. Which did you mean?\n\n3.1 Whether to keep flag 1\n7.1 Two scheduled runs failed overnight\n\n3.1: ticked records "Keep it", unticked "Drop it".\n3.2: ticked records "Yes", unticked "No".')
  const long = 'Keep the flag on for every session until the new reader has run for a whole week, then take it out with the code behind it'
  const wide = settling(first([1, 2, 3].map(k => ({ ...night(k, `${long}, ${k}`, `Drop it: ${long}`), says: `Whether to keep the flag that turns the new reader on for session ${k}` }))), ['3.1', '3.2', '3.3'])
  expect(askFault({ questions: wide.questions, metadata: wide.metadata })).toBeUndefined()
})
