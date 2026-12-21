// The bigger is better guard's reviews: what its record files add up to, and the weekly line.
// Pure: it is handed what the files hold and answers counts and sentences, so the mod's tests,
// the review script (payload/hooks/lib/bigger-is-better-review.mjs) and the question the pairings
// feature words all count with the same code. Nothing it answers holds a path, a branch, a
// repository or a session: a label comes out only where it is one from the two fixed lists.
//
// Every count is a join a script can run over the lines the mod writes. A count whose line no
// module writes yet answers as not measured, never as zero.

import { among } from './kept-values.ts'
import { KINDS_OF_WORK, WHAT_IT_IS_FOR, isFields } from './offer-format-4.ts'
import { pairingName, samePairing, type KindOfWork, type Pairing, type PairingsRead, type WhatItIsFor } from './pairings-format-1.ts'
import { DIR_SHOWN, ERRORS, FORMAT, linesIn, type Lines } from './records.ts'

const DAY_MS = 24 * 60 * 60 * 1000
/** The days the weekly line looks back over. */
export const WEEK_DAYS = 7
/** A question the guard owes Dan counts as left unanswered once it has been due this long: the turn end asks it in its own session, so one older than this outlived that session. */
export const UNANSWERED_AFTER_MS = DAY_MS
/** A pairing with fewer picks than this prints as not yet measured. A test bar: it only chooses what is printed, and is not measured from the spread of picks yet (#4186). */
export const MIN_PICKS_TEST_BAR = 5

/** The kind of the line a refused first change writes, with the `subject` a would have held line carries. */
export const HOLD_KIND = 'held'
/** The variable that, set to anything but nothing or 0, switches the refusal at the first change off for the session it is set in. */
export const OFF_ENV = 'CLAUDE_BIGGER_IS_BETTER_OFF'
/** The kind of the line a session start writes where the off switch is set. */
export const OFF_KIND = 'switched-off'
/** The kind of the line a pass seeded for a job that predates the guard writes (#4185), with the job's `subject`. */
export const SEEDED_KIND = 'seeded'
const WOULD_HOLD_KIND = 'would-have-held'
/** The kind of the line written where a change that would have been refused was let through, with why. */
export const LET_THROUGH_KIND = 'let-through'
/** Kinds the review counts from that no module writes yet. A count resting on one answers as not measured until a line of it is read. */
export const NOT_WRITTEN_YET: readonly string[] = []
/** Every kind of line the review counts from, by the file it is written to. */
export const COUNTED_KINDS = {
  decisions: ['offered', 'picked', 'declined', 'claimed', 'exempt', 'released', 'paired', SEEDED_KIND, 'result', 'owed', 'owed-due', 'owed-answered', 'owed-typed'],
  events: ['loaded', OFF_KIND, 'refused', WOULD_HOLD_KIND, HOLD_KIND, LET_THROUGH_KIND, 'exemption-crossed', 'unseen-change', 'unjudged', 'owed-withdrawn', 'result-missing', 'offers-read', 'swept'],
  errors: ['error'],
} as const
/** How long Claude Code waits for a guard to answer before it refuses the call. */
export const GUARD_LIMIT_MS = 10_000
/** A read of the stored offers before a merge slower than this sends the weekly line by itself: half the limit, so it is said before merges are refused. */
export const SLOW_OFFERS_READ_MS = GUARD_LIMIT_MS / 2
/** The verdicts of a result the review counts by name. */
export const COUNTED_VERDICTS = ['met', 'short', 'unjudged', 'pending'] as const

/** The tool a session asks Dan about a pairing with, named here so the review can print the call. */
export const PAIRING_TOOL = 'mcp__bigger-is-better__pairing'

/**
 * One record file as it was found: what it holds in the order written, each piece as text or as
 * lines already read from it, or why there is none.
 */
export type Source = { state: 'read'; texts: Iterable<string | Lines> } | { state: 'missing' } | { state: 'unreadable'; why: string }
export type Records = { decisions: Source; events: Source; errors: Source }

