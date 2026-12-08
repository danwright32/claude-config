import { expect } from 'claude-code/testing'
import type { Register } from 'claude-code'
import { test } from './hang-ceiling.ts'
import { cutPasses } from '../hooks/cutpass.ts'

test('#3655: the declared pass answers nothing, whatever reason it is given', () => {
  expect(cutPasses('a block on a guess would cost a turn')).toBeUndefined()
})

// #3655: what the engine does with a failed hook on an event that is not a tool call, which both
// the declared pass and a mod's own refusing catch rest on. Each plugin is written whole inside its
// own register, since an inline plugin cannot reach this file's variables: the first one's catch
// answers nothing, as cutPasses does.
const passes: { name: string; register: Register } = {
  name: 'pass-probe',
  register: on => {
    // Asks beneath first and fails while judging the answer, as a hook that adds its own hold does.
    on('classic.Stop', async (_$, e, next) => {
      await next(e)
      throw new Error('the turn end hook failed')
    }).catch(() => undefined)
  },
}
const refuses: { name: string; register: Register } = {
  name: 'refuse-probe',
  register: on => {
    on('classic.SubagentStop', async () => {
      throw new Error('the subagent end hook failed')
    }).catch(() => ({ block: 'the catch of the subagent end hook answered' }))
  },
}
type Stops = { classic: { Stop: (e: never) => Promise<unknown>; SubagentStop: (e: never) => Promise<unknown> } }

test("#3655: a turn end hook that fails, with a catch that answers nothing, is read as absent: the turn's end is what the hooks beneath decide", { plugins: [passes] }, async ($, on) => {
  let beneath: { block?: string } = {}
  let reached = 0
  on('classic.Stop', () => {
    reached += 1
    return beneath as never
  })
  const end = async () => (await ($ as unknown as Stops).classic.Stop({ hook_event_name: 'Stop', stop_hook_active: false } as never)) as { block?: string }
  expect((await end()).block).toBeUndefined()
  beneath = { block: 'a hook beneath holds the turn' }
  expect((await end()).block).toBe('a hook beneath holds the turn')
  // Asked once for each turn end: what the failed hook had asked beneath is kept, not asked again.
  expect(reached).toBe(2)
})

test("#3655: a subagent end hook that fails is answered by its catch, and a block there passes nothing down", { plugins: [refuses] }, async ($, on) => {
  let reached = 0
  on('classic.SubagentStop', () => {
    reached += 1
    return {} as never
  })
  const r = (await ($ as unknown as Stops).classic.SubagentStop({ hook_event_name: 'SubagentStop', agent_id: 'a1', stop_hook_active: false } as never)) as { block?: string }
  expect(r.block).toBe('the catch of the subagent end hook answered')
  expect(reached).toBe(0)
})
