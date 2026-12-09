// How a result is judged against the promise its offer made, with no question to Dan.
//
// A promise with a number is judged by the number the result carries, and a result that leaves the
// number out is refused. A promise in words alone is judged from parts: the session that records
// the result quotes words of the promise for each part, marks the part met or short, and says what
// that rests on. Every part met is met, and any part short is short.
//
// What the guard checks of the parts is only what it can read: each quote is words of the promise
// in the order the promise wrote them, the quotes together leave no word of the promise out, and
// each part says its evidence. It never checks that the evidence is true, so a verdict from parts
// is the session's own account, and the line Dan is shown says so.
//
// "Leave no word out" is counted by place: a word of the promise is covered where a quote stands
// over it, so a clause that repeats words quoted elsewhere is still its own. The only words a
// split may drop are the ones in BETWEEN, which join two parts and claim nothing. Every other word
// counts, "no" and "never" included: dropping one of those turns the promise round.
//
// A caller can rely on: nothing here throwing; verdictFrom naming every fault it finds, with the
// words no part quotes written as the promise writes them; and a promise in words that holds no
// word a part could quote coming back not judged, so that one result still reaches Dan's question
// and is never refused for good.

import { shownFault } from './mod-kit/shown.ts'

export const PART_MARKS = ['met', 'short'] as const
/** One part of a promise in words: the words of the promise it quotes, whether they were met, and what that rests on. */
export type PromisePart = { quote: string; mark: (typeof PART_MARKS)[number]; evidence: string }
/** The promise as an offer holds it. */
export type Promised = { text: string; number?: number; unit?: string; direction?: 'higher' | 'lower' }

export const PARTS_MAX = 12
export const PART_TEXT_MAX = 500
const WORDS_SAID = 12
const SAID_MAX = 300

/** The words a split may drop where they stand between two parts. */
export const BETWEEN: readonly string[] = ['a', 'an', 'the', 'and', 'or', 'but']

export const PARTS_SCHEMA = {
  type: 'array',
  description:
    'For a promise in words alone: the promise split into parts, each part once. The guard judges the result from them, so together they quote every word of the promise (a, an, the, and, or, but may be left out between two parts). Left out where the promise has a number, and with after-ship.',
  items: {
    type: 'object',
    properties: {
      quote: { type: 'string', description: 'The words of the promise this part is, copied from it in its own order.' },
      mark: { type: 'string', enum: [...PART_MARKS], description: 'Whether this part was met, or came in short.' },
      evidence: { type: 'string', description: 'What was measured or read for this part, and where: a test by its name, a count, a file. Dan reads it.' },
    },
    required: ['quote', 'mark', 'evidence'],
  },
}

const isFields = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v)
const words = (v: unknown): v is string => typeof v === 'string' && v.trim() !== ''
const isMark = (v: unknown): v is PromisePart['mark'] => PART_MARKS.some(m => m === v)
const said = (s: string): string => JSON.stringify(s.length > SAID_MAX ? `${s.slice(0, SAID_MAX - 3)}...` : s)

