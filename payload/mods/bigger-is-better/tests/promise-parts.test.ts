import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { PARTS_MAX, PARTS_SCHEMA, PART_TEXT_MAX, partsFaults, readParts, uncovered, verdictFrom } from '../hooks/promise-parts.ts'

// How a result is judged against its promise with no question to Dan. Invented throughout: a
// report page and a nightly check in a made up shop repository. The promises take the shapes
// stored results had: one clause, two joined by a semicolon, a quoted phrase, a possessive, a name
// with an underscore, and three clauses joined by commas and "and".

const WORDED = { text: 'the report opens without a visible wait' }
const NUMBERED = { text: 'No alert names a rule the check never ran', number: 0, unit: 'misnamed alerts', direction: 'lower' } as const
const HIGHER = { text: 'the export writes 100 rows a second', number: 100, unit: 'rows a second', direction: 'higher' } as const
const met = (quote: string, evidence = 'a test named for it passes, seen to fail first') => ({ quote, mark: 'met', evidence })
const short = (quote: string, evidence = 'one load of ten drew the spinner') => ({ quote, mark: 'short', evidence })
const NO_NUMBER = '"number" is left out, and the promise has one (target 0 misnamed alerts, lower is better): send the number you measured or estimated, in that unit'
const NO_PARTS_HERE = '"parts" is for a promise in words alone, and this one is judged by its number: leave "parts" out'

test('a promise with a number is judged by the number sent, in the direction the promise names', () => {
  expect(verdictFrom(NUMBERED, 0, undefined)).toEqual({ verdict: 'met' })
  expect(verdictFrom(NUMBERED, 2, undefined)).toEqual({ verdict: 'short' })
  expect(verdictFrom(HIGHER, 110, undefined)).toEqual({ verdict: 'met' })
  expect(verdictFrom(HIGHER, 100, undefined)).toEqual({ verdict: 'met' })
  expect(verdictFrom(HIGHER, 40, undefined)).toEqual({ verdict: 'short' })
})

test('a promise with a number and a result with none is refused, naming the target and its unit, and so is one that sends parts in place of the number', () => {
  expect(verdictFrom(NUMBERED, undefined, undefined)).toEqual({ why: 'no-number', faults: [NO_NUMBER] })
  expect(verdictFrom(NUMBERED, undefined, [met('No alert names a rule the check never ran')])).toEqual({ why: 'no-number', faults: [NO_NUMBER, NO_PARTS_HERE] })
  expect(verdictFrom(NUMBERED, 0, [met('No alert names a rule the check never ran')])).toEqual({ why: 'parts', faults: [NO_PARTS_HERE] })
})

test('a promise in words whose every part is marked met is met, and one with a part marked short is short', () => {
  const whole = [met('the report opens'), met('without a visible wait')]
  expect(verdictFrom(WORDED, undefined, whole)).toEqual({ verdict: 'met', parts: whole })
  const partly = [met('the report opens'), short('without a visible wait')]
  expect(verdictFrom(WORDED, undefined, partly)).toEqual({ verdict: 'short', parts: partly })
  // One part that quotes the whole promise is a split too.
  expect(verdictFrom(WORDED, undefined, [met('The report opens without a visible wait.')])).toMatchObject({ verdict: 'met' })
  // A number sent beside a promise in words is what was measured, and judges nothing.
  expect(verdictFrom(WORDED, 3, partly)).toMatchObject({ verdict: 'short' })
})

test('a promise in words sent with no parts is refused, naming the promise and every word no part quotes', () => {
  expect(verdictFrom(WORDED, undefined, undefined)).toEqual({
    why: 'parts',
    faults: [
      'the promise is in words alone ("the report opens without a visible wait"), so the guard judges it from "parts": split it into parts, each quoting words of the promise, marked met or short, with its evidence. No part quotes: "report", "opens", "without", "visible", "wait"',
    ],
  })
})

test('parts that leave words of the promise out are refused, naming those words as the promise writes them', () => {
  expect(verdictFrom(WORDED, undefined, [met('the report opens')])).toEqual({
    why: 'parts',
    faults: ['"parts" leaves words of the promise out: "without", "visible", "wait". Quote them in a part, and mark that part met or short. The promise: "the report opens without a visible wait"'],
  })
  // A word that turns the promise round is a word like any other.
  const no = { text: "No nightly check here reads a shop's prices." }
  expect(verdictFrom(no, undefined, [met("nightly check here reads a shop's prices")])).toMatchObject({ faults: [expect.stringContaining('"parts" leaves words of the promise out: "No".')] })
  expect(verdictFrom(no, undefined, [met('No nightly check here reads a shop’s prices')])).toMatchObject({ verdict: 'met' })
})

test('a quote that is not words of the promise in the order it wrote them is refused, naming the part', () => {
  expect(verdictFrom(WORDED, undefined, [met('the report opens'), met('with no wait at all')])).toEqual({
    why: 'parts',
    faults: ['"quote" of part 2 is not words of the promise as it wrote them: "with no wait at all". The promise: "the report opens without a visible wait"'],
  })
  expect(verdictFrom(WORDED, undefined, [met('opens the report'), met('without a visible wait')])).toMatchObject({ faults: [expect.stringContaining('"quote" of part 1 is not words of the promise')] })
  // A quote of nothing but the words that may be left out names no part of the promise.
  expect(verdictFrom(WORDED, undefined, [met('the report opens without a visible wait'), met('the')])).toMatchObject({ faults: ['"quote" of part 2 holds only words a part may leave out, so it names no part of the promise: "the"'] })
  expect(verdictFrom(WORDED, undefined, [met('the report opens without a visible wait'), met('?!')])).toMatchObject({ faults: ['"quote" of part 2 holds only words a part may leave out, so it names no part of the promise: "?!"'] })
})

