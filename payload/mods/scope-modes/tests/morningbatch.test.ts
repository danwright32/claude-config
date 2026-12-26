import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { CHANGE_TICKS, RECORD_TICKS, besideOf, morningCall, pageOf, pastedLine, pastedTicks, readBackCall, rowsOf, settledSaid, tickedIn, type Beside, type Offered, type TickRow } from '../hooks/morningbatch.ts'
import { sameCall } from '../hooks/mod-kit/morningpicker.ts'
import { askFault } from '../hooks/mod-kit/shown.ts'

// The morning picker (#4561): one call of up to four questions for every row that needs Dan, rows of
// a kind as tick boxes, the rest on a page read back in a second picker. Pure: the rows the tool
// takes, the call, the page and what his answers tick.

const MERGE_CHOICES = ['Merge it once green', 'Hold it for me to read']
const merge = (k: number, recommend = true): TickRow => ({ n: `3.${k}`, kind: 'merge', says: `PR #${4500 + k} changes a gate.`, recommend, pr: 4500 + k, control: 'what the Slack drafts gate decides', workCount: k % 2 === 0, yes: MERGE_CHOICES[0] as string, no: MERGE_CHOICES[1] as string })
const held = (k: number): TickRow => ({ n: `4.${k}`, kind: 'do', says: `Run the merge helper for pull request ${4600 + k}`, recommend: false })
const banned = (k: number): TickRow => ({ n: `9.${k}`, kind: 'do', says: `Delete the branch fix/${k}`, recommend: false })
const BESIDE: Beside = {
  source: 'bigger-is-better-owed:b1',
  question: { question: '16 jobs were built as you asked while you were gone.', header: 'On return', multiSelect: false, options: [{ label: 'Keep all 16 as built (Recommended)', description: 'No bigger version is built.' }, { label: 'Choose which myself', description: 'Nothing is recorded yet.' }] },
  rows: [{ key: 't1', label: 'Making report 1 faster', description: 'You get: a faster report' }],
}
const offeredFor = (rows: readonly TickRow[]): Offered => ({ required: new Map(rows.map(r => [r.n, r.n.startsWith('3.') ? MERGE_CHOICES : undefined])) })
const answersOf = (kept: { questions: { question: string }[] }, given: Record<number, unknown>) => Object.fromEntries(Object.entries(given).map(([i, a]) => [kept.questions[Number(i)]?.question, a]))

test('a morning shaped like 2026-12-06 is one call of four questions: the other guard\'s question, then the eight merges as ticks, and the nine held rows on the page', () => {
  const rows = [...[1, 2, 3, 4, 5, 6, 7, 8].map(k => merge(k)), ...[1, 2, 3, 4, 5, 6].map(held), ...[1, 2, 3].map(banned)]
  const kept = morningCall('m1', rows, BESIDE)
  expect(kept?.questions).toHaveLength(4)
  expect(kept?.metadata).toEqual({ source: 'scope-modes-morning:m1', parts: ['bigger-is-better-owed:b1', 'scope-modes-morning:m1', 'scope-modes-morning:m1', 'scope-modes-morning:m1'] })
  expect(kept?.questions[0]).toEqual(BESIDE.question)
  expect(kept?.asked).toEqual([[], ['3.1', '3.2', '3.3'], ['3.4', '3.5', '3.6'], ['3.7', '3.8']])
  expect(kept?.page).toEqual(['4.1', '4.2', '4.3', '4.4', '4.5', '4.6', '9.1', '9.2', '9.3'])
  expect(kept?.questions[1]).toEqual({
    question: 'Merge, part 1 of 3: 3.1, 3.2 and 3.3.\n\nTick each pull request to merge once its checks are green. One left unticked is held for you to read.\n\nRecommended: tick 3.1, 3.2 and 3.3.',
    header: 'Merge 1/3',
    multiSelect: true,
    options: [
      // A question noted overnight shows the two noted choices word for word, since one of them is what gets recorded.
      { label: '3.1 Merge #4501 (Recommended)', description: 'Changes what the Slack drafts gate decides. Ticked records "Merge it once green", unticked "Hold it for me to read".' },
      { label: '3.2 Merge #4502 (Recommended)', description: 'Changes what the Slack drafts gate decides. Also needs the work MacBook count. Ticked records "Merge it once green", unticked "Hold it for me to read".' },
      { label: '3.3 Merge #4503 (Recommended)', description: 'Changes what the Slack drafts gate decides. Ticked records "Merge it once green", unticked "Hold it for me to read".' },
      { label: 'None: hold each one', description: 'Nothing is merged.' },
    ],
  })
  expect(askFault({ questions: kept?.questions, metadata: kept?.metadata })).toBeUndefined()
  expect(sameCall(kept, { tool: 'AskUserQuestion', tool_use_id: 'q1', questions: JSON.parse(JSON.stringify(kept?.questions)), metadata: { ...kept?.metadata } })).toBe(true)
})

