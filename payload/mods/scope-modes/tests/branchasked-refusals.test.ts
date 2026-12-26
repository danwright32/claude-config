import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { MAX_REASON } from '../hooks/branchasked.ts'
import { BEYOND, REAL, asksAt, reasonOf, type Ask, type Lengths } from './branch-question-states.ts'

describe('the numbers a refused question gives, at the lengths of real names and past them', () => {
  const GRID_PARTS = [1, 2, 3, 4]
  const gridPart = (l: Lengths, part: number): Ask[] => asksAt(l).filter((_, i) => i % GRID_PARTS.length === part - 1)
  const reasonsOfExactly = (n: number): string[] => [
    'Pull request 4020 merged this work on Monday and the two commits left here are a scratch experiment that nobody asked for, so nothing of value would go with it'.slice(0, n).trimEnd().padEnd(n, 'q'),
    'superseded notwithstanding recommendations straightforwardly uncommitted '.repeat(4).slice(0, n).trimEnd().padEnd(n, 'y'),
    'w'.repeat(n),
    ...[38, 44, 74].map(w => `${'x'.repeat(w)} `.repeat(5).slice(0, n).trimEnd().padEnd(n, 'z')),
  ]
  const refusedSeen = { second: 0, first: 0 }
  for (const l of [REAL, BEYOND])
    for (const part of GRID_PARTS)
      test(`a refusal's second number holds whatever the words, at ${l.title} lengths, part ${part} of ${GRID_PARTS.length} of the grid: in every question refused a reason of 160 characters, each reason of exactly that many characters is drawn, an ordinary sentence and the words that wrap worst alike`, () => {
        for (const [title, ask] of gridPart(l, part)) {
          const d = ask(reasonOf(MAX_REASON))
          if (!('fault' in d) || d.room === 0) continue
          refusedSeen.second++
          const notDrawn = d.any > 0 && d.any <= d.room ? reasonsOfExactly(d.any).filter(r => !('question' in ask(r))) : ['no number that holds']
          expect(`${title}, at ${d.any}: ${JSON.stringify(notDrawn)}`).toBe(`${title}, at ${d.any}: []`)
        }
      })

  test('the grid holds more than 100 questions refused a reason of 160 characters, for the second number to be held on', () => {
    expect(refusedSeen.second).toBeGreaterThan(100)
  })

  for (const l of [REAL, BEYOND])
    for (const part of GRID_PARTS)
      test(`a refusal's first number holds as it stands, at ${l.title} lengths, part ${part} of ${GRID_PARTS.length} of the grid: in every question refused a reason, that reason cut to its first so many characters is drawn, a space at the cut and all`, () => {
        for (const reason of [reasonOf(MAX_REASON), 'a '.repeat(MAX_REASON / 2).trimEnd()])
          for (const [title, ask] of gridPart(l, part)) {
            const d = ask(reason)
            if (!('fault' in d) || d.room === 0) continue
            refusedSeen.first++
            expect(`${title}, cut to ${d.room}: ${'question' in ask(reason.slice(0, d.room))}`).toBe(`${title}, cut to ${d.room}: true`)
          }
      })

  test('the grid holds more than 200 questions refused a reason, for the first number to be held on', () => {
    expect(refusedSeen.first).toBeGreaterThan(200)
  })
})
