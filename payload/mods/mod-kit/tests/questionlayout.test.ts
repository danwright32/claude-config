import { expect } from 'claude-code/testing'
import { test } from './hang-ceiling.ts'
import {
  BOTH_NAME,
  NARROW_COLUMNS,
  NARROW_RULE,
  RECOMMENDED_MARK,
  RECOMMEND_LINE,
  answerLabels,
  comparedFact,
  joinedLines,
  labeledFact,
  partsText,
  questionText,
  recommendLine,
  recommendedFirst,
  shownLabel,
  type Compared,
} from '../hooks/questionlayout.ts'
import { REASON_LINE, biggerSpareRows } from '../hooks/biggerisbetter.ts'
import { rowsAt, shownFault } from '../hooks/shown.ts'

// The one layout of the text above a picker's answers. The phone app shows a question in a
// proportional font about NARROW_COLUMNS letters wide, so nothing here may be placed by counting
// spaces and nothing may be drawn wider than that.

const ASKED = 'As asked'
const BIGGER = 'Bigger'
const versions = (label: string, asked: string | readonly string[], bigger: string | readonly string[]): Compared =>
  comparedFact(label, { name: ASKED, value: asked }, { name: BIGGER, value: bigger })

// A character that is neither a letter, a digit nor white space, more than NARROW_RULE times running.
const LONG_RULE = new RegExp(`([^\\p{L}\\p{N}\\s])\\1{${NARROW_RULE},}`, 'u')
/** Why a line would read differently in a proportional font about NARROW_COLUMNS letters wide, or undefined. */
const narrowFault = (line: string): string | undefined =>
  / {2,}/.test(line) ? 'a run of spaces' : line !== line.trim() ? 'a space at its start or end' : LONG_RULE.test(line) ? 'a rule wider than the narrow surface' : undefined

const SAMPLE = questionText({
  facts: [
    versions('Risk', 'a stale figure for up to a minute', 'the new query may get a figure wrong (checked against the old page)'),
    versions('Recurring cost', 'none', 'none'),
    versions('You get (now 4.1 s)', 'Loads in 3.7 s (10% faster)', 'Loads in 0.6 s (85% faster)'),
  ],
  recommend: { label: BIGGER, why: 'It makes the page as fast as it can go, at no new cost.' },
})

test('the widths the layout is designed to are 30 letters a row and 12 characters of a rule', () => {
  expect(NARROW_COLUMNS).toBe(30)
  expect(NARROW_RULE).toBe(12)
})

test('two versions of a fact, apart, are a label on its own line, then a line for each version that starts with its name', () => {
  expect(versions('Risk', 'a stale figure for up to a minute', 'the new query may get a figure wrong').apart).toEqual([
    'Risk',
    'As asked: a stale figure for up to a minute',
    'Bigger: the new query may get a figure wrong',
  ])
})

test('two versions of a fact, joined, are a line for each version that starts with the label and the version in lower case', () => {
  expect(versions('Risk', 'a stale figure for up to a minute', 'the new query may get a figure wrong').joined).toEqual([
    'Risk, as asked: a stale figure for up to a minute',
    'Risk, bigger: the new query may get a figure wrong',
  ])
  expect(versions('You get (now 4.1 s)', 'Loads in 3.7 s (10% faster)', 'Loads in 0.6 s (85% faster)').joined).toEqual([
    'You get (now 4.1 s), as asked: Loads in 3.7 s (10% faster)',
    'You get (now 4.1 s), bigger: Loads in 0.6 s (85% faster)',
  ])
})

test('a fact that reads the same in both versions is said once, on a line that starts Both', () => {
  expect(BOTH_NAME).toBe('Both')
  expect(versions('Recurring cost', 'none', 'none')).toEqual({ apart: ['Recurring cost', 'Both: none'], joined: ['Recurring cost, both: none'] })
  // Told by what is shown, so a break in a line and a list of the same entries read alike.
  expect(versions('You get', ['one check', 'a day'], 'one check;\na day').apart).toEqual(['You get', 'Both: one check; a day'])
})

