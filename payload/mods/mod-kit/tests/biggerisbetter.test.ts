import { expect } from 'claude-code/testing'
import { test } from './hang-ceiling.ts'
import { AT_CEILING_LINE, BIGGER_IS_BETTER_SOURCE, CEILING_LINE, REASON_LINE, biggerOffer, biggerSpareRows } from '../hooks/biggerisbetter.ts'
import { MAX_SPARE_ROWS, QUESTION_COLUMNS, rowsAt } from '../hooks/shown.ts'

// The bigger is better guard asks its picker under its own metadata source, and picker manners
// writes such a picker onto an issue only in the session's repository. One place reads the
// source, so the guard and the recorder cannot come to disagree about which picker is the guard's.

test("the guard's picker is told by its source, which carries the offer's id after a colon", () => {
  expect(BIGGER_IS_BETTER_SOURCE).toBe('bigger-is-better')
  expect(biggerOffer('bigger-is-better:o1')).toBe('o1')
  expect(biggerOffer('bigger-is-better:a:b')).toBe('a:b')
  // A source that names no offer is still asked under the guard's source, which refuses it.
  expect(biggerOffer('bigger-is-better:')).toBe('')
})

test("a picker under any other source, or under none, is not the guard's", () => {
  expect(biggerOffer('bigger-is-better')).toBeUndefined()
  expect(biggerOffer('xbigger-is-better:o1')).toBeUndefined()
  expect(biggerOffer('Bigger-Is-Better:o1')).toBeUndefined()
  expect(biggerOffer('design-round-guard:toolu_1')).toBeUndefined()
  expect(biggerOffer('next-issue')).toBeUndefined()
  expect(biggerOffer(undefined)).toBeUndefined()
  expect(biggerOffer(7)).toBeUndefined()
  expect(biggerOffer({ source: 'bigger-is-better:o1' })).toBeUndefined()
})

// The guard's picker may be taller than any other by the second row of two of its lines: the one
// the ceiling rests on and the one giving the reason. Those rows are counted here, from the lines
// as the guard begins them, and handed to the one check of a picker's text (askFault's `spare`).
const SRC = 'bigger-is-better:o1'
const fill = (start: string, columns: number) => `${start}${'x'.repeat(columns - start.length)}`
const ONE = QUESTION_COLUMNS
const TWO = QUESTION_COLUMNS + 1
const picker = (basis: string, reason: string, others: string[] = []) => ['Which version of this job (bug fix, background job)?', 'As asked: Retry once.', ...others, basis, '  Promises: fewer missed exports', reason].join('\n')

test('the spare rows are one for a ceiling basis line that runs past a row and one for a reason line that does', () => {
  expect(rowsAt(fill(`${CEILING_LINE}measured: `, ONE))).toBe(1)
  expect(rowsAt(fill(`${CEILING_LINE}measured: `, TWO))).toBe(2)
  expect(biggerSpareRows(SRC, picker(fill(`${CEILING_LINE}measured: `, ONE), fill(`${REASON_LINE}Bigger. `, ONE)))).toBe(0)
  expect(biggerSpareRows(SRC, picker(fill(`${CEILING_LINE}measured: `, TWO), fill(`${REASON_LINE}Bigger. `, ONE)))).toBe(1)
  expect(biggerSpareRows(SRC, picker(fill(`${CEILING_LINE}estimated: `, ONE), fill(`${REASON_LINE}As asked. `, TWO)))).toBe(1)
  expect(biggerSpareRows(SRC, picker(fill(`${CEILING_LINE}estimated: `, TWO), fill(`${REASON_LINE}As asked. `, TWO)))).toBe(2)
  // An offer of no bigger version names what its ceiling rests on in a line of its own.
  expect(biggerSpareRows(SRC, ['No bigger version (bug fix, background job). Go ahead?', 'As asked: Retry once.', fill(AT_CEILING_LINE, TWO)].join('\n'))).toBe(1)
})

test('a line past its second row earns one spare row and no more, and the two lines together never more than two', () => {
  expect(biggerSpareRows(SRC, picker(fill(`${CEILING_LINE}measured: `, ONE * 3 + 1), fill(`${REASON_LINE}Bigger. `, ONE * 4)))).toBe(MAX_SPARE_ROWS)
  expect(biggerSpareRows(SRC, picker(fill(`${CEILING_LINE}measured: `, ONE * 5), fill(`${REASON_LINE}Bigger. `, ONE)))).toBe(1)
})

test('no other line earns a spare row however long it runs, and a second line begun the same way earns none', () => {
  const long = (start: string) => fill(start, ONE * 2)
  const others = [long('  Risk: '), long('  Removes: '), long('  Safety controls: '), long('Bigger: '), long('  Promises: ')]
  expect(biggerSpareRows(SRC, picker(fill(`${CEILING_LINE}measured: `, ONE), fill(`${REASON_LINE}Bigger. `, ONE), others))).toBe(0)
  // Only the first line of each kind counts, so lines repeated to look like them add nothing.
  const repeats = [long(`${CEILING_LINE}measured: `), long(`${REASON_LINE}Bigger. `), long(AT_CEILING_LINE)]
  expect(biggerSpareRows(SRC, picker(fill(`${CEILING_LINE}measured: `, TWO), fill(`${REASON_LINE}Bigger. `, TWO), repeats))).toBe(MAX_SPARE_ROWS)
  expect(biggerSpareRows(SRC, picker(fill(`${CEILING_LINE}measured: `, ONE), fill(`${REASON_LINE}Bigger. `, ONE), [repeats[1] as string]))).toBe(1)
  // The words inside a line do not make it one of the two: only how it begins.
  expect(biggerSpareRows(SRC, picker('  Risk: Ceiling, measured: nothing', fill(`  Risk: ${REASON_LINE}`, TWO)))).toBe(0)
})

test("a picker that is not the guard's gets no spare row, whatever its lines say", () => {
  const tall = picker(fill(`${CEILING_LINE}measured: `, TWO), fill(`${REASON_LINE}Bigger. `, TWO))
  expect(biggerSpareRows(SRC, tall)).toBe(2)
  for (const source of [undefined, 'bigger-is-better', 'next-issue', 'design-round-guard:toolu_1', 7, 'xbigger-is-better:o1']) expect(biggerSpareRows(source, tall)).toBe(0)
})
