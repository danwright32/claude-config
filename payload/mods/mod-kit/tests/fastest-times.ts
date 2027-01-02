import { HANG_MS } from './hang-ceiling.ts'

export const MEASURE_MS = HANG_MS / 2

export type Side = (piece: number) => () => void

export type Comparison = {
  times: number
  leastRounds: number
  yardstick: Side
  subject: Side
  pieces?: number
  budgetMs?: number
  now?: () => number
}

export type Reading = { ratio: number; yardstickMs: number; subjectMs: number; rounds: number }

const sum = (ms: readonly number[]): number => ms.reduce((a, b) => a + b, 0)
const shown = (n: number): string => String(Math.round(n * 100) / 100)

export const takesUnder = ({ times, leastRounds, yardstick, subject, pieces = 1, budgetMs = MEASURE_MS, now = () => performance.now() }: Comparison): Reading => {
  const fastestYardstick = Array.from({ length: pieces }, () => Infinity)
  const fastestSubject = Array.from({ length: pieces }, () => Infinity)
  const timeOnce = (side: Side, piece: number, fastest: number[]): void => {
    const run: () => unknown = side(piece)
    const from = now()
    const answer = run()
    const took = now() - from
    if (answer instanceof Promise) throw new Error('a side of this comparison answers later, so only its start would be timed: compare work that is done when it returns')
    fastest[piece] = Math.min(fastest[piece] ?? Infinity, took)
  }
  const began = now()
  for (let rounds = 1; ; rounds++) {
    for (let piece = 0; piece < pieces; piece++) {
      timeOnce(yardstick, piece, fastestYardstick)
      timeOnce(subject, piece, fastestSubject)
    }
    if (rounds < leastRounds) continue
    const yardstickMs = sum(fastestYardstick)
    const subjectMs = sum(fastestSubject)
    if (yardstickMs === 0) throw new Error(`the yardstick took no time the clock shows in ${rounds} rounds, so nothing was compared: give it more to do`)
    const ratio = subjectMs / yardstickMs
    if (ratio < times) return { ratio, yardstickMs, subjectMs, rounds }
    const spent = now() - began
    if (spent >= budgetMs)
      throw new Error(
        `it took ${shown(ratio)} times as long as its yardstick, and must take under ${times}: ${shown(subjectMs)} ms against ${shown(yardstickMs)} ms, the fastest of ${rounds} rounds each, measured for ${shown(spent / 1000)} s`,
      )
  }
}