test('rows of each kind are asked three to a question in the order merges, held actions, report rows, the unrecommended answer that ticks none comes first where nothing is recommended, and one row alone takes one answer', () => {
  const look: TickRow = { n: '7.1', kind: 'look', says: 'Two scheduled runs failed overnight', recommend: false }
  const kept = morningCall('m1', [held(1), look, merge(1, false)])
  expect(kept?.questions.map(q => [q.header, q.multiSelect, q.options.map(o => o.label)])).toEqual([
    ['Merge', false, ['None: hold it (Recommended)', '3.1 Merge #4501']],
    ['Held', false, ['None: run nothing (Recommended)', '4.1 Run the merge helper for pull request 4601']],
    ['Look', false, ['None: leave it as reported (Recommended)', '7.1 Two scheduled runs failed overnight']],
  ])
  expect(kept?.page).toEqual([])
  expect(morningCall('m1', [])).toBeUndefined()
  expect(morningCall('m1', [], BESIDE)?.questions).toEqual([BESIDE.question])
})

test('each part of a kind split over several questions has its own question text naming the part and its rows, so the call can be asked, and a kind in one question keeps its text', () => {
  // None recommended, so the recommendation line is the same in both parts and only the part line can tell them apart.
  const look = (n: string): TickRow => ({ n, kind: 'look', says: `Report row ${n} needs a look`, recommend: false })
  const kept = morningCall('m1', ['7.1', '7.2', '7.3', '7.4', '8.1'].map(look))
  if (!kept) throw new Error('no call')
  const texts = kept.questions.map(q => q.question)
  expect(texts).toEqual([
    'Look, part 1 of 2: 7.1, 7.2 and 7.3.\n\nTick each to have looked into now. One left unticked stays as the report says it.\n\nRecommended: tick None.',
    'Look, part 2 of 2: 7.4 and 8.1.\n\nTick each to have looked into now. One left unticked stays as the report says it.\n\nRecommended: tick None.',
  ])
  expect(new Set(texts).size).toBe(texts.length)
  for (const q of kept.questions) expect(new Set(q.options.map(o => o.label)).size).toBe(q.options.length)
  // Answers are read by question text, so a tick in the second part is read for its own rows.
  expect(tickedIn(kept, answersOf(kept, { 1: ['8.1 Report row 8.1 needs a look'] }))).toEqual({ ticked: ['8.1'], left: ['7.4'], open: [{ rows: ['7.1', '7.2', '7.3'], why: 'unanswered' }] })
  const one = morningCall('m1', ['7.1', '7.2', '7.3'].map(look))
  expect(one?.questions.map(q => q.question)).toEqual(['Tick each to have looked into now. One left unticked stays as the report says it.\n\nRecommended: tick None.'])
})

