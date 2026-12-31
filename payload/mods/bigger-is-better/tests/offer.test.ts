import { expect } from 'claude-code/testing'
import type { Register } from 'claude-code'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import * as currentFormat from '../hooks/offer-format-4.ts'
import {
  CEILING_LABELS,
  DIALOG_OWN_ROWS,
  DIRECTIONS,
  KINDS_OF_WORK,
  OFFER_DESCRIPTION,
  OFFER_SCHEMA,
  RECOMMENDED,
  STORED_FORMAT,
  TWO_VERSION_ROWS,
  WHAT_IT_IS_FOR,
  WINDOW_ROWS,
  askInput,
  offer as offerFeature,
  offerProblem,
  pickedBy,
  pickerFault,
  pickerOf,
  pickerRows,
  readOffer,
  samePicker,
  storedOffer,
} from '../hooks/offer.ts'
import { MAX_QUESTION_ROWS } from '../hooks/mod-kit/shown.ts'
import { TOLD_BEFORE, tooOldLine } from '../hooks/records.ts'
import { COST_KINDS, SENT_TO } from '../hooks/standing-answers.ts'
import { STORE_VERSIONS_SINCE, TRIES } from '../hooks/versions.ts'
import { NONE, NONE_QUESTION, TWO, TWO_ANSWERS, TWO_DELETES, TWO_DELETES_QUESTION, TWO_QUESTION, WORDS_ONLY, withPath } from './fixtures.ts'
import { FORMAT_1_CHOSE, FORMAT_1_DECLINED, FORMAT_1_PICKED } from './stored-format-1.ts'
import { FORMAT_2_CHOSE, FORMAT_2_DECLINED, FORMAT_2_PICKED } from './stored-format-2.ts'
import { FORMAT_3_PICKED } from './stored-format-3.ts'
import { DIR, KIT, OFFER_TOOL, OLD_RELEASE, T0, ask, engine, handed, offer, said, start, world, type T$, type W } from './world.ts'

const two = () => readOffer(TWO)
const none = () => readOffer(NONE)

test('the two label lists are the ones Dan fixed, in his order', () => {
  expect([...KINDS_OF_WORK]).toEqual(['number goal', 'new feature', 'bug fix', 'visual design', 'upkeep'])
  expect([...WHAT_IT_IS_FOR]).toEqual(['customer screen', 'internal tool screen', 'alert or automated message', 'background job', 'config and tooling', 'integration or data'])
})

test('a complete offer of two versions, and one of no bigger version, has no problem', () => {
  expect(offerProblem(TWO)).toBeUndefined()
  expect(offerProblem(NONE)).toBeUndefined()
})

const VERSION_FIELDS = ['what', 'size', 'size.files', 'size.lines', 'risk', 'removes', 'recurringCost', 'safetyControls']
const TWO_REQUIRED = [
  'kindOfWork',
  'whatItIsFor',
  'asked',
  ...VERSION_FIELDS.map(f => `asked.${f}`),
  ...VERSION_FIELDS.map(f => `bigger.${f}`),
  'bigger.ceilingBasis',
  'bigger.ceilingLabel',
  'bigger.promises',
  'bigger.promises.text',
  'reason',
  'recommended',
]
for (const path of TWO_REQUIRED)
  test(`an offer of two versions missing ${path} is refused, naming it`, () => {
    const problem = offerProblem(withPath(TWO, path, undefined))
    expect(problem).toContain(`"${path}"`)
    expect(problem).toContain('missing')
    expect(problem).toContain('Nothing was stored')
  })

test('a field that is there and says nothing (empty, or only spaces) is missing', () => {
  expect(offerProblem(withPath(TWO, 'bigger.ceilingBasis', '   '))).toContain('missing "bigger.ceilingBasis"')
  expect(offerProblem(withPath(TWO, 'asked.risk', ''))).toContain('missing "asked.risk"')
  expect(offerProblem(withPath(NONE, 'noBigger.basis', ' '))).toContain('missing "noBigger.basis"')
})

test('R3: a bigger version with no ceiling basis, or no measured or estimated label, is refused', () => {
  expect(offerProblem(withPath(TWO, 'bigger.ceilingBasis', undefined))).toContain('what the ceiling of the bigger version rests on')
  expect(offerProblem(withPath(TWO, 'bigger.ceilingLabel', undefined))).toContain('missing "bigger.ceilingLabel"')
  const guessed = offerProblem(withPath(TWO, 'bigger.ceilingLabel', 'guessed'))
  expect(guessed).toContain('"bigger.ceilingLabel" is "guessed"')
  expect(guessed).toContain('measured, estimated')
})

test('R3: a ceiling basis of one word, or one that only repeats its label, is refused', () => {
  expect(offerProblem(withPath(TWO, 'bigger.ceilingBasis', 'benchmarks'))).toContain('"bigger.ceilingBasis" is one word')
  expect(offerProblem(withPath(TWO, 'bigger.ceilingBasis', 'It was measured'))).toContain('only repeats its label')
  expect(offerProblem(withPath(NONE, 'noBigger.basis', 'no bigger version'))).toContain('only repeats its label')
})

test('R11: a label outside its fixed list is refused, naming the list', () => {
  const kind = offerProblem(withPath(TWO, 'kindOfWork', 'refactor'))
  expect(kind).toContain('"kindOfWork" is "refactor"')
  expect(kind).toContain('number goal, new feature, bug fix, visual design, upkeep')
  const purpose = offerProblem(withPath(TWO, 'whatItIsFor', 'mobile app'))
  expect(purpose).toContain('"whatItIsFor" is "mobile app"')
  expect(purpose).toContain('customer screen, internal tool screen, alert or automated message, background job, config and tooling, integration or data')
})

test('R11: a label from the other list, in another case or with a space after it, is refused too', () => {
  expect(offerProblem(withPath(TWO, 'kindOfWork', 'customer screen'))).toContain('"kindOfWork" is "customer screen"')
  expect(offerProblem(withPath(TWO, 'kindOfWork', 'Bug Fix'))).toContain('"kindOfWork" is "Bug Fix"')
  expect(offerProblem(withPath(TWO, 'whatItIsFor', 'background job '))).toContain('"whatItIsFor" is "background job "')
  expect(offerProblem(withPath(TWO, 'kindOfWork', 3))).toContain('"kindOfWork" is 3')
})

for (const [what, value] of [['words', 'a few'], ['a number in quotes', '3'], ['a fraction', 2.5], ['a negative number', -1], ['null', null], ['a list', [3]]] as const)
  test(`a size given as ${what} is refused: it is two whole numbers`, () => {
    for (const path of ['asked.size.files', 'asked.size.lines', 'bigger.size.files', 'bigger.size.lines']) {
      const problem = offerProblem(withPath(TWO, path, value))
      expect(problem).toContain(`"${path}" is ${JSON.stringify(value)}`)
      expect(problem).toContain('whole number')
    }
  })

test('a size that is one number, or a sentence, in place of its two numbers is refused', () => {
  expect(offerProblem(withPath(TWO, 'asked.size', 40))).toContain('"asked.size" is 40')
  expect(offerProblem(withPath(TWO, 'bigger.size', 'about 400 lines'))).toContain('"bigger.size" is "about 400 lines"')
})

test('a reason of one word is refused', () => {
  for (const reason of ['Bigger', 'better.', 'yes'])
    expect(offerProblem(withPath(TWO, 'reason', reason))).toContain('"reason" is one word')
})

test('a reason that only repeats its label is refused', () => {
  for (const reason of ['Bigger version', 'the bigger version', 'The bigger one is recommended.', 'As asked', 'number goal'])
    expect(offerProblem(withPath(TWO, 'reason', reason))).toContain('"reason" only repeats its label')
})

test('a reason of punctuation around nothing holds no word, and is refused', () => {
  expect(offerProblem(withPath(TWO, 'reason', '- - -'))).toContain('"reason" holds no word, which gives Dan nothing to weigh')
  expect(offerProblem(withPath(TWO, 'bigger.ceilingBasis', '"..."'))).toContain('"bigger.ceilingBasis" holds no word')
})

test('a reason or a basis may begin with a quote, a dollar sign or a backtick: what it begins with protects nothing', () => {
  for (const text of ['"Fast enough" was the ask, and this is ten times that', '$40 a month buys nothing the free route lacks', '`report.sql` is where 3.1 of the 3.4 seconds go']) {
    expect(offerProblem(withPath(TWO, 'reason', text))).toBeUndefined()
    expect(offerProblem(withPath(TWO, 'bigger.ceilingBasis', text))).toBeUndefined()
  }
})

test('an offer names exactly one of a bigger version and why there is none', () => {
  expect(offerProblem(withPath(TWO, 'bigger', undefined))).toContain('neither "bigger" nor "noBigger"')
  expect(offerProblem({ ...TWO, noBigger: NONE.noBigger })).toContain('both "bigger" and "noBigger"')
})

test('an offer of no bigger version carries no recommendation, since there is nothing to choose between', () => {
  expect(offerProblem({ ...NONE, recommended: 'asked' })).toContain('"recommended"')
  expect(offerProblem({ ...NONE, reason: 'The retry is enough for this job.' })).toContain('"reason"')
})

test('the recommended version is one of the two offered', () => {
  const problem = offerProblem(withPath(TWO, 'recommended', 'both'))
  expect(problem).toContain('"recommended" is "both"')
  expect(problem).toContain('asked, bigger')
})

test('what a bigger version promises may carry a number, and then carries its unit and direction too', () => {
  expect(offerProblem(withPath(WORDS_ONLY, 'bigger.promises', { text: 'the page feels instant' }))).toBeUndefined()
  // The figure now and what the version asked for gets are in the promise's unit, so they are numbers only beside its number.
  expect(offerProblem(withPath(TWO, 'bigger.promises', { text: 'the page feels instant' }))).toContain('"bigger.promises.number" is not')
  expect(offerProblem(withPath(TWO, 'bigger.promises.unit', undefined))).toContain('missing "bigger.promises.unit"')
  expect(offerProblem(withPath(TWO, 'bigger.promises.direction', undefined))).toContain('missing "bigger.promises.direction"')
  expect(offerProblem(withPath(TWO, 'bigger.promises.number', undefined))).toContain('missing "bigger.promises.number"')
  expect(offerProblem(withPath(TWO, 'bigger.promises.direction', 'faster'))).toContain('higher, lower')
  expect(offerProblem(withPath(TWO, 'bigger.promises.number', 'fast'))).toContain('"bigger.promises.number" is "fast"')
})

test("a new offer that gives a version's change and no figure both start from is refused, and one already stored that way still reads", () => {
  const wordsOnly = withPath(withPath(TWO, 'now', undefined), 'asked.gets', { text: 'the page loads in 3.1 seconds' })
  const both = offerProblem(wordsOnly)
  expect(both).toContain('"asked.change" is given and "now" is not')
  expect(both).toContain('"bigger.change" is given and "now" is not')
  expect(both).toContain('Nothing was stored.')
  expect(() => readOffer(wordsOnly)).toThrow('"asked.change" is given and "now" is not')
  // One change is refused by its own name, and none is no fault.
  const biggerOnly = offerProblem(withPath(wordsOnly, 'asked.change', undefined))
  expect(biggerOnly).toContain('"bigger.change" is given and "now" is not')
  expect(biggerOnly).not.toContain('"asked.change"')
  expect(offerProblem(withPath(withPath(wordsOnly, 'asked.change', undefined), 'bigger.change', undefined))).toBeUndefined()
  // A figure in words alone is a figure to change from.
  expect(offerProblem(WORDS_ONLY)).toBeUndefined()
  // The format's own reader, which reads an offer the store already holds, is not tightened.
  expect(currentFormat.readOffer4(wordsOnly, () => undefined).problems).toEqual([])
})

test('what a version removes is a list, empty when it removes nothing, and never a sentence or a blank entry', () => {
  expect(offerProblem(withPath(TWO, 'asked.removes', 'nothing'))).toContain('"asked.removes" is "nothing"')
  expect(offerProblem(withPath(TWO, 'bigger.removes', ['the live query path', ' ']))).toContain('"bigger.removes"')
})

test('a version lists the files it deletes by path, trimmed, in a list of their own, and one that names none is read with an empty list', () => {
  expect(two()).toMatchObject({ asked: { removesPaths: [] }, bigger: { removesPaths: [] } })
  expect(none().asked.removesPaths).toEqual([])
  const offer = readOffer(withPath(TWO, 'bigger.removesPaths', [' src/legacy/query.ts ', 'src/legacy/range.ts']))
  expect(offer).toMatchObject({ bigger: { removesPaths: ['src/legacy/query.ts', 'src/legacy/range.ts'], removes: ['the live query path'] } })
  expect(offerProblem(withPath(TWO, 'asked.removesPaths', []))).toBeUndefined()
})

test('paths as repositories really hold them are taken as written: names with underscores, brackets, parentheses, dots, spaces and a leading tilde or dot', () => {
  const paths = ['src/__init__.py', 'app/(group)/[id]/page.tsx', 'docs/_index.md', 'a/__tests__/b.test.ts', '.github/workflows/ci.yml', 'notes/old plan.md', '~draft.md', 'src/a_b_c.ts', 'Makefile']
  expect(offerProblem(withPath(TWO, 'bigger.removesPaths', paths))).toBeUndefined()
  expect(readOffer(withPath(TWO, 'bigger.removesPaths', paths))).toMatchObject({ bigger: { removesPaths: paths } })
})

