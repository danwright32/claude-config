import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { SKIP_QUESTION } from '../hooks/rules.ts'
import { call, refusalOf, withSilent, withSilents, world } from './world.ts'

// A read the guard asks of mod-kit that Claude Code cuts off unanswered ("<noun>: mod-kit did not
// answer within 10000ms") is no fault in the call (#3673). Such a read is asked once more, and the
// call is judged on the second answer exactly as it would have been on the first. A second silence
// holds the call, saying the read was asked twice, and a read that fails in any other words is
// asked once and holds the call at once: a failure never lets a call through.

const SILENT = 'did not answer within 10000ms'
const ASKED_TWICE = 'and again when asked a second time'
const NOT_AGAIN = 'and not asked again, since an earlier read in this call had already been asked twice'
const PAGE = { tool: 'Write', file_path: '/w/slate/app/page.tsx', content: 'export default function Page() { return <main className="p-4" /> }\n' }
const ROUND_SCREEN = { tool: 'Write', file_path: '/private/tmp/claude-501/-w-slate/s1/scratchpad/round/screen.css', content: 'a{}\n' }
const LOGIC_WRITE = "printf 'x\\n' >> /w/slate/lib/date.ts"
const LOOK_WRITE = "printf 'a{}\\n' > /w/slate/app/globals.css"
// A look changing edit held in its ordinary words: both ways on, and nothing about a read that failed.
const heldAsAny = (why: string) => ({ rounds: why.includes('/design-rounds'), skip: why.includes(SKIP_QUESTION), silent: why.includes(SILENT), untold: why.includes('could not tell which issue or branch') })
const HELD_AS_ANY = { rounds: true, skip: true, silent: false, untold: false }

test("#3673: a walk for a file's checkout left unanswered once is asked again, and a design round's own file in the scratchpad passes", withSilent('working-tree', 1), async ($, on) => {
  const w = world($, on)
  expect(refusalOf(await call($, ROUND_SCREEN))).toBe('')
  expect(w.ran.map(x => x.input.file_path)).toEqual([ROUND_SCREEN.file_path])
  expect(w.kitAsks).toEqual(['workingTree', 'workingTree'])
  expect(w.cards).toEqual([])
})

test("#3673: a subagent's write whose checkout walk was left unanswered once passes the same way", withSilent('working-tree', 1), async ($, on) => {
  const w = world($, on)
  expect(refusalOf(await call($, { ...ROUND_SCREEN, agentId: 'agent-a1' }))).toBe('')
  expect(w.ran.length).toBe(1)
  expect(w.kitAsks).toEqual(['workingTree', 'workingTree'])
})

test('#3673: a shell write whose checkout walk was left unanswered once passes the same way', withSilent('working-tree', 1), async ($, on) => {
  const w = world($, on)
  const command = `printf 'a{}\\n' > ${ROUND_SCREEN.file_path}`
  expect(refusalOf(await call($, { tool: 'Bash', command }))).toBe('')
  expect(w.ran.map(x => x.input.command)).toEqual([command])
})

test('#3673: a look changing file whose checkout walk was left unanswered once is judged on the second answer, and held as any is', withSilent('working-tree', 1), async ($, on) => {
  const w = world($, on)
  expect(heldAsAny(refusalOf(await call($, PAGE)))).toEqual(HELD_AS_ANY)
  expect(w.ran).toEqual([])
})

test('#3673: a checkout walk left unanswered twice holds the call, saying it was asked twice, and the call sent again is judged', withSilent('working-tree', 2), async ($, on) => {
  const w = world($, on)
  const why = refusalOf(await call($, ROUND_SCREEN))
  expect([why.includes('could not tell which issue or branch'), why.includes(SILENT), why.includes(ASKED_TWICE)]).toEqual([true, true, true])
  expect(w.ran).toEqual([])
  expect(w.kitAsks).toEqual(['workingTree', 'workingTree'])
  expect(refusalOf(await call($, ROUND_SCREEN))).toBe('')
  expect(w.ran.length).toBe(1)
})

test('#3673: a checkout walk that fails in other words is asked once and holds the call at once', withSilent('working-tree', 0), async ($, on) => {
  const w = world($, on)
  const why = refusalOf(await call($, { tool: 'Write', file_path: '/w/locked/x.css', content: '' }))
  expect([why.includes('could not tell which issue or branch'), why.includes(ASKED_TWICE)]).toEqual([true, false])
  expect(w.kitAsks).toEqual(['workingTree'])
  expect(w.ran).toEqual([])
})