test('a tick is read for its own row, None leaves every row of its question, and a question unanswered, typed into or ticked both ways is still to ask', () => {
  const kept = morningCall('m1', [merge(1), merge(2), merge(3), held(1), held(2)], BESIDE)
  if (!kept) throw new Error('no call')
  const read = (given: Record<number, unknown>) => tickedIn(kept, answersOf(kept, given))
  expect(read({ 0: 'Keep all 16 as built (Recommended)', 1: ['3.1 Merge #4501 (Recommended)', '3.3 Merge #4503 (Recommended)'], 2: 'None: run none of these (Recommended)' })).toEqual({ ticked: ['3.1', '3.3'], left: ['3.2', '4.1', '4.2'], open: [] })
  expect(read({ 1: '3.2 Merge #4502 (Recommended)', 2: 'Not yet' })).toEqual({ ticked: ['3.2'], left: ['3.1', '3.3'], open: [{ rows: ['4.1', '4.2'], why: 'typed', words: 'Not yet' }] })
  expect(read({ 1: ['None: hold each one', '3.1 Merge #4501 (Recommended)'] })).toEqual({ ticked: [], left: [], open: [{ rows: ['3.1', '3.2', '3.3'], why: 'mixed' }, { rows: ['4.1', '4.2'], why: 'unanswered' }] })
  // The other guard's question is never read here.
  expect(read({ 0: '3.1 Merge #4501 (Recommended)' }).ticked).toEqual([])
})

test('the page holds every row past the picker as a tick box with nothing ticked, the other guard\'s rows too, and copies one line that names the ticks', () => {
  const rows = [...[1, 2, 3, 4, 5, 6, 7, 8, 9, 10].map(k => merge(k)), held(1), { ...held(2), says: 'Run <the> "probe" & more' }]
  const kept = morningCall('m1', rows, BESIDE)
  if (!kept) throw new Error('no call')
  expect(kept.page).toEqual(['3.10', '4.1', '4.2'])
  const page = pageOf(kept)
  // The page has room, so a row is said whole and once, never cut short as a picker's answer is.
  const long = 'Run the test loop that the merge guard read as possibly running the merge helper, in the worktree for issue 4588'
  const roomy = pageOf(morningCall('m2', [...rows.slice(0, 11), { ...held(2), says: long }], BESIDE) as never)
  expect(roomy.split(long)).toHaveLength(2)
  expect(roomy).not.toContain('<span class="does"></span>')
  // A browser that puts ticks back on a reload has them counted at once, never shown under "Nothing ticked".
  expect(page).toContain("boxes.forEach(b=>b.addEventListener('change',said));\nsaid();")
  expect(page.match(/type="checkbox"/g)).toHaveLength(4)
  expect(page).not.toContain(' checked')
  for (const text of ['value="3.10"', 'value="4.1"', 'data-set="other" value="t1"', 'Making report 1 faster', '3.10 Merge #4510', 'Run &lt;the&gt; &quot;probe&quot; &amp; more', 'Copy selection', '"m1"']) expect(page).toContain(text)
  expect(page).not.toContain('value="3.1"')
  // The morning's own rows come first: the other guard's are for him only where he chose to tick them himself, and say so.
  expect(page.indexOf('value="4.2"')).toBeLessThan(page.indexOf('data-set="other"'))
  expect(page).toContain('Only if you chose to pick these yourself in the picker. Tick each bigger version to build. One left unticked is kept as built.')
  expect(pastedLine('m1', ['3.10', '4.2'], ['t1'])).toBe('Morning ticks m1: 3.10, 4.2 | other: t1')
  expect(pastedTicks('here you go\nMorning ticks m1: 3.10, 4.2 | other: t1\n')).toEqual({ id: 'm1', rows: ['3.10', '4.2'], other: ['t1'] })
  expect(pastedTicks(pastedLine('m1', [], []))).toEqual({ id: 'm1', rows: [], other: [] })
  expect(pastedTicks('3.10 and 4.2 please')).toBeUndefined()
})