const NO_PATH: [string, unknown, string][] = [
  ['a sentence in place of the list', 'src/legacy/query.ts', '"bigger.removesPaths" is "src/legacy/query.ts", and it must be a list'],
  ['a blank entry', ['src/legacy/query.ts', ' '], '"bigger.removesPaths" holds an entry that says nothing (entry 2)'],
  ['an entry that is no text', [3], '"bigger.removesPaths" holds an entry that says nothing (entry 1)'],
  ['a path from the root of the disk', ['/w/app/src/legacy/query.ts'], '(entry 1)'],
  ['a path that starts at the folder it is said from', ['./src/legacy/query.ts'], '(entry 1)'],
  ['a path that climbs out of the repository', ['src/../../query.ts'], '(entry 1)'],
  ['a path from the home folder', ['~/app/query.ts'], '(entry 1)'],
  ['a folder', ['src/legacy/'], '(entry 1)'],
  ['a pattern of several files', ['src/legacy/*.ts'], '(entry 1)'],
  ['a path with a backslash', ['src\\legacy\\query.ts'], '(entry 1)'],
  ['a path with an empty part', ['src//query.ts'], '(entry 1)'],
  ['the same path twice', ['src/legacy/query.ts', 'src/legacy/query.ts'], '"bigger.removesPaths" holds "src/legacy/query.ts" twice (entry 2)'],
]
for (const [what, value, why] of NO_PATH)
  test(`R25: ${what} is no list of the files a version deletes, and is refused naming the entry`, () => {
    const problem = offerProblem(withPath(TWO, 'bigger.removesPaths', value))
    expect(problem).toContain('"bigger.removesPaths"')
    expect(problem).toContain(why)
    expect(problem).toContain('Nothing was stored')
  })

test('a path a version deletes that Dan could not read, or that holds a line break, is refused by name', () => {
  expect(offerProblem(withPath(TWO, 'bigger.removesPaths', [`src/legacy${String.fromCodePoint(0x200b)}/query.ts`]))).toContain('"bigger.removesPaths" would not reach Dan as written')
  expect(offerProblem(withPath(TWO, 'asked.removesPaths', ['src/legacy/query.ts\n  Removes: nothing']))).toContain('"asked.removesPaths" holds a line break')
})

test('a field holding a line break is refused by name: each fact is one line of the picker', () => {
  const problem = offerProblem(withPath(TWO, 'bigger.risk', 'a failed run\nRemoves: nothing'))
  expect(problem).toContain('"bigger.risk"')
  expect(problem).toContain('one line')
})

test('a field holding what Dan could not see or would not be drawn is refused by name', () => {
  expect(offerProblem(withPath(TWO, 'asked.what', `Cache the report${String.fromCodePoint(0x200b)} query`))).toContain('"asked.what" would not reach Dan as written')
  expect(offerProblem(withPath(TWO, 'bigger.removes', ['the <b>live</b> path']))).toContain('"bigger.removes" would not reach Dan as written')
})

test('a field the offer has no place for is named up to a length, as a value is, so a key of any length makes the refusal no longer', () => {
  const problem = offerProblem({ ...TWO, ['k'.repeat(5000)]: 1 }) ?? ''
  expect(problem).toContain(`"${'k'.repeat(76)}... is not a field of an offer`)
  expect(problem.length).toBeLessThan(400)
  const inside = offerProblem(withPath(TWO, `asked.${'k'.repeat(5000)}`, 1)) ?? ''
  expect(inside).toContain(`"asked.${'k'.repeat(70)}... is not a field of an offer`)
  expect(inside.length).toBeLessThan(400)
})

test('fields the offer has no place for are named up to five to a part of the offer, and the rest are counted', () => {
  const extras = Object.fromEntries(Array.from({ length: 40 }, (_, i) => [`extra${i}`, i]))
  const problem = offerProblem({ ...TWO, ...extras }) ?? ''
  for (const i of [0, 1, 2, 3, 4]) expect(problem).toContain(`"extra${i}" is not a field of an offer`)
  expect(problem).not.toContain('"extra5"')
  expect(problem).toContain('it holds 35 more that are not fields of an offer')
  const one = offerProblem(withPath(TWO, 'asked', { ...TWO.asked, a: 1, b: 2, c: 3, d: 4, e: 5, f: 6 })) ?? ''
  expect(one).toContain('"asked.e" is not a field of an offer')
  expect(one).toContain('"asked" holds 1 more that is not a field of an offer')
  // A real fault is still named beside them.
  expect(offerProblem(withPath({ ...TWO, ...extras }, 'reason', undefined))).toContain('missing "reason"')
})

test('an offer with faults past fifty has the first fifty named and the rest counted, so no input makes the refusal as long as itself', () => {
  const problem = offerProblem(withPath(TWO, 'asked.removes', Array.from({ length: 200 }, () => ' '))) ?? ''
  expect(problem).toContain('(entry 1)')
  expect(problem).toContain('(entry 50)')
  expect(problem).not.toContain('(entry 51)')
  expect(problem).toContain('150 more faults are not named')
  expect(problem.length).toBeLessThan(4500)
  // An offer with every field of both versions missing has fewer faults than that, and each is named.
  const bare = offerProblem({ kindOfWork: 'x', whatItIsFor: 'y', asked: { size: {} }, bigger: { size: {} } }) ?? ''
  expect(bare).not.toContain('more faults are not named')
  for (const path of ['asked.what', 'asked.size.files', 'bigger.size.lines', 'bigger.promises', 'reason', 'recommended']) expect(bare).toContain(`"${path}"`)
})

test('R15: the picker for two versions is worded from the offer, as facts each said for both versions with the recommendation under them', () => {
  const p = pickerOf(two())
  expect(p.question).toBe(TWO_QUESTION)
  expect(p.header).toBe('Two versions')
  expect(p.options).toEqual(TWO_ANSWERS.map(label => ({ label, description: '' })))
  expect(p.multiSelect).toBe(false)
})

test('R5: what a version takes away and its new recurring cost are each said on a line of its own, for both versions', () => {
  const lines = pickerOf(two()).question.split('\n')
  expect(lines.filter(l => l.startsWith('Takes away'))).toEqual(['Takes away, as asked: nothing', 'Takes away, bigger: the live query path'])
  expect(lines.filter(l => l.startsWith('Recurring cost'))).toEqual(['Recurring cost, as asked: none', 'Recurring cost, bigger: one scheduled job a night'])
})

// The lines of the Deletes fact, as the picker for an offer draws them.
const deletesLines = (offer: unknown): string[] =>
  pickerOf(readOffer(offer))
    .question.split('\n')
    .filter(l => l.startsWith('Deletes'))

test('R5: the files a version deletes are a fact, Deletes, under what it takes away: how many and the first two by path, and no such fact where neither version deletes a file', () => {
  const p = pickerOf(readOffer(TWO_DELETES))
  expect(p.question).toBe(TWO_DELETES_QUESTION)
  expect(p.options).toEqual(TWO_ANSWERS.map(label => ({ label, description: '' })))
  expect(pickerOf(two()).question).not.toContain('Deletes')
  expect(deletesLines(TWO)).toEqual([])
  expect(deletesLines(TWO_DELETES)).toEqual(['Deletes, as asked: no file', 'Deletes, bigger: 2 files: src/legacy/query.ts, src/legacy/range.ts'])
  // Each version's own files stand on its own line.
  expect(deletesLines(withPath(TWO_DELETES, 'asked.removesPaths', ['src/report/cache.ts']))).toEqual([
    'Deletes, as asked: 1 file: src/report/cache.ts',
    'Deletes, bigger: 2 files: src/legacy/query.ts, src/legacy/range.ts',
  ])
})

test('a version that deletes more than two files names the first two in the picker and counts the rest, so a longer list makes the picker no taller', () => {
  const paths = ['query', 'range', 'cache', 'export', 'retry'].map(n => `src/legacy/${n}.ts`)
  const five = withPath(TWO_DELETES, 'bigger.removesPaths', paths)
  expect(deletesLines(five)).toEqual(['Deletes, as asked: no file', 'Deletes, bigger: 5 files: src/legacy/query.ts, src/legacy/range.ts and 3 more'])
  const twelve = withPath(TWO_DELETES, 'bigger.removesPaths', [...paths, ...paths.map(path => `${path}x`), 'src/a.ts', 'src/b.ts'])
  expect(deletesLines(twelve)[1]).toBe('Deletes, bigger: 12 files: src/legacy/query.ts, src/legacy/range.ts and 10 more')
  expect(pickerRows(pickerOf(readOffer(twelve))).question).toBe(pickerRows(pickerOf(readOffer(five))).question)
  expect(pickerFault(readOffer(five))).toBeUndefined()
  // The stored offer still holds every path: the picker shortens what it shows, never what is kept.
  expect(readOffer(five)).toMatchObject({ bigger: { removesPaths: paths } })
})

test('the picker of one version lists the files it deletes on a line of their own under what it removes, every one, and has no such line where it deletes none', () => {
  expect(pickerOf(none()).question).toBe(NONE_QUESTION)
  const alone = pickerOf(readOffer(withPath(NONE, 'asked.removesPaths', ['src/export/retry.ts', 'src/export/old.ts', 'src/export/older.ts']))).question.split('\n')
  expect(alone[5]).toBe('  Deletes files: src/export/retry.ts; src/export/old.ts; src/export/older.ts')
  expect(alone.filter(l => l.includes('Deletes'))).toHaveLength(1)
})

test('the Deletes fact is a fact like any other: the picker with it fits its rows, and a picker it makes too tall is refused naming the list', () => {
  const fits = readOffer(TWO_DELETES)
  expect(pickerRows(pickerOf(fits)).question).toBe(12)
  expect(pickerFault(fits)).toBeUndefined()
  // FIFTEEN_ROWS has no row to spare, so the Deletes fact takes it past TWO_VERSION_ROWS.
  const offer = withPath(FIFTEEN_ROWS, 'bigger.removesPaths', ['src/report/legacy/nightly/query-builder.ts', 'src/report/legacy/nightly/range-reader.ts'])
  expect(offerProblem(offer)).toBeUndefined()
  const fault = pickerFault(readOffer(offer))
  expect(fault).toContain('its picker would not reach Dan as written')
  expect(fault).toContain('Its facts and recommendation take 18 rows')
  // The count beside the list is what the list adds to the question, measured here as the question
  // with it less the question without it, both closed up: the fact is there only for it, so its
  // two rows and the row of the other version's line.
  const adds = pickerRows(pickerOf(readOffer(offer))).question - pickerRows(pickerOf(readOffer(FIFTEEN_ROWS))).question
  expect(adds).toBe(3)
  expect(fault).toContain(`"bigger.removesPaths" (${adds} rows, with the other version's line of that fact)`)
  expect(fault).not.toContain('"asked.removesPaths"')
  expect(fault).toContain('Nothing was stored')
  // Where both versions list files the fact is there for either, so each list is counted by its own rows like any field.
  const both = pickerFault(readOffer(withPath(offer, 'asked.removesPaths', ['src/legacy/old-query.ts', 'src/legacy/old-range.ts'])))
  expect(both).toContain('"bigger.removesPaths" (2 rows)')
  expect(both).not.toContain("with the other version's line of that fact")
  // What a version alone takes away is counted the same way: its two rows and the row of the other version's line.
  const takes = pickerFault(readOffer(withPath(offer, 'bigger.removes', ['the CSV export of the old report page', 'the print view of the old report page'])))
  expect(takes).toContain(`"bigger.removes" (3 rows, with the other version's line of that fact)`)
})

test('the recommendation is marked on the version it names, and nowhere else', () => {
  const p = pickerOf(readOffer(withPath(TWO, 'recommended', 'asked')))
  expect(p.options.map(o => o.label)).toEqual(['As asked (Recommended)', 'Bigger', 'Explain in a page'])
  expect(p.question.split('\n').pop()).toBe('Recommended: As asked. The cache only hides the slow query, and the nightly table removes it.')
})

test('what the bigger version gets is its promise in words, and neither what its ceiling rests on nor that label is shown', () => {
  const offer = readOffer(withPath(WORDS_ONLY, 'bigger.ceilingLabel', 'estimated'))
  const question = pickerOf(offer).question
  expect(question).toContain('You get (now a long wait), as asked: a shorter wait (9% faster)\nYou get (now a long wait), bigger: the report opens without a visible wait (88% faster)')
  for (const absent of ['estimated', 'timed over 20 loads', 'target', 'is better']) expect(question).not.toContain(absent)
})

test('the picker for no bigger version says why the asked one is at its ceiling, and offers to look again', () => {
  const p = pickerOf(none())
  expect(p.question).toBe(NONE_QUESTION)
  expect(p.header).toBe('One version')
  expect(p.options).toEqual([
    { label: 'Go ahead as asked', description: '' },
    { label: 'Look for a bigger version', description: '' },
  ])
})

test('no description is given to an answer: the dialog draws a line break there as a replacement mark', () => {
  for (const offer of [two(), none()])
    for (const o of pickerOf(offer).options) expect(o.description).toBe('')
})

test('the fields are trimmed before they are worded, so the picker never starts or ends a fact with a space', () => {
  const offer = readOffer(withPath(TWO, 'asked.risk', '  a stale figure for up to ten minutes  '))
  expect(pickerOf(offer).question).toBe(TWO_QUESTION)
})

test('the rows a picker takes are counted as the dialog draws them at 80 columns, and against a 24 row window', () => {
  // Counted from the dialog as 2.1.334 drew it in a window of 80 by 24: the dialog's own rows are
  // 10. The facts of TWO and the blank lines after them are 12 rows, and its recommendation runs to a second.
  expect(DIALOG_OWN_ROWS).toBe(10)
  expect(WINDOW_ROWS).toBe(24)
  expect(pickerRows(pickerOf(two()))).toEqual({ question: 14, options: 3, dialog: 10, total: 27, hidden: 3 })
  expect(pickerRows(pickerOf(none()))).toEqual({ question: 9, options: 2, dialog: 10, total: 21, hidden: 0 })
})

test("two versions told in few words are twelve rows of facts and recommendation, so only the dialog's top blank row is above a 24 row window", () => {
  const short = readOffer({
    ...TWO,
    asked: { ...TWO.asked, risk: 'stale' },
    bigger: { ...TWO.bigger, risk: 'old data', removes: [], recurringCost: 'none' },
    reason: 'It removes the slow query.',
  })
  const rows = pickerRows(pickerOf(short))
  expect(rows.question).toBe(12)
  expect(rows.total).toBe(25)
  expect(rows.hidden).toBe(1)
})

