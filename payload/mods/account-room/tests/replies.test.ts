import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { STALE_MS, accountMoved, expire, holding, loopEnded, noLoops, replyArrived, requestAhead } from '../hooks/replies.ts'
import type { Loops, Take } from '../hooks/replies.ts'

// Which limits a session may file under its account (#3979, R25). Claude Code holds one set of limits
// for the whole process and a reply names no account, so the only proof a figure is this account's
// is that the limits were seen to change while every request under way had been sent since the mod
// last saw which account the session is on. Here the limits held are a plain number.

const MIN = 60_000
type L = Loops<number | null>
/** A request about to go, with the limits held just then given to the loop as a real session does. */
const ahead = (l: L, loop: string, now: number, held: number | null, isTurnStart = false): L => {
  const r = requestAhead(l, loop, now, isTurnStart)
  expect(r.take).toBeUndefined()
  return holding(r.loops, loop, r.loops.tick, held)
}

test('a loop that has gone from its first request to its end may have changed the limits, dated by when that request went', () => {
  const l = ahead(noLoops(), 'main', 1_000, null, true)
  const end = loopEnded(replyArrived(l, 'main', 5_000), 'main', 9_000)
  // Since nothing was held: any limits held now came in after the request went out at 1,000.
  expect(end.take).toEqual({ since: null, at: 1_000 })
  expect(end.loops.ready).toEqual({})
})

test('a request refused at the limit has no reply row, and its loop ending still asks what changed', () => {
  const l = ahead(noLoops(), 'main', 1_000, 7, true)
  expect(loopEnded(l, 'main', 2_000).take).toEqual({ since: 7, at: 1_000 })
})

test('each request of a turn asks what changed since the one before, dated by that one', () => {
  let l = ahead(noLoops(), 'main', 1_000, 7, true)
  const second = requestAhead(replyArrived(l, 'main', 2_000), 'main', 3_000, false)
  expect(second.take).toEqual({ since: 7, at: 1_000 })
  l = holding(second.loops, 'main', second.loops.tick, 8)
  expect(loopEnded(l, 'main', 4_000).take).toEqual({ since: 8, at: 3_000 })
})

test('a step asks nothing until its request has been told which limits were held when it went', () => {
  const r = requestAhead(noLoops<number | null>(), 'main', 1_000, true)
  expect(loopEnded(r.loops, 'main', 2_000).take).toBeUndefined()
  // An answer that arrives for a request already over is not given to the one after it.
  const again = requestAhead(r.loops, 'main', 3_000, false)
  const late = holding(again.loops, 'main', r.loops.tick, 7)
  expect(loopEnded(late, 'main', 4_000).take).toBeUndefined()
})

test('after the account is seen to change, a request sent before it is never asked about (R25)', () => {
  const before = ahead(noLoops(), 'main', 1_000, 7, true)
  const after = accountMoved(before)
  // Its reply may be the old account's, so its end asks nothing.
  expect(loopEnded(replyArrived(after, 'main', 2_000), 'main', 3_000).take).toBeUndefined()
  // The same loop's next request was sent on the new account, and is asked about.
  const next = requestAhead(after, 'main', 3_000, false)
  expect(next.take).toBeUndefined()
  expect(loopEnded(holding(next.loops, 'main', next.loops.tick, 7), 'main', 4_000).take).toEqual({ since: 7, at: 3_000 })
})

test('while another loop still has a request from before the change under way, nothing is asked (R25)', () => {
  let l = ahead(noLoops(), 'agent-a', 1_000, 7, true)
  l = accountMoved(l)
  l = ahead(l, 'main', 2_000, 7, true)
  // The subagent's old request could land its limits at any moment.
  expect(loopEnded(l, 'main', 3_000).take).toBeUndefined()
})

test('a request that was under way while an older one finished is not asked about either (R25)', () => {
  let l = ahead(noLoops(), 'agent-a', 1_000, 7, true)
  l = accountMoved(l)
  l = ahead(l, 'main', 2_000, 7, true)
  // The old request ends after main's went out: its limits may have landed after main was told 7.
  l = loopEnded(l, 'agent-a', 2_500).loops
  expect(loopEnded(l, 'main', 3_000).take).toBeUndefined()
  // A request sent once the old one is over is asked about.
  l = ahead(l, 'main', 4_000, 9, true)
  expect(loopEnded(l, 'main', 5_000).take).toEqual({ since: 9, at: 4_000 })
})

