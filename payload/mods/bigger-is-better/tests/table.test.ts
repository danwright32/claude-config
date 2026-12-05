import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import {
  ASKED_COLUMNS,
  BIGGER_COLUMNS,
  LABEL_COLUMNS,
  RECOMMENDED_MARK,
  RULE,
  answerLabels,
  labeledFact,
  questionText,
  recommendedFirst,
  versionRowRows,
  versionsFact,
  type Fact,
  type VersionRow,
} from '../hooks/table.ts'
import { QUESTION_COLUMNS, columnsIn, rowsAt, shownFault } from '../hooks/mod-kit/shown.ts'
import offerSample from './bigger-is-better-offer.fixture.ts'
import questionSamples from './bigger-is-better-questions.fixture.ts'
import resultSamples from './bigger-is-better-results.fixture.ts'

// The shared builder draws the text of every question the guard asks, and is proved here against
// the three settled designs: the two version picker, the seven other questions and the seven
// result questions. Each design's fixture is committed beside this file as the design wrote it.

const BOX = '─'
const NAMES_ROW = `${' '.repeat(LABEL_COLUMNS)}As asked${' '.repeat(ASKED_COLUMNS + 2 - 'As asked'.length)}Bigger`

/** The settled table's rows, from the sample offer both designs of the two version picker draw. */
const sampleRows = (): VersionRow[] => [
  { label: 'Risk', asked: offerSample.asked.risk, bigger: offerSample.bigger.risk },
  { label: 'Recurring cost', asked: offerSample.asked.recurringCost, bigger: offerSample.bigger.recurringCost },
  {
    label: `You get (now ${offerSample.now.seconds} s)`,
    asked: [`Loads in ${offerSample.asked.gets.seconds} s`, offerSample.asked.gets.change],
    bigger: [`Loads in ${offerSample.bigger.gets.seconds} s`, offerSample.bigger.gets.change],
  },
]

const SETTLED_OFFER = [
  '                As asked                    Bigger',
  'Risk            a stale figure for up to a  the new query may get a figure',
  '                minute                      wrong (checked against the old',
  '                                            page)',
  BOX.repeat(76),
  'Recurring cost  none for both',
  BOX.repeat(76),
  'You get         Loads in 3.7 s              Loads in 0.6 s',
  '(now 4.1 s)     10% faster                  85% faster',
  BOX.repeat(76),
  '',
  'Recommended: Bigger. It makes the page as fast as it can go, at no new cost.',
].join('\n')

test('the two version picker is drawn as its settled design draws it, to the character', () => {
  const text = questionText({ facts: [versionsFact(sampleRows())], recommend: { label: 'Bigger', why: offerSample.reason } })
  expect(text).toBe(SETTLED_OFFER)
  // The counted rows are the drawn rows, a rule being one.
  expect(rowsAt(text)).toBe(12)
  expect(shownFault(text)).toBeUndefined()
})

test('the rows each part of a row of the table takes are the rows drawn: each cell in its own column, and one cell across both where the two read the same', () => {
  const [risk, cost, get] = sampleRows().map(versionRowRows)
  expect(risk).toEqual({ label: 1, asked: 2, bigger: 3 })
  expect(cost).toEqual({ label: 1, asked: 1, bigger: 1 })
  expect(get).toEqual({ label: 2, asked: 2, bigger: 2 })
  // Read the same in both versions, a value is wrapped once, at the width of both columns.
  const same = 'a stale figure for up to a minute, and nothing else that anybody would see'
  expect(versionRowRows({ label: 'Risk', asked: same, bigger: same })).toEqual({ label: 1, asked: 2, bigger: 2 })
  expect(versionsFact([{ label: 'Risk', asked: same, bigger: same }])).toHaveLength(3)
})

test('the columns are label 16, As asked 26 and Bigger 32 with a gap of 2, filling the 76 the dialog gives a question', () => {
  expect([LABEL_COLUMNS, ASKED_COLUMNS, BIGGER_COLUMNS]).toEqual([16, 26, 32])
  expect(LABEL_COLUMNS + ASKED_COLUMNS + 2 + BIGGER_COLUMNS).toBe(QUESTION_COLUMNS)
  expect(RULE).toBe(BOX.repeat(QUESTION_COLUMNS))
  const [names, risk] = versionsFact(sampleRows())
  expect(names).toBe(NAMES_ROW)
  expect(names?.indexOf('As asked')).toBe(16)
  expect(names?.indexOf('Bigger')).toBe(44)
  expect(risk?.slice(0, 16)).toBe('Risk            ')
})