test('a list is its entries on one line with a semicolon between them, and a version with nothing to say has no line', () => {
  expect(versions('Takes away', 'nothing', ['the old export', 'the print view']).apart).toEqual(['Takes away', 'As asked: nothing', 'Bigger: the old export; the print view'])
  expect(versions('You get', '', 'the page loads in 0.4 seconds')).toEqual({ apart: ['You get', 'Bigger: the page loads in 0.4 seconds'], joined: ['You get, bigger: the page loads in 0.4 seconds'] })
  expect(versions('You get', [], '  ')).toEqual({ apart: [], joined: [] })
})

test('the joined line each version is said on is handed over by itself, for a caller that counts its rows: one shared line where they read the same, and none for a version with nothing to say', () => {
  const side = (name: string, value: string) => ({ name, value })
  expect(joinedLines('Risk', side(ASKED, 'low'), side(BIGGER, 'higher'))).toEqual({ first: 'Risk, as asked: low', second: 'Risk, bigger: higher' })
  expect(joinedLines('Risk', side(ASKED, 'none'), side(BIGGER, ' none '))).toEqual({ first: 'Risk, both: none', second: 'Risk, both: none' })
  expect(joinedLines('Risk', side(ASKED, ''), side(BIGGER, 'higher'))).toEqual({ second: 'Risk, bigger: higher' })
  expect(joinedLines('Risk', side(ASKED, ''), side(BIGGER, ''))).toEqual({})
})

test('a fact with one value is its label, a colon and the value on one line', () => {
  expect(labeledFact('Promised', 'Loads in 0.6 s')).toEqual(['Promised: Loads in 0.6 s'])
  expect(labeledFact('Promised', 'Under 1 s to load,\nand every figure matches')).toEqual(['Promised: Under 1 s to load, and every figure matches'])
  expect(labeledFact('Files', ['a.ts', 'b.ts'])).toEqual(['Files: a.ts; b.ts'])
})

test('a question is its parts with one blank line between each two, and the recommendation last', () => {
  expect(SAMPLE).toBe(
    [
      'Risk',
      'As asked: a stale figure for up to a minute',
      'Bigger: the new query may get a figure wrong (checked against the old page)',
      '',
      'Recurring cost',
      'Both: none',
      '',
      'You get (now 4.1 s)',
      'As asked: Loads in 3.7 s (10% faster)',
      'Bigger: Loads in 0.6 s (85% faster)',
      '',
      'Recommended: Bigger. It makes the page as fast as it can go, at no new cost.',
    ].join('\n'),
  )
  // The same rows in the terminal as the table it replaces took, and nothing the shared check refuses.
  expect(rowsAt(SAMPLE)).toBe(12)
  expect(shownFault(SAMPLE)).toBeUndefined()
})

test('what Dan typed and the reply come first, then the sentence that asks, then the facts', () => {
  const text = questionText({
    lead: ['You typed on 2026-12-04: "what does partly mean here?"', 'Reply: Partly means it met one of the two things it promised, not both.'],
    sentence: 'The faster report page is live: did it meet what it promised?',
    facts: [['You picked its bigger version on 2026-12-03.'], labeledFact('Promised', 'Under 1 s to load'), labeledFact('Measured', 'Loads in 0.6 s')],
    recommend: { label: 'Partly or no, ask me what next', why: 'Speed met, figures not.' },
  })
  expect(text.split('\n')).toEqual([
    'You typed on 2026-12-04: "what does partly mean here?"',
    'Reply: Partly means it met one of the two things it promised, not both.',
    '',
    'The faster report page is live: did it meet what it promised?',
    '',
    'You picked its bigger version on 2026-12-03.',
    '',
    'Promised: Under 1 s to load',
    '',
    'Measured: Loads in 0.6 s',
    '',
    'Recommended: Partly or no, ask me what next. Speed met, figures not.',
  ])
})

