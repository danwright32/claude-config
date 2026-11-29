import { expect } from 'claude-code/testing'
import { test } from './hang-ceiling.ts'
import * as part from '../hooks/reask.ts'

// askedTwice asks a read of another mod's noun once more only where Claude Code left the first ask
// unanswered, and throws every other failure as it came. One call a guard judges has one second ask
// in all (secondAsk), so its reads cannot each wait again. Each guard that asks keeps a byte for byte
// copy at hooks/mod-kit/reask.ts, which tools/check-mod-shared-parts.sh holds to this one.

const { ASKED_TWICE, NOT_ASKED_AGAIN, secondAsk } = part
// Each read below is the only one of its call unless a test hands it a call's second ask itself.
const askedTwice = <T>(ask: () => Promise<T>, mod: string, call = secondAsk()): Promise<T> => part.askedTwice(ask, mod, call)

// The words Claude Code fails such a call in, as the session records hold them.
const SILENT = '$.modkit.workingTree: mod-kit did not answer within 10000ms'
// A read that fails with each of `failures` in turn, then answers; `asks` counts every ask.
const reading = (failures: unknown[]) => {
  const state = { asks: 0 }
  const ask = async (): Promise<string> => {
    state.asks++
    if (state.asks <= failures.length) throw failures[state.asks - 1]
    return 'answered'
  }
  return { state, ask }
}
const thrown = async (work: () => Promise<unknown>): Promise<unknown> => {
  try {
    await work()
  } catch (err) {
    return err
  }
  return undefined
}

test('a read that answers is asked once', async () => {
  const r = reading([])
  expect(await askedTwice(r.ask, 'a-guard')).toBe('answered')
  expect(r.state.asks).toBe(1)
})

test('a read left unanswered once is asked again, and the second answer is the answer', async () => {
  const r = reading([new Error(SILENT)])
  expect(await askedTwice(r.ask, 'a-guard')).toBe('answered')
  expect(r.state.asks).toBe(2)
})

test('a read left unanswered twice fails in the same words, saying it was asked twice, and is not asked a third time', async () => {
  const r = reading([new Error(SILENT), new Error(SILENT)])
  const err = await thrown(() => askedTwice(r.ask, 'a-guard'))
  expect((err as Error).message).toBe(`${SILENT}, ${ASKED_TWICE}`)
  expect(r.state.asks).toBe(2)
})

test('a read that fails in any other words is asked once, and fails as it came', async () => {
  for (const failure of [new Error('EACCES: /w/locked'), new Error('no answer to a heartbeat within 5000ms: the hooks worker is wedged'), new TypeError('$.modkit.workingTree is not a function')]) {
    const r = reading([failure])
    expect(await thrown(() => askedTwice(r.ask, 'a-guard'))).toBe(failure)
    expect(r.state.asks).toBe(1)
  }
})

test('a second ask that fails in other words fails as that failure came, with nothing added', async () => {
  const other = new Error('EACCES: /w/locked')
  const r = reading([new Error(SILENT), other])
  expect(await thrown(() => askedTwice(r.ask, 'a-guard'))).toBe(other)
  expect(r.state.asks).toBe(2)
})

test("a hook's failure as its catch reads it, plain data and no Error, is read the same way", async () => {
  const r = reading([{ kind: 'throw', message: SILENT }])
  expect(await askedTwice(r.ask, 'a-guard')).toBe('answered')
  expect(r.state.asks).toBe(2)
})

test('in one call a second read left unanswered is not asked again: it fails at once, saying an earlier read had been asked twice', async () => {
  const call = secondAsk()
  const first = reading([new Error(SILENT)])
  const later = reading([new Error(SILENT)])
  expect(await askedTwice(first.ask, 'a-guard', call)).toBe('answered')
  const err = await thrown(() => askedTwice(later.ask, 'a-guard', call))
  expect((err as Error).message).toBe(`${SILENT}, ${NOT_ASKED_AGAIN}`)
  expect([first.state.asks, later.state.asks]).toEqual([2, 1])
})

test("a call's second ask is taken whether or not it was answered: after a read left unanswered twice, a later read left unanswered is asked once", async () => {
  const call = secondAsk()
  const first = reading([new Error(SILENT), new Error(SILENT)])
  const later = reading([new Error(SILENT)])
  expect(((await thrown(() => askedTwice(first.ask, 'a-guard', call))) as Error).message).toBe(`${SILENT}, ${ASKED_TWICE}`)
  expect(((await thrown(() => askedTwice(later.ask, 'a-guard', call))) as Error).message).toBe(`${SILENT}, ${NOT_ASKED_AGAIN}`)
  expect([first.state.asks, later.state.asks]).toEqual([2, 1])
})

test('a second ask already taken changes nothing for a later read that answers, or that fails in other words', async () => {
  const call = secondAsk()
  expect(await askedTwice(reading([new Error(SILENT)]).ask, 'a-guard', call)).toBe('answered')
  const answers = reading([])
  expect(await askedTwice(answers.ask, 'a-guard', call)).toBe('answered')
  const other = new Error('EACCES: /w/locked')
  const fails = reading([other])
  expect(await thrown(() => askedTwice(fails.ask, 'a-guard', call))).toBe(other)
  expect([answers.state.asks, fails.state.asks]).toEqual([1, 1])
})

test('a failure in other words takes no second ask: a read left unanswered after it is still asked again', async () => {
  const call = secondAsk()
  await thrown(() => askedTwice(reading([new Error('EACCES: /w/locked')]).ask, 'a-guard', call))
  const r = reading([new Error(SILENT)])
  expect(await askedTwice(r.ask, 'a-guard', call)).toBe('answered')
  expect(r.state.asks).toBe(2)
})

test('each call has a second ask of its own', async () => {
  const one = reading([new Error(SILENT)])
  const next = reading([new Error(SILENT)])
  expect(await askedTwice(one.ask, 'a-guard', secondAsk())).toBe('answered')
  expect(await askedTwice(next.ask, 'a-guard', secondAsk())).toBe('answered')
  expect([one.state.asks, next.state.asks]).toEqual([2, 2])
})
