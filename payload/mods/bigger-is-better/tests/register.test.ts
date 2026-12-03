import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { KIT, start, world } from './world.ts'

const FAILED = 'The bigger is better guard could not '

test('a session start registers the offer tool, undeferred, with the fields in their order', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  expect(w.tools.map(t => t.name)).toEqual(['offer'])
  expect(w.tools[0]?.isDeferred).toBe(false)
  expect(Object.keys((w.tools[0]?.inputSchema as { properties: object }).properties)).toEqual(['kindOfWork', 'whatItIsFor', 'asked', 'bigger', 'noBigger', 'reason', 'recommended'])
})

test('R13: a start that cannot register the tool says so, and the session still starts', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.registerFails = true
  await start($, w)
  expect(w.logs).toHaveLength(1)
  expect(w.logs[0]).toContain(`${FAILED}register its offer tool (the tool could not be registered)`)
  expect(w.errors()).toHaveLength(1)
})

test('R13: a start that cannot keep whether anybody is at the prompt says so, and its lines say that is not known', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.stateFails = true
  await start($, w, false)
  expect(w.logs).toHaveLength(1)
  expect(w.logs[0]).toContain(`${FAILED}keep whether anybody is at the prompt (the state could not be kept), so its lines for this session say that is not known`)
  expect(w.events().map(l => [l.kind, l.headless])).toEqual([['loaded', null]])
  expect(w.tools.map(t => t.name)).toEqual(['offer'])
})