test('what Dan ticked on the page is read back to him, and only his choice to record it ticks anything', () => {
  const kept = morningCall('m1', [...[1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12].map(k => merge(k)), held(1), held(2), banned(1)])
  if (!kept) throw new Error('no call')
  expect(kept.page).toEqual(['4.1', '4.2', '9.1'])
  const back = readBackCall('m2', kept, ['4.2', '9.1'])
  expect(back.metadata).toEqual({ source: 'scope-modes-morning:m2', parts: ['scope-modes-morning:m2'] })
  expect(back.questions).toEqual([
    {
      question: 'From the page, you ticked 2 of its 3 rows:\n4.2 Run the merge helper for pull request 4602\n9.1 Delete the branch fix/1\nLeft unticked: 4.1.',
      header: 'Page',
      multiSelect: false,
      options: [
        { label: RECORD_TICKS, description: 'What you ticked is done now, and the rest is left.' },
        { label: CHANGE_TICKS, description: 'Nothing is recorded. Tick again on the page.' },
      ],
    },
  ])
  expect(tickedIn(back, answersOf(back, { 0: RECORD_TICKS }))).toEqual({ ticked: ['4.2', '9.1'], left: ['4.1'], open: [] })
  expect(tickedIn(back, answersOf(back, { 0: CHANGE_TICKS }))).toEqual({ ticked: [], left: [], open: [{ rows: ['4.1', '4.2', '9.1'], why: 'change' }] })
  expect(tickedIn(back, {})).toEqual({ ticked: [], left: [], open: [{ rows: ['4.1', '4.2', '9.1'], why: 'unanswered' }] })
  const none = readBackCall('m2', kept, [], BESIDE)
  expect(none.questions[0]).toEqual(BESIDE.question)
  expect(none.questions[1]?.question).toBe('From the page: you ticked none of its 3 rows, so nothing on it is done.')
  expect(askFault({ questions: back.questions, metadata: back.metadata })).toBeUndefined()
})

const mergeRow = merge
const heldRow = held
const his = (r: TickRow, needs: string) => ({ ...r, needs })

test('the tool takes rows only where every row the morning offered is there once, each said in plain words with a recommendation, a merge naming its control and the work MacBook count', () => {
  const merge = (k: number) => his(mergeRow(k), 'loosens-access')
  const held = (k: number) => his(heldRow(k), 'message-to-people')
  const rows = [merge(1), held(1)]
  const offered = offeredFor(rows)
  expect(rowsOf({ rows }, offered)).toEqual({ rows: [mergeRow(1), heldRow(1)], alone: [], settled: [] })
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
  expect(rowsOf({ rows: [merge(2)], alone: ['3.1'] }, three)).toEqual({ rows: [mergeRow(2)], alone: ['3.1'], settled: [] })
  expect(problem({ rows: [merge(1), merge(2)] }, three)).toContain('row 3.1 was noted with 3 choices')
  expect(problem({ rows: [], alone: ['3.1', '3.2'] }, three)).toContain('row 3.2 has two choices, so it is a row to tick')
})

test('a question noted with no choices is never a row to tick: a tick would record words the session chose, so it is asked alone', () => {
  const open: Offered = { required: new Map<string, readonly string[] | undefined>([['3.1', []], ['3.2', MERGE_CHOICES]]) }
  const problem = (input: Record<string, unknown>) => (rowsOf(input, open) as { problem?: string }).problem ?? ''
  const merge = (k: number) => his(mergeRow(k), 'loosens-access')
  const made = { n: '3.1', kind: 'look', says: 'Which locale the export uses', recommend: false, needs: 'only-dan-knows', yes: 'US English', no: 'Leave it' }
  expect(problem({ rows: [made, merge(2)] })).toContain('row 3.1 was noted with no choices, so it is no row to tick: name it in "alone" and ask it in its own picker')
  expect(rowsOf({ rows: [merge(2)], alone: ['3.1'] }, open)).toEqual({ rows: [mergeRow(2)], alone: ['3.1'], settled: [] })
})