test('a loop first heard of by its reply (the mod was loaded mid turn) holds everything up until its next step (R25)', () => {
  let l = ahead(noLoops(), 'main', 1_000, 7, true)
  l = replyArrived(l, 'agent-b', 1_500)
  expect(loopEnded(l, 'main', 2_000).take).toBeUndefined()
  // Its next request is one this build saw go out.
  l = ahead(l, 'agent-b', 2_500, 7)
  l = ahead(l, 'main', 3_000, 7, true)
  expect(loopEnded(l, 'main', 4_000).take).toEqual({ since: 7, at: 3_000 })
})

test('a loop first heard of mid turn by a later step ends a request nobody saw go, so requests under way are not asked about (R25)', () => {
  let l = ahead(noLoops(), 'main', 1_000, 7, true)
  l = requestAhead(l, 'agent-b', 1_500, false).loops
  expect(loopEnded(l, 'main', 2_000).take).toBeUndefined()
  // A turn's first request follows no other of its loop, so it holds nothing up.
  l = ahead(noLoops(), 'main', 1_000, 7, true)
  l = ahead(l, 'agent-c', 1_500, 7, true)
  expect(loopEnded(l, 'main', 2_000).take).toEqual({ since: 7, at: 1_000 })
})

test('a reply row stored after its loop ended is of a reply already whole: it holds no other loop up, and the loop saves again on its next turn', () => {
  // A subagent's request is under way when main ends and a row of main's last reply is stored late.
  let l = ahead(noLoops(), 'agent-a', 500, 7, true)
  l = ahead(l, 'main', 1_000, 7, true)
  l = loopEnded(l, 'main', 2_000).loops
  l = replyArrived(l, 'main', 2_100)
  expect(loopEnded(l, 'agent-a', 3_000).take).toEqual({ since: 7, at: 500 })
  // No request of main's is under way, so nothing is held for it.
  expect(Object.keys(l.ready)).toEqual(['agent-a'])
  // A request another loop sends after the late row is asked about too.
  let after = loopEnded(l, 'agent-a', 3_000).loops
  after = ahead(after, 'agent-b', 3_500, 7, true)
  expect(loopEnded(after, 'agent-b', 4_000).take).toEqual({ since: 7, at: 3_500 })
  // And main's own next turn is asked about from its first request.
  const again = ahead(l, 'main', 5_000, 8, true)
  expect(loopEnded(again, 'main', 6_000).take).toEqual({ since: 8, at: 5_000 })
})

test('only an end this build heard vouches for a late row: a loop never heard of, one that has stepped since, and one ended over 15 minutes ago are held as before (R25)', () => {
  // Never heard of: its request went before this build was loaded.
  let l = ahead(noLoops(), 'main', 1_000, 7, true)
  l = replyArrived(l, 'agent-b', 1_500)
  expect(Object.keys(l.ready).sort()).toEqual(['agent-b', 'main'])
  // Ended, then a tool result stored with no turn start: a request nobody saw go, as for any loop.
  let m = ahead(noLoops(), 'main', 1_000, 7, true)
  m = loopEnded(ahead(m, 'agent-a', 1_200, 7, true), 'agent-a', 1_400).loops
  m = requestAhead(m, 'agent-a', 1_600, false).loops
  expect(loopEnded(m, 'main', 2_000).take).toBeUndefined()
  // Ended long enough ago to be forgotten: a row then is of a loop not heard of.
  let n = loopEnded(ahead(noLoops(), 'main', 1_000, 7, true), 'main', 2_000).loops
  n = replyArrived(expire(n, 2_000 + STALE_MS + 1), 'main', 2_000 + STALE_MS + 2)
  expect(Object.keys(n.ready)).toEqual(['main'])
  // A row of the turn that follows an end is of a request under way, and keeps it alive.
  let o = loopEnded(ahead(noLoops(), 'main', 1_000, 7, true), 'main', 2_000).loops
  o = replyArrived(ahead(o, 'main', 3_000, 7, true), 'main', 10 * MIN)
  expect(o.ready.main?.heardAt).toBe(10 * MIN)
})

test('a loop silent for 15 minutes is taken as over, so one that never ends cannot hold the session up for good', () => {
  expect(STALE_MS).toBe(15 * MIN)
  let l = ahead(noLoops(), 'agent-a', 1_000, 7, true)
  l = accountMoved(l)
  l = ahead(l, 'main', 2_000, 7, true)
  expect(expire(l, 1_000 + STALE_MS)).toBe(l)
  const swept = expire(l, 1_000 + STALE_MS + 1)
  expect(Object.keys(swept.ready)).toEqual(['main'])
  // Its reply may have landed at any time up to now, so a request under way is not asked about.
  expect(loopEnded(swept, 'main', 3_000).take).toBeUndefined()
  // A reply row keeps a long request alive.
  const alive = replyArrived(l, 'agent-a', 10 * MIN)
  expect(expire(alive, 1_000 + STALE_MS + 1)).toBe(alive)
})