// A fact as a design's fixture holds it is its rows as drawn. It is read back into what a caller
// hands the builder (a label and its value, or rows that stand as they are), so the builder draws
// it again and the two are compared.
const redrawn = (rows: readonly string[]): Fact => {
  const [first = '', ...rest] = rows
  if (first === NAMES_ROW) return versionsFact(sampleRows())
  const label = first.slice(0, LABEL_COLUMNS)
  const labeled = first.length > LABEL_COLUMNS && label.endsWith('  ') && !label.trimEnd().includes('  ') && first[LABEL_COLUMNS] !== ' ' && !first.startsWith(' ') && rest.every(r => r.startsWith(' '.repeat(LABEL_COLUMNS)))
  return labeled ? labeledFact(label.trimEnd(), [first, ...rest].map(r => r.slice(LABEL_COLUMNS).trim()).join(' ')) : rows
}

type Sample = { header: string; sentence: string; facts: string[][]; recommended: string; reason: string; answers: string[]; question: string; typed?: { day: string; words: string; reply: string } | null }

const drawn = (q: Sample): string =>
  questionText({
    ...(q.typed ? { lead: [`You typed on ${q.typed.day}: "${q.typed.words}"`, `Reply: ${q.typed.reply}`] } : {}),
    sentence: q.sentence,
    facts: q.facts.map(redrawn),
    recommend: { label: q.recommended, why: q.reason },
  })

test('each of the seven other questions is drawn as its settled design draws it, to the character', () => {
  const samples: Record<string, Sample> = questionSamples.questions
  expect(Object.keys(samples).sort()).toEqual(['deeper', 'exempt', 'removal', 'returnBigger', 'returnNone', 'returnNothing', 'switchBack'])
  for (const [name, q] of Object.entries(samples)) expect(`${name}\n${drawn(q)}`).toBe(`${name}\n${q.question}`)
  // The labeled rows and the table were drawn by the builder, never passed through as rows.
  expect(redrawn(samples.returnBigger?.facts[1] ?? [])).not.toBe(samples.returnBigger?.facts[1])
  expect(redrawn(samples.returnNothing?.facts[0] ?? [])).not.toBe(samples.returnNothing?.facts[0])
  expect(samples.returnBigger?.facts[1]).toEqual(['Risk            the new query may get a figure wrong (checked against the', '                old page)'])
  // The rows each question takes, a rule counted as one.
  const rows = (name: string) => rowsAt(samples[name]?.question ?? '')
  expect(['removal', 'exempt', 'switchBack', 'deeper', 'returnBigger', 'returnNone', 'returnNothing'].map(rows)).toEqual([9, 6, 6, 8, 13, 8, 14])
})

test('each of the seven result questions is drawn as its settled design draws it, the one asked again after he typed included', () => {
  const samples: Record<string, Sample> = resultSamples.questions
  expect(Object.keys(samples).sort()).toEqual(['heldDecide', 'heldJudge', 'heldShort', 'shippedDecide', 'shippedJudge', 'shippedShort', 'typedAgain'])
  for (const [name, q] of Object.entries(samples)) expect(`${name}\n${drawn(q)}`).toBe(`${name}\n${q.question}`)
  expect(samples.typedAgain?.question.split('\n').slice(0, 3)).toEqual(['You typed on 2026-12-04: "what does partly mean here?"', 'Reply: Partly means it met one of the two things it promised, not both.', RULE])
  expect(redrawn(samples.shippedShort?.facts[1] ?? [])).not.toBe(samples.shippedShort?.facts[1])
})

test('every sample question of the three designs offers its recommended answer first and marked, and the others in the order given', () => {
  const all: Sample[] = [...Object.values(questionSamples.questions), ...Object.values(resultSamples.questions)]
  expect(all.length).toBe(14)
  for (const q of all) {
    const answers = q.answers.map((label, i) => ({ chose: `answer-${i}`, label }))
    const recommended = answers.find(a => a.label === q.recommended)?.chose
    expect(recommended).toBeDefined()
    expect(answerLabels(answers, recommended)).toEqual([`${q.recommended}${RECOMMENDED_MARK}`, ...q.answers.filter(l => l !== q.recommended)])
  }
  // The two version picker's three answers, with the version asked for recommended and with none.
  const offer = [{ chose: 'asked', label: 'As asked' }, { chose: 'bigger', label: 'Bigger' }, { chose: 'explain', label: 'Explain in a page' }]
  expect(answerLabels(offer, 'bigger')).toEqual(['Bigger (Recommended)', 'As asked', 'Explain in a page'])
  expect(answerLabels(offer, 'asked')).toEqual(['As asked (Recommended)', 'Bigger', 'Explain in a page'])
  expect(answerLabels(offer)).toEqual(['As asked', 'Bigger', 'Explain in a page'])
  expect(recommendedFirst(offer, 'no-such-answer')).toEqual(offer)
})