/** What followed a hold of a subject, in the session it was held in. */
export type Holds = { measured: boolean; episodes: number; caught: number; late: number; falseHold: number; crossed: number; otherPass: number; unknownPick: number; nothing: number }
export type PairTally = {
  kindOfWork: KindOfWork
  whatItIsFor: WhatItIsFor
  asked: number
  bigger: number
  noneBigger: number
  declined: number
  followed: number
  biggerAgainst: number
  askedAgainst: number
  met: number
  short: number
  unjudged: number
  pending: number
  otherVerdict: number
  noResult: number
}
export type Tallies = {
  since: number | undefined
  now: number
  files: Record<keyof Records, { state: Source['state']; why?: string; lines: number; unread: number }>
  newer: number
  first: number | undefined
  last: number | undefined
  sessions: number
  loaded: number
  /** The session starts with the off switch set. */
  switchedOff: number
  /** The let through lines, by why the change was let through: a line is written once a session for a reason, a subject, what held it and a tool. */
  letThrough: { asleep: number; seeding: number; other: number }
  holds: Holds
  wouldHold: Holds
  offers: { refused: number; runs: number; caught: number; neverFollowed: number }
  pairs: PairTally[]
  unlabeled: number
  released: number
  /** Picks left out because their job was offered again and Dan answered the offer made in their place. */
  offeredAgain: number
  seeded: { measured: boolean; count: number }
  exempt: { byReason: [string, number][]; crossed: number }
  pairings: PairingsRead
  through: { pairing: Pairing; jobs: number }[]
  throughElsewhere: number
  unseen: { lines: number; files: number }
  /** The calls the watcher did not judge, each counted once however many lines it left, and those of them the end of a turn or of a session stopped waiting for. */
  neverJudged: { calls: number; atEnd: number }
  owed: { unanswered: number; overdue: number; notDue: number }
  /** Answers to a question asked with the session's recommendation, and those Dan chose as recommended; at the judge step, each of its two answers apart. */
  recommended: { answered: number; followed: number; judge: { met: number; metFollowed: number; notMet: number; notMetFollowed: number } }
  /** The times Dan typed in place of choosing, and the questions he typed at. The lines counted hold none of his words. */
  typed: { times: number; questions: number }
  mergesNoResult: number
  judged: { count: number; median: number; p90: number; max: number }
  /** The reads of the stored offers a merge judgment timed, and the slowest of them with how many offers it read. */
  offersRead: { count: number; slowest?: { ms: number; offers: number } }
  /** How full the store was at the newest clearing out that went through all of it, however long ago, and when that was. */
  store?: { chars: number; limit: number; at: number }
  errors: number
}

const text = (v: unknown): string | undefined => (typeof v === 'string' && v !== '' ? v : undefined)
// The offers whose pick a line says its offer was made in place of, from the line's `replaced` list.
const picksReplaced = (v: unknown): string[] => (Array.isArray(v) ? v.flatMap((x: unknown) => (isFields(x) && x.what === 'pick' && typeof x.offer === 'string' ? [x.offer] : [])) : [])
const timeOf = (v: unknown): number | undefined => {
  const s = text(v)
  if (s === undefined) return undefined
  const t = Date.parse(s)
  return Number.isNaN(t) ? undefined : t
}
const count = (v: unknown): number | undefined => (typeof v === 'number' && Number.isFinite(v) && v >= 0 ? v : undefined)
// A reason is printed only where it reads as one of the mod's own short labels.
const REASON = /^[a-z][a-z ]{0,39}$/

type Step =
  | { t: number; n: number; what: 'hold'; kind: string; subject: string; counted: boolean }
  | { t: number; n: number; what: 'claimed'; subject: string; offer: string }
  | { t: number; n: number; what: 'exempt' | 'pass'; subject: string }
  | { t: number; n: number; what: 'refused'; counted: boolean }
  | { t: number; n: number; what: 'offered' }

const noHolds = (measured: boolean): Holds => ({ measured, episodes: 0, caught: 0, late: 0, falseHold: 0, crossed: 0, otherPass: 0, unknownPick: 0, nothing: 0 })
const pairKey = (k: string, f: string) => `${k}\n${f}`

/**
 * The counts of the three record files, each read once. `since` leaves out what was written before
 * it; what a count joins to (the pick behind a claim, the answer to a question) is read from every
 * line whenever it was written. A line that is not one record, or names no kind, time or session,
 * is counted as unread and never dropped unseen.
 */