// Each case draws from its own seed, which the failure names, so one can be run again alone.
const rng = (seed: number) => {
  let s = seed >>> 0
  return () => {
    s = (Math.imul(s, 1664525) + 1013904223) >>> 0
    return s / 2 ** 32
  }
}

// R25's holder. A random session: loops start, send requests, hear rows and end in any order, a row
// of an ended loop is stored late, and an ended loop starts another turn; the
// account is seen to change at any point; each request's limits land at any point between its going
// out and its loop's next step, or never (a request refused, cut off, or answered without limits);
// and the limits held when a request went reach the mod late, or never. Not modeled, because no
// event reaches a mod for it: a request whose loop the mod has not heard of yet landing its limits.
test('R25 model: whenever a step finds the limits changed, they came from a request sent after the account was last seen to change, and no earlier than the time given', () => {
  let found = 0
  for (let seed = 1; seed <= 400; seed++) {
    const r = rng(seed)
    const pick = <T,>(xs: readonly T[]): T => xs[Math.floor(r() * xs.length)] as T
    let l: L = noLoops()
    let now = 0
    let era = 0
    let ids = 0
    // The limits Claude Code holds: which request reported them, on which sight of the account, when.
    let held: { id: number; era: number; at: number } | null = null
    type Flight = { era: number; landed: boolean; heard: boolean }
    const flights = new Map<string, Flight>()
    const owed: { loop: string; tick: number }[] = []
    // Loops whose turn has ended: a row of one may still be stored, and it may start another turn.
    const over: string[] = []
    const trail: string[] = []
    const check = (step: string, take: Take<number | null> | undefined) => {
      if (!take) return
      const cur = held?.id ?? null
      if (cur === take.since || !held) return
      found++
      if (held.era !== era || take.at > held.at) throw new Error(`R25 broke on seed ${seed} at ${step}: took ${JSON.stringify(take)} with ${JSON.stringify(held)} held in era ${era}\n${trail.join('\n')}`)
    }
    const send = (loop: string, heard: boolean) => flights.set(loop, { era: heard ? era : -1, landed: false, heard })
    for (let i = 0; i < 200; i++) {
      now += 1 + Math.floor(r() * 5)
      const inFlight = [...flights.keys()]
      const roll = r()
      if (roll < 0.15) {
        const back = over.length > 0 && r() < 0.3
        const loop = back ? (over.splice(Math.floor(r() * over.length), 1)[0] as string) : `loop-${ids++}`
        if (!back && r() < 0.2) {
          // Under way before this build was loaded: nothing is heard until its first row or step.
          send(loop, false)
          trail.push(`${now} unheard ${loop}`)
        } else {
          const s = requestAhead(l, loop, now, true)
          check(`start ${loop}`, s.take)
          l = s.loops
          owed.push({ loop, tick: l.tick })
          send(loop, true)
          trail.push(`${now} start ${loop}`)
        }
      } else if (roll < 0.25) {
        l = accountMoved(l)
        era++
        trail.push(`${now} moved`)
      } else if (roll < 0.45 && owed.length) {
        const o = owed.splice(Math.floor(r() * owed.length), 1)[0] as { loop: string; tick: number }
        l = holding(l, o.loop, o.tick, held?.id ?? null)
        trail.push(`${now} told ${o.loop}`)
      } else if (roll >= 0.45 && roll < 0.5 && over.length) {
        const loop = pick(over)
        l = replyArrived(l, loop, now)
        trail.push(`${now} late row ${loop}`)
      } else if (!inFlight.length) {
        continue
      } else if (roll < 0.6) {
        const loop = pick(inFlight)
        const f = flights.get(loop) as Flight
        if (f.landed || !f.heard) continue
        f.landed = true
        held = { id: ++ids, era: f.era, at: now }
        trail.push(`${now} limits of ${loop}`)
      } else if (roll < 0.75) {
        const loop = pick(inFlight)
        l = replyArrived(l, loop, now)
        ;(flights.get(loop) as Flight).heard = true
        trail.push(`${now} row ${loop}`)
      } else if (roll < 0.9) {
        const loop = pick(inFlight)
        const s = requestAhead(l, loop, now, false)
        check(`next ${loop}`, s.take)
        l = s.loops
        owed.push({ loop, tick: l.tick })
        send(loop, true)
        trail.push(`${now} next ${loop}`)
      } else {
        const loop = pick(inFlight)
        const s = loopEnded(l, loop, now)
        check(`end ${loop}`, s.take)
        l = s.loops
        flights.delete(loop)
        over.push(loop)
        trail.push(`${now} end ${loop}`)
      }
    }
  }
  // Not vacuous: changed limits were found, and passed, many times over.
  expect(found).toBeGreaterThan(100)
})