test('a question with no facts is its sentence, a blank line and the recommendation, and one with nothing but a recommendation is that line', () => {
  expect(questionText({ sentence: 'Build it?', facts: [], recommend: { label: 'Build it', why: 'It is small.' } })).toBe('Build it?\n\nRecommended: Build it. It is small.')
  expect(questionText({ facts: [[], ['', '  ']], recommend: { label: 'Build it', why: 'It is small.' } })).toBe('Recommended: Build it. It is small.')
})

test('the parts of a question in an order of its own are drawn with one blank line between each two, each line as it was handed over', () => {
  const parts = [['On 2026-12-03: it shipped.'], ['Promised: 100 files.', 'Measured: 40  files.'], [], ['Did it meet it?'], ['Yes: it is recorded as met', '', 'No: you are asked what happens next']]
  expect(partsText(parts)).toBe('On 2026-12-03: it shipped.\n\nPromised: 100 files.\nMeasured: 40  files.\n\nDid it meet it?\n\nYes: it is recorded as met\nNo: you are asked what happens next')
  expect(partsText([[], ['']])).toBe('')
  expect(partsText([['One line.']])).toBe('One line.')
})

test('a question drawn by questionText is its parts as partsText draws them', () => {
  const q = { lead: ['You typed: why?'], sentence: 'Build it?', facts: [labeledFact('Risk', 'none')], recommend: { label: 'Build it', why: 'It is small.' } }
  expect(questionText(q)).toBe(partsText([['You typed: why?'], ['Build it?'], ['Risk: none'], [recommendLine('Build it', 'It is small.')]]))
})

test('a question given its rows is drawn the first of three ways that fits them: facts apart, facts joined, then joined and closed up', () => {
  const q = {
    sentence: 'Build which?',
    facts: [versions('Risk', 'low', 'higher'), versions('Recurring cost', 'none', 'none'), labeledFact('Promised', 'no wait'), versions('You get', 'a shorter wait', 'no wait')],
    recommend: { label: BIGGER, why: 'It is faster.' },
  }
  const apart = questionText(q)
  expect(apart.split('\n')).toEqual([
    'Build which?',
    '',
    'Risk',
    'As asked: low',
    'Bigger: higher',
    '',
    'Recurring cost',
    'Both: none',
    '',
    'Promised: no wait',
    '',
    'You get',
    'As asked: a shorter wait',
    'Bigger: no wait',
    '',
    'Recommended: Bigger. It is faster.',
  ])
  expect(rowsAt(apart)).toBe(16)
  // At its rows or over them the question is drawn as it is with no rows given.
  expect(questionText({ ...q, fit: 16 })).toBe(apart)
  expect(questionText({ ...q, fit: 20 })).toBe(apart)
  // One row short, each label joins its lines, and the blank lines stay.
  const joined = questionText({ ...q, fit: 15 })
  expect(joined.split('\n')).toEqual([
    'Build which?',
    '',
    'Risk, as asked: low',
    'Risk, bigger: higher',
    '',
    'Recurring cost, both: none',
    '',
    'Promised: no wait',
    '',
    'You get, as asked: a shorter wait',
    'You get, bigger: no wait',
    '',
    'Recommended: Bigger. It is faster.',
  ])
  expect(questionText({ ...q, fit: 13 })).toBe(joined)
  // A row short of that, the blank lines between facts go, and the ones around the facts stay.
  const closed = questionText({ ...q, fit: 12 })
  expect(closed.split('\n')).toEqual([
    'Build which?',
    '',
    'Risk, as asked: low',
    'Risk, bigger: higher',
    'Recurring cost, both: none',
    'Promised: no wait',
    'You get, as asked: a shorter wait',
    'You get, bigger: no wait',
    '',
    'Recommended: Bigger. It is faster.',
  ])
  // Still too tall that way, it is handed back that way for the caller to judge.
  expect(questionText({ ...q, fit: 5 })).toBe(closed)
  expect(questionText({ sentence: 'Build it?', facts: [], recommend: { label: 'Build it', why: 'It is small.' }, fit: 1 })).toBe('Build it?\n\nRecommended: Build it. It is small.')
})