export const tally = (records: Records, pairings: PairingsRead, o: { now: number; since?: number }): Tallies => {
  const inWindow = (t: number) => (o.since === undefined || t >= o.since) && t <= o.now
  const found = (src: Source) => ({ state: src.state, ...(src.state === 'unreadable' ? { why: src.why } : {}), lines: 0, unread: 0 })
  const files: Tallies['files'] = { decisions: found(records.decisions), events: found(records.events), errors: found(records.errors) }
  const sessions = new Set<string>()
  const steps = new Map<string, Step[]>()
  let n = 0
  let newer = 0
  let first: number | undefined
  let last: number | undefined
  const step = (session: string, s: Step) => {
    const list = steps.get(session)
    if (list === undefined) steps.set(session, [s])
    else list.push(s)
  }
  const picks = new Map<string, { t: number; k: KindOfWork; f: WhatItIsFor; picked: string; recommended: unknown }>()
  const results = new Map<string, { t: number; verdict: unknown }>()
  const offeredInPlace = new Map<string, string>()
  const answeredOffers = new Set<string>()
  const declined = new Map<string, number>()
  const byReason = new Map<string, number>()
  const paired: { t: number; k: unknown; f: unknown }[] = []
  const owed = new Map<string, { kind: unknown; due: number | undefined }>()
  const answered = new Set<string>()
  const withdrawn = new Set<string>()
  const crossedAt = new Map<string, number[]>()
  const missing = new Map<string, number>()
  const times: number[] = []
  const seen = new Set<string>()
  const releases = new Set<string>()
  const patches = new Set<string>()
  let unlabeled = 0
  let released = 0
  let seeded = 0
  let loaded = 0
  let switchedOff = 0
  const letThrough = { asleep: 0, seeding: 0, other: 0 }
  let crossed = 0
  let errors = 0
  const unseen = { lines: 0, files: 0 }
  // Each call the watcher did not judge, and whether an end stopped waiting for it.
  const unjudgedCalls = new Map<string, boolean>()
  const recommended: Tallies['recommended'] = { answered: 0, followed: 0, judge: { met: 0, metFollowed: 0, notMet: 0, notMetFollowed: 0 } }
  let typedTimes = 0
  const typedAt = new Set<string>()
  const offersRead: Tallies['offersRead'] = { count: 0 }
  let store: Tallies['store']

  const each =(name: keyof Records, take: (kind: string, t: number, session: string, l: Record<string, unknown>) => void) => {
    const src = records[name]
    if (src.state !== 'read') return
    for (const body of src.texts) {
      const read = typeof body === 'string' ? linesIn(body) : body
      files[name].unread += read.unread
      for (const l of read.lines) {
        const kind = text(l.kind)
        const t = timeOf(l.at)
        const session = text(l.session)
        if (kind === undefined || t === undefined || session === undefined) {
          files[name].unread += 1
          continue
        }
        files[name].lines += 1
        if (typeof l.v === 'number' && l.v > FORMAT) newer += 1
        if (inWindow(t)) {
          sessions.add(session)
          if (first === undefined || t < first) first = t
          if (last === undefined || t > last) last = t
        }
        if (NOT_WRITTEN_YET.includes(kind)) seen.add(kind)
        take(kind, t, session, l)
      }
    }
  }

  each('decisions', (kind, t, session, l) => {
    const offer = text(l.offer)
    const subject = text(l.subject)
    if (kind === 'offered') {
      step(session, { t, n: n++, what: 'offered' })
      // The last offer made in place of a pick is the one the guard keeps for it.
      if (offer !== undefined) for (const old of picksReplaced(l.replaced)) offeredInPlace.set(old, offer)
    } else if (kind === 'picked' || kind === 'declined') {
      if (offer !== undefined) answeredOffers.add(offer)
      if (!among(KINDS_OF_WORK, l.kindOfWork) || !among(WHAT_IT_IS_FOR, l.whatItIsFor)) {
        if (inWindow(t)) unlabeled += 1
        return
      }
      if (kind === 'declined') {
        if (inWindow(t)) declined.set(pairKey(l.kindOfWork, l.whatItIsFor), (declined.get(pairKey(l.kindOfWork, l.whatItIsFor)) ?? 0) + 1)
      } else if (offer !== undefined && !picks.has(offer)) picks.set(offer, { t, k: l.kindOfWork, f: l.whatItIsFor, picked: text(l.picked) ?? '', recommended: l.recommended })
    } else if (kind === 'claimed') {
      if (subject !== undefined && offer !== undefined) step(session, { t, n: n++, what: 'claimed', subject, offer })
    } else if (kind === 'exempt') {
      if (subject !== undefined) step(session, { t, n: n++, what: 'exempt', subject })
      // Only an urgent patch's exemption names the question it owes. One handed to a dispatched agent
      // writes a second line naming the same question, and is one patch.
      const patch = text(l.owed)
      if (inWindow(t) && (patch === undefined || !patches.has(patch))) {
        if (patch !== undefined) patches.add(patch)
        const reason = typeof l.reason === 'string' && REASON.test(l.reason) ? l.reason : 'another reason'
        byReason.set(reason, (byReason.get(reason) ?? 0) + 1)
      }
    } else if (kind === 'released' || kind === 'paired' || kind === SEEDED_KIND) {
      if (subject !== undefined) step(session, { t, n: n++, what: 'pass', subject })
      if (kind === 'paired') paired.push({ t, k: l.kindOfWork, f: l.whatItIsFor })
      else if (inWindow(t)) {
        // A release and a dispatched agent's claim under it each write a line naming the offer, and are one release.
        if (kind === 'released' && (offer === undefined || !releases.has(offer))) {
          if (offer !== undefined) releases.add(offer)
          released += 1
        } else if (kind !== 'released') seeded += 1
      }
    } else if (kind === 'result') {
      if (offer !== undefined && (results.get(offer)?.t ?? -1) <= t) results.set(offer, { t, verdict: l.verdict })
    } else if (kind === 'owed') {
      const id = text(l.owed)
      // A worded question and a released job's are due from the moment they are kept; an urgent patch's comes due by a line of its own.
      if (id !== undefined && !owed.has(id)) owed.set(id, { kind: l.owedKind, due: l.owedKind === 'worded' || l.owedKind === 'released' ? t : undefined })
    } else if (kind === 'owed-due') {
      const q = owed.get(text(l.owed) ?? '')
      if (q !== undefined && q.due === undefined) q.due = t
    } else if (kind === 'owed-answered') {
      const id = text(l.owed)
      if (id !== undefined) answered.add(id)
      const advised = text(l.recommended)
      if (advised !== undefined && inWindow(t)) {
        const followed = text(l.chose) === advised
        recommended.answered += 1
        if (followed) recommended.followed += 1
        if (l.step === 'judge' && advised === 'met') {
          recommended.judge.met += 1
          if (followed) recommended.judge.metFollowed += 1
        } else if (l.step === 'judge' && advised === 'not-met') {
          recommended.judge.notMet += 1
          if (followed) recommended.judge.notMetFollowed += 1
        }
      }
    } else if (kind === 'owed-typed') {
      const id = text(l.owed)
      if (id !== undefined && inWindow(t)) {
        typedTimes += 1
        typedAt.add(id)
      }
    }
  })

  each('events', (kind, t, session, l) => {
    const subject = text(l.subject)
    const ms = count(l.ms)
    if (kind === 'loaded') {
      if (inWindow(t)) loaded += 1
    } else if (kind === OFF_KIND) {
      if (inWindow(t)) switchedOff += 1
    } else if (kind === LET_THROUGH_KIND) {
      const why = text(l.why)
      if (inWindow(t)) letThrough[why === 'asleep' ? 'asleep' : why === 'baseline-seeding' ? 'seeding' : 'other'] += 1
    } else if (kind === 'refused') step(session, { t, n: n++, what: 'refused', counted: inWindow(t) })
    else if (kind === HOLD_KIND || kind === WOULD_HOLD_KIND) {
      if (subject !== undefined) step(session, { t, n: n++, what: 'hold', kind, subject, counted: inWindow(t) })
      if (ms !== undefined && inWindow(t)) times.push(ms)
    } else if (kind === 'exemption-crossed') {
      if (inWindow(t)) crossed += 1
      if (subject !== undefined) crossedAt.set(subject, [...(crossedAt.get(subject) ?? []), t])
    } else if (kind === 'unseen-change') {
      if (inWindow(t)) {
        unseen.lines += 1
        unseen.files += count(l.count) ?? 0
        if (ms !== undefined) times.push(ms)
      }
    } else if (kind === 'unjudged') {
      if (inWindow(t)) {
        // One call can leave several lines: one at an end that stopped waiting, then one when its
        // judgment fails, or one for each checkout it could not read. A line naming no call counts by itself.
        const id = text(l.call)
        const key = id === undefined ? `line ${unjudgedCalls.size}` : `${text(l.session) ?? ''} ${id}`
        unjudgedCalls.set(key, (unjudgedCalls.get(key) ?? false) || l.why === 'end-wait-ran-out')
      }
    } else if (kind === 'owed-withdrawn') {
      const id = text(l.owed)
      if (id !== undefined) withdrawn.add(id)
    } else if (kind === 'result-missing') {
      const offer = text(l.offer)
      if (offer !== undefined && inWindow(t)) missing.set(offer, Math.max(missing.get(offer) ?? 0, t))
    } else if (kind === 'offers-read') {
      const offers = count(l.offers)
      if (ms !== undefined && offers !== undefined && inWindow(t)) {
        offersRead.count += 1
        if (offersRead.slowest === undefined || ms > offersRead.slowest.ms) offersRead.slowest = { ms, offers }
      }
    } else if (kind === 'swept') {
      // One cut short counted only the records it got to, so its figure is no size of the store.
      const chars = count(l.chars)
      const limit = count(l.limit)
      if (chars !== undefined && limit !== undefined && limit > 0 && l.short === false && t <= o.now && (store === undefined || t > store.at)) store = { chars, limit, at: t }
    }
  })

  each('errors', (_kind, t) => {
    if (inWindow(t)) errors += 1
  })

  const measured = (kind: string) => seen.has(kind) || !NOT_WRITTEN_YET.includes(kind)

  // What followed each hold, session by session, in the order the lines were written.
  const holds = noHolds(measured(HOLD_KIND))
  const wouldHold = noHolds(true)
  const offers = { refused: 0, runs: 0, caught: 0, neverFollowed: 0 }
  for (const list of steps.values()) {
    list.sort((a, b) => a.t - b.t || a.n - b.n)
    const open = new Map<string, { t: number; into: Holds }>()
    const close = (subject: string, how: (held: { t: number; into: Holds }) => void) => {
      for (const kind of [HOLD_KIND, WOULD_HOLD_KIND]) {
        const held = open.get(`${kind}\n${subject}`)
        if (held === undefined) continue
        open.delete(`${kind}\n${subject}`)
        how(held)
      }
    }
    let refusedRun = false
    for (const s of list) {
      if (s.what === 'hold') {
        const key = `${s.kind}\n${s.subject}`
        if (!s.counted || open.has(key)) continue
        const into = s.kind === HOLD_KIND ? holds : wouldHold
        into.episodes += 1
        open.set(key, { t: s.t, into })
      } else if (s.what === 'claimed') {
        const picked = picks.get(s.offer)?.t
        close(s.subject, held => {
          if (picked === undefined) held.into.unknownPick += 1
          else if (picked > held.t) held.into.caught += 1
          else held.into.late += 1
        })
      } else if (s.what === 'exempt') {
        const grew = (crossedAt.get(s.subject) ?? []).some(t => t >= s.t)
        close(s.subject, held => {
          if (grew) held.into.crossed += 1
          else held.into.falseHold += 1
        })
      } else if (s.what === 'pass') {
        close(s.subject, held => {
          held.into.otherPass += 1
        })
      } else if (s.what === 'refused') {
        if (!s.counted) continue
        offers.refused += 1
        if (!refusedRun) offers.runs += 1
        refusedRun = true
      } else if (refusedRun) {
        offers.caught += 1
        refusedRun = false
      }
    }
    for (const held of open.values()) held.into.nothing += 1
    if (refusedRun) offers.neverFollowed += 1
  }

  // A pick whose job was offered again, once Dan answered the offer made in its place, is the same
  // job as that answer: counted once, under the later offer where he picked there.
  let offeredAgain = 0
  for (const [old, by] of offeredInPlace) {
    const pick = picks.get(old)
    if (pick === undefined || !answeredOffers.has(by)) continue
    picks.delete(old)
    if (inWindow(pick.t)) offeredAgain += 1
  }

  // The picks, by pairing. A release and a seeded pass write no picked line, so neither is one.
  const pairs = new Map<string, PairTally>()
  const pairOf = (k: KindOfWork, f: WhatItIsFor): PairTally => {
    const key = pairKey(k, f)
    let p = pairs.get(key)
    if (p === undefined) {
      p = { kindOfWork: k, whatItIsFor: f, asked: 0, bigger: 0, noneBigger: 0, declined: 0, followed: 0, biggerAgainst: 0, askedAgainst: 0, met: 0, short: 0, unjudged: 0, pending: 0, otherVerdict: 0, noResult: 0 }
      pairs.set(key, p)
    }
    return p
  }
  for (const [offer, pick] of picks) {
    if (!inWindow(pick.t)) continue
    if (pick.picked === 'none-bigger-confirmed') pairOf(pick.k, pick.f).noneBigger += 1
    else if (pick.picked === 'asked' || pick.picked === 'bigger') {
      const p = pairOf(pick.k, pick.f)
      p[pick.picked] += 1
      if (pick.recommended === pick.picked) p.followed += 1
      else if (pick.recommended === 'asked') p.biggerAgainst += 1
      else if (pick.recommended === 'bigger') p.askedAgainst += 1
      if (pick.picked === 'bigger') {
        const r = results.get(offer)
        if (r === undefined) p.noResult += 1
        else if (among(COUNTED_VERDICTS, r.verdict)) p[r.verdict] += 1
        else p.otherVerdict += 1
      }
    } else unlabeled += 1
  }
  for (const k of KINDS_OF_WORK) for (const f of WHAT_IT_IS_FOR) if (declined.has(pairKey(k, f))) pairOf(k, f).declined = declined.get(pairKey(k, f)) ?? 0

  // The jobs each exempt pairing let through, from the day it was decided.
  const active = 'pairings' in pairings ? pairings.pairings : []
  const under = (j: { t: number; k: unknown; f: unknown }, p: Pairing) => samePairing({ kindOfWork: j.k, whatItIsFor: j.f }, p) && j.t >= Date.parse(`${p.decided}T00:00:00.000Z`) && j.t <= o.now
  const through = active.map(pairing => ({ pairing, jobs: paired.filter(j => under(j, pairing)).length }))
  const throughElsewhere = paired.filter(j => inWindow(j.t) && !active.some(p => under(j, p))).length

  let unanswered = 0
  let overdue = 0
  let notDue = 0
  for (const [id, q] of owed) {
    if (answered.has(id) || withdrawn.has(id)) continue
    if (q.due === undefined) notDue += 1
    else {
      unanswered += 1
      if (o.now - q.due >= UNANSWERED_AFTER_MS) overdue += 1
    }
  }
  let mergesNoResult = 0
  for (const [offer, t] of missing) if ((results.get(offer)?.t ?? -1) < t) mergesNoResult += 1

  times.sort((a, b) => a - b)
  const at = (share: number) => times[Math.min(times.length - 1, Math.max(0, Math.ceil(times.length * share) - 1))] ?? 0

  return {
    since: o.since,
    now: o.now,
    files,
    newer,
    first,
    last,
    sessions: sessions.size,
    loaded,
    switchedOff,
    letThrough,
    holds,
    wouldHold,
    offers,
    pairs: [...pairs.values()].sort((a, b) => b.asked + b.bigger + b.noneBigger - (a.asked + a.bigger + a.noneBigger) || pairingName(a).localeCompare(pairingName(b))),
    unlabeled,
    released,
    offeredAgain,
    seeded: { measured: measured(SEEDED_KIND), count: seeded },
    exempt: { byReason: [...byReason].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0])), crossed },
    pairings,
    through,
    throughElsewhere,
    unseen,
    neverJudged: { calls: unjudgedCalls.size, atEnd: [...unjudgedCalls.values()].filter(Boolean).length },
    owed: { unanswered, overdue, notDue },
    recommended,
    typed: { times: typedTimes, questions: typedAt.size },
    mergesNoResult,
    judged: { count: times.length, median: at(0.5), p90: at(0.9), max: times[times.length - 1] ?? 0 },
    offersRead,
    ...(store !== undefined ? { store } : {}),
    errors,
  }
}

