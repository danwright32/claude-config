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
  test('counting changes no answer: every reply of the three reviews gets the same answers counted as not, from the check as it is and as it was, and counts under four times on the check as it is what it counts on the check as it was', () => {
    const texts = [...REPLIES.map(r => r[4]), ...REPLIES_2.map(r => r[3]), ...REPLIES_3.map(r => r[3])]
    const answers = (check: Check, text: string) => {
      const commands = check.typedCommands(text)
      const left = check.apartFromTyped(text, commands)
      return [commands, left, waitingPhrase(text), waitingPhrase(left)]
    }
    let differ = 0
    const over: number[] = []
    texts.forEach((text, at) => {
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
    expect([texts.length, differ, over]).toEqual([796, 0, []])
  })
})