for (const read of ['pipeline', 'writes']) {
  test(`#3673: mod-kit's ${read} read left unanswered once is asked again, and a shell write to a logic file passes`, withSilent(read, 1), async ($, on) => {
    const w = world($, on)
    expect(refusalOf(await call($, { tool: 'Bash', command: LOGIC_WRITE }))).toBe('')
    expect(w.ran.map(x => x.input.command)).toEqual([LOGIC_WRITE])
    expect(w.kitAsks.slice(0, 2)).toEqual([read, read])
  })

  test(`#3673: mod-kit's ${read} read left unanswered once never lets a look changing shell write through`, withSilent(read, 1), async ($, on) => {
    const w = world($, on)
    expect(heldAsAny(refusalOf(await call($, { tool: 'Bash', command: LOOK_WRITE })))).toEqual(HELD_AS_ANY)
    expect(w.ran).toEqual([])
  })

  test(`#3673: mod-kit's ${read} read left unanswered twice holds the command, saying it was asked twice`, withSilent(read, 2), async ($, on) => {
    const w = world($, on)
    const why = refusalOf(await call($, { tool: 'Bash', command: LOGIC_WRITE }))
    expect([why.includes('could not check this call'), why.includes(SILENT), why.includes(ASKED_TWICE)]).toEqual([true, true, true])
    expect(w.ran).toEqual([])
    expect(w.kitAsks).toEqual([read, read])
  })
}

for (const read of ['branch', 'repo']) {
  test(`#3673: mod-kit's ${read} read left unanswered once is asked again, and a look changing edit is held in its ordinary words`, withSilent(read, 1), async ($, on) => {
    const w = world($, on)
    expect(heldAsAny(refusalOf(await call($, PAGE)))).toEqual(HELD_AS_ANY)
    expect(w.ran).toEqual([])
    expect(w.kitAsks.slice(0, 2)).toEqual([read, read])
  })
}

test("#3673: mod-kit's git read left unanswered once is asked again, and a git command that writes no file passes", withSilent('git', 1), async ($, on) => {
  const w = world($, on)
  const command = 'git -C /w/slate status'
  expect(refusalOf(await call($, { tool: 'Bash', command }))).toBe('')
  expect(w.ran.map(x => x.input.command)).toEqual([command])
  expect(w.kitAsks.slice(0, 2)).toEqual(['git', 'git'])
})

// One call has one second ask in all. The first of its reads left unanswered takes it, and a later
// read left unanswered in the same call holds the call at once, in words that say so, so the second
// asks cost a call one wait and never one per read.
const held = (why: string) => ({ unchecked: why.includes('could not check this call'), silent: why.includes(SILENT), notAgain: why.includes(NOT_AGAIN), twice: why.includes(ASKED_TWICE) })
const HELD_AT_ONCE = { unchecked: true, silent: true, notAgain: true, twice: false }

test('#3673: two reads each left unanswered once in one command: the first is asked again, and the second holds the command at once, saying an earlier read had been asked twice', withSilents(['pipeline', 1], ['writes', 1]), async ($, on) => {
  const w = world($, on)
  expect(held(refusalOf(await call($, { tool: 'Bash', command: LOGIC_WRITE })))).toEqual(HELD_AT_ONCE)
  expect(w.ran).toEqual([])
  expect(w.kitAsks).toEqual(['writes', 'writes', 'pipeline'])
})

test("#3673: a subagent's command with two reads each left unanswered once is held the same way", withSilents(['pipeline', 1], ['writes', 1]), async ($, on) => {
  const w = world($, on)
  expect(held(refusalOf(await call($, { tool: 'Bash', command: LOGIC_WRITE, agentId: 'agent-a1' })))).toEqual(HELD_AT_ONCE)
  expect(w.ran).toEqual([])
  expect(w.kitAsks).toEqual(['writes', 'writes', 'pipeline'])
})

test('#3673: three reads each left unanswered once in one command cost one second ask, and the command is held at the second read left unanswered', withSilents(['pipeline', 1], ['writes', 1], ['working-tree', 1]), async ($, on) => {
  const w = world($, on)
  expect(held(refusalOf(await call($, { tool: 'Bash', command: LOOK_WRITE })))).toEqual(HELD_AT_ONCE)
  expect(w.ran).toEqual([])
  expect(w.kitAsks).toEqual(['writes', 'writes', 'pipeline'])
})

test('#3673: an edit whose checkout walk was asked again and whose branch read then went unanswered is held at once, never on a third ask', withSilents(['working-tree', 1], ['branch', 1]), async ($, on) => {
  const w = world($, on)
  const why = refusalOf(await call($, PAGE))
  expect([why.includes(SILENT), why.includes(NOT_AGAIN), why.includes(ASKED_TWICE)]).toEqual([true, true, false])
  expect(w.ran).toEqual([])
  expect(w.kitAsks).toEqual(['workingTree', 'workingTree', 'branch'])
})

test('#3673: each call has a second ask of its own: a read left unanswered in the next call is asked again', withSilents(['working-tree', 1], ['pipeline', 1]), async ($, on) => {
  const w = world($, on)
  expect(refusalOf(await call($, ROUND_SCREEN))).toBe('')
  expect(refusalOf(await call($, { tool: 'Bash', command: LOGIC_WRITE }))).toBe('')
  expect(w.ran.length).toBe(2)
  expect(w.kitAsks.slice(0, 2)).toEqual(['workingTree', 'workingTree'])
  expect(w.kitAsks.filter(r => r === 'pipeline').slice(0, 2)).toEqual(['pipeline', 'pipeline'])
})
