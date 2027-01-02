import { expect } from 'claude-code/testing'
import { HANG_MS, test } from './hang-ceiling.ts'
import { MEASURE_MS, takesUnder } from './fastest-times.ts'

const fakeClock = () => {
  let at = 1_000
  const made: string[] = []
  const side = (name: string, msAtRound: (round: number, piece: number) => number, msToMake = 0) => {
    const rounds: number[] = []
    return (piece: number) => {
      const round = (rounds[piece] ?? 0) + 1
      rounds[piece] = round
      made.push(name)
      at += msToMake
      return () => {
        at += msAtRound(round, piece)
      }
    }
  }
  return { now: () => at, side, made }
}

const messageOf = (run: () => unknown): string => {
  try {
    run()
  } catch (e) {
    return e instanceof Error ? e.message : String(e)
  }
  return 'it passed'
}

test('#6145: early rounds a busy Mac slowed are measured past, and the comparison passes at the first round that puts it under', () => {
  const { now, side } = fakeClock()
  const reading = takesUnder({ times: 6, leastRounds: 7, yardstick: side('yardstick', () => 10), subject: side('subject', round => (round < 10 ? 73 : 40)), now })
  expect(reading).toEqual({ ratio: 4, yardstickMs: 10, subjectMs: 40, rounds: 10 })
})

test('#6145: code that is truly slow fails once the budget is spent, saying the ratio, the fastest time of each side and the rounds', () => {
  const { now, side, made } = fakeClock()
  const began = now()
  const said = messageOf(() =>
    takesUnder({ times: 6, leastRounds: 7, yardstick: side('yardstick', round => 10 + (round % 3)), subject: side('subject', round => 110 + (round % 3)), now, budgetMs: 6_000 }),
  )
  expect(said).toContain('took 11 times as long as its yardstick, and must take under 6')
  expect(said).toContain('110 ms against 10 ms')
  expect(said).toContain('the fastest of 50 rounds')
  expect(made.length).toBe(100)
  expect(now() - began).toBeGreaterThan(5_999)
  expect(now() - began).toBeLessThan(6_200)
})

test('#6145: code that is fine at once runs the least number of rounds and no more, a round of one side after the other', () => {
  const { now, side, made } = fakeClock()
  const reading = takesUnder({ times: 6, leastRounds: 7, yardstick: side('yardstick', () => 10), subject: side('subject', () => 40), now })
  expect(reading.rounds).toBe(7)
  expect(made).toEqual(Array.from({ length: 7 }, () => ['yardstick', 'subject']).flat())
})

test('#6145: the least number of rounds runs even when they spend the budget, and may still pass', () => {
  const { now, side } = fakeClock()
  const reading = takesUnder({ times: 6, leastRounds: 7, yardstick: side('yardstick', () => 9_000), subject: side('subject', round => (round === 7 ? 20_000 : 90_000)), now, budgetMs: 1_000 })
  expect(reading.rounds).toBe(7)
})

test('#6145: each side keeps its own fastest time, so rounds that slowed the yardstick alone never pass slow code', () => {
  const { now, side } = fakeClock()
  const said = messageOf(() => takesUnder({ times: 6, leastRounds: 3, yardstick: side('yardstick', round => (round === 1 ? 10 : 100)), subject: side('subject', () => 80), now, budgetMs: 2_000 }))
  expect(said).toContain('took 8 times')
  expect(said).toContain('80 ms against 10 ms')
})

test('#6145: a ratio at the limit is not under it', () => {
  const { now, side } = fakeClock()
  expect(messageOf(() => takesUnder({ times: 6, leastRounds: 1, yardstick: side('yardstick', () => 10), subject: side('subject', () => 60), now, budgetMs: 100 }))).toContain('must take under 6')
})

test('#6145: work in pieces keeps the fastest of each piece and compares the sums', () => {
  const { now, side } = fakeClock()
  const reading = takesUnder({
    times: 3,
    leastRounds: 2,
    pieces: 2,
    yardstick: side('yardstick', (round, piece) => (round === piece + 1 ? 10 : 50)),
    subject: side('subject', (round, piece) => (round === piece + 1 ? 20 : 90)),
    now,
  })
  expect(reading).toEqual({ ratio: 2, yardstickMs: 20, subjectMs: 40, rounds: 2 })
})

test('#6145: making what a side reads is not timed', () => {
  const { now, side } = fakeClock()
  const reading = takesUnder({ times: 6, leastRounds: 2, yardstick: side('yardstick', () => 10, 500), subject: side('subject', () => 20, 900), now })
  expect(reading).toEqual({ ratio: 2, yardstickMs: 10, subjectMs: 20, rounds: 2 })
})

test('#6145: a yardstick that takes no time the clock shows fails at once, since nothing was compared', () => {
  const { now, side } = fakeClock()
  expect(messageOf(() => takesUnder({ times: 6, leastRounds: 7, yardstick: side('yardstick', () => 0), subject: side('subject', () => 0), now }))).toContain('the yardstick took no time')
})

test('#6145: a side that answers later is refused, since only its start would be timed', () => {
  const { now, side } = fakeClock()
  expect(messageOf(() => takesUnder({ times: 6, leastRounds: 7, yardstick: side('yardstick', () => 10), subject: () => async () => {}, now }))).toContain('answers later')
})

test('#6145: the budget leaves half the hang ceiling for the round it ends in', () => {
  expect(MEASURE_MS).toBe(HANG_MS / 2)
})

test('#6145: with no clock given it reads the real one', () => {
  const sum = (n: number) => () => () => {
    let total = 0
    for (let i = 0; i < n; i++) total += Math.sqrt(i)
    expect(total).toBeGreaterThan(0)
  }
  const reading = takesUnder({ times: 1_000, leastRounds: 5, yardstick: sum(20_000), subject: sum(40_000) })
  expect(reading.rounds).toBe(5)
  expect(reading.yardstickMs).toBeGreaterThan(0)
})
