import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { RETRY_WINDOW_MS, UNJUDGED_MAX, decidable, nextUnjudged, proceeded, unjudgedCard, unjudgedRefusal, type Unjudged } from '../hooks/unjudged.ts'

// An edit or command the area check could not judge (#4469): what each failure in a row leaves on
// the list, and the words the hold is said in.

const T = 1_000_000
const fail = (over: Partial<{ key: string; agent: string | null; what: string; why: string; id: string }> = {}) => ({ key: '/w/app/src/a.ts\n', agent: null, what: 'Edit to src/a.ts', why: 'mod-kit did not answer', id: 'c1', ...over })

test('a first failure is held with one way on: send it again', () => {
  const r = nextUnjudged([], fail(), T)
  expect('entry' in r && r.entry).toEqual({ ...fail(), at: T, times: 1 })
  expect(r.list).toEqual([{ ...fail(), at: T, times: 1 }])
  const said = unjudgedRefusal({ ...fail(), at: T, times: 1 })
  expect(said).toBe('The area check could not judge this Edit to src/a.ts (mod-kit did not answer), so it is held: nothing was decided about it. Send it again, unchanged, and the check judges it then.')
  expect(said).not.toContain('mcp__area-check__decide')
})

test('a second failure in a row for the same edit stays held, and offers the decision as well as the wait', () => {
  const first = nextUnjudged([], fail(), T)
  const r = nextUnjudged(first.list, fail({ id: 'c2', why: 'git could not be asked' }), T + 5_000)
  expect('entry' in r && r.entry).toEqual({ ...fail({ id: 'c2', why: 'git could not be asked' }), at: T + 5_000, times: 2 })
  expect(r.list.length).toBe(1)
  expect(unjudgedRefusal({ ...fail({ id: 'c2' }), at: T, times: 2 })).toBe(
    'The area check could not judge this Edit to src/a.ts a second time (mod-kit did not answer), so it is still held. Either wait a minute and send it again, unchanged, and the check judges it then; or decide it yourself: call mcp__area-check__decide with {"call": "c2", "decision": "proceed", "reason": "<why this change adds no structural problem to the file>"}, then send it again, unchanged. It is then let through once, and the log records that it was not judged, with your reason.',
  )
  expect(unjudgedRefusal({ ...fail({ id: 'c3' }), at: T, times: 3 })).toContain('could not judge this Edit to src/a.ts 3 times in a row (')
})

test('a failure for another file, or for the same file by another agent, counts from one', () => {
  const first = nextUnjudged([], fail(), T)
  const other = nextUnjudged(first.list, fail({ key: '/w/app/src/b.ts\n', what: 'Edit to src/b.ts' }), T + 1)
  expect('entry' in other && other.entry.times).toBe(1)
  const agent = nextUnjudged(first.list, fail({ key: '/w/app/src/a.ts\na1', agent: 'a1' }), T + 1)
  expect('entry' in agent && agent.entry.times).toBe(1)
  expect(agent.list.length).toBe(2)
})

test('a failure older than the window is forgotten, so the next counts from one again', () => {
  const first = nextUnjudged([], fail(), T)
  const late = nextUnjudged(first.list, fail({ id: 'c9' }), T + RETRY_WINDOW_MS)
  expect('entry' in late && late.entry.times).toBe(1)
  const inside = nextUnjudged(first.list, fail({ id: 'c9' }), T + RETRY_WINDOW_MS - 1)
  expect('entry' in inside && inside.entry.times).toBe(2)
})

test('only a hold that failed twice can be decided, under its own id, by whoever was held', () => {
  const once: Unjudged = { ...fail(), at: T, times: 1 }
  const twice: Unjudged = { ...fail({ id: 'c2' }), at: T, times: 2 }
  expect(decidable([once], 'c1', null, T)).toBeUndefined()
  expect(decidable([twice], 'c2', null, T)).toEqual(twice)
  expect(decidable([twice], 'c2', 'a1', T)).toBeUndefined()
  expect(decidable([twice], 'c1', null, T)).toBeUndefined()
  expect(decidable([twice], 'c2', null, T + RETRY_WINDOW_MS)).toBeUndefined()
})

test('a decided hold lets the next failure of that edit through once, and is then gone', () => {
  const twice: Unjudged = { ...fail({ id: 'c2' }), at: T, times: 2 }
  const list = proceeded([twice], 'c2', 'It only renames a local variable.', T + 1)
  expect(list).toEqual([{ ...twice, at: T + 1, proceed: { reason: 'It only renames a local variable.' } }])
  const r = nextUnjudged(list, fail({ id: 'c3' }), T + 2)
  expect('passed' in r && r.passed).toEqual(list[0])
  expect(r.list).toEqual([])
  // The pass is spent: the failure after it is a first one again.
  const after = nextUnjudged(r.list, fail({ id: 'c4' }), T + 3)
  expect('entry' in after && after.entry.times).toBe(1)
})

test('the list never grows past its bound, the oldest dropped first', () => {
  let list: Unjudged[] = []
  for (let i = 0; i < UNJUDGED_MAX + 5; i++) list = nextUnjudged(list, fail({ key: `/w/app/src/f${i}.ts\n`, id: `c${i}` }), T + i).list
  expect(list.length).toBe(UNJUDGED_MAX)
  expect(list[0]?.id).toBe('c5')
})

test('the card says the check failed, never that the file is at fault, and what to do', () => {
  expect(unjudgedCard({ ...fail(), at: T, times: 1 })).toEqual({
    reason: 'The area check could not judge this Edit to src/a.ts (mod-kit did not answer). Nothing was decided about it.',
    safeWay: 'Send it again, unchanged.',
  })
  expect(unjudgedCard({ ...fail({ id: 'c2' }), at: T, times: 2 })).toEqual({
    reason: 'The area check could not judge this Edit to src/a.ts a second time (mod-kit did not answer). Nothing was decided about it.',
    safeWay: 'Wait a minute and send it again, unchanged, or decide it with the decide tool.',
  })
})