test('a fact the same in both versions is shown once across both columns, and one that differs is shown in each', () => {
  expect(versionsFact([{ label: 'Recurring cost', asked: 'none', bigger: 'none' }])).toEqual([NAMES_ROW, 'Recurring cost  none for both'])
  expect(versionsFact([{ label: 'Recurring cost', asked: 'none', bigger: 'about 5 dollars a month' }])).toEqual([NAMES_ROW, 'Recurring cost  none                        about 5 dollars a month'])
  // Told by what is shown, so a break in a line and a list of the same rows read alike.
  expect(versionsFact([{ label: 'You get', asked: ['one check', 'a day'], bigger: 'one check\na day' }])).toEqual([NAMES_ROW, 'You get         one check a day for both'])
  // A value shown once that is longer than its row runs on under itself.
  const long = 'a nightly job on the paid plan that checks every figure of the report against the old page'
  const [, ...once] = versionsFact([{ label: 'Recurring cost', asked: long, bigger: long }])
  expect(once).toEqual(['Recurring cost  a nightly job on the paid plan that checks every figure of', '                the report against the old page for both'])
})

test('a rule stands between each two rows of the table, and a Takes away row handed first is drawn first', () => {
  const rows = versionsFact([{ label: 'Takes away', asked: 'nothing', bigger: 'the CSV export' }, ...sampleRows()])
  expect(rows.slice(0, 3)).toEqual([NAMES_ROW, 'Takes away      nothing                     the CSV export', RULE])
  expect(rows.filter(r => r === RULE).length).toBe(3)
  expect(rows.at(-1)).not.toBe(RULE)
})

test('no row is wider than the dialog whatever the words: a long word is split, a long label wraps, and a line break in a value is a space', () => {
  const word = 'x'.repeat(100)
  const facts: Fact[] = [
    versionsFact([{ label: `Recurring cost of ${word}`, asked: word, bigger: `${word} ${word}` }, { label: 'A label far longer than its column', asked: 'short', bigger: 'one\ntwo' }]),
    labeledFact(`Measured over ${word}`, `${word} and more`),
    labeledFact('Promised', 'Under 1 s to load,\nand every figure matches'),
  ]
  for (const fact of facts) for (const row of fact) expect(columnsIn(row)).toBeLessThanOrEqual(QUESTION_COLUMNS)
  expect(facts[0]?.some(r => r.startsWith('A label far     short                       one two'))).toBe(true)
  expect(facts[2]).toEqual(['Promised        Under 1 s to load, and every figure matches'])
  // A character two columns wide is counted as two, so the columns still line up.
  const wide = String.fromCodePoint(0x4e2d)
  const [, row] = versionsFact([{ label: 'Risk', asked: wide.repeat(13), bigger: 'x' }])
  expect(row).toBe(`Risk            ${wide.repeat(13)}  x`)
  expect(columnsIn(row ?? '')).toBe(45)
})

test('a label too long for its column breaks before its parenthesis', () => {
  expect(labeledFact('You get (now 4.1 s)', 'Loads in 0.6 s')).toEqual(['You get         Loads in 0.6 s', '(now 4.1 s)'])
  expect(labeledFact('Risk (new)', 'low')).toEqual(['Risk (new)      low'])
})

test('a question with no facts is its sentence, a rule, a blank line and the recommendation, and one with nothing but a recommendation is that line', () => {
  expect(questionText({ sentence: 'Build it?', facts: [], recommend: { label: 'Build it', why: 'It is small.' } })).toBe(`Build it?\n${RULE}\n\nRecommended: Build it. It is small.`)
  expect(questionText({ facts: [[]], recommend: { label: 'Build it', why: 'It is small.' } })).toBe('Recommended: Build it. It is small.')
})