test('no line the layout hands back is placed by spaces, however the text it is handed was padded, and the layout adds no rule of its own', () => {
  const padded = `${'Risk'.padEnd(16)}${'a stale figure'.padEnd(28)}the new query`
  const asked = {
    lead: ['  You typed:   "why?"  '],
    sentence: 'Build   which?',
    facts: [[`${' '.repeat(16)}As asked${' '.repeat(20)}Bigger`, padded], ['  src/report/query-loader.ts', '  src/report/query-loader.test.ts'], versions('  Risk  ', 'low\n\nrisk', 'a   wider   one'), labeledFact('A  label', ' its\tvalue ')],
    recommend: { label: 'Build it', why: 'It is small.' },
  }
  const text = questionText(asked)
  for (const fit of [undefined, 12, 1])
    for (const line of questionText({ ...asked, fit }).split('\n')) expect(`${line}: ${narrowFault(line)}`).toBe(`${line}: undefined`)
  expect(questionText({ ...asked, fit: 1 }).split('\n')).toContain('Risk, as asked: low risk')
  expect(text.split('\n')).toContain('Risk a stale figure the new query')
  expect(text.split('\n')).toContain('src/report/query-loader.ts')
  expect(text.split('\n')).toContain('As asked: low risk')
  expect(text.split('\n')).toContain('A label: its value')
  // One blank line between parts, never two: the shared check refuses a run of blank lines.
  expect(text).not.toContain('\n\n\n')
  expect(shownFault(text)).toBeUndefined()
  for (const line of SAMPLE.split('\n')) expect(narrowFault(line)).toBeUndefined()
})

test('every word the layout itself adds fits a row of the narrow surface', () => {
  for (const own of [`${BOTH_NAME}: `, `, ${BOTH_NAME.toLowerCase()}: `, RECOMMEND_LINE, RECOMMENDED_MARK]) expect(own.length).toBeLessThanOrEqual(NARROW_COLUMNS)
})

test('the recommendation is the line the bigger is better reader finds its second row by', () => {
  expect(RECOMMEND_LINE).toBe('Recommended: ')
  expect(REASON_LINE).toBe(RECOMMEND_LINE)
  expect(recommendLine('Bigger', 'It is faster.')).toBe('Recommended: Bigger. It is faster.')
  const long = questionText({ facts: [], recommend: { label: 'Bigger', why: 'It makes the page as fast as it can go, at no new cost, and nothing else changes for anyone who reads it.' } })
  expect(rowsAt(long)).toBe(2)
  expect(biggerSpareRows('bigger-is-better:o1', long)).toBe(1)
})

test('the recommended answer is offered first and marked, and the others in the order given', () => {
  const answers = [
    { chose: 'asked', label: 'As asked' },
    { chose: 'bigger', label: 'Bigger' },
    { chose: 'explain', label: 'Explain in a page' },
  ]
  expect(RECOMMENDED_MARK).toBe(' (Recommended)')
  expect(answerLabels(answers, 'bigger')).toEqual(['Bigger (Recommended)', 'As asked', 'Explain in a page'])
  expect(answerLabels(answers, 'asked')).toEqual(['As asked (Recommended)', 'Bigger', 'Explain in a page'])
  expect(answerLabels(answers)).toEqual(['As asked', 'Bigger', 'Explain in a page'])
  expect(recommendedFirst(answers, 'no-such-answer')).toEqual(answers)
  expect(shownLabel({ chose: 'bigger', label: 'Bigger' }, 'bigger')).toBe('Bigger (Recommended)')
  expect(shownLabel({ chose: 'bigger', label: 'Bigger' }, 'asked')).toBe('Bigger')
})
