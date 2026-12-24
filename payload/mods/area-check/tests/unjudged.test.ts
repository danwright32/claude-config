import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { COMMAND_WHAT, RETRY_WINDOW_MS, UNJUDGED_MAX, decidable, nextUnjudged, proceeded, unjudgedCard, unjudgedReaderProblem, unjudgedRefusal, type Unjudged } from '../hooks/unjudged.ts'

// An edit or command the area check could not judge (#4469): what each failure in a row leaves on
// the list, and the words the hold is said in.

const T = 1_000_000
const fail = (over: Partial<{ key: string; agent: string | null; what: string; why: string; id: string; command: string }> = {}) => ({ key: '/w/app/src/a.ts\n', agent: null, what: 'Edit to src/a.ts', why: 'mod-kit did not answer', id: 'c1', ...over })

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

const NO_TOOL = (id: string) =>
  ` If you have no mcp__area-check__decide tool, and one ToolSearch for it finds none, waiting and sending it again is your only way on: do not reach the same end with another command or tool. While it stays held, go on with the work that does not need it, and report in your hand back the id of this call (${id}), the call as you sent it and the reason above.`

test("a subagent's call that could not be judged twice is told what an agent with no decide tool does, and the main session is not (#5706)", () => {
  const twice = unjudgedRefusal({ ...fail({ id: 'c2', agent: 'ag1' }), at: T, times: 2 })
  expect(twice.endsWith(`with your reason.${NO_TOOL('c2')}`)).toBe(true)
  expect(unjudgedRefusal({ ...fail({ id: 'c3', agent: 'ag1' }), at: T, times: 3 }).endsWith(NO_TOOL('c3'))).toBe(true)
  expect(unjudgedRefusal({ ...fail({ id: 'c2' }), at: T, times: 2 }).endsWith('with your reason.')).toBe(true)
  expect(unjudgedRefusal({ ...fail({ agent: 'ag1' }), at: T, times: 1 })).not.toContain('If you have no')
})

test('a reader, or an agent whose type cannot be read, decides nothing on an edit that could not be judged, and may proceed on a command (#5706)', () => {
  const edit = { ...fail({ id: 'c2', agent: 'ag1' }), at: T, times: 2 }
  const command = { ...fail({ id: 'b2', agent: 'ag1', what: COMMAND_WHAT, command: 'shell:1' }), at: T, times: 2 }
  const unkeyed = { ...fail({ id: 'b2', agent: 'ag1', what: COMMAND_WHAT }), at: T, times: 2 }
  const rest = ', and this Edit to src/a.ts could not be judged, so no decision of yours lets it through: wait a minute and send it again, unchanged, and the check judges it then. While it stays held, go on with the work that does not need it, and report in your hand back the id of this call (c2), the call as you sent it and the reason it was held.'
  expect(unjudgedReaderProblem(edit)).toBe(`A reader changes nothing in a repository${rest}`)
  expect(unjudgedReaderProblem(edit, 'the agent list could not be read')).toBe(
    `The area check could not read which type of agent you are (the agent list could not be read), so it holds you to the rule for a reader. A reader changes nothing in a repository${rest}`,
  )
  expect(unjudgedReaderProblem(command)).toBe(undefined)
  expect(unjudgedReaderProblem(command, 'the agent list could not be read')).toBe(undefined)
  expect(unjudgedReaderProblem(unkeyed)).toContain('this Bash command could not be judged, so no decision of yours lets it through')
  expect(COMMAND_WHAT).toBe('Bash command')
})

test('the agent type read when a call that could not be judged is decided is kept with the decision, for the record of the pass (#5706)', () => {
  const held = [{ ...fail({ id: 'c2', agent: 'ag1' }), at: T, times: 2 }]
  expect(proceeded(held, 'c2', 'It only renames one local variable.', T + 1, { agentType: 'reader' })[0]?.proceed).toEqual({ reason: 'It only renames one local variable.', who: { agentType: 'reader' } })
  expect(proceeded(held, 'c2', 'It only renames one local variable.', T + 1)[0]?.proceed).toEqual({ reason: 'It only renames one local variable.' })
})

test("a pass kept for one command is spent by that command alone: an edit of the file it named, or another command naming it, is counted and held, and ends the pass (#5706)", () => {
  const reason = 'It only prints two lines of the file.'
  const twice: Unjudged = { ...fail({ id: 'b2', agent: 'ag1', what: COMMAND_WHAT, command: 'shell:1' }), at: T, times: 2 }
  const tied = proceeded([twice], 'b2', reason, T + 1, { agentType: 'reader' }, true)
  expect(tied[0]?.proceed).toEqual({ reason, who: { agentType: 'reader' }, command: 'shell:1' })
  const edit = nextUnjudged(tied, fail({ id: 'c3', agent: 'ag1' }), T + 2)
  expect('entry' in edit && [edit.entry.times, edit.entry.proceed, edit.entry.id]).toEqual([3, undefined, 'c3'])
  const other = nextUnjudged(tied, fail({ id: 'b3', agent: 'ag1', what: COMMAND_WHAT, command: 'shell:2' }), T + 2)
  expect('entry' in other && [other.entry.times, other.entry.proceed, other.entry.command]).toEqual([3, undefined, 'shell:2'])
  const same = nextUnjudged(tied, fail({ id: 'b3', agent: 'ag1', what: COMMAND_WHAT, command: 'shell:1' }), T + 2)
  expect('passed' in same && same.passed.id).toBe('b2')
  expect(same.list).toEqual([])
  const untied = proceeded([twice], 'b2', reason, T + 1, { agentType: 'builder' })
  expect(untied[0]?.proceed).toEqual({ reason, who: { agentType: 'builder' } })
  expect('passed' in nextUnjudged(untied, fail({ id: 'c3', agent: 'ag1' }), T + 2)).toBe(true)
})