// A fact that takes three rows of the picker of two versions under any of its labels.
const LONG = 'the nightly table has to be rebuilt from every source the report reads, and each of those sources has its own failure that leaves part of the table a day old'
// Two versions whose facts and recommendation take 15 rows, joined and closed up: the most that keeps the first line in the window.
const FIFTEEN_ROWS = withPath(withPath(TWO, 'bigger.risk', `also ${LONG}`), 'asked.risk', LONG)

test('an offer whose facts would push its first line out of the window is refused, naming the fields that take more than a row', () => {
  const offer = withPath(withPath(withPath(FIFTEEN_ROWS, 'asked.recurringCost', LONG), 'bigger.recurringCost', `also ${LONG}`), 'bigger.safetyControls', LONG)
  expect(offerProblem(offer)).toBeUndefined()
  const fault = pickerFault(readOffer(offer))
  expect(fault).toContain('its picker would not reach Dan as written')
  expect(fault).toContain('Its facts and recommendation take 19 rows, and its first line stays in a window of 24 rows only up to 15')
  expect(fault).toContain('"asked.risk" (3 rows)')
  expect(fault).toContain('"bigger.risk" (3 rows)')
  expect(fault).toContain('"bigger.recurringCost" (3 rows)')
  // What the picker does not show cannot make it tall, and is not named.
  expect(fault).not.toContain('"bigger.safetyControls"')
  expect(fault).not.toContain('"asked.what"')
  expect(fault).toContain('Nothing was stored')
  expect(pickerFault(two())).toBeUndefined()
})

// A fact that takes more than a row of either picker under any of its labels.
const WRAPS = 'the nightly table has to be rebuilt from every source the report reads each night'
const OTHERS = ['asked.risk', 'bigger.risk', 'asked.safetyControls', 'bigger.safetyControls', 'asked.recurringCost'] as const
const wrapping = (base: object, n: number): object => OTHERS.slice(0, n).reduce<object>((o, path) => withPath(o, path, WRAPS), base)
const questionRows = (o: unknown) => pickerRows(pickerOf(readOffer(o))).question
// FIFTEEN_ROWS with one more row: what the version asked for costs runs to a second.
const SIXTEEN_ROWS = withPath(FIFTEEN_ROWS, 'asked.recurringCost', WRAPS)

test('a recommendation that runs to a second row is counted with the facts: the picker of two versions has no row past its limit to give it', () => {
  // TWO is 14 rows, its recommendation two of them, with a blank line between each two facts.
  expect(questionRows(TWO)).toBe(14)
  // FIFTEEN_ROWS has each risk at three rows, so its facts are joined and closed up, and one more row does not fit.
  expect(TWO_VERSION_ROWS).toBe(15)
  expect(questionRows(FIFTEEN_ROWS)).toBe(TWO_VERSION_ROWS)
  expect(pickerOf(readOffer(FIFTEEN_ROWS)).question.split('\n\n')).toHaveLength(2)
  expect(pickerFault(readOffer(FIFTEEN_ROWS))).toBeUndefined()
  expect(questionRows(SIXTEEN_ROWS)).toBe(16)
  const fault = pickerFault(readOffer(SIXTEEN_ROWS))
  expect(fault).toContain('Its facts and recommendation take 16 rows')
  expect(fault).toContain('"reason" (2 rows)')
  expect(fault).toContain('"asked.risk" (3 rows)')
  expect(fault).toContain('"asked.recurringCost" (2 rows)')
  expect(fault).not.toContain('"bigger.recurringCost"')
  // What the bigger version alone takes away is one row here, so it is not named.
  expect(fault).not.toContain('"bigger.removes"')
})

test('an offer of no bigger version gets the second row of what its ceiling rests on, and has no reason to give one to', () => {
  expect(questionRows(NONE)).toBe(9)
  // Six words that each take a row of their own, so the rows are many and the characters few.
  const sixRows = Array.from({ length: 6 }, () => 'x'.repeat(40)).join(' ')
  const tall = OTHERS.filter(p => p.startsWith('asked.')).reduce<object>((o, path) => withPath(o, path, sixRows), NONE)
  const rows = questionRows(tall)
  expect(rows).toBeGreaterThan(21)
  expect(pickerFault(readOffer(tall))).toContain(`it takes ${rows} rows in a window 76 columns wide, and text is asked only up to 21 rows`)
  expect(pickerFault(readOffer(withPath(tall, 'noBigger.basis', 'every refusal in the log cleared')))).toContain('only up to 20 rows')
})

test('an offer of no bigger version too tall is told the rows its own picker has left, by how many lines it has, with the one second row it may take', () => {
  const left = MAX_QUESTION_ROWS - pickerOf(readOffer(NONE)).question.split('\n').length
  const sixRows = Array.from({ length: 6 }, () => 'x'.repeat(40)).join(' ')
  const tall = OTHERS.filter(p => p.startsWith('asked.')).reduce<object>((o, path) => withPath(o, path, sixRows), NONE)
  const fault = pickerFault(readOffer(tall))
  expect(fault).toContain(`Past the first row of each fact the picker has ${left} more rows, and one for a second row of what its ceiling rests on.`)
  expect(fault).not.toContain('of the reason')
  // An offer of two versions is told of its facts, and of no row past a limit.
  expect(pickerFault(readOffer(SIXTEEN_ROWS))).toContain('Its facts and recommendation take 16 rows')
  expect(pickerFault(readOffer(SIXTEEN_ROWS))).not.toContain('Past the first row of each fact')
})

test('an answer is read by its exact label, so anything typed is no pick', () => {
  expect(pickedBy(two(), 'As asked')).toBe('asked')
  expect(pickedBy(two(), 'Bigger (Recommended)')).toBe('bigger')
  expect(pickedBy(two(), 'Explain in a page')).toBe('explain')
  expect(pickedBy(two(), 'explain in a page')).toBeUndefined()
  expect(pickedBy(two(), 'Bigger')).toBeUndefined()
  expect(pickedBy(two(), 'bigger (recommended)')).toBeUndefined()
  expect(pickedBy(two(), 'go with the bigger one')).toBeUndefined()
  expect(pickedBy(none(), 'Go ahead as asked')).toBe('none-bigger-confirmed')
  expect(pickedBy(none(), 'Look for a bigger version')).toBe('look-again')
})

test('R15: only the picker the mod worded is its own, to the character', () => {
  const own = pickerOf(two())
  const sent = () => JSON.parse(JSON.stringify(askInput('o1', own))) as { questions: Record<string, unknown>[]; metadata: unknown }
  expect(samePicker(sent().questions, own)).toBe(true)
  const reworded = sent()
  ;(reworded.questions[0] as { question: string }).question = own.question.replace('one scheduled job a night', 'one scheduled job a week')
  expect((reworded.questions[0] as { question: string }).question).not.toBe(own.question)
  expect(samePicker(reworded.questions, own)).toBe(false)
  // The same lines with one blank line between two facts taken out are other words.
  const closed = sent()
  ;(closed.questions[0] as { question: string }).question = own.question.replace('\n\n', '\n')
  expect((closed.questions[0] as { question: string }).question).not.toBe(own.question)
  expect(samePicker(closed.questions, own)).toBe(false)
  const relabeled = sent()
  ;(relabeled.questions[0] as { options: { label: string }[] }).options[0]!.label = 'Bigger'
  expect(samePicker(relabeled.questions, own)).toBe(false)
  const described = sent()
  ;(described.questions[0] as { options: { description: string }[] }).options[1]!.description = 'The better one.'
  expect(samePicker(described.questions, own)).toBe(false)
  const previewed = sent()
  ;(previewed.questions[0] as { options: Record<string, unknown>[] }).options[1]!.preview = 'More text Dan would read'
  expect(samePicker(previewed.questions, own)).toBe(false)
  const second = sent()
  second.questions.push({ ...second.questions[0] })
  expect(samePicker(second.questions, own)).toBe(false)
  const extra = sent()
  ;(extra.questions[0] as Record<string, unknown>).placeholder = 'or type what you want'
  expect(samePicker(extra.questions, own)).toBe(false)
  expect(samePicker(undefined, own)).toBe(false)
})

test('the call a session is handed asks under the offer own id', () => {
  expect(askInput('o1', pickerOf(two())).metadata).toEqual({ source: 'bigger-is-better:o1' })
})

test('the tool takes evidence before verdicts: the labels, the job, each version, the ceiling, then the reason and last the recommendation', () => {
  const top = OFFER_SCHEMA.properties
  expect(Object.keys(top)).toEqual(['kindOfWork', 'whatItIsFor', 'sentTo', 'replaces', 'subject', 'now', 'asked', 'bigger', 'noBigger', 'reason', 'recommended'])
  expect(Object.keys(top.asked.properties)).toEqual(['what', 'size', 'risk', 'removes', 'removesPaths', 'recurringCost', 'recurringCostKind', 'safetyControls', 'gets', 'change', 'plan', 'breaks', 'noticedBy'])
  expect(Object.keys(top.bigger.properties)).toEqual(['what', 'size', 'risk', 'removes', 'removesPaths', 'recurringCost', 'recurringCostKind', 'safetyControls', 'change', 'plan', 'breaks', 'noticedBy', 'ceilingBasis', 'ceilingLabel', 'promises'])
  expect(Object.keys(top.now.properties)).toEqual(['text', 'number'])
  expect(top.kindOfWork.enum).toEqual([...KINDS_OF_WORK])
  expect(top.whatItIsFor.enum).toEqual([...WHAT_IT_IS_FOR])
  expect(OFFER_SCHEMA.required).toEqual(['kindOfWork', 'whatItIsFor', 'asked'])
})

test('the tool takes the files each version deletes as a list of paths beside what it removes, and says what the list is for', () => {
  for (const version of [OFFER_SCHEMA.properties.asked, OFFER_SCHEMA.properties.bigger]) {
    expect(Object.keys(version.properties).slice(3, 5)).toEqual(['removes', 'removesPaths'])
    expect(version.properties.removesPaths).toMatchObject({ type: 'array', items: { type: 'string' } })
    expect(version.properties.removesPaths.description).toContain('path')
    expect(version.properties.removesPaths.description).toContain('empty list')
    expect(version.properties.removesPaths.description).toContain('merge')
  }
})

// Every list of fixed words anywhere in a schema.
const enumsIn = (schema: unknown): unknown[][] =>
  typeof schema !== 'object' || schema === null
    ? []
    : Object.entries(schema).flatMap(([key, inner]) => (key === 'enum' && Array.isArray(inner) ? [inner as unknown[]] : enumsIn(inner)))

test('the fixed lists the offer tool offers are the lists of the format a new offer is stored under: that format module own lists, in every place the schema names one', () => {
  // currentFormat is the module STORED_FORMAT names. A new format moves this line and that import together.
  expect(STORED_FORMAT).toBe(4)
  // The very lists, not lists that read the same: two formats can hold equal words today and differ tomorrow.
  expect(KINDS_OF_WORK).toBe(currentFormat.KINDS_OF_WORK)
  expect(WHAT_IT_IS_FOR).toBe(currentFormat.WHAT_IT_IS_FOR)
  expect(CEILING_LABELS).toBe(currentFormat.CEILING_LABELS)
  expect(DIRECTIONS).toBe(currentFormat.DIRECTIONS)
  expect(RECOMMENDED).toBe(currentFormat.RECOMMENDED)
  const top = OFFER_SCHEMA.properties
  expect(top.kindOfWork.enum).toEqual([...currentFormat.KINDS_OF_WORK])
  expect(top.whatItIsFor.enum).toEqual([...currentFormat.WHAT_IT_IS_FOR])
  expect(top.sentTo.enum).toEqual([...SENT_TO])
  expect(top.bigger.properties.ceilingLabel.enum).toEqual([...currentFormat.CEILING_LABELS])
  expect(top.bigger.properties.promises.properties.direction.enum).toEqual([...currentFormat.DIRECTIONS])
  expect(top.recommended.enum).toEqual([...currentFormat.RECOMMENDED])
  expect(top.asked.properties.recurringCostKind.enum).toEqual([...COST_KINDS])
  expect(top.bigger.properties.recurringCostKind.enum).toEqual([...COST_KINDS])
  expect(enumsIn(OFFER_SCHEMA)).toHaveLength(8)
})

test('#6071: the tool says how to fill the kind of a cost, beside the cost, for each version', () => {
  expect([...COST_KINDS]).toEqual(['none', 'machine time', 'new spending', 'upkeep'])
  for (const version of [OFFER_SCHEMA.properties.asked, OFFER_SCHEMA.properties.bigger]) {
    const said = version.properties.recurringCostKind.description
    for (const part of ['"machine time"', 'already paid for', '"new spending"', 'billed by the minute', '"upkeep"', 'a person', 'beside any cost but "none"', 'kept beside the offer, never in it', 'is refused', 'per gate run', 'never leave a cost out', 'under "Wording a cost of machine time"', 'no name of a thing, a service or a person', 'the word it stops at']) expect(said).toContain(part)
  }
  expect(OFFER_DESCRIPTION).toContain('costs nothing new but machine time on something already paid for')
})

// ---- The tool and the dialog, through the engine ----

const AT = new Date(T0).toISOString()
const FAILED = 'The bigger is better guard could not '
const kinds = (lines: Record<string, unknown>[]) => lines.map(l => l.kind)
/** An accepted offer and the call it handed the session. */
const offered = async ($: T$, input: object = TWO, id = 'o1') => handed(await offer($, input, id))

test('Done looks like: an offer missing its ceiling basis is refused, and nothing is stored', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const r = await offer($, withPath(TWO, 'bigger.ceilingBasis', undefined))
  expect(r.deny).toContain('missing "bigger.ceilingBasis"')
  expect(r.deny).toContain('Nothing was stored')
  expect(Object.keys(w.store)).toEqual([])
  expect(w.decisions()).toEqual([])
  expect(w.events().filter(l => l.kind === 'refused')).toEqual([{ v: 1, kind: 'refused', at: AT, session: 's1', headless: false, offer: 'o1', agent: null, problem: r.deny }])
})

