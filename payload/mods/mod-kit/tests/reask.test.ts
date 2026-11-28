import { expect } from 'claude-code/testing'
import { test } from './hang-ceiling.ts'
import { ASKED_TWICE, askedTwice } from '../hooks/reask.ts'

// A read of another mod's noun that Claude Code left unanswered, asked once more (#3673). The
// collision guard kept the only copy; the design round guard needed the same, so it is the one copy
// each guard keeps at hooks/mod-kit/reask.ts, which tools/check-mod-shared-parts.sh holds to it.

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
