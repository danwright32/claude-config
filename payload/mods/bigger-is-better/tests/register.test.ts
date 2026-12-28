import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { KIT, start, world } from './world.ts'

const FAILED = 'The bigger is better guard could not '

const TOOLS = ['offer', 'dispatch', 'claim', 'cover', 'exempt', 'design']
TOOLS.push('result')
TOOLS.push('pairing')
TOOLS.push('urgent', 'release', 'recommend', 'batch')

// Every tool but offer, claim and result, the ones UP_FRONT in hooks/feature.ts keeps in full.
const LOADED_ON_DEMAND = ['dispatch', 'cover', 'exempt', 'design', 'urgent', 'release', 'recommend', 'batch', 'pairing']

test('a session start registers offer, claim and result in full and every other tool to load through tool search, the offer tool with its fields in their order', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  expect(w.tools.map(t => t.name)).toEqual(TOOLS)
  expect(w.tools.map(t => [t.name, t.isDeferred])).toEqual(TOOLS.map(name => [name, LOADED_ON_DEMAND.includes(name)]))
  expect(w.tools.filter(t => t.isDeferred === false).map(t => t.name)).toEqual(['offer', 'claim', 'result'])
  expect(Object.keys((w.tools[0]?.inputSchema as { properties: object }).properties)).toEqual(['kindOfWork', 'whatItIsFor', 'sentTo', 'replaces', 'subject', 'now', 'asked', 'bigger', 'noBigger', 'reason', 'recommended'])
})

test('R13: a start that cannot register a tool says so for each, and the session still starts', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.registerFails = true
  await start($, w)
  expect(w.logs).toHaveLength(TOOLS.length)
  TOOLS.forEach((name, i) => expect(w.logs[i]).toContain(`${FAILED}register its ${name} tool (the tool could not be registered)`))
  expect(w.errors()).toHaveLength(TOOLS.length)
})

test('R13: a start that cannot keep whether anybody is at the prompt says so, and its lines say that is not known', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.stateFails = true
  await start($, w, false)
  expect(w.logs).toHaveLength(1)
  expect(w.logs[0]).toContain(`${FAILED}keep whether anybody is at the prompt (the state could not be kept), so its lines for this session say that is not known`)
  expect(w.events().map(l => [l.kind, l.headless])).toEqual([['loaded', null]])
  expect(w.tools.map(t => t.name)).toEqual(TOOLS)
})