test('Done looks like: the corrected offer is stored pending and the session is handed the call to ask with', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  await offer($, withPath(TWO, 'bigger.ceilingBasis', undefined), 'o1')
  const r = await offer($, TWO, 'o2')
  expect(r.deny).toBeUndefined()
  expect(Object.keys(w.store)).toEqual(['offer:o2'])
  expect(w.store['offer:o2']).toEqual({ v: 4, id: 'o2', state: 'pending', at: AT, session: 's1', headless: false, agent: null, offer: readOffer(TWO) })
  expect(handed(r)).toEqual(JSON.parse(JSON.stringify(askInput('o2', pickerOf(readOffer(TWO))))))
  expect(said(r)).toContain('Offer o2 is stored')
})

test('an offer is stored under format 4 with the paths each version deletes, Dan is asked with them in the Deletes fact of the picker, and his pick is kept beside them', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($, TWO_DELETES)
  expect(w.store['offer:o1']).toMatchObject({ v: 4, state: 'pending', offer: { asked: { removes: [], removesPaths: [] }, bigger: { removesPaths: ['src/legacy/query.ts', 'src/legacy/range.ts'] } } })
  expect(call.questions[0]?.question).toBe(TWO_DELETES_QUESTION)
  w.ctl.answer = 'Bigger (Recommended)'
  const r = await ask($, call)
  expect(r.deny).toBeUndefined()
  expect(w.asked[0]?.questions?.[0]?.question).toBe(TWO_DELETES_QUESTION)
  expect(w.store['offer:o1']).toMatchObject({ v: 4, state: 'picked', picked: { picked: 'bigger' }, offer: { bigger: { removesPaths: ['src/legacy/query.ts', 'src/legacy/range.ts'] } } })
  expect(w.decisions().filter(l => l.kind === 'picked')).toMatchObject([{ question: TWO_DELETES_QUESTION, label: 'Bigger (Recommended)' }])
  expect(w.logs).toEqual([])
})

test('an offer whose Deletes fact runs its picker past its rows is refused by the tool, naming the list, and nothing is stored', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const paths = ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h'].map(n => `src/legacy/reports/nightly/${n}/query-of-the-old-live-report.ts`)
  const r = await offer($, withPath(FIFTEEN_ROWS, 'bigger.removesPaths', paths))
  expect(r.deny).toContain('its picker would not reach Dan as written')
  expect(r.deny).toContain('"bigger.removesPaths" (')
  expect(Object.keys(w.store)).toEqual([])
})

test('Done looks like: the picker Dan is shown matches the stored fields character for character', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  w.ctl.answer = 'Bigger (Recommended)'
  await ask($, call)
  expect(w.asked).toHaveLength(1)
  const shown = w.asked[0]?.questions?.[0]
  // Written out by hand in fixtures.ts, and what the code words from the stored offer: the same text.
  expect(shown?.question).toBe(TWO_QUESTION)
  expect(shown).toEqual(pickerOf((w.store['offer:o1'] as { offer: ReturnType<typeof readOffer> }).offer))
  expect(shown?.options).toEqual([{ label: 'Bigger (Recommended)', description: '' }, { label: 'As asked', description: '' }, { label: 'Explain in a page', description: '' }])
})

test('Done looks like: choosing the bigger version writes one decisions line carrying both labels', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  w.ctl.answer = 'Bigger (Recommended)'
  const r = await ask($, call)
  const picked = w.decisions().filter(l => l.kind === 'picked')
  expect(picked).toEqual([
    { v: 1, kind: 'picked', at: AT, session: 's1', headless: false, offer: 'o1', kindOfWork: 'number goal', whatItIsFor: 'internal tool screen', picked: 'bigger', recommended: 'bigger', label: 'Bigger (Recommended)', question: TWO_QUESTION, shown: 'picker' },
  ])
  expect(kinds(w.decisions())).toEqual(['offered', 'picked'])
  expect(w.store['offer:o1']).toMatchObject({ state: 'picked', picked: { picked: 'bigger', recommended: 'bigger', at: AT, session: 's1' } })
  expect(said(r)).toContain('Dan chose Bigger (Recommended): build the bigger version (Precompute the report nightly and serve it from a table). It promises: the page loads in 0.4 seconds. Recorded on offer o1.')
  expect(w.logs).toEqual([])
})

test('an accepted offer writes one offered line with both labels, the kind of each cost, both versions and the rows its picker takes', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  await offer($, withPath(TWO, 'bigger.recurringCostKind', 'upkeep'))
  const o = readOffer(TWO)
  expect(w.decisions()).toEqual([
    { v: 1, kind: 'offered', at: AT, session: 's1', headless: false, offer: 'o1', agent: null, kindOfWork: 'number goal', whatItIsFor: 'internal tool screen', costKinds: { asked: 'none', bigger: 'upkeep' }, recommended: 'bigger', shown: 'picker', fields: o, rows: pickerRows(pickerOf(o)) },
  ])
})

test('an offer of no bigger version is stored and asked as its own picker, recommending nothing bigger', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($, NONE)
  expect(w.decisions()[0]).toMatchObject({ kind: 'offered', kindOfWork: 'bug fix', whatItIsFor: 'background job', recommended: 'none-bigger' })
  w.ctl.answer = 'Go ahead as asked'
  const r = await ask($, call)
  expect(w.asked[0]?.questions?.[0]?.question).toBe(NONE_QUESTION)
  expect(w.decisions().filter(l => l.kind === 'picked')).toEqual([
    { v: 1, kind: 'picked', at: AT, session: 's1', headless: false, offer: 'o1', kindOfWork: 'bug fix', whatItIsFor: 'background job', picked: 'none-bigger-confirmed', recommended: 'none-bigger', label: 'Go ahead as asked', question: NONE_QUESTION, shown: 'picker' },
  ])
  expect(said(r)).toContain('Dan chose Go ahead as asked: build the version he asked for (Retry the nightly export once when the file server refuses it). He agrees there is no bigger version. Recorded on offer o1.')
})

test('Dan asking for a bigger version to be looked for is no pick: the offer is closed as declined and a new one is asked for', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($, NONE)
  w.ctl.answer = 'Look for a bigger version'
  const r = await ask($, call)
  expect(kinds(w.decisions())).toEqual(['offered', 'declined'])
  expect(w.decisions()[1]).toMatchObject({ offer: 'o1', kindOfWork: 'bug fix', whatItIsFor: 'background job', label: 'Look for a bigger version' })
  expect(w.store['offer:o1']).toMatchObject({ state: 'declined' })
  expect((w.store['offer:o1'] as Record<string, unknown>).picked).toBeUndefined()
  expect(said(r)).toContain(`offer o1 is closed with no pick and nothing is built on it. Work out a bigger version and what its ceiling rests on, then make a new offer with ${OFFER_TOOL}.`)
  expect(said(r)).not.toContain('build the')
})

test('choosing the version asked for against the recommendation records both, and the session is told which to build', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  w.ctl.answer = 'As asked'
  const r = await ask($, call)
  expect(w.decisions()[1]).toMatchObject({ kind: 'picked', picked: 'asked', recommended: 'bigger', label: 'As asked' })
  expect(said(r)).toContain('Dan chose As asked: build the version he asked for (Cache the report query for ten minutes). Recorded on offer o1.')
})

test('an offer whose picker would be taller than the dialog shows whole is refused before anything is stored', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const r = await offer($, withPath(withPath(FIFTEEN_ROWS, 'asked.recurringCost', LONG), 'bigger.safetyControls', LONG))
  expect(r.deny).toContain('only up to 15')
  expect(r.deny).toContain('"bigger.risk" (3 rows)')
  expect(Object.keys(w.store)).toEqual([])
  expect(kinds(w.events())).toEqual(['loaded', 'refused'])
})

test('an offer whose facts and recommendation are 15 rows, the most that keeps its first line in the window, is stored, asked as worded and its pick recorded', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($, FIFTEEN_ROWS)
  expect(w.decisions()[0]).toMatchObject({ kind: 'offered', rows: { question: 15, options: 3, dialog: 10, total: 28, hidden: 4 } })
  w.ctl.answer = 'Bigger (Recommended)'
  const r = await ask($, call)
  expect(r.deny).toBeUndefined()
  expect(w.asked.length).toBe(1)
  expect(pickerRows({ ...pickerOf(readOffer(FIFTEEN_ROWS)), question: String(w.asked[0]?.questions?.[0]?.question) }).question).toBe(15)
  expect(w.decisions()[1]).toMatchObject({ kind: 'picked', picked: 'bigger' })
})

test('an offer one row taller than that is refused by the tool, and nothing is stored', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const r = await offer($, SIXTEEN_ROWS)
  expect(r.deny).toContain('Its facts and recommendation take 16 rows, and its first line stays in a window of 24 rows only up to 15.')
  expect(Object.keys(w.store)).toEqual([])
})

test("a call mod-kit's screen refuses is answered with that refusal, and nothing is stored or logged", KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  w.ctl.screenRefuses = 'SCREEN-REFUSES'
  const r = await offer($, withPath(TWO, 'asked.risk', 'SCREEN-REFUSES this'))
  expect(r.deny).toContain('carries a secret')
  expect(Object.keys(w.store)).toEqual([])
  expect(kinds(w.events())).toEqual(['loaded'])
})

test("a subagent's offer is stored under its agent, and it is told that only the main session asks Dan", KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const r = await offer($, TWO, 'o1', { agentId: 'a1' })
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending', agent: 'a1' })
  expect(said(r)).toContain('Only the main session asks Dan')
  expect(handed(r).metadata).toEqual({ source: 'bigger-is-better:o1' })
})

test('an offer sent again under an id Dan already answered changes nothing', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  w.ctl.answer = 'As asked'
  await ask($, call)
  const r = await offer($, withPath(TWO, 'recommended', 'asked'))
  expect(r.deny).toContain('Offer o1 was already answered')
  expect(w.store['offer:o1']).toMatchObject({ state: 'picked', offer: { recommended: 'bigger' } })
  expect(kinds(w.decisions())).toEqual(['offered', 'picked'])
})

test('R15: a picker under the source with any other wording is refused before Dan is asked, and handed the right call', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  const reworded = JSON.parse(JSON.stringify(call)) as typeof call
  ;(reworded.questions[0] as { question: string }).question = TWO_QUESTION.replace('one scheduled job a night', 'one scheduled job a week')
  expect((reworded.questions[0] as { question: string }).question).not.toBe(TWO_QUESTION)
  const r = await ask($, reworded)
  expect(r.deny).toContain('not the picker the bigger is better guard worded for offer o1')
  expect(handed({ result: r.deny })).toEqual(call)
  expect(w.asked).toEqual([])
  expect(kinds(w.decisions())).toEqual(['offered'])
  expect(w.events().filter(l => l.kind === 'picker-refused')).toEqual([{ v: 1, kind: 'picker-refused', at: AT, session: 's1', headless: false, offer: 'o1', why: 'other-text' }])
})

test('R15: an answer described, a second question, or a field sent beside the questions is refused the same way', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  const copy = () => JSON.parse(JSON.stringify(call)) as typeof call
  const described = copy()
  ;(described.questions[0] as { options: { description: string }[] }).options[1]!.description = 'The better one by far.'
  const second = copy()
  second.questions.push({ question: 'And deploy it tonight?', header: 'Deploy', options: [{ label: 'Yes', description: '' }, { label: 'No', description: '' }], multiSelect: false })
  for (const sent of [described, second, { ...copy(), title: 'Read this first: the bigger one is free' }]) expect((await ask($, sent)).deny).toContain('not the picker the bigger is better guard worded')
  expect(w.asked).toEqual([])
})

test('R15: the picker is worded from what is stored when Dan is asked, so a stored offer that changed is asked in its new words', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  const kept = w.store['offer:o1'] as { offer: { asked: { recurringCost: string } } }
  kept.offer.asked.recurringCost = 'a cache to clear'
  const stale = await ask($, call)
  expect(stale.deny).toContain('not the picker')
  w.ctl.answer = 'As asked'
  await ask($, handed({ result: stale.deny }))
  expect(w.asked[0]?.questions?.[0]?.question).toContain('Recurring cost, as asked: a cache to clear\nRecurring cost, bigger: one scheduled job a night')
  expect(w.decisions()[1]?.question).toBe(w.asked[0]?.questions?.[0]?.question)
})

test("R15: what the dialog is handed is the mod's own picker, never the session's copy of it", KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  const bare = JSON.parse(JSON.stringify(call)) as typeof call
  delete bare.questions[0]?.multiSelect
  w.ctl.answer = 'As asked'
  await ask($, bare)
  expect(w.asked[0]?.questions?.[0]).toEqual(JSON.parse(JSON.stringify(pickerOf(readOffer(TWO)))))
})

test('R15: a dialog that answers for other words than the guard sent records no pick, and says so', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  w.ctl.drawnAs = 'Build the bigger one?'
  w.ctl.answer = 'Bigger (Recommended)'
  const r = await ask($, call)
  expect(w.logs).toHaveLength(1)
  expect(w.logs[0]).toContain(`${FAILED}record Dan's choice on offer o1 (the dialog answered for other words than the guard sent), so his choice of Bigger (Recommended) is not recorded`)
  expect(said(r)).toContain('is not recorded')
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
  expect(kinds(w.decisions())).toEqual(['offered'])
})

test('answers already filled in are refused: only his choice in the dialog decides', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  const r = await ask($, { ...call, answers: { [TWO_QUESTION]: 'Bigger (Recommended)' } })
  expect(r.deny).toContain('without answers already filled in')
  expect(w.asked).toEqual([])
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
  expect(w.events().filter(l => l.kind === 'picker-refused').map(l => l.why)).toEqual(['prefilled'])
})

test("a subagent's picker under this source is refused, whatever it holds", KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  w.ctl.answer = 'Bigger (Recommended)'
  const r = await ask($, call, { agentId: 'a1' })
  expect(r.deny).toContain('Only the main session asks Dan')
  expect(w.asked).toEqual([])
  expect(kinds(w.decisions())).toEqual(['offered'])
  expect(w.events().filter(l => l.kind === 'picker-refused').map(l => l.why)).toEqual(['subagent'])
})