/** The picks Dan gave for a pairing: each an answer in the dialog. */
export const picksOf = (p: PairTally): number => p.asked + p.bigger + p.noneBigger

const many = (n: number, one: string, more = `${one}s`) => `${n} ${n === 1 ? one : more}`
// A day in US Eastern time, as YYYY-MM-DD.
const day = (ms: number): string => new Intl.DateTimeFormat('en-CA', { timeZone: 'America/New_York', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date(ms))
/** The moment a day written as 2026-12-03 starts in US Eastern time, which is how the review prints its days; undefined for text that is no such day. */
export const dayStart = (written: string): number | undefined => {
  const parts = /^(\d{4})-(\d{2})-(\d{2})$/.exec(written)
  if (parts === null) return undefined
  const [y, m, d] = [Number(parts[1]), Number(parts[2]), Number(parts[3])]
  // Midnight there is four hours behind UTC in summer and five in winter.
  for (const hour of [4, 5]) {
    const t = Date.UTC(y, m - 1, d, hour)
    if (day(t) === written && day(t - 1) !== written) return t
  }
  return undefined
}

/** The file beside the records that holds when the weekly line last went out. The end of turn review writes it, never the mod. */
export const WEEKLY_STAMP = 'weekly-line.stamp'
const FILES = ['decisions', 'events', 'errors'] as const
// The pairing tool loads on demand, so the line says to load it before the call.
const callFor = (p: { kindOfWork: string; whatItIsFor: string }, asking: string) => `load ${PAIRING_TOOL} with ToolSearch, then call it with ${JSON.stringify({ kindOfWork: p.kindOfWork, whatItIsFor: p.whatItIsFor, asking })}`

const holdLines = (h: Holds, said: string): string[] => [
  `  ${said}: ${h.episodes}.`,
  `    then an offer and a pick before the claim (a catch): ${h.caught}`,
  `    then a claim of an offer picked earlier (a late claim): ${h.late}`,
  `    then an exemption that stayed under its bar (a false hold): ${h.falseHold}`,
  `    then an exemption that crossed its bar: ${h.crossed}`,
  `    then a release, an exempt pairing or a seeded pass: ${h.otherPass}`,
  `    then a claim whose pick is not in these records: ${h.unknownPick}`,
  `    nothing followed in that session: ${h.nothing}`,
]

/** The review as it is printed: counts and the two fixed lists' labels, and nothing else a record held. */
export const reviewLines = (t: Tallies): string[] => {
  const out: string[] = ['Bigger is better review']
  const files = FILES.map(name => ({ name, ...t.files[name] }))
  if (files.every(f => f.state === 'missing')) return [...out, `No record file is in ${DIR_SHOWN}: the mod has never started on this Mac.`]
  const span = t.first !== undefined && t.last !== undefined ? ` from ${day(t.first)} to ${day(t.last)} (days in US Eastern time)` : ''
  out.push(`Counted: ${files.map(f => `${many(f.lines, `${f.name} line`)}`).join(', ')}${span}, in ${many(t.sessions, 'session')}${t.since !== undefined ? `, since ${day(t.since)}` : ''}.`)
  for (const f of files) {
    if (f.state === 'unreadable') out.push(`NOT COUNTED: the ${f.name} file could not be read (${f.why ?? 'no reason given'}), so every count that rests on it is missing below.`)
    if (f.state === 'missing') out.push(`There is no ${f.name} file yet.`)
    if (f.unread > 0) out.push(`${many(f.unread, `line of the ${f.name} file`, `lines of the ${f.name} file`)} did not read as a record and ${f.unread === 1 ? 'was' : 'were'} left out.`)
  }
  if (t.newer > 0) out.push(`${many(t.newer, 'line')} came from a later format than this script reads, and ${t.newer === 1 ? 'was' : 'were'} counted for what it knows.`)
  out.push(t.loaded > 0 ? `The mod loaded in ${many(t.loaded, 'session start')}.` : 'The mod never started: no session start is recorded.')
  if (t.switchedOff > 0) out.push(`Its refusal at the first change was switched off in ${t.switchedOff} of those session starts (${OFF_ENV} was set).`)

  out.push('', 'At the first change')
  out.push(...holdLines(t.holds, 'Held'))
  out.push(...holdLines(t.wouldHold, 'Would have held, recording only'))
  // Each is a change that ran, so the watcher counted it under would have held too.
  out.push(
    `  Let through where it would have held: ${t.letThrough.asleep} while the Mac was asleep, ${t.letThrough.seeding} while this Mac's baseline was being seeded${t.letThrough.other > 0 ? `, ${t.letThrough.other} for a reason this script does not know` : ''}.`,
  )

  out.push('', 'At the offer')
  out.push(`  Offers refused: ${t.offers.refused}, in ${many(t.offers.runs, 'run')}. Followed by an accepted offer in that session (a catch): ${t.offers.caught}. Never followed: ${t.offers.neverFollowed}.`)
  out.push('  Offers wrongly refused: not measured (no line records one).')

  out.push('', 'Picks by pairing')
  if (!t.pairs.length) out.push('  No pick is recorded.')
  for (const p of t.pairs) {
    const picks = picksOf(p)
    const declined = p.declined > 0 ? ` Refused a claim of no bigger version: ${p.declined}.` : ''
    if (picks < MIN_PICKS_TEST_BAR) {
      out.push(`  ${pairingName(p)}: not yet measured (${many(picks, 'pick')}, under the test bar of ${MIN_PICKS_TEST_BAR}).${declined}`)
      continue
    }
    const two = p.asked + p.bigger
    out.push(
      `  ${pairingName(p)}: ${many(picks, 'pick')}. Asked for ${p.asked}, bigger ${p.bigger}, no bigger version confirmed ${p.noneBigger}.` +
        ` Followed the recommendation in ${p.followed} of ${two} (bigger against it ${p.biggerAgainst}, asked for against it ${p.askedAgainst}).` +
        ` Bigger picks: ceiling met ${p.met}, short ${p.short}, not judged ${p.unjudged}, still pending ${p.pending}, no result yet ${p.noResult}${p.otherVerdict > 0 ? `, another verdict ${p.otherVerdict}` : ''}.${declined}`,
    )
  }
  if (t.unlabeled > 0) out.push(`  ${many(t.unlabeled, 'answer')} carried a label outside the two lists, or no pick, and ${t.unlabeled === 1 ? 'is' : 'are'} in no pairing.`)
  out.push(`  Left out of the picks: ${many(t.released, 'release')}, ${t.seeded.measured ? many(t.seeded.count, 'seeded pass', 'seeded passes') : 'seeded passes not measured (nothing writes a line for one yet)'}, ${many(t.offeredAgain, 'pick')} whose job was offered again.`)

  out.push('', 'Exemptions')
  out.push(`  By reason: ${t.exempt.byReason.length ? t.exempt.byReason.map(([reason, n]) => `${reason} ${n}`).join(', ') : 'none recorded'}.`)
  out.push(`  Crossed their bar: ${t.exempt.crossed}.`)

  out.push('', 'Exempt pairings')
  if ('unread' in t.pairings) out.push(`  NOT READ: the pairings file does not read (${t.pairings.unread}), so no pairing is exempt until it does.`)
  else if (!t.through.length) out.push('  None is exempt.')
  for (const { pairing, jobs } of t.through)
    out.push(`  ${pairingName(pairing)}, decided ${pairing.decided} (issue #${pairing.issue}): ${many(jobs, 'job')} let through. To have Dan asked whether to switch it back: ${callFor(pairing, 'switch back')}`)
  if (t.throughElsewhere > 0) out.push(`  ${many(t.throughElsewhere, 'job')} went through under an exemption that is no longer in the file.`)
  const offerable = t.pairs.filter(p => picksOf(p) >= MIN_PICKS_TEST_BAR && !t.through.some(l => samePairing(l.pairing, p)))
  for (const p of offerable) out.push(`  ${pairingName(p)} has ${many(picksOf(p), 'pick')}, at or over the test bar. To have Dan asked whether to exempt it: ${callFor(p, 'exempt')}`)

  out.push('', 'Also')
  out.push(`  Changes seen only afterwards: ${many(t.unseen.lines, 'time')}, ${many(t.unseen.files, 'file')}.`)
  out.push(`  Calls the watcher never judged: ${t.neverJudged.calls}${t.neverJudged.atEnd > 0 ? `, of them ${t.neverJudged.atEnd} still unjudged when their turn or session ended` : ''}.`)
  out.push(`  Questions owed to Dan and unanswered: ${t.owed.unanswered} (${t.owed.overdue} for over a day), and ${t.owed.notDue} not yet due.`)
  const r = t.recommended
  out.push(r.answered > 0 ? `  Answers the session recommended to Dan: ${r.answered} answered, ${r.followed} as recommended.` : '  Answers the session recommended to Dan: none answered in this period.')
  if (r.judge.met + r.judge.notMet > 0)
    out.push(
      `  Where the guard could not judge a result: the session recommended "it met it" ${many(r.judge.met, 'time')} and Dan chose it ${many(r.judge.metFollowed, 'time')}, and "partly or no" ${many(r.judge.notMet, 'time')} and Dan chose it ${many(r.judge.notMetFollowed, 'time')}.`,
    )
  out.push(
    t.typed.times > 0
      ? `  Dan typed in place of choosing: ${many(t.typed.times, 'time')}, at ${many(t.typed.questions, 'question')}. His words are kept in the guard's store on this Mac and in no record this review reads.`
      : '  Dan typed in place of choosing: 0 times.',
  )
  out.push(`  Merges of a bigger pick with no result: ${t.mergesNoResult}.`)
  out.push(
    t.judged.count > 0
      ? `  Judgement time: ${many(t.judged.count, 'timed call')}, median ${t.judged.median} ms, 9 in 10 within ${t.judged.p90} ms, longest ${t.judged.max} ms. A call is timed only where it wrote a would have held line or a change seen afterwards.`
      : '  Judgement time: not measured (no line in these records carries a time).',
  )
  const slowest = t.offersRead.slowest
  out.push(
    slowest !== undefined
      ? `  Reads of the stored offers before a merge: ${t.offersRead.count} timed, the slowest ${slowest.ms} ms over ${many(slowest.offers, 'offer')}.`
      : '  Reads of the stored offers before a merge: not measured (no merge was judged against stored offers in these records).',
  )
  const days = t.store === undefined ? 0 : Math.floor((t.now - t.store.at) / DAY_MS)
  out.push(
    t.store !== undefined
      ? `  The guard's store: ${t.store.chars.toLocaleString('en-US')} of the ${t.store.limit.toLocaleString('en-US')} characters it can hold (${Math.round((t.store.chars / t.store.limit) * 100)}%), read ${days === 0 ? 'today' : `${many(days, 'day')} ago`}, when it last moved finished records out to its archive file.`
      : "  The guard's store: not measured (no clearing out of it went through the whole store in these records).",
  )
  out.push(`  Errors of the mod's own: ${t.errors}.`)
  return out
}

/**
 * Where the weekly line starts counting: a week back, or the moment the last one went out when
 * that is further back, so nothing written between two lines more than a week apart is left out.
 * A last time that is no time, or is ahead of now, is not used.
 */
export const weeklySince = (now: number, last?: number): number => {
  const week = now - WEEK_DAYS * DAY_MS
  return last !== undefined && Number.isFinite(last) && last > 0 && last < week ? last : week
}

/** The command that prints the review on a Mac, as the weekly line and the skill hand it over. */
export const REVIEW_COMMAND = 'node --experimental-strip-types --no-warnings ~/.claude/hooks/lib/bigger-is-better-review.mjs'

const TAIL = `Ask this session to run the review and go through these with you: ${REVIEW_COMMAND}`

/**
 * The weekly line, or null on a week with nothing for Dan to look into. It speaks for a mod that
 * never started, which is what keeps a silent week meaning a healthy one, and for session starts
 * with the refusal switched off, errors, calls the
 * watcher never judged, questions left unanswered, merges with no result, exemptions over their
 * bar, a file that cannot be read and a read of the stored offers before a merge slower than
 * SLOW_OFFERS_READ_MS. A line that goes out names the slowest such read.
 */
export const weeklyLine = (records: Records, now: number, last?: number): string | null => {
  const since = weeklySince(now, last)
  const days = Math.ceil((now - since) / DAY_MS)
  const t = tally(records, { pairings: [] }, { now, since })
  const HEAD = `Bigger is better guard, the last ${days} days on this Mac:`
  const parts: string[] = []
  if (t.files.events.state === 'missing') parts.push('the mod never started here: it has written no record of a session start, so nothing is offered or counted. Check it is installed with claude-sync status')
  else if (t.files.events.state === 'read' && t.loaded === 0)
    parts.push(`the mod has recorded no session start in ${days} days. If a session was started here in that time, it is not loading: check it is installed with claude-sync status`)
  for (const name of FILES) if (t.files[name].state === 'unreadable') parts.push(`its ${name} file could not be read (${t.files[name].why ?? 'no reason given'}), so what rests on it is not counted`)
  if (t.switchedOff > 0) parts.push(`${many(t.switchedOff, 'session start')} with its refusal at the first change switched off (${OFF_ENV} was set)`)
  if (t.errors > 0) parts.push(`${many(t.errors, 'error')} of its own, kept in ${DIR_SHOWN}/${ERRORS}`)
  if (t.neverJudged.calls > 0) parts.push(`${many(t.neverJudged.calls, 'call')} it watched and never judged`)
  if (t.owed.overdue > 0) parts.push(`${many(t.owed.overdue, 'question')} it owes you unanswered for over a day`)
  if (t.mergesNoResult > 0) parts.push(`${many(t.mergesNoResult, 'merge')} of a bigger pick with no result recorded`)
  if (t.exempt.crossed > 0) parts.push(`${many(t.exempt.crossed, 'exemption')} that grew past ${t.exempt.crossed === 1 ? 'its' : 'their'} bar`)
  const slowest = t.offersRead.slowest
  const slowRead = slowest !== undefined && slowest.ms > SLOW_OFFERS_READ_MS
  if (slowest !== undefined && slowRead)
    parts.push(`its slowest read of the stored offers before a merge took ${slowest.ms} ms over ${many(slowest.offers, 'offer')}, more than half the ${GUARD_LIMIT_MS} ms Claude Code gives a guard to answer before it refuses the merge`)
  // A read under the bar is nothing to look into on its own, so it is named only on a line going out anyway.
  const named = slowest !== undefined && !slowRead ? ` Its slowest read of the stored offers before a merge took ${slowest.ms} ms over ${many(slowest.offers, 'offer')}.` : ''
  return parts.length ? `${HEAD} ${parts.join('; ')}.${named} ${TAIL}` : null
}
