import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import type {} from '../types/index.d.ts'
import { goalQuestion, NO_GOAL } from '../hooks/bedtime.ts'
import { closingChecks, command, CURRENT, start, withDeps, world } from './engine-harness.tsx'

// #4381: on 2026-12-03 at about 10:50 PM ET a session's /goal could not be read as sleep mode
// started, because the read of its 144 MB transcript was still running at its limit while the Mac
// was at a load of 100. A read that fails is tried once more before Dan is asked, so one slow moment
// does not cost a night's work. The goal's record and its reads are the world's (engine-harness.tsx).
const T1 = `${'/Users'}/x/.claude/projects/-repo/s1.jsonl`
const TIMED_OUT = 'mod-kit: $.process.run(perl) aborted: still running after 20000ms'
const recordOf = (w: { files: Record<string, string> }) => JSON.parse(w.files[CURRENT] as string) as Record<string, unknown>

test('#4381 a goal read that fails once is read again, and the goal it then finds is tonight\'s, with nothing asked', withDeps, async ($, on) => {
  const { w, clock } = world(on, { goals: { s1: { fails: TIMED_OUT, then: 'Close #7' } } })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.goalReads).toEqual([T1, T1])
  expect(w.asked).toEqual([])
  expect(recordOf(w).goals).toEqual({ s1: 'Close #7' })
  expect(r.text).toContain(`Tonight's goals: this session, "Close #7".`)
  expect(r.text).not.toContain('could not be read')
})

test('#4381 a goal read that fails once and then finds no goal is asked about as no goal, not as unread', withDeps, async ($, on) => {
  const { w, clock } = world(on, { goals: { s1: { fails: TIMED_OUT, then: null } }, ask: NO_GOAL })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.goalReads).toEqual([T1, T1])
  expect(w.asked).toEqual([goalQuestion('this session')])
  expect(r.text).not.toContain('could not be read')
})

closingChecks({ holds: ['bedtime'], ownAsksOver: 0 })