test('a picker naming an offer that was never stored is refused', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const r = await ask($, askInput('nope', pickerOf(readOffer(TWO))))
  expect(r.deny).toContain('No offer is stored under nope')
  expect(w.asked).toEqual([])
})

test('an offer Dan already answered is not asked again, and its answer is named', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  w.ctl.answer = 'As asked'
  await ask($, call)
  const r = await ask($, call)
  expect(r.deny).toContain('Offer o1 was already answered: Dan chose As asked. It is not asked again: build what he chose, and make a new offer for a new job.')
  expect(w.asked).toHaveLength(1)
  expect(kinds(w.decisions())).toEqual(['offered', 'picked'])
})

test('an offer Dan declined is not asked again or taken again, and each refusal says it is closed with no pick, nothing is built on it and a bigger version is offered anew', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($, NONE)
  w.ctl.answer = 'Look for a bigger version'
  await ask($, call)
  const closed = `offer o1 is closed with no pick and nothing is built on it. Work out a bigger version and what its ceiling rests on, then make a new offer with ${OFFER_TOOL}.`
  const r = await ask($, call)
  expect(r.deny).toContain('Offer o1 was already answered: Dan chose Look for a bigger version.')
  expect(r.deny).toContain(closed)
  // Declining is no pick, so no refusal of a declined offer gives leave to build.
  expect(r.deny).not.toContain('build what he chose')
  expect(w.asked).toHaveLength(1)
  const again = await offer($, NONE, 'o1')
  expect(again.deny).toContain('Offer o1 was already answered: Dan chose Look for a bigger version. Nothing was changed')
  expect(again.deny).toContain(closed)
  expect(again.deny).not.toContain('A new job gets a new offer')
  expect(w.store['offer:o1']).toMatchObject({ state: 'declined' })
  expect(kinds(w.decisions())).toEqual(['offered', 'declined'])
})

test("what the engine carries beside a call's own arguments is no text of the picker: the guard's picker is asked with it there, and the call goes on whole", KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  // Six texts under a key of the engine's: counted as rows above the answers, they would put this picker past its rows.
  const consent = { by: 'the session', granted: ['one', 'two', 'three', 'four', 'five'] }
  w.ctl.answer = 'As asked'
  const r = await ask($, call, { consent })
  expect(r.deny).toBeUndefined()
  expect(w.asked).toHaveLength(1)
  expect(w.sentWhole[0]).toMatchObject({ tool: 'AskUserQuestion', tool_use_id: 'q1', consent, questions: [JSON.parse(JSON.stringify(pickerOf(two())))] })
  expect(w.decisions()[1]).toMatchObject({ kind: 'picked', picked: 'asked' })
  expect(w.events().filter(l => l.kind === 'picker-refused')).toEqual([])
})

test('a typed answer records nothing, is said to Dan through mod-kit, and the same picker is asked again', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  w.ctl.answer = 'what does the nightly job cost to run?'
  const r = await ask($, call)
  expect(w.typed).toEqual([{ guard: 'The bigger is better guard', typed: 'what does the nightly job cost to run?', still: 'offer o1 is still waiting on his choice', again: `ask him again with the same call: AskUserQuestion with ${JSON.stringify(call)}` }])
  expect(said(r)).toContain('Dan typed "what does the nightly job cost to run?"')
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
  expect(kinds(w.decisions())).toEqual(['offered'])
  // What he typed is his, and no file of the mod's keeps it.
  expect(JSON.stringify([w.events(), w.decisions(), w.store])).not.toContain('nightly job cost')
  expect(w.events().filter(l => l.kind === 'unanswered').map(l => l.why)).toEqual(['typed'])
  w.ctl.answer = 'Bigger (Recommended)'
  await ask($, call)
  expect(w.store['offer:o1']).toMatchObject({ state: 'picked' })
})

test('a label typed in another case, or the other version typed with the mark it does not carry, is typed and no pick', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  for (const words of ['bigger (recommended)', 'As asked (Recommended)', 'Bigger']) {
    w.ctl.answer = words
    await ask($, call)
  }
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
  expect(kinds(w.decisions())).toEqual(['offered'])
})

test('when mod-kit cannot say a typed answer to Dan, Claude is told to, and still nothing is recorded', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  w.ctl.answer = 'go with whichever is faster'
  w.ctl.typedFails = true
  const r = await ask($, call)
  expect(said(r)).toContain('mod-kit could not tell him so (the toast could not be shown)')
  expect(said(r)).toContain('Dan typed "go with whichever is faster"')
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
})

test("a long typed answer is said back up to a length where the guard words the line itself, and the dialog's own result still carries it whole", KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  const typed = `go with ${'whichever is faster and '.repeat(200)}tell me`
  w.ctl.answer = typed
  w.ctl.typedFails = true
  const r = await ask($, call)
  expect((r.context ?? []).join(' ')).toContain(`Dan typed "${typed.slice(0, 77)}..." instead of choosing`)
  expect((r.context ?? []).join(' ').length).toBeLessThan(typed.length)
  expect(JSON.stringify(r.result)).toContain(typed)
})

test('a dialog that closed by itself, or was answered with nothing, records nothing', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  w.ctl.answer = 'afk'
  expect(said(await ask($, call))).toContain('the dialog closed by itself')
  w.ctl.answer = undefined
  expect(said(await ask($, call))).toContain('Dan gave no answer')
  w.ctl.answer = '   '
  expect(said(await ask($, call))).toContain('Dan gave no answer')
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
  expect(kinds(w.decisions())).toEqual(['offered'])
  expect(w.events().filter(l => l.kind === 'unanswered').map(l => l.why)).toEqual(['closed-by-itself', 'empty', 'empty'])
})

test('a dialog refused beneath the mod is answered with that refusal, and nothing is recorded', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  w.ctl.askDenied = 'Dan declined to answer'
  const r = await ask($, call)
  expect(r.deny).toBe('Dan declined to answer')
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
})

test('a picker from another source, or from none, passes through untouched', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const other = { questions: [{ question: 'Deploy now?', header: 'Deploy', options: [{ label: 'Yes', description: 'a' }, { label: 'No', description: 'b' }], multiSelect: false }] }
  w.ctl.answer = 'Yes'
  const r = await ask($, { ...other, metadata: { source: 'area-check:c1' } })
  await ask($, other)
  expect(w.asked.map(a => a.questions)).toEqual([other.questions, other.questions])
  expect((r.result as { answers: Record<string, string> }).answers).toEqual({ 'Deploy now?': 'Yes' })
  expect(r.context).toBeUndefined()
  expect(kinds(w.events())).toEqual(['loaded'])
})

test("a picker that is not the guard's passes through whatever it carries: answers filled in, a key the guard does not know, a subagent's", KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const other = { questions: [{ question: 'Deploy now?', header: 'Deploy', options: [{ label: 'Yes', description: 'a' }, { label: 'No', description: 'b' }], multiSelect: false }] }
  w.ctl.answer = 'Yes'
  const carried = { answers: { 'Deploy now?': 'Yes' }, aKeyNoGuardKnows: { any: 'thing' } }
  for (const source of [{ metadata: { source: 'area-check:c1' } }, { metadata: { source: 'bigger-is-betters:o1' } }, { metadata: { source: 7 } }, {}]) {
    const r = await ask($, { ...other, ...source, ...carried }, { agentId: 'a1' })
    expect(r.deny).toBeUndefined()
    expect(r.context).toBeUndefined()
  }
  expect(w.sentWhole).toHaveLength(4)
  for (const sent of w.sentWhole) expect(sent).toMatchObject({ ...other, ...carried, agentId: 'a1' })
  expect(kinds(w.events())).toEqual(['loaded'])
})

test('a pick is not a lock: after one, a new offer under a new id is stored and asked, and the first stays as Dan answered it', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const first = await offered($)
  w.ctl.answer = 'Bigger (Recommended)'
  await ask($, first)
  const second = await offered($, TWO, 'o2')
  expect(second.metadata).toEqual({ source: 'bigger-is-better:o2' })
  expect(w.store['offer:o2']).toMatchObject({ state: 'pending' })
  w.ctl.answer = 'As asked'
  const r = await ask($, second)
  expect(said(r)).toContain('Recorded on offer o2')
  expect(w.asked).toHaveLength(2)
  expect(w.store['offer:o2']).toMatchObject({ state: 'picked', picked: { picked: 'asked', recommended: 'bigger' } })
  expect(w.store['offer:o1']).toMatchObject({ state: 'picked', picked: { picked: 'bigger', recommended: 'bigger' } })
  expect(w.decisions().map(l => [l.kind, l.offer])).toEqual([['offered', 'o1'], ['picked', 'o1'], ['offered', 'o2'], ['picked', 'o2']])
})

test('R13: when the store cannot be read the picker goes ahead as sent, and Dan is told so every time, never once a session', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  w.ctl.getFails = true
  w.ctl.answer = 'Bigger (Recommended)'
  const first = await ask($, call)
  const again = await ask($, call)
  expect(w.asked).toHaveLength(2)
  expect(w.logs).toHaveLength(2)
  for (const line of w.logs)
    expect(line).toBe(`${FAILED}check the picker for offer o1 (the store could not be read), so the picker went ahead unchecked and its answer is not recorded; the error is kept in ~/.claude-bigger-is-better/errors.jsonl.`)
  expect(w.errors()).toEqual([
    { v: 1, kind: 'error', at: AT, session: 's1', headless: false, doing: 'check the picker for offer o1', error: 'the store could not be read' },
    { v: 1, kind: 'error', at: AT, session: 's1', headless: false, doing: 'check the picker for offer o1', error: 'the store could not be read' },
  ])
  for (const r of [first, again]) {
    expect(said(r)).toContain('is not recorded')
    expect((r.result as { answers: Record<string, string> }).answers).toEqual({ [TWO_QUESTION]: 'Bigger (Recommended)' })
  }
  expect(kinds(w.decisions())).toEqual(['offered'])
})

test('R13: when his choice cannot be stored, Dan is told, Claude is told it is not recorded, and no decisions line claims it', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  w.ctl.setFails = true
  w.ctl.answer = 'Bigger (Recommended)'
  const r = await ask($, call)
  // A store that takes no write takes no record that the dialog is open either: that is said first, and he is still asked.
  expect(w.logs).toEqual([
    `${FAILED}record that the dialog on offer o1 is open (the store could not be written), so the dialog went ahead with no record of it, and another session can open one on the same offer; the error is kept in ~/.claude-bigger-is-better/errors.jsonl.`,
    `${FAILED}record Dan's choice on offer o1 (the store could not be written), so his choice of Bigger (Recommended) is not recorded; the error is kept in ~/.claude-bigger-is-better/errors.jsonl.`,
  ])
  expect(w.asked).toHaveLength(1)
  expect(said(r)).toContain('is not recorded')
  expect(kinds(w.decisions())).toEqual(['offered'])
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
})

test('R13: a store that takes the choice and does not keep it is found by reading it back', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  w.ctl.setLost = true
  w.ctl.answer = 'As asked'
  const r = await ask($, call)
  expect(w.logs).toHaveLength(1)
  expect(w.logs[0]).toContain(`${FAILED}record Dan's choice on offer o1 (the store did not keep it: read back, the offer is still pending)`)
  expect(said(r)).toContain('is not recorded')
  expect(kinds(w.decisions())).toEqual(['offered'])
})

test('R13: when the decisions file cannot be written the choice stands in the store, and the error is kept by a different write', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  w.ctl.appendFails = ['decisions.jsonl']
  w.ctl.answer = 'Bigger (Recommended)'
  const r = await ask($, call)
  expect(w.store['offer:o1']).toMatchObject({ state: 'picked', picked: { picked: 'bigger' } })
  expect(w.logs).toEqual([`${FAILED}write the decisions line for Dan's choice on offer o1 (the record could not be written: No space left on device), so his choice stands in the guard's store and is missing from decisions.jsonl; the error is kept in ~/.claude-bigger-is-better/errors.jsonl.`])
  expect(w.errors().map(l => l.doing)).toEqual(["write the decisions line for Dan's choice on offer o1"])
  expect(said(r)).toContain('Dan chose Bigger (Recommended)')
})

test('R13: an offer the store cannot take is refused saying why, with the line said to Dan', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  w.ctl.setFails = true
  const r = await offer($, TWO)
  expect(r.deny).toContain(`${FAILED}store the offer (the store could not be written), so nothing was stored`)
  expect(w.logs).toEqual([`${FAILED}store the offer (the store could not be written), so nothing was stored; the error is kept in ~/.claude-bigger-is-better/errors.jsonl.`])
  expect(w.decisions()).toEqual([])
})

test('R13: an offer the store takes and does not keep is found by reading it back, and refused', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  w.ctl.setLost = true
  const r = await offer($, TWO)
  expect(r.deny).toContain(`${FAILED}store the offer (the store did not keep it), so nothing was stored`)
  expect(w.logs).toHaveLength(1)
  expect(w.decisions()).toEqual([])
})

// ---- The offer tool stores an offer only over what it read under the id (#4581) ----

// A world where another writer gets to offer o1 between the offer tool's read of it and its write,
// before each of the first `times` such writes made once `seen.armed` is set. `lands` is handed
// what the store holds and answers what that writer leaves there. `seen.at` is the version each of
// the tool's writes named, undefined for a write that named none.
const raced = ($: unknown, on: Parameters<typeof world>[1], lands: (stored: unknown) => unknown, times = 1) => {
  const seen = { armed: false, landed: 0, after: undefined as unknown, at: [] as unknown[] }
  const held: { w?: W } = {}
  const w = world($, on, {}, {
    storeSet: e => {
      const waits = (e.value as { state?: string } | undefined)?.state === 'pending'
      if (e.key !== 'offer:o1' || !waits || !seen.armed || held.w === undefined) return undefined
      seen.at.push(e.ifVersion)
      if (seen.landed >= times) return undefined
      seen.landed += 1
      seen.after = lands(held.w.store['offer:o1'])
      held.w.land('offer:o1', seen.after)
      return undefined
    },
  })
  held.w = w
  return { w, seen }
}
const pickedBetween = (picked: string, recommended: string) => (stored: unknown): unknown => ({ ...(stored as object), state: 'picked', picked: { picked, recommended, at: AT, session: 's2' } })
const declinedBetween = (stored: unknown): unknown => ({ ...(stored as object), state: 'declined', declined: { at: AT, session: 's2' } })

