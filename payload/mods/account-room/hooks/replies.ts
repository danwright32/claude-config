// Which limits a session may file under its account (#3979), pure so the rule is tested alone.
//
// Claude Code holds one set of rate limits for the whole process, a reply names no account, and the
// only account a mod can read is the login file's. So a figure is this account's only when the
// limits were seen to change between two steps of one loop while every request under way had been
// sent since the mod last saw which account the session is on. The caller then looks at the login
// file once more before it saves anything.
//
// A loop is the main conversation or one subagent. Its steps are the points just before it sends a
// request (a turn's start, a tool result stored) and its turn's end: by a step the reply to the
// request before it is whole, so nothing here depends on when, inside a reply, Claude Code takes
// its limits in. A reply row is never a step. A request refused at the limit has no row at all and
// is covered the same way, by its loop's end.
//
// Not covered, because no event reaches a mod for it: a request of no loop (a background call), and
// one sent before this build was loaded whose loop has not been heard of yet.

/** A loop's request under way: when the mod last saw the account before it, and the limits held as it went. */
export type Heard<H> = {
  /** How many times the account had been seen to change when the request went, or UNKNOWN. */
  era: number
  tick: number
  /** When the request went, which is no later than anything its reply reported. */
  at: number
  /** When the loop was last heard from, a reply row included. */
  heardAt: number
  /** The limits held just after it went; absent until the caller has read them. */
  held?: H
}

/**
 * Every loop with a request under way. `tick` orders what was heard, and `settledAfter` is the last
 * tick at which a request that may have been another account's was still able to land its limits.
 * `ended` is each loop whose end was heard and which has taken no step since, with when it ended.
 */
export type Loops<H> = { era: number; tick: number; settledAfter: number; ready: Record<string, Heard<H>>; ended: Record<string, number> }

/**
 * What a step allows: if the limits held now differ from `since`, they were reported to this
 * session's account, at `at` or later.
 */
export type Take<H> = { since: H; at: number }

/** A loop silent this long is taken as over: no request stays unanswered, without a row, for longer. */
export const STALE_MS = 15 * 60_000

const UNKNOWN = -1
const own = (o: object, k: string) => Object.prototype.hasOwnProperty.call(o, k)

export const noLoops = <H,>(): Loops<H> => ({ era: 0, tick: 0, settledAfter: 0, ready: {}, ended: {} })

/** The account was seen to change: every request already under way may be the old account's. */
export const accountMoved = <H,>(l: Loops<H>): Loops<H> => ({ ...l, era: l.era + 1, tick: l.tick + 1, settledAfter: l.tick + 1 })

/**
 * A reply row was stored for a loop. A loop not heard of before has a request under way that
 * nobody saw go, so it is held as one of an unknown account until its next step. A loop whose end
 * was heard has none: every request follows a step, and by its end the reply before it was whole,
 * so a row stored after the end holds nothing up.
 */
export const replyArrived = <H,>(l: Loops<H>, loop: string, now: number): Loops<H> => {
  const r = own(l.ready, loop) ? l.ready[loop] : undefined
  if (!r && own(l.ended, loop)) return l
  const tick = l.tick + 1
  return { ...l, tick, ready: { ...l.ready, [loop]: r ? { ...r, heardAt: now } : { era: UNKNOWN, tick, at: now, heardAt: now } } }
}

const step = <H,>(l: Loops<H>, loop: string, now: number, kind: 'first' | 'next' | 'end'): { loops: Loops<H>; take?: Take<H> } => {
  const tick = l.tick + 1
  const was = own(l.ready, loop) ? l.ready[loop] : undefined
  // A turn's first request follows no other of its loop. Any other step ends a request, and one
  // not known to be this account's may have landed its limits at any moment up to now.
  const settles = was ? was.era !== l.era : kind !== 'first'
  const ready = { ...l.ready }
  delete ready[loop]
  if (kind !== 'end') ready[loop] = { era: l.era, tick, at: now, heardAt: now }
  const ended = { ...l.ended }
  delete ended[loop]
  if (kind === 'end') ended[loop] = now
  const loops: Loops<H> = { era: l.era, tick, settledAfter: settles ? tick : l.settledAfter, ready, ended }
  const clear = !!was && was.era === l.era && was.tick >= l.settledAfter && own(was, 'held') && Object.values(ready).every(r => r.era === l.era)
  return clear ? { loops, take: { since: was.held as H, at: was.at } } : { loops }
}

/** A loop is about to send a request: at its turn's start, or after a tool result was stored. */
export const requestAhead = <H,>(l: Loops<H>, loop: string, now: number, isTurnStart: boolean) => step(l, loop, now, isTurnStart ? 'first' : 'next')

/** A loop's turn is over. */
export const loopEnded = <H,>(l: Loops<H>, loop: string, now: number) => step(l, loop, now, 'end')

/** The limits held just after the request a loop made at `tick` went; ignored once that request is over. */
export const holding = <H,>(l: Loops<H>, loop: string, tick: number, held: H): Loops<H> => {
  const r = own(l.ready, loop) ? l.ready[loop] : undefined
  return r && r.tick === tick ? { ...l, ready: { ...l.ready, [loop]: { ...r, held } } } : l
}

/**
 * The loops without those silent for longer than STALE_MS, so a loop whose end was never heard
 * cannot hold every later figure back. One dropped that was not known to be this account's may
 * have landed its limits at any moment up to now. An end heard that long ago is forgotten too, so
 * the record of ended loops stays small; a row for such a loop is then one of a loop not heard of.
 */
export const expire = <H,>(l: Loops<H>, now: number): Loops<H> => {
  const gone = Object.entries(l.ready).filter(([, r]) => now - r.heardAt > STALE_MS)
  const forgotten = Object.entries(l.ended).filter(([, at]) => now - at > STALE_MS)
  if (!gone.length && !forgotten.length) return l
  const ended = { ...l.ended }
  for (const [loop] of forgotten) delete ended[loop]
  if (!gone.length) return { ...l, ended }
  const ready = { ...l.ready }
  for (const [loop] of gone) delete ready[loop]
  const tick = l.tick + 1
  return { era: l.era, tick, settledAfter: gone.some(([, r]) => r.era !== l.era) ? tick : l.settledAfter, ready, ended }
}