test('the words between two parts may be left out: a, an, the, and, or, but, and nothing else', () => {
  const three = { text: 'The check and the report agree on every field, queue filters included, and each alert names its rule' }
  expect(uncovered(three.text, ['The check and the report agree on every field', 'queue filters included', 'each alert names its rule'])).toEqual([])
  expect(verdictFrom(three, undefined, [met('check and the report agree on every field'), met('queue filters included'), met('each alert names its rule')])).toMatchObject({ verdict: 'met' })
  expect(uncovered(three.text, ['The check and the report agree on every field', 'each alert names its rule'])).toEqual(['queue', 'filters', 'included'])
  expect(uncovered('the page loads fast, then it stays fast', ['the page loads fast', 'it stays fast'])).toEqual(['then'])
  expect(uncovered('a or b but not c', ['b', 'c'])).toEqual(['not'])
})

test('a word is covered where a quote stands in the promise, so a clause made of words quoted elsewhere is still its own', () => {
  expect(uncovered('the page beats the report and the report beats the page', ['the page beats the report'])).toEqual(['report', 'beats', 'page'])
  expect(uncovered('IMG_0042 covers the whole shelf; every joined label is named in its list.', ['IMG_0042 covers the whole shelf', 'every joined label is named in its list'])).toEqual([])
  expect(uncovered('No failed check shows the bare "Try again later" line.', ['No failed check shows the bare', 'line'])).toEqual(['Try', 'again', 'later'])
  expect(uncovered('No failed check shows the bare "Try again later" line.', ['no failed check shows the bare try again later line'])).toEqual([])
})

test('a promise in words that holds no word to quote cannot be split, so it is left to Dan: not judged, and parts sent for it are refused', () => {
  expect(verdictFrom({ text: '?!' }, undefined, undefined)).toEqual({ verdict: 'unjudged' })
  expect(verdictFrom({ text: '?!' }, undefined, [met('?!')])).toEqual({ why: 'parts', faults: ['the promise holds no word a part could quote, so leave "parts" out: Dan is asked whether it was met'] })
})

test('what the tool takes as parts: a list of one to twelve, each a quote, a mark and its evidence, and every fault is named', () => {
  expect(Object.keys(PARTS_SCHEMA.items.properties)).toEqual(['quote', 'mark', 'evidence'])
  expect(PARTS_SCHEMA.items.properties.mark.enum).toEqual(['met', 'short'])
  expect(PARTS_SCHEMA.items.required).toEqual(['quote', 'mark', 'evidence'])
  expect(PARTS_MAX).toBe(12)
  expect(partsFaults([met('the report opens'), short('without a visible wait')])).toEqual([])
  for (const [parts, fault] of [
    ['the report opens', '"parts" must be a list of 1 to 12 parts'],
    [[], '"parts" must be a list of 1 to 12 parts'],
    [Array(13).fill(met('the report opens')), '"parts" must be a list of 1 to 12 parts'],
    [['the report opens'], 'part 1 of "parts" must hold "quote", "mark" and "evidence"'],
    [[{ ...met('the report opens'), verdict: 'met' }], 'part 1 of "parts" has no place for "verdict"'],
    [[met('the report opens'), { ...met('without a visible wait'), quote: ' ' }], '"quote" of part 2 must quote words of the promise'],
    [[{ ...met('the report opens'), mark: 'yes' }], '"mark" of part 1 must be one of: met, short'],
    [[{ ...met('the report opens'), evidence: '' }], '"evidence" of part 1 must say what was measured or read, and where'],
    [[{ ...met('the report opens'), evidence: 7 }], '"evidence" of part 1 must say what was measured or read, and where'],
    [[met('the report opens', 'x'.repeat(PART_TEXT_MAX + 1))], `"evidence" of part 1 is longer than ${PART_TEXT_MAX} characters`],
    [[met('x'.repeat(PART_TEXT_MAX + 1))], `"quote" of part 1 is longer than ${PART_TEXT_MAX} characters`],
    [[met('the report opens', 'seen​hidden')], '"evidence" of part 1 would not reach Dan as written: '],
  ] as const)
    expect(partsFaults(parts).join('; ')).toContain(fault)
})

test('stored parts read back whole, and anything else reads as none', () => {
  const parts = [met('the report opens'), short('without a visible wait')]
  expect(readParts(parts)).toEqual(parts)
  expect(readParts(JSON.parse(JSON.stringify(parts)))).toEqual(parts)
  for (const not of [undefined, [], 'parts', [{ quote: 'the report opens', mark: 'met' }], [{ ...met('the report opens'), mark: 'fine' }], [{ ...met('the report opens'), evidence: ' ' }]]) expect(readParts(not)).toBeUndefined()
})