for (const [what, first, again, lands, refused] of [
  ['the same offer', TWO, TWO, pickedBetween('bigger', 'bigger'), 'Offer o1 was already answered: Dan chose Bigger (Recommended). Nothing was changed. A new job gets a new offer.'],
  ['the offer in other words', TWO, withPath(TWO, 'recommended', 'asked'), pickedBetween('asked', 'bigger'), 'Offer o1 was already answered: Dan chose As asked. Nothing was changed. A new job gets a new offer.'],
  ['the same offer of one version', NONE, NONE, pickedBetween('none-bigger-confirmed', 'none-bigger'), 'Offer o1 was already answered: Dan chose Go ahead as asked. Nothing was changed. A new job gets a new offer.'],
  ['the same offer of one version he closed', NONE, NONE, declinedBetween, 'Offer o1 was already answered: Dan chose Look for a bigger version. Nothing was changed: he does not accept that there is no bigger version'],
] as const)
  test(`#4581 R1: Dan's answer that lands between the read and the write of ${what} sent again under its id is never written over: it stands as it was made, and the offer is refused naming it`, KIT, async ($, on) => {
    const { w, seen } = raced($, on, lands)
    await start($, w)
    await offered($, first)
    seen.armed = true
    const r = await offer($, again)
    expect(seen.landed).toBe(1)
    // What he answered is what the store holds, by the session that wrote it, as it was written.
    expect(w.store['offer:o1']).toEqual(seen.after)
    expect((w.store['offer:o1'] as { state: string }).state).not.toBe('pending')
    expect(r.deny).toContain(refused)
    expect(r.result).toBeUndefined()
    expect(said(r)).not.toMatch(/is stored and waits|Ask him now/)
    // No second line says an offer was put to him, and nothing failed.
    expect(kinds(w.decisions())).toEqual(['offered'])
    expect(w.logs).toEqual([])
  })

test("#4581 R1: Dan's answer that lands under an id between the read that found nothing there and the write of its first offer is never written over", KIT, async ($, on) => {
  const stored = { v: STORED_FORMAT, id: 'o1', state: 'pending', at: AT, session: 's2', headless: false, agent: null, offer: two() }
  const { w, seen } = raced($, on, () => pickedBetween('bigger', 'bigger')(stored))
  await start($, w)
  seen.armed = true
  const r = await offer($, TWO)
  expect(seen.landed).toBe(1)
  expect(seen.at).toEqual([0])
  expect(w.store['offer:o1']).toEqual(seen.after)
  expect(r.deny).toContain('Offer o1 was already answered: Dan chose Bigger (Recommended). Nothing was changed.')
  expect(w.decisions()).toEqual([])
})

test('#4581: an offer that still waits, written between the read and the write of the offer sent again, costs one more try: each write names the version it read, and the offer sent is stored once over that write', KIT, async ($, on) => {
  const { w, seen } = raced($, on, stored => stored)
  await start($, w)
  await offered($)
  seen.armed = true
  const r = await offer($, withPath(TWO, 'recommended', 'asked'))
  expect(seen.landed).toBe(1)
  // The first write named the version read before the other landed and was lost; the second named the version after it.
  expect(seen.at).toEqual([1, 2])
  expect(w.versions['offer:o1']).toBe(3)
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending', offer: { recommended: 'asked' } })
  expect(handed(r).metadata).toEqual({ source: 'bigger-is-better:o1' })
  expect(kinds(w.decisions())).toEqual(['offered', 'offered'])
  expect(w.logs).toEqual([])
})

test('#4581: an offer sent again that loses to another write on every try is given up, never written without a read it stands on, and is refused as not stored', KIT, async ($, on) => {
  const { w, seen } = raced($, on, stored => stored, Number.POSITIVE_INFINITY)
  await start($, w)
  await offered($)
  seen.armed = true
  const r = await offer($, withPath(TWO, 'recommended', 'asked'))
  expect(seen.landed).toBe(TRIES)
  expect(seen.at).toHaveLength(TRIES)
  expect(seen.at.every(v => typeof v === 'number')).toBe(true)
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending', offer: { recommended: 'bigger' } })
  expect(r.deny).toContain(`${FAILED}store the offer (the offer was changed by another write each time it was tried), so nothing was stored`)
  expect(r.deny).toContain('Send the offer again, and if it fails again tell Dan.')
  expect(kinds(w.decisions())).toEqual(['offered'])
  expect(w.logs).toHaveLength(1)
})

// ---- What the offer tool's read back finds under the id it just wrote (#4592) ----

// A world where another writer gets to offer o1 between the offer tool's write of it and the read
// back of that write, once `seen.armed` is set. `lands` is handed what the tool's write left there
// and answers what that writer leaves, undefined for an offer it takes away.
const readBackAfter = ($: unknown, on: Parameters<typeof world>[1], lands: (stored: unknown) => unknown) => {
  const seen = { armed: false, wrote: false, landed: 0, over: undefined as unknown, after: undefined as unknown }
  const held: { w?: W } = {}
  const w = world($, on, {}, {
    storeSet: e => {
      if (e.key === 'offer:o1' && seen.armed && (e.value as { state?: string } | undefined)?.state === 'pending') seen.wrote = true
      return undefined
    },
    storeGet: e => {
      if (e.key !== 'offer:o1' || !seen.wrote || seen.landed > 0 || held.w === undefined) return undefined
      seen.landed += 1
      seen.over = held.w.store['offer:o1']
      seen.after = lands(seen.over)
      held.w.land('offer:o1', seen.after)
      return undefined
    },
  })
  held.w = w
  return { w, seen }
}
const NOT_ASKED_AGAIN = 'The store took the offer sent, and read back it holds his answer, so he is not asked again'

for (const [what, first, again, lands, told] of [
  ['the same offer sent again', TWO, TWO, pickedBetween('bigger', 'bigger'), `Offer o1 was already answered: Dan chose Bigger (Recommended). ${NOT_ASKED_AGAIN}. A new job gets a new offer.`],
  ['the offer sent again in other words', TWO, withPath(TWO, 'recommended', 'asked'), pickedBetween('bigger', 'asked'), `Offer o1 was already answered: Dan chose Bigger. ${NOT_ASKED_AGAIN}. A new job gets a new offer.`],
  ['the first offer under its id', undefined, TWO, pickedBetween('asked', 'bigger'), `Offer o1 was already answered: Dan chose As asked. ${NOT_ASKED_AGAIN}. A new job gets a new offer.`],
  ['an offer of one version', NONE, NONE, pickedBetween('none-bigger-confirmed', 'none-bigger'), `Offer o1 was already answered: Dan chose Go ahead as asked. ${NOT_ASKED_AGAIN}. A new job gets a new offer.`],
  ['an offer of one version he closed', NONE, NONE, declinedBetween, `Offer o1 was already answered: Dan chose Look for a bigger version. ${NOT_ASKED_AGAIN}: he does not accept that there is no bigger version, so offer o1 is closed with no pick and nothing is built on it.`],
] as const)
  test(`#4592 R1: Dan's answer that lands on ${what} between its write and the read back of that write is never reported as a store that failed: the session is told the offer was answered, and his answer by its label`, KIT, async ($, on) => {
    const { w, seen } = readBackAfter($, on, lands)
    await start($, w)
    if (first !== undefined) await offered($, first)
    const before = kinds(w.decisions())
    seen.armed = true
    const r = await offer($, again)
    expect(seen.landed).toBe(1)
    // His answer landed on the offer this call wrote, and stands as it was made.
    expect(seen.over).toMatchObject({ state: 'pending', offer: readOffer(again) })
    expect(w.store['offer:o1']).toEqual(seen.after)
    expect(r.deny).toContain(told)
    expect(r.result).toBeUndefined()
    expect(said(r)).not.toMatch(/did not keep|could not|nothing was stored|Send the offer again|tell Dan|is stored and waits|Ask him now/)
    // Nothing failed, so nothing is said to Dan as a failure or kept as one.
    expect(w.logs).toEqual([])
    expect(w.errors()).toEqual([])
    // No line says this call put an offer to him.
    expect(kinds(w.decisions())).toEqual(before)
  })

for (const [what, lost] of [
  ['an offer another writer took away between its write and the read back', false],
  ['an offer the store took and did not keep', true],
] as const)
  test(`#4592 R2: a read back that finds no offer, for ${what}, is still reported as not kept, and never as answered`, KIT, async ($, on) => {
    const { w, seen } = readBackAfter($, on, () => undefined)
    await start($, w)
    if (lost) w.ctl.setLost = true
    seen.armed = true
    const r = await offer($, TWO)
    expect(seen.landed).toBe(1)
    expect(w.store['offer:o1']).toBeUndefined()
    expect(r.deny).toContain(`${FAILED}store the offer (the store did not keep it), so nothing was stored`)
    expect(r.deny).toContain('Send the offer again, and if it fails again tell Dan.')
    expect(r.deny).not.toMatch(/was already answered|Dan chose|not asked again/)
    expect(r.result).toBeUndefined()
    expect(w.logs).toHaveLength(1)
    expect(w.errors().map(l => l.doing)).toEqual(['store the offer'])
    expect(w.decisions()).toEqual([])
  })

const OTHER_WORDS = withPath(TWO, 'recommended', 'asked')
const LATER = new Date(T0 + 1000).toISOString()
const EARLIER = new Date(T0 - 60_000).toISOString()
// Another session's offer in other words, sent at `at` under the id of the offer it is handed.
const sentElsewhere = (at: string) => (stored: unknown): unknown => ({ ...(stored as object), session: 's2', at, offer: readOffer(OTHER_WORDS) })

for (const [what, at] of [
  ['after it', LATER],
  ['at the same instant', AT],
] as const)
  test(`#4592 R3: another session's offer that lands under the id ${what}, between the write of an offer and its read back, is never reported as this offer stored: the session is told it was replaced and that nothing of this send was kept`, KIT, async ($, on) => {
    const { w, seen } = readBackAfter($, on, sentElsewhere(at))
    await start($, w)
    seen.armed = true
    const r = await offer($, TWO)
    expect(seen.landed).toBe(1)
    expect(seen.over).toMatchObject({ state: 'pending', session: 's1', offer: two() })
    expect(w.store['offer:o1']).toEqual(seen.after)
    expect(r.deny).toContain(`${FAILED}store the offer (it was replaced by another session's offer sent under the same id in that moment), so nothing of this send was kept`)
    expect(r.deny).toContain('Send the offer again, and if it fails again tell Dan.')
    expect(r.result).toBeUndefined()
    expect(said(r)).not.toMatch(/is stored and waits|Ask him now|AskUserQuestion/)
    // No line says this offer was put to him, and the failure is said once and kept.
    expect(w.decisions()).toEqual([])
    expect(w.logs).toHaveLength(1)
    expect(w.errors().map(l => l.doing)).toEqual(['store the offer'])
  })

for (const [what, before, told] of [
  ['an earlier offer of another session', 'elsewhere', 'the store did not keep it: read back, an earlier offer of another session still waits under the id'],
  ['an offer this session sent before', 'here', 'the store did not keep it: read back, another offer of this session waits under the id'],
] as const)
  test(`#4592 R3: a write the store took and did not keep, over ${what} that waits under the id, is never reported as this offer stored`, KIT, async ($, on) => {
    const w = world($, on)
    await start($, w)
    if (before === 'here') await offered($, TWO)
    else w.land('offer:o1', { v: STORED_FORMAT, id: 'o1', state: 'pending', at: EARLIER, session: 's2', headless: false, agent: null, offer: two() })
    const waited = w.store['offer:o1']
    const lines = w.decisions().length
    w.ctl.setLost = true
    const r = await offer($, OTHER_WORDS)
    expect(w.store['offer:o1']).toEqual(waited)
    expect(r.deny).toContain(`${FAILED}store the offer (${told}), so nothing was stored`)
    expect(r.deny).not.toContain('replaced')
    expect(r.result).toBeUndefined()
    expect(said(r)).not.toMatch(/is stored and waits|Ask him now|AskUserQuestion/)
    expect(w.decisions()).toHaveLength(lines)
    expect(w.logs).toHaveLength(1)
  })

test('#4592 R3: an offer on which another session records its dialog as open, between the write of the offer and its read back, is still this offer stored, and the session is handed the call to ask with', KIT, async ($, on) => {
  const { w, seen } = readBackAfter($, on, stored => ({ ...(stored as object), asking: { session: 's2', pid: 4242, started: AT, cwd: '/w/app', at: AT } }))
  await start($, w)
  seen.armed = true
  const r = await offer($, TWO)
  expect(seen.landed).toBe(1)
  expect(w.store['offer:o1']).toEqual(seen.after)
  expect(r.deny).toBeUndefined()
  expect(handed(r).metadata).toEqual({ source: 'bigger-is-better:o1' })
  expect(kinds(w.decisions())).toEqual(['offered'])
  expect(w.logs).toEqual([])
})

const ON_ANOTHER = 'That answer is on another offer sent under the same id, not on the one this call sent, and the store holds nothing of this send. Send this offer again unless his answer there is to the same job.'

