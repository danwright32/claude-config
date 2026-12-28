// The counter the cost tests in typed.test.ts count with (tests/regex-work.ts), and the patterns of
// the check handed through counted() where they run. A count must be of the check as it runs: handed
// through counted(), every pattern answers as it did without it, and the counter throws on any match
// the engine would not make.
import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { counted } from '../hooks/counted.ts'
import { apartFromTyped, typedCommands } from '../hooks/typed.ts'
import { waitingPhrase } from '../hooks/waiting.ts'
import { workOf } from './regex-work.ts'
import * as before from './typed-main.ts'
import { REPLIES } from './typed-replies.ts'
import { REPLIES_2 } from './typed-replies-2.ts'
import { REPLIES_3 } from './typed-replies-3.ts'

type Check = { typedCommands: (text: string) => string[]; apartFromTyped: (text: string, commands: readonly string[]) => string }

describe('workOf', () => {
  const runs: [string, (s: string) => unknown][] = [
    ['test', s => counted(/a/).test(s)],
    ['exec', s => counted(/a/).exec(s)],
    ['replace', s => s.replace(counted(/a/g), 'b')],
    ['matchAll', s => [...s.matchAll(counted(/a/g))]],
    ['split', s => s.split(counted(/a/))],
    ['search', s => s.search(counted(/a/))],
    ['match', s => s.match(counted(/a/g))],
  ]
  for (const [name, run] of runs) {
    test(`a pattern run by ${name} is counted, and left as it was once the count ends`, () => {
      const rx = /a/g
      const seen: RegExp[] = []
      expect(workOf(() => run('xaxa'))).toBeGreaterThan(0)
      expect(workOf(() => seen.push(counted(rx)))).toBe(0)
      expect([Object.hasOwn(rx, 'exec'), Object.hasOwn(rx, 'constructor'), run('xaxa')]).toEqual([false, false, run('xaxa')])
    })
  }

  test('outside a count, counted() hands back the very pattern it was given, so a pattern wrapped in it runs as it ran unwrapped', () => {
    const rx = /a/g
    rx.lastIndex = 1
    expect([counted(rx) === rx, rx.lastIndex, Object.getOwnPropertyNames(rx)]).toEqual([true, 1, ['lastIndex']])
  })

  // Both arms run the wrapped check, so this shows the count changes no answer; that wrapping changes
  // none is the test above. A pattern that runs on through a whole reply costs many times what the
  // check as it was counts on the reply it is worst on, while what the check holds since #3865 adds
  // only a part to any reply.
  const MORE_THAN_BEFORE = 4
  const answers = (check: Check, text: string) => {
    const commands = check.typedCommands(text)
    const left = check.apartFromTyped(text, commands)
    return [commands, left, waitingPhrase(text), waitingPhrase(left)]
  }
  // The replies are counted a slice at a time, one test per slice, so no one test carries the cost of
  // all of them: together they ran past the mod kit's hang ceiling under load (#5157). The cost
  // follows a reply's length, and the third review's long replies carry nearly all of it, so a slice
  // holds replies up to SLICE_CHARS and so at most one of those.
  const SLICE_CHARS = 45_000
  const reviews: [string, readonly string[]][] = [
    ['the first review', REPLIES.map(r => r[4])],
    ['the second review', REPLIES_2.map(r => r[3])],
    ['the third review', REPLIES_3.map(r => r[3])],
  ]
  const slices = (texts: readonly string[]): [number, number][] => {
    const out: [number, number][] = []
    let start = 0
    let size = 0
    texts.forEach((text, at) => {
      if (at > start && size + text.length > SLICE_CHARS) {
        out.push([start, at])
        start = at
        size = 0
      }
      size += text.length
    })
    out.push([start, texts.length])
    return out
  }
  test('counting changes no answer: the slices hold every reply of the three reviews once, 796 in all', () => {
    const covered = reviews.map(([, texts]) => slices(texts).flatMap(([from, to]) => Array.from({ length: to - from }, (_, i) => from + i)))
    expect(covered.map(c => c.length)).toEqual([238, 374, 184])
    expect(covered.every(c => c.every((at, i) => at === i))).toBe(true)
  })
  for (const [review, all] of reviews) for (const [from, to] of slices(all)) {
    test(`counting changes no answer: replies ${from + 1} to ${to} of ${review} get the same answers counted as not, from the check as it is and as it was, and count under four times on the check as it is what they count on the check as it was`, () => {
      const texts = all.slice(from, to)
      let differ = 0
      const over: number[] = []
      texts.forEach((text, i) => {
        const at = from + i
        const counts: number[] = []
        for (const check of [{ typedCommands, apartFromTyped }, before]) {
          const plain = answers(check, text)
          let got: unknown = null
          const work = workOf(() => {
            got = answers(check, text)
          })
          if (work <= 0 || JSON.stringify(got) !== JSON.stringify(plain)) differ++
          counts.push(work)
        }
        const [now = 0, was = 0] = counts
        if (!(now / was < MORE_THAN_BEFORE)) over.push(at)
      })
      expect([texts.length, differ, over]).toEqual([to - from, 0, []])
    })
  }
})
