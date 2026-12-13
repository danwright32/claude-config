import { expect } from 'claude-code/testing'
import type { Register } from 'claude-code'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { register } from '../hooks/register.tsx'

// #3655: Claude Code skips a tool.call hook that throws, as it skips one cut at its 10 seconds, and
// with no catch the call then goes on with nothing of this mod's having judged it. Here
// mod-kit's screen, which the hook asks before anything else, is not there (the stand in below
// carries only what the module needs to load), so the hook throws before it answers.
// The registration's catch, built by mod-kit's hooks/hold.ts, answers in its place. What that catch
// answers case by case (a timeout, a failure, a call already passed on) is pinned in mod-kit's
// tests/hold.test.ts; a cut for time is measured live, since a test would wait ten real seconds.
// What the module needs to load: the kit's noun, with the two events the kit's mods hook. An inline
// plugin cannot reach this file's variables, so what its methods do is written inside it.
const kit: { name: string; register: Register } = {
  name: 'mod-kit',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const fails = async (): Promise<never> => {
        throw new Error('not stood in')
      }
      return { ...(await next(e)), modkit: { press: fails, login: fails } } as never
    })
  },
}
const CASES: [string, Record<string, unknown>, string][] = [
  ['its steps tool', { tool: 'mcp__manual-steps__steps', heading: 'Do this', steps: [] }, 'Blocked: the manual steps mod could not finish answering this call to its own tool (it failed), so the call was refused. What it had done by then stands, so check before sending the call again. If it keeps happening, tell Dan.'],
  ['its steps done tool', { tool: 'mcp__manual-steps__steps_done', done: [] }, 'Blocked: the manual steps mod could not finish answering this call to its own tool (it failed), so the call was refused. What it had done by then stands, so check before sending the call again. If it keeps happening, tell Dan.'],
]

for (const [what, call, words] of CASES)
  test(`#3655: ${what} whose hook throws is refused in the mod's name, and nothing runs beneath`, { plugins: [kit] }, async ($, on) => {
    const ran: string[] = []
    on('tool.call', async (_$, e) => (ran.push(String(e.tool)), { result: 'ran' }))
    const r = await $.tool.call({ ...call, tool_use_id: 't1' } as never)
    expect(r.deny).toBe(words)
    expect(ran).toEqual([])
  })

// #3655: its turn end hook can send the turn back for a step left in prose, and when it is cut or
// throws it sends nothing back, by decision: its catch is the declared pass. No test can make that
// hook throw before it answers, since each of its engine calls is guarded and the engine hands it
// the turn's end as plain data. So the catch is taken from the mod's own registration and asked
// directly, as the engine asks it for a hook that failed: before the hooks beneath were asked, and
// after. That a real cut reaches it is measured live.
type Registered = (_$: unknown, e: unknown, next: unknown) => unknown
const registered = (event: string) => {
  const found: { hook?: Registered; caught?: Registered } = {}
  const record = (name: string, ...rest: unknown[]) => {
    if (name === event) found.hook = rest[rest.length - 1] as Registered
    return { catch: (caught: Registered) => void (name === event && (found.caught = caught)) }
  }
  register(record as never, undefined as never)
  return found
}

test("#3655: its turn end hook, cut or thrown, holds nothing of its own: the catch on its registration answers nothing, before or after the hooks beneath were asked, and asks them nothing itself", async () => {
  const { hook, caught } = registered('classic.Stop')
  expect(typeof hook).toBe('function')
  // Fails here while the registration carries no catch.
  expect(typeof caught).toBe('function')
  let asked = 0
  for (const called of [false, true]) {
    const next = Object.assign(
      async () => {
        asked += 1
        return { block: 'a block from beneath' }
      },
      { called, error: { kind: 'timeout' } },
    )
    const e = { hook_event_name: 'Stop', stop_hook_active: false, last_assistant_message: 'The one thing still waiting on you is the migration command from my earlier message.' }
    expect(await caught!(undefined, e, next)).toBeUndefined()
  }
  expect(asked).toBe(0)
})