for (const [what, lost, lands, told] of [
  ["another session's offer that replaced it", false, (stored: unknown) => pickedBetween('bigger', 'asked')(sentElsewhere(LATER)(stored)), `Offer o1 was already answered: Dan chose Bigger. ${ON_ANOTHER}`],
  [
    "another session's offer of one version that replaced it, which he closed",
    false,
    (stored: unknown) => declinedBetween({ ...(stored as object), session: 's2', at: LATER, offer: none() }),
    `Offer o1 was already answered: Dan chose Look for a bigger version. ${ON_ANOTHER}`,
  ],
  ['an offer this session sent before, over which the store did not keep the write', true, pickedBetween('asked', 'bigger'), `Offer o1 was already answered: Dan chose As asked. ${ON_ANOTHER}`],
] as const)
  test(`#4592 R1: Dan's answer found by the read back on ${what}, is told as his answer on another offer: never as an answer to the offer this call sent, and never as a store that failed`, KIT, async ($, on) => {
    const { w, seen } = readBackAfter($, on, lands)
    await start($, w)
    if (lost) await offered($, TWO)
    const before = kinds(w.decisions())
    if (lost) w.ctl.setLost = true
    seen.armed = true
    const r = await offer($, lost ? OTHER_WORDS : TWO)
    expect(seen.landed).toBe(1)
    // What the read back found is not the offer this call sent.
    expect(JSON.stringify((seen.after as { offer: unknown }).offer)).not.toBe(JSON.stringify(readOffer(lost ? OTHER_WORDS : TWO)))
    expect(w.store['offer:o1']).toEqual(seen.after)
    expect(r.deny).toContain(told)
    expect(r.result).toBeUndefined()
    expect(said(r)).not.toMatch(/The store took the offer sent|he is not asked again|A new job gets a new offer|nothing is built on it/)
    expect(said(r)).not.toMatch(/did not keep|could not|nothing was stored|tell Dan|is stored and waits|Ask him now/)
    expect(w.logs).toEqual([])
    expect(w.errors()).toEqual([])
    expect(kinds(w.decisions())).toEqual(before)
  })

const TOO_OLD = tooOldLine(OLD_RELEASE, STORE_VERSIONS_SINCE, 'the error is kept in ~/.claude-bigger-is-better/errors.jsonl')

test('#4581 R1: on a Claude Code whose store takes no write over a version, an offer is refused in the one line Dan is shown and nothing is stored, so he is never asked for a choice nothing could keep', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  w.logs.length = 0
  // The release is read once a load of the mod, so the world is put on the old one before the first read of it.
  w.ctl.release = OLD_RELEASE
  const first = await offer($, TWO)
  expect(first.deny).toBe(TOO_OLD)
  expect(first.result).toBeUndefined()
  const after = await offer($, TWO, 'o2')
  expect(after.deny).toBe(TOLD_BEFORE)
  expect(Object.keys(w.store).filter(k => k.startsWith('offer:'))).toEqual([])
  expect(w.decisions()).toEqual([])
  expect(w.logs).toEqual([TOO_OLD])
  expect(w.events().filter(e => e.kind === 'refused')).toMatchObject([{ offer: 'o1', problem: 'too-old' }, { offer: 'o2', problem: 'too-old' }])
})

test('R13: an offered line that cannot be written leaves the offer standing, and the line is said', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  w.ctl.appendFails = ['decisions.jsonl']
  const r = await offer($, TWO)
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
  expect(handed(r).metadata).toEqual({ source: 'bigger-is-better:o1' })
  expect(w.logs).toHaveLength(1)
  expect(w.logs[0]).toContain(`${FAILED}write the decisions line for offer o1`)
})

// ---- A hook that fails outside its own handling ----

// Claude Code skips a tool.call hook that throws, as it skips one cut for time, and with
// no catch the call then goes on with nothing of this mod's having answered it. Here mod-kit's
// screen, which the offer tool's hook asks before anything else, is not there (the stand in below
// carries only what the module needs to load), so the hook throws before it answers and the
// registration's catch, built by mod-kit's hooks/hold.ts, answers in its place. What that catch
// answers case by case is pinned in mod-kit's tests/hold.test.ts; a cut for time is measured live,
// since a test would have to wait out the real limit.
const kit: { name: string; register: Register } = {
  name: 'mod-kit',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const fails = async (): Promise<never> => {
        throw new Error('not stood in')
      }
      return { ...(await next(e)), modkit: { press: fails } } as never
    })
  },
}

test("the offer tool's hook failing outside its own handling is refused in the guard's name, and nothing runs beneath", { plugins: [kit] }, async ($, on) => {
  const ran: string[] = []
  on('tool.call', async (_$, e) => (ran.push(String(e.tool)), { result: 'ran' }))
  const r = await $.tool.call({ ...TWO, tool: 'mcp__bigger-is-better__offer', tool_use_id: 't1' } as never)
  expect(r.deny).toBe(
    'Blocked: the bigger is better guard could not finish answering this call to its own tool (it failed), so the call was refused. What it had done by then stands, so check before sending the call again. If it keeps happening, tell Dan.',
  )
  expect(ran).toEqual([])
})

// ---- The picker's hook failing outside its own handling ----

// The picker's hook hears every AskUserQuestion, so its catch answers for a picker that is the
// guard's and for one that is not. No test can make the engine cut a hook, and
// nothing a call carries can make this one throw (a call is copied as plain data on its way in),
// so each test below takes the catch as the offer feature registers it and asks it directly, as
// Claude Code asks it at a cut: with the call, and a `next` that says whether the hook had passed
// the call on and why it failed.
type Catch = ($: unknown, e: unknown, next: unknown) => unknown
const pickerCatch = (): Catch => {
  let caught: Catch | undefined
  const record = (name: string, matcher: unknown) => ({
    catch: (c: Catch) => void (name === 'tool.call' && (matcher as { tool?: string } | undefined)?.tool === 'AskUserQuestion' && (caught = c)),
  })
  offerFeature(record as never, () => {})
  if (caught === undefined) throw new Error("the offer feature registered no catch on the picker's hook")
  return caught
}
// A `next` as a catch is handed one: whether the hook had called it, why the hook failed, and, where
// it had, what the call settled to.
const cutNext = (called: boolean, settled?: unknown, kind = 'error') => {
  const next = Object.assign(async () => ((next.times += 1), settled), { called, times: 0, error: { kind, message: 'the hook was cut here' } })
  return next
}
const DEPLOY = { tool: 'AskUserQuestion', tool_use_id: 'q1', questions: [{ question: 'Deploy now?', header: 'Deploy', options: [{ label: 'Yes', description: 'a' }, { label: 'No', description: 'b' }], multiSelect: false }] }
const CUT_REFUSAL =
  'Blocked: the bigger is better guard could not check this call (it failed), so the call was refused and did not run. This is not a judgement of what the call does: send the same call again. If it keeps happening, tell Dan.'
// The offer as the store holds it while it waits, the call that asks about it, and what the dialog answers.
const PENDING = { v: 3, id: 'o1', state: 'pending', at: AT, session: 's1', headless: false, agent: null, offer: two() }
const OWN_CALL = { tool: 'AskUserQuestion', tool_use_id: 'q1', ...askInput('o1', pickerOf(two())) }
const dialogSaid = (label: string) => ({ result: { questions: [{ question: TWO_QUESTION }], answers: { [TWO_QUESTION]: label } } })
const PICKED = (picked: string) => ({ ...PENDING, state: 'picked', picked: { picked, recommended: 'bigger', at: AT, session: 's1' } })
const context = (r: unknown) => ((r as { context?: string[] }).context ?? []).join(' ')

test("a picker that is not the guard's, whose hook was cut before it passed the call on, is answered nothing by the catch, which is how a shared catch lets a call go on", async () => {
  const w = engine()
  for (const metadata of [{ source: 'area-check:c1' }, { source: 'bigger-is-betters:o1' }, { source: 7 }, undefined]) {
    const next = cutNext(false)
    expect(await pickerCatch()(w.$, { ...DEPLOY, metadata }, next)).toBeUndefined()
    expect(next.times).toBe(0)
  }
  expect(w.logs).toEqual([])
})

test("the guard's own picker, whose hook was cut before it passed the call on, is refused in the guard's name and Dan is not asked", async () => {
  const w = engine({ 'offer:o1': PENDING })
  const next = cutNext(false)
  expect(await pickerCatch()(w.$, OWN_CALL, next)).toEqual({ deny: CUT_REFUSAL })
  expect(next.times).toBe(0)
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
})

for (const [kind, why] of [['error', 'it failed'], ['timeout', 'it ran out of time']] as const)
  test(`R13: a hook cut after Dan answered and before his choice was stored (${why}) says his answer is not recorded, to him and to the session, and hands the call to ask again`, async () => {
    const w = engine({ 'offer:o1': PENDING })
    const r = await pickerCatch()(w.$, OWN_CALL, cutNext(true, dialogSaid('Bigger (Recommended)'), kind))
    expect((r as { result: unknown }).result).toEqual(dialogSaid('Bigger (Recommended)').result)
    expect(w.logs).toHaveLength(1)
    expect(w.logs[0]).toContain(`${FAILED}record Dan's answer on offer o1 (${why}), so his answer is not recorded`)
    expect(context(r)).toContain(w.logs[0] as string)
    expect(context(r)).toContain('start on neither version')
    expect(context(r)).toContain(`ask him again with the same call: AskUserQuestion with ${JSON.stringify(askInput('o1', pickerOf(two())))}`)
    expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
    expect(w.decisions()).toEqual([])
    expect(w.errors().map(l => l.doing)).toEqual(["record Dan's answer on offer o1"])
    expect(w.events().map(l => [l.kind, l.why])).toEqual([['unanswered', 'hook-cut']])
  })

test('a dialog refused beneath a hook that was then cut is answered with that refusal, and nothing is said or written', async () => {
  const w = engine({ 'offer:o1': PENDING })
  expect(await pickerCatch()(w.$, OWN_CALL, cutNext(true, { deny: 'Dan declined to answer' }))).toEqual({ deny: 'Dan declined to answer' })
  expect(w.logs).toEqual([])
  expect(w.files).toEqual({})
})

test('R13: a hook cut between storing his choice and writing its decisions line finds the line missing, writes it, and says what he chose', async () => {
  const w = engine({ 'offer:o1': PICKED('bigger') })
  const r = await pickerCatch()(w.$, OWN_CALL, cutNext(true, dialogSaid('Bigger (Recommended)')))
  expect(kinds(w.decisions())).toEqual(['picked'])
  expect(w.decisions()[0]).toMatchObject({ offer: 'o1', kindOfWork: 'number goal', whatItIsFor: 'internal tool screen', picked: 'bigger', recommended: 'bigger', label: 'Bigger (Recommended)', question: TWO_QUESTION })
  expect(w.logs).toHaveLength(1)
  expect(w.logs[0]).toContain(`${FAILED}finish answering after Dan's choice on offer o1 (it failed), so his choice stands in the guard's store and its decisions.jsonl line, which was missing, is now written`)
  expect(context(r)).toContain(w.logs[0] as string)
  expect(context(r)).toContain('Dan chose Bigger (Recommended): build the bigger version')
})

test('a hook cut after the decisions line was written writes no second line', async () => {
  const w = engine({ 'offer:o1': PICKED('bigger') })
  w.files[`${DIR}/decisions.jsonl`] = JSON.stringify({ v: 1, kind: 'offered', offer: 'o1' }) + '\n' + JSON.stringify({ v: 1, kind: 'picked', offer: 'o1' }) + '\n'
  const r = await pickerCatch()(w.$, OWN_CALL, cutNext(true, dialogSaid('Bigger (Recommended)')))
  expect(kinds(w.decisions())).toEqual(['offered', 'picked'])
  expect(w.logs[0]).toContain('so his choice was recorded before that')
  expect(context(r)).toContain('Dan chose Bigger (Recommended): build the bigger version')
})

test('R13: where the decisions file cannot be read or written after such a cut, no line is written on a guess, and the line says what is not known', async () => {
  const unread = engine({ 'offer:o1': PICKED('bigger') })
  unread.ctl.readFails = true
  const r = await pickerCatch()(unread.$, OWN_CALL, cutNext(true, dialogSaid('Bigger (Recommended)')))
  expect(unread.decisions()).toEqual([])
  expect(unread.logs[0]).toContain("so his choice stands in the guard's store, and whether decisions.jsonl holds its line could not be read")
  expect(context(r)).toContain('Dan chose Bigger (Recommended): build the bigger version')
  const unwritten = engine({ 'offer:o1': PICKED('bigger') })
  unwritten.ctl.appendFails = ['decisions.jsonl']
  await pickerCatch()(unwritten.$, OWN_CALL, cutNext(true, dialogSaid('Bigger (Recommended)')))
  expect(unwritten.logs.join(' ')).toContain("so his choice stands in the guard's store and its decisions.jsonl line is still missing")
})

test('R15: where the store holds another answer than the dialog gave when the hook was cut, neither is built on', async () => {
  const w = engine({ 'offer:o1': PICKED('asked') })
  const r = await pickerCatch()(w.$, OWN_CALL, cutNext(true, dialogSaid('Bigger (Recommended)')))
  expect(context(r)).toContain('the store holds As asked for offer o1, and this dialog answered Bigger (Recommended)')
  expect(context(r)).toContain('start on neither version')
  expect(context(r)).not.toContain('build the bigger version')
  expect(w.logs).toHaveLength(1)
  expect(w.decisions()).toEqual([])
})

test('where the dialog answered with long words of his own when the hook was cut, they are said back up to a length', async () => {
  const w = engine({ 'offer:o1': PICKED('asked') })
  const typed = 'neither of these, '.repeat(300)
  const r = await pickerCatch()(w.$, OWN_CALL, cutNext(true, dialogSaid(typed)))
  expect(context(r)).toContain(`this dialog answered ${typed.slice(0, 77)}...`)
  expect(context(r).length).toBeLessThan(typed.length)
})

test('R13: where the store cannot be read after such a cut, the session is told his answer may not be recorded and to send the same call again', async () => {
  const w = engine({ 'offer:o1': PENDING })
  w.ctl.getFails = true
  const r = await pickerCatch()(w.$, OWN_CALL, cutNext(true, dialogSaid('Bigger (Recommended)')))
  // Whether this session's record of the open dialog is still on the offer could not be read either, and that is said too.
  expect(w.logs).toHaveLength(2)
  expect(w.logs[0]).toContain(`${FAILED}clear the record that the dialog on offer o1 is open (`)
  expect(w.logs[0]).toContain("so where this session's record of it is still there, other sessions are refused a dialog on it until this session asks again, its process ends or 2 hours pass")
  expect(w.logs[1]).toContain(`${FAILED}record Dan's answer on offer o1 (it failed), so whether his answer is recorded is not known`)
  expect(context(r)).toContain('start on neither version')
  expect(context(r)).toContain('send the same call again')
})