type Word = { raw: string; norm: string }
// A word is a run of letters and digits, with a mark of the kinds that sit inside one kept in it:
// "project's", "IMG_0042", "0.6", "Control-C".
const WORD = /[\p{L}\p{N}]+(?:['’._-][\p{L}\p{N}]+)*/gu
const wordsIn = (s: string): Word[] => [...s.matchAll(WORD)].map(m => ({ raw: m[0], norm: m[0].toLowerCase().replaceAll('’', "'") }))
const counts = (w: Word): boolean => !BETWEEN.includes(w.norm)

/** Each place in `promise` the words of `quote` stand, in a row and in order. */
const placesOf = (promise: readonly Word[], quote: readonly Word[]): number[] => {
  const at: number[] = []
  if (quote.length === 0) return at
  for (let i = 0; i + quote.length <= promise.length; i++) if (quote.every((q, k) => promise[i + k]?.norm === q.norm)) at.push(i)
  return at
}

/** The words of `promise` that no quote stands over, in the promise's order and as it writes them, but for the words in BETWEEN. */
export const uncovered = (promise: string, quotes: readonly string[]): string[] => {
  const all = wordsIn(promise)
  const covered = all.map(() => false)
  for (const quote of quotes) {
    const q = wordsIn(quote)
    for (const at of placesOf(all, q)) for (let k = 0; k < q.length; k++) covered[at + k] = true
  }
  return all.filter((w, i) => !covered[i] && counts(w)).map(w => w.raw)
}

const listed = (ws: readonly string[]): string => `${ws.slice(0, WORDS_SAID).map(w => `"${w}"`).join(', ')}${ws.length > WORDS_SAID ? `, and ${ws.length - WORDS_SAID} more` : ''}`

const textFault = (name: string, n: number, v: unknown, must: string): string[] => {
  if (!words(v)) return [`"${name}" of part ${n} ${must}`]
  if (v.length > PART_TEXT_MAX) return [`"${name}" of part ${n} is longer than ${PART_TEXT_MAX} characters`]
  const fault = shownFault(v)
  return fault === undefined ? [] : [`"${name}" of part ${n} would not reach Dan as written: ${fault}`]
}

/** Why what a call sent as `parts` is no list of parts, whatever the promise: every fault, or none. */
export const partsFaults = (v: unknown): string[] => {
  if (!Array.isArray(v) || v.length < 1 || v.length > PARTS_MAX) return [`"parts" must be a list of 1 to ${PARTS_MAX} parts`]
  return v.flatMap((p: unknown, i) => {
    const n = i + 1
    if (!isFields(p)) return [`part ${n} of "parts" must hold "quote", "mark" and "evidence"`]
    return [
      ...Object.keys(p)
        .filter(k => !Object.keys(PARTS_SCHEMA.items.properties).includes(k))
        .map(k => `part ${n} of "parts" has no place for ${said(k.slice(0, 40))}`),
      ...textFault('quote', n, p.quote, 'must quote words of the promise'),
      ...(isMark(p.mark) ? [] : [`"mark" of part ${n} must be one of: ${PART_MARKS.join(', ')}`]),
      ...textFault('evidence', n, p.evidence, 'must say what was measured or read, and where'),
    ]
  })
}

/** Parts as a store holds them, read again, or undefined where they are none. */
export const readParts = (v: unknown): PromisePart[] | undefined => {
  if (!Array.isArray(v) || v.length < 1 || v.length > PARTS_MAX) return undefined
  const out: PromisePart[] = []
  for (const p of v) {
    if (!isFields(p) || !words(p.quote) || !isMark(p.mark) || !words(p.evidence)) return undefined
    out.push({ quote: p.quote, mark: p.mark, evidence: p.evidence })
  }
  return out
}

/**
 * What the guard makes of a result that was measured or estimated: its verdict, with the parts
 * where it was judged from them, or why the call is refused. `why` is `no-number` where the
 * promise has a number and the call left it out, and `parts` for every other fault. `unjudged` is
 * only for a promise in words that holds no word a part could quote.
 */
export type Judged = { verdict: 'met' | 'short'; parts?: PromisePart[] } | { verdict: 'unjudged' } | { why: 'no-number' | 'parts'; faults: string[] }

export const verdictFrom = (promised: Promised, number: number | undefined, sent: unknown): Judged => {
  if (promised.number !== undefined && promised.direction !== undefined) {
    const target = `target ${promised.number} ${promised.unit ?? ''}`.trim()
    const faults = [
      ...(number === undefined ? [`"number" is left out, and the promise has one (${target}, ${promised.direction} is better): send the number you measured or estimated, in that unit`] : []),
      ...(sent !== undefined ? ['"parts" is for a promise in words alone, and this one is judged by its number: leave "parts" out'] : []),
    ]
    if (number === undefined || faults.length) return { why: number === undefined ? 'no-number' : 'parts', faults }
    return { verdict: (promised.direction === 'higher' ? number >= promised.number : number <= promised.number) ? 'met' : 'short' }
  }
  const promise = wordsIn(promised.text)
  if (!promise.some(counts)) return sent === undefined ? { verdict: 'unjudged' } : { why: 'parts', faults: ['the promise holds no word a part could quote, so leave "parts" out: Dan is asked whether it was met'] }
  const promiseSaid = said(promised.text.trim())
  if (sent === undefined)
    return {
      why: 'parts',
      faults: [
        `the promise is in words alone (${promiseSaid}), so the guard judges it from "parts": split it into parts, each quoting words of the promise, marked met or short, with its evidence. No part quotes: ${listed(uncovered(promised.text, []))}`,
      ],
    }
  const shape = partsFaults(sent)
  const parts = shape.length ? undefined : readParts(sent)
  if (parts === undefined) return { why: 'parts', faults: shape.length ? shape : ['"parts" does not read as a list of parts'] }
  const faults = parts.flatMap((p, i) => {
    const quote = wordsIn(p.quote)
    if (!quote.some(counts)) return [`"quote" of part ${i + 1} holds only words a part may leave out, so it names no part of the promise: ${said(p.quote)}`]
    return placesOf(promise, quote).length ? [] : [`"quote" of part ${i + 1} is not words of the promise as it wrote them: ${said(p.quote)}. The promise: ${promiseSaid}`]
  })
  if (faults.length) return { why: 'parts', faults }
  const left = uncovered(promised.text, parts.map(p => p.quote))
  if (left.length) return { why: 'parts', faults: [`"parts" leaves words of the promise out: ${listed(left)}. Quote them in a part, and mark that part met or short. The promise: ${promiseSaid}`] }
  return { verdict: parts.every(p => p.mark === 'met') ? 'met' : 'short', parts }
}