test('a question another guard worded is carried only where it reads as one under that guard\'s own source', () => {
  expect(besideOf(JSON.parse(JSON.stringify(BESIDE)))).toEqual(BESIDE)
  expect(besideOf({ ...BESIDE, rows: undefined })).toEqual({ source: BESIDE.source, question: BESIDE.question })
  for (const bad of [undefined, 'x', { ...BESIDE, source: 'scope-modes-morning:m9' }, { ...BESIDE, source: 'next issue' }, { ...BESIDE, question: { ...BESIDE.question, preview: 'x' } }, { ...BESIDE, question: 'x' }, { ...BESIDE, rows: [{ key: 't 1' }] }]) expect(besideOf(bad)).toBeUndefined()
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
  expect(ok({ rows: [row('7.1', { needs: 'he-asked', quote: 'let me pick the date' })] }, offers('7.1'), { said: ['No, let me pick the date.'], interview: false }).rows).toHaveLength(1)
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
    const q = morningCall('m1', ok({ rows }, offers(...ns)).rows)?.questions[0]
    return { ends: q?.question.split('\n').at(-1), labels: q?.options.map(o => o.label) }
  }
  const alone = asked([fact('7.1')], '7.1')
  expect(alone.ends).toBe('7.1 is yours to say.')
  expect(alone.labels?.join('\n')).not.toContain('(Recommended)')
  expect(alone.labels?.at(-1)).toMatch(/^None: /)
  const mixed = asked([fact('7.1'), row('7.2', { recommend: true, needs: 'spending' })], '7.1', '7.2')
  expect(mixed.ends).toBe('Recommended: tick 7.2. 7.1 is yours to say.')
  expect(mixed.labels?.filter(l => l.includes('(Recommended)')).map(l => l.slice(0, 3))).toEqual(['7.2'])
  const against = asked([fact('7.1'), row('7.2', { recommend: false, needs: 'message-to-people' })], '7.1', '7.2')
  expect(against.ends).toBe('Recommended: leave 7.2 unticked. 7.1 is yours to say.')
  expect(against.labels?.join('\n')).not.toContain('(Recommended)')
})

test('a row only he can answer says so on the page too, and no other row does (#5715)', () => {
  const looks = Array.from({ length: 20 }, (_, k) => row(`7.${k + 1}`, { recommend: k === 18, needs: k === 19 ? 'only-dan-knows' : 'message-to-people' }))
  const kept = morningCall('m1', ok({ rows: looks }, offers(...looks.map(r => String(r.n)))).rows)
  if (!kept) throw new Error('no call')
  expect(kept.page).toEqual(expect.arrayContaining(['7.18', '7.19', '7.20']))
  const line = (n: string) => pageOf(kept).split('<label class="row">').find(l => l.includes(`value="${n}"`)) ?? ''
  expect(line('7.20')).toContain('<span class="yours">Yours to say</span>')
  expect(line('7.20')).not.toContain('Recommended')
  expect(line('7.19')).toContain('<span class="rec">Recommended</span>')
  for (const n of ['7.18', '7.19']) expect(line(n)).not.toContain('Yours to say')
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
    const q = morningCall('m1', asked.rows)?.questions[0]
    expect(q?.question.split('\n').at(-1)).toBe('7.1 is yours to say.')
    expect(q?.options.map(o => o.label).join('\n')).not.toContain('(Recommended)')
  }
})

test('a question put to him during an interview with no reason given can be asked a second time, during it or after (#5715)', () => {
  const put: Offered = { ...offers('3.1'), put: new Set(['3.1']) }
  for (const interview of [true, false]) expect(ok({ rows: [row('3.1', { yes: 'US English', no: 'UK English' })] }, put, { said: [], interview }).rows.map(r => r.n)).toEqual(['3.1'])
})