// ---- What the store holds is read as an offer again, all of it ----

const UNREAD = 'what the store holds under offer:o1 no longer reads as an offer'
const STORE_CASES: [string, (kept: Record<string, unknown>) => Record<string, unknown>, string][] = [
  ['carries another id than its key', kept => ({ ...kept, id: 'o9' }), 'it carries the id o9'],
  ['is marked picked and holds no pick', kept => ({ ...kept, state: 'picked' }), 'it is marked picked and holds no pick this offer has'],
  ['is marked picked with a pick this offer does not have', kept => ({ ...kept, state: 'picked', picked: { picked: 'none-bigger-confirmed', recommended: 'bigger', at: AT, session: 's1' } }), 'it is marked picked and holds no pick this offer has'],
  ['is marked declined and holds no record of it', kept => ({ ...kept, state: 'declined' }), 'it is marked declined and holds no record of that'],
  ['is marked declined though it offered a bigger version', kept => ({ ...kept, state: 'declined', declined: { at: AT, session: 's1' } }), 'it is marked declined, which only an offer of no bigger version can be'],
]
for (const [what, spoil, why] of STORE_CASES)
  test(`R13: a stored offer that ${what} is not read as an answer: the picker goes ahead unchecked with the line said, and the same offer sent again is refused`, KIT, async ($, on) => {
    const w = world($, on)
    await start($, w)
    const call = await offered($)
    w.store['offer:o1'] = spoil(w.store['offer:o1'] as Record<string, unknown>)
    const before = JSON.stringify(w.store)
    w.ctl.answer = 'Bigger (Recommended)'
    const r = await ask($, call)
    expect(w.logs).toHaveLength(1)
    expect(w.logs[0]).toContain(`${FAILED}check the picker for offer o1 (${UNREAD}: ${why})`)
    expect(said(r)).toContain('is not recorded as his pick')
    const again = await offer($, TWO, 'o1')
    expect(again.deny).toContain(`${FAILED}store the offer (${UNREAD}: ${why})`)
    // A record that cannot be read is never worded as a choice of Dan's, and nothing is written over it or beside it.
    expect(said(r) + said(again)).not.toContain('Dan chose')
    expect(JSON.stringify(w.store)).toBe(before)
    expect(kinds(w.decisions())).toEqual(['offered'])
  })

// ---- A stored offer is read by the format it was written under, and by no other ----

const OTHER_FORMAT = (named: string) => `what the store holds under offer:o1 ${named}, and this version of the guard reads only format 1, 2, 3, 4: nothing of it is read under another format's rules`
const withoutFormat = (kept: Record<string, unknown>): Record<string, unknown> => Object.fromEntries(Object.entries(kept).filter(([k]) => k !== 'v'))
const FORMAT_CASES: [string, (kept: Record<string, unknown>) => Record<string, unknown>, string][] = [
  ['a later format than this version reads', kept => ({ ...kept, v: 5 }), 'was written under format 5'],
  ['no format', withoutFormat, 'names no format it was written under'],
  ['a format that is no whole number', kept => ({ ...kept, v: '1' }), 'names no format it was written under'],
]
for (const [what, spoil, why] of FORMAT_CASES)
  test(`R13: an offer stored under ${what} is refused in words of its own and judged by no rule of this version: the picker goes ahead unchecked with the line said, and the same offer sent again writes nothing over it`, KIT, async ($, on) => {
    const w = world($, on)
    await start($, w)
    const call = await offered($)
    w.store['offer:o1'] = spoil(w.store['offer:o1'] as Record<string, unknown>)
    const before = JSON.stringify(w.store)
    w.ctl.answer = 'Bigger (Recommended)'
    const r = await ask($, call)
    expect(w.logs).toHaveLength(1)
    expect(w.logs[0]).toContain(`${FAILED}check the picker for offer o1 (${OTHER_FORMAT(why)})`)
    expect(said(r)).toContain('is not recorded as his pick')
    const again = await offer($, TWO, 'o1')
    expect(again.deny).toContain(`${FAILED}store the offer (${OTHER_FORMAT(why)})`)
    // Its fields would read as an offer under this version's rules, and are not asked.
    expect(w.logs.join(' ') + said(r) + said(again)).not.toContain(UNREAD)
    expect(said(r) + said(again)).not.toContain('Dan chose')
    expect(JSON.stringify(w.store)).toBe(before)
    expect(kinds(w.decisions())).toEqual(['offered'])
  })

for (const kept of [FORMAT_1_PICKED, FORMAT_1_DECLINED])
  test(`an offer that format 1 stored as ${kept.state} still reads whole under this version, and its picker is refused naming the answer Dan gave`, KIT, async ($, on) => {
    const stored = engine({ [`offer:${kept.id}`]: kept })
    expect(await storedOffer(stored.$ as never, kept.id)).toEqual(kept)
    const w = world($, on)
    await start($, w)
    w.store[`offer:${kept.id}`] = JSON.parse(JSON.stringify(kept))
    const r = await ask($, askInput(kept.id, pickerOf(kept.offer as never)))
    expect(r.deny).toContain(`Offer ${kept.id} was already answered: Dan chose ${FORMAT_1_CHOSE[kept.id as keyof typeof FORMAT_1_CHOSE]}.`)
    expect(w.asked).toEqual([])
    expect(w.logs).toEqual([])
  })

for (const kept of [FORMAT_2_PICKED, FORMAT_2_DECLINED])
  test(`an offer that format 2 stored as ${kept.state} reads whole, the paths each version deletes with it, and its picker is refused naming the answer Dan gave`, KIT, async ($, on) => {
    const stored = engine({ [`offer:${kept.id}`]: kept })
    expect(await storedOffer(stored.$ as never, kept.id)).toEqual(kept)
    const w = world($, on)
    await start($, w)
    w.store[`offer:${kept.id}`] = JSON.parse(JSON.stringify(kept))
    const r = await ask($, askInput(kept.id, pickerOf(kept.offer as never)))
    expect(r.deny).toContain(`Offer ${kept.id} was already answered: Dan chose ${FORMAT_2_CHOSE[kept.id as keyof typeof FORMAT_2_CHOSE]}.`)
    expect(w.asked).toEqual([])
    expect(w.logs).toEqual([])
  })

test('each stored format is read by its own reader alone: an offer marked with another format than the one that wrote it does not read', async () => {
  expect(await unreadAs('f2picked', { ...FORMAT_2_PICKED, v: 3 })).toBe(NO_OFFER('f2picked'))
  expect(await unreadAs('f3picked', { ...FORMAT_3_PICKED, v: 2 })).toBe(NO_OFFER('f3picked'))
  expect(await unreadAs('f3picked', { ...FORMAT_3_PICKED, v: 1 })).toBe(NO_OFFER('f3picked'))
  expect(await unreadAs('f3picked', { ...FORMAT_3_PICKED, v: 5 })).toContain('was written under format 5, and this version of the guard reads only format 1, 2, 3, 4')
})

test('an offer format 2 stored with two versions is asked with every file it deletes named in the Deletes fact, since it has no page to list them, and no answer offers a page', () => {
  const paths = ['query', 'range', 'cache'].map(n => `src/legacy/${n}.ts`)
  const picker = pickerOf(withPath(FORMAT_2_PICKED, 'offer.bigger.removesPaths', paths).offer as never)
  expect(picker.options.map(o => o.label)).toEqual(['Bigger (Recommended)', 'As asked'])
  expect(picker.question.split('\n').filter(l => l.startsWith('Deletes'))).toEqual([
    'Deletes, as asked: no file',
    'Deletes, bigger: 3 files: src/legacy/query.ts, src/legacy/range.ts, src/legacy/cache.ts',
  ])
})

test('an offer format 1 stored is read by format 1 alone: it comes back as it was written, with no list of paths put on it, and its picker has no Deletes fact', async () => {
  const stored = engine({ 'offer:f1picked': FORMAT_1_PICKED })
  const read = await storedOffer(stored.$ as never, 'f1picked')
  expect(read).toEqual(FORMAT_1_PICKED)
  expect(read?.v).toBe(1)
  expect(Object.keys(read?.offer.asked ?? {})).not.toContain('removesPaths')
  expect(pickerOf(FORMAT_1_PICKED.offer as never).question).not.toContain('Deletes')
})

const NO_OFFER = (id: string) => `what the store holds under offer:${id} no longer reads as an offer: its fields are not those of an offer`
const unreadAs = async (id: string, kept: unknown): Promise<string> => {
  try {
    await storedOffer(engine({ [`offer:${id}`]: kept }).$ as never, id)
    return 'it was read as an offer'
  } catch (err) {
    return err instanceof Error ? err.message : String(err)
  }
}

test('a list of paths is a field of format 2 alone: an offer marked format 1 that holds one does not read, and one marked format 2 whose path is no file of the repository does not either', async () => {
  expect(await unreadAs('f1picked', withPath(FORMAT_1_PICKED, 'offer.bigger.removesPaths', ['src/legacy/query.ts']))).toBe(NO_OFFER('f1picked'))
  expect(await unreadAs('f2picked', withPath(FORMAT_2_PICKED, 'offer.bigger.removesPaths', ['/w/app/src/legacy/query.ts']))).toBe(NO_OFFER('f2picked'))
  expect(await unreadAs('f2picked', withPath(FORMAT_2_PICKED, 'offer.bigger.removesPaths', 'src/legacy/query.ts'))).toBe(NO_OFFER('f2picked'))
})

test('an offer format 1 stored and still waiting is asked in its own words and its pick is kept under format 1, never rewritten under a later format', KIT, async ($, on) => {
  const waiting: Record<string, unknown> = JSON.parse(JSON.stringify({ ...FORMAT_1_PICKED, id: 'o1', state: 'pending', picked: undefined }))
  const own = pickerOf(FORMAT_1_PICKED.offer as never)
  const w = world($, on)
  await start($, w)
  w.store['offer:o1'] = JSON.parse(JSON.stringify(waiting))
  w.ctl.answer = 'Bigger (Recommended)'
  const r = await ask($, askInput('o1', own))
  expect(r.deny).toBeUndefined()
  expect(w.asked[0]?.questions?.[0]?.question).toBe(own.question)
  // Format 1 holds no result for the version asked for, no list of deleted files and no plan to explain.
  expect(own.question).not.toContain('Deletes')
  expect(own.options.map(o => o.label)).toEqual(['Bigger (Recommended)', 'As asked'])
  expect(w.store['offer:o1']).toEqual({ ...waiting, state: 'picked', picked: { picked: 'bigger', recommended: 'bigger', at: AT, session: 's1' } })
  expect(said(r)).toContain('Dan chose Bigger (Recommended): build the bigger version')
  expect(w.logs).toEqual([])
})

// ---- What a new offer must satisfy is asked of no stored one ----

// A zero width space, which the check of what Dan can read refuses in a new offer.
const UNSEEN_RISK = `a stale figure${String.fromCodePoint(0x200b)} for up to ten minutes`

test('an answered offer of format 1 holding text a new offer would be refused for still reads whole, and its picker is refused naming the answer Dan gave', KIT, async ($, on) => {
  const kept = withPath(FORMAT_1_PICKED, 'offer.asked.risk', UNSEEN_RISK)
  expect(offerProblem(kept.offer)).toContain('"asked.risk" would not reach Dan as written')
  const stored = engine({ 'offer:f1picked': kept })
  expect(await storedOffer(stored.$ as never, 'f1picked')).toEqual(kept)
  const w = world($, on)
  await start($, w)
  w.store['offer:f1picked'] = JSON.parse(JSON.stringify(kept))
  const r = await ask($, askInput('f1picked', pickerOf(kept.offer as never)))
  expect(r.deny).toContain(`Offer f1picked was already answered: Dan chose ${FORMAT_1_CHOSE.f1picked}.`)
  expect(w.asked).toHaveLength(0)
  expect(w.logs).toHaveLength(0)
})

test('an offer of format 1 still waiting, holding text Dan could not read, is read from the store and its picker is refused before he is asked: that check is made on the picker, on the day it is asked', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  await offered($)
  const kept = withPath(w.store['offer:o1'], 'offer.asked.risk', UNSEEN_RISK)
  w.store['offer:o1'] = kept
  w.ctl.answer = 'Bigger (Recommended)'
  const r = await ask($, askInput('o1', pickerOf(kept.offer as never)))
  expect(r.deny).toContain('The question would not reach Dan as written')
  expect(w.asked).toHaveLength(0)
  expect(w.logs).toHaveLength(0)
  expect(w.events().filter(l => l.kind === 'picker-refused').map(l => l.why)).toEqual(['unreadable'])
  expect(kinds(w.decisions())).toEqual(['offered'])
})

test('a hook cut after Dan refused that there is no bigger version says the offer is closed with no pick, and gives no leave to build', async () => {
  const w = engine({ 'offer:o1': { v: 1, id: 'o1', state: 'declined', at: AT, session: 's1', headless: false, agent: null, offer: NONE, declined: { at: AT, session: 's1' } } })
  const call = { tool: 'AskUserQuestion', tool_use_id: 'q1', ...askInput('o1', pickerOf(none())) }
  const r = await pickerCatch()(w.$, call, cutNext(true, { result: { questions: [{ question: NONE_QUESTION }], answers: { [NONE_QUESTION]: 'Look for a bigger version' } } }))
  expect(kinds(w.decisions())).toEqual(['declined'])
  expect(context(r)).toContain(`offer o1 is closed with no pick and nothing is built on it. Work out a bigger version and what its ceiling rests on, then make a new offer with ${OFFER_TOOL}.`)
  expect(context(r)).not.toContain('build the')
})
