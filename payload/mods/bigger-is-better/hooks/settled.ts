// What leaves the bigger is better guard's store, and when: the removal rule of every key the guard
// writes, in one table, and the one clearing out that applies them. A record that is settled (no
// hold, pass or question of Dan's still reads it) is written to the archive file and then removed.
//
// The store holds a fixed number of characters and refuses every write once it is full, so nothing
// may stay in it for want of a rule: a write to a key with no rule in the table throws.
//
// It imports no feature of the guard, since every feature writes through versions.ts, which calls
// this module. A feature hands over the reader of its own records with `reads`, and the rules here
// judge what those readers give back, so a record is judged by nothing but the code that reads it.
//
// A caller can rely on: a record that does not read, or whose reader is not loaded, never leaving,
// and holding back every record it could be naming; a record leaving only once its archive line is
// written, and only at the version it was judged at; records that read each other leaving as one
// set, an offer after everything that names it, so a set another write cut short leaves nothing
// naming a record that is gone; and `clearedOut` throwing where the store fails, with nothing
// removed that was not archived first.

import type { EngineInterface } from 'claude-code'
import type {} from '../types/index.d.ts'
import { GUARD_SAID } from './feature.ts'
import { isFields } from './offer-format-4.ts'
import { ARCHIVE_KEEP_DAYS, archivePruned, archivedAway, event } from './records.ts'
import { openSessions } from './sessions.ts'
import { step } from './step.ts'
import { deleteAt, readAt, wrote, wroteAt } from './store-calls.ts'

const DAY_MS = 24 * 60 * 60 * 1000
/** The characters the store can hold, as Claude Code counts them: the whole store as one JSON text. */
export const STORE_LIMIT = 4_194_304
/** The share of STORE_LIMIT past which a session is told the store is filling. */
export const STORE_WARN_SHARE = 0.8
/** The days an offer nobody picked up, a pass that ended and a dispatch are kept while their session is still open. */
export const KEEP_DAYS = 14
/** The days an answered question is kept, so the session that asked can still read the answer back. */
export const ANSWERED_KEEP_DAYS = 1
/** How long a session has been seen closed before its records count as settled: a session quit and resumed within it finds them. */
export const CLOSED_KEEP_MS = DAY_MS
/** The store is cleared out once in this long, unless a write finds it full. */
export const SWEEP_EVERY_MS = DAY_MS
/** How many days a lasting pass may go unused before the log says so. It ends no pass until the measured number is set (#4186). */
export const PASS_IDLE_DAYS_TEST_BAR = 14
/** When the store was last cleared out whole, by the guard's clock. */
export const SWEPT_KEY = 'sweep:last'
/** What the clearing out keeps between runs: who is clearing out now, how full the store was, and when each session was first seen closed. */
export const SETTLED_KEY = 'sweep:settled'
// A clearing out that has not finished in this long is taken for stopped, and another may start.
const LEASE_MS = 30 * 60 * 1000
// How long a clearing out may take on the path of a write that found the store full: a hook has
// GUARD_LIMIT_MS (review.ts) to answer, and the write is still to be tried again inside it.
const RELIEF_MS = 4_000
// Records written to the archive by one call, so a first clearing out starts a few programs and not thousands.
const CHUNK = 40

// ---- What a feature's reader hands over ----

/** A pass: `bigger` where it was claimed under a pick of the bigger version, `at` as the record words when it was kept. */
export type PassView = { subject: string; lasting: boolean; session: string; at: string; kind: string; live: boolean; endedAt?: number; usedAt: number; offer?: string; bigger: boolean }
/** An offer: `bigger` where Dan picked its bigger version, `sessions` the one that made it and the one he answered in. */
export type OfferView = { state: 'pending' | 'picked' | 'declined'; bigger: boolean; touchedAt: number; sessions: string[] }
/** A result: `settled` where nothing of it waits on Dan, and each question of his it names, with whether his answer was copied into it. */
export type ResultView = { settled: boolean; touchedAt: number; questions: { owed: string; answered: boolean }[] }
/** The record beside a result: each entry of words Dan typed, as the record of what he was shown names one, and the question of its judge step. */
export type AskedView = { typed: string[]; questions: { owed: string; answered: boolean }[] }
/** The jobs claimed under an offer. */
export type ClaimedView = { jobs: { subject: string; bigger: boolean; ended: boolean; session: string; at: number }[] }
/** A pick offered again: the offer that replaced it. */
export type ReplacedView = { by: string; at: number; session: string }
/** A dispatch, with every offer it names. */
export type DispatchView = { at: number; session: string; offers: string[] }
/** What an agent's branch is built under: the offer it was released from, or the urgent patch's question. */
export type HandedView = { subject: string; lasting: boolean; session: string; at: string; released?: string; urgent?: string }
/** A question owed to Dan. */
export type OwedView = { kind: string; subject: string; session: string; offer?: string; answeredAt?: number; due: boolean }
export type Views = {
  pass: PassView
  offer: OfferView
  result: ResultView
  asked: AskedView
  claimed: ClaimedView
  replaced: ReplacedView
  dispatch: DispatchView
  handed: HandedView
  owed: OwedView
  pairingAsk: { question: string }
  shown: { shown: string[] }
  page: { at: number; session: string }
  built: { root: string }
}
type Reader<K extends keyof Views> = (id: string, value: unknown) => Views[K] | undefined

const READERS: { [K in keyof Views]?: Reader<K> } = {}
/**
 * Hands over the reader of one kind of record: what the store holds under a key of that kind, as
 * the rules here judge it, or undefined where it does not read. `id` is the key past its prefix.
 */
export const reads = <K extends keyof Views>(kind: K, reader: Reader<K>): void => {
  ;(READERS as Record<string, unknown>)[kind] = reader
}

// ---- The table ----

type Kind = keyof Views | 'kept' | 'retired'
/** How a record leaves the store: archived by a rule of its own, archived with the offer it belongs to, never, or removed as a key no longer written. */
export type Removal = 'archived when settled' | 'archived with its offer' | 'never' | 'removed'
/** The removal rule of one key, or of every key that begins with `key` where `whole` is not set. */
export type Rule = { key: string; whole?: true; kind: Kind; removal: Removal; when: string }

/**
 * Every key the guard writes to its store, with how a record under it leaves. A key is matched
 * whole first, then by what it begins with. A write to a key not listed here throws (versions.ts).
 */
export const REMOVAL_RULES: readonly Rule[] = [
  {
    key: 'pass:',
    kind: 'pass',
    removal: 'archived when settled',
    when: 'It ended, or it is for one session and was left unused, KEEP_DAYS ago or by a session since closed; and a claim under a bigger pick has its result settled, no urgent patch still waits on its merge, and each offer with a bigger job on its subject not yet ended leaves with it. A pass that lasts as its branch does never leaves while it passes.',
  },
  {
    key: 'offer:',
    kind: 'offer',
    removal: 'archived when settled',
    when: 'Dan answered it, it was last touched KEEP_DAYS ago or its sessions have closed, any result under it is settled with what he typed shown to him, and no pass, dispatch, question or agent branch still names it. One he has not answered leaves only once its session has closed, and a pick of the bigger version with no result never leaves unless it was offered again and answered.',
  },
  { key: 'result:', kind: 'result', removal: 'archived with its offer', when: 'With the offer it is the result of, or by the same rule where that offer is gone.' },
  { key: 'resultAsked:', kind: 'asked', removal: 'archived with its offer', when: 'With the result it is kept beside, without the words Dan typed.' },
  { key: 'claimed:', kind: 'claimed', removal: 'archived with its offer', when: 'With the offer its jobs were claimed under, once no pass is left on any of their subjects.' },
  { key: 'replaced:', kind: 'replaced', removal: 'archived with its offer', when: 'With the pick it says was offered again; the offer that replaced it stays as long.' },
  { key: 'page:', kind: 'page', removal: 'archived with its offer', when: 'With the offer the page explains.' },
  { key: 'dispatch:', kind: 'dispatch', removal: 'archived when settled', when: 'KEEP_DAYS after it was recorded, or once its session has closed.' },
  { key: 'handed:', kind: 'handed', removal: 'archived when settled', when: 'KEEP_DAYS after it was kept, once the pass kept beside it no longer passes, and for an urgent patch once its question is answered, due or gone.' },
  {
    key: 'owed:',
    kind: 'owed',
    removal: 'archived when settled',
    when: 'ANSWERED_KEEP_DAYS after Dan answered it, once every result that names it holds his answer, no released job still passes on its subject, and the offer it is about reads. One he has not answered never leaves. His typed words are left out of the archive line.',
  },
  { key: 'pairing-ask:', kind: 'pairingAsk', removal: 'archived when settled', when: 'Once the question it points to is answered or gone.' },
  { key: 'built-on-no-branch:', kind: 'built', removal: 'archived when settled', when: 'Once the worktree it names is no longer on disk: one made again at that path is another worktree.' },
  { key: 'published:', kind: 'kept', removal: 'never', when: 'A published page stays published, so the record of who published it stays.' },
  { key: 'merged-sought', whole: true, kind: 'kept', removal: 'never', when: 'One record, which its own writer prunes of every subject not asked about for a day.' },
  { key: 'baseline:seeded', whole: true, kind: 'kept', removal: 'never', when: 'One record: the day each repository was first seeded.' },
  { key: 'unguarded:said', whole: true, kind: 'kept', removal: 'never', when: 'One record: the sessions already named as unguarded.' },
  { key: 'typedShown', whole: true, kind: 'shown', removal: 'never', when: 'One record: which of his typed words Dan has been shown.' },
  { key: SWEPT_KEY, whole: true, kind: 'kept', removal: 'never', when: 'One record: when the store was last cleared out.' },
  { key: SETTLED_KEY, whole: true, kind: 'kept', removal: 'never', when: 'One record: what the clearing out keeps between runs.' },
  { key: 'sweep:dispatches', whole: true, kind: 'retired', removal: 'removed', when: 'At the next clearing out: nothing writes or reads it any more.' },
]

/** The rule a store key falls under, or undefined for a key the table does not list. */
export const ruleOf = (key: string): Rule | undefined => REMOVAL_RULES.find(r => r.whole && r.key === key) ?? REMOVAL_RULES.find(r => !r.whole && key.startsWith(r.key))

/** Throws for a key with no removal rule: a record nothing ever removes fills the store for good. */
export const declared = (key: string): void => {
  if (ruleOf(key) === undefined) throw new Error(`the store key ${JSON.stringify(key).slice(0, 80)} has no removal rule in settled.ts, so nothing would ever take what is kept under it out of the store`)
}

// ---- The rules ----

type Rec = { key: string; value: unknown }
type Group = { offerKey?: string; besides: string[]; unread: boolean; offer?: OfferView; result?: ResultView; asked?: AskedView; claimed?: ClaimedView; replaced?: ReplacedView; page?: Views['page'] }
type Node = { keys: string[]; last: string[]; ok: boolean; needs: string[] }

/** What a judging is made at: the time, this session, the sessions open now (null where they could not be read) and when each other session was first seen closed. */
export type JudgedAt = { now: number; mine: string; open: ReadonlySet<string> | null; closed: Readonly<Record<string, string>> }
/**
 * What a judging found: the keys that may leave, in sets that leave together and in the order to
 * remove them; how many records did not read; when each session a record names was first seen
 * closed; every pass that read; and each record of a worktree, which leaves if its folder is gone.
 */
export type Judged = { bundles: string[][]; unread: number; closed: Record<string, string>; passes: PassView[]; onDisk: { key: string; root: string }[] }

/**
 * Which of `records` are settled at `at`. Pure. A record that does not read stays, and so does
 * everything it could be naming: a pass, a record of claimed jobs or of an agent's branch that
 * does not read holds every pass and offer; a dispatch or a replaced pick, every offer; a question,
 * every pass, offer and agent branch; a result, its own offer and every question.
 */
export const judged = (records: readonly Rec[], at: JudgedAt): Judged => {
  const aged = (ms: number) => at.now - ms > KEEP_DAYS * DAY_MS
  const passes: { key: string; v: PassView }[] = []
  const groups = new Map<string, Group>()
  const group = (id: string): Group => {
    let g = groups.get(id)
    if (g === undefined) groups.set(id, (g = { besides: [], unread: false }))
    return g
  }
  const dispatches: { key: string; v: DispatchView }[] = []
  const handed: { key: string; v: HandedView }[] = []
  const asks: { key: string; v: { question: string } }[] = []
  const owed = new Map<string, { key: string; v: OwedView }>()
  const retired: string[] = []
  const onDisk: { key: string; root: string }[] = []
  let shown: ReadonlySet<string> | undefined
  let unread = 0
  const held = { passes: false, groups: false, handed: false, owed: false, asks: false }

  for (const r of records) {
    const rule = ruleOf(r.key)
    if (rule === undefined || rule.kind === 'kept') continue
    const id = r.key.slice(rule.key.length)
    const read = <K extends keyof Views>(kind: K): Views[K] | undefined => {
      const v = READERS[kind]?.(id, r.value)
      if (v === undefined) unread += 1
      return v
    }
    if (rule.kind === 'retired') retired.push(r.key)
    else if (rule.kind === 'shown') shown = new Set(read('shown')?.shown ?? [])
    else if (rule.kind === 'built') {
      const v = read('built')
      if (v !== undefined) onDisk.push({ key: r.key, root: v.root })
    } else if (rule.kind === 'pass') {
      const v = read('pass')
      if (v !== undefined) passes.push({ key: r.key, v })
      else held.passes = held.groups = held.handed = true
    } else if (rule.kind === 'dispatch') {
      const v = read('dispatch')
      if (v !== undefined) dispatches.push({ key: r.key, v })
      else held.groups = true
    } else if (rule.kind === 'handed') {
      const v = read('handed')
      if (v !== undefined) handed.push({ key: r.key, v })
      else held.passes = held.groups = true
    } else if (rule.kind === 'owed') {
      const v = read('owed')
      if (v !== undefined) owed.set(id, { key: r.key, v })
      else held.passes = held.groups = held.handed = held.asks = true
    } else if (rule.kind === 'pairingAsk') {
      const v = read('pairingAsk')
      if (v !== undefined) asks.push({ key: r.key, v })
    } else {
      const g = group(id)
      if (rule.kind === 'offer') g.offerKey = r.key
      else g.besides.push(r.key)
      const v = read(rule.kind)
      if (v === undefined) {
        g.unread = true
        if (rule.kind === 'result') held.owed = true
        if (rule.kind === 'claimed') held.passes = true
        if (rule.kind === 'replaced') held.groups = true
      } else if (rule.kind === 'offer') g.offer = v as OfferView
      else if (rule.kind === 'result') g.result = v as ResultView
      else if (rule.kind === 'asked') g.asked = v as AskedView
      else if (rule.kind === 'claimed') g.claimed = v as ClaimedView
      else if (rule.kind === 'page') g.page = v as Views['page']
      else g.replaced = v as ReplacedView
    }
  }

  // When each session a record names was first seen closed. A session open again is forgotten, and
  // where the open sessions could not be read nothing new is taken for closed.
  const closed: Record<string, string> = {}
  const sessionsOf = (g: Group): string[] => [...(g.offer?.sessions ?? []), ...(g.claimed?.jobs.map(j => j.session) ?? []), ...(g.replaced !== undefined ? [g.replaced.session] : []), ...(g.page !== undefined ? [g.page.session] : [])]
  for (const s of [...passes.map(p => p.v.session), ...dispatches.map(d => d.v.session), ...[...groups.values()].flatMap(sessionsOf)]) {
    if (s === at.mine || at.open?.has(s) === true) continue
    const since = at.closed[s] ?? (at.open === null ? undefined : new Date(at.now).toISOString())
    if (since !== undefined) closed[s] = since
  }
  const shut = (sessions: readonly string[]): boolean =>
    at.open !== null &&
    sessions.length > 0 &&
    sessions.every(s => {
      const since = closed[s]
      return since !== undefined && at.now - Date.parse(since) > CLOSED_KEEP_MS
    })

  const nodes = new Map<string, Node>()
  const groupNode = (id: string) => `offer:${id}`

  // A subject an urgent patch still waits on: its own, and each branch an agent built it on.
  const urgent = new Set<string>()
  for (const [id, o] of owed) {
    if (o.v.kind !== 'urgent' || o.v.answeredAt !== undefined || o.v.due) continue
    urgent.add(o.v.subject)
    for (const h of handed) if (h.v.urgent === id) urgent.add(h.v.subject)
  }
  // The offers with a job under a bigger pick, not yet ended, on each subject: the pass that ends
  // such a job is the one written over the ended pass, so the two leave together.
  const openJobs = new Map<string, Set<string>>()
  for (const [id, g] of groups)
    for (const j of g.claimed?.jobs ?? []) {
      if (!j.bigger || j.ended) continue
      const on = openJobs.get(j.subject) ?? new Set<string>()
      on.add(id)
      openJobs.set(j.subject, on)
    }
  const settledResult = (offer: string | undefined): boolean => {
    const g = offer === undefined ? undefined : groups.get(offer)
    return g !== undefined && !g.unread && g.result?.settled === true
  }

  for (const p of passes) {
    const v = p.v
    // A pass that still passes leaves only as one its session left behind: for one session, and unused for KEEP_DAYS.
    const timed = v.live ? !v.lasting && aged(v.usedAt) : aged(v.endedAt ?? at.now) || shut([v.session])
    nodes.set(p.key, {
      keys: [p.key],
      last: [],
      ok: !held.passes && timed && (!v.bigger || settledResult(v.offer)) && !urgent.has(v.subject),
      needs: [...(openJobs.get(v.subject) ?? [])].map(groupNode),
    })
  }

  for (const [id, g] of groups) {
    const sessions = sessionsOf(g)
    const touched = Math.max(g.offer?.touchedAt ?? -Infinity, g.result?.touchedAt ?? -Infinity, g.replaced?.at ?? -Infinity, g.page?.at ?? -Infinity, ...(g.claimed?.jobs.map(j => j.at) ?? []))
    const timed = aged(touched) || shut(sessions)
    const typedSeen = g.asked === undefined || g.asked.typed.length === 0 || (shown !== undefined && g.asked.typed.every(t => (shown as ReadonlySet<string>).has(t)))
    const resultDone = (g.result === undefined || g.result.settled) && typedSeen
    const answered = (offer: string): boolean => {
      const by = groups.get(offer)
      return by !== undefined && !by.unread && by.offer !== undefined && by.offer.state !== 'pending'
    }
    let ok: boolean
    if (g.offer === undefined) ok = timed && resultDone
    else if (g.offer.state === 'pending') ok = shut(sessions)
    else if (g.offer.state === 'declined') ok = timed
    else if (g.offer.bigger) ok = timed && typedSeen && (g.result !== undefined ? g.result.settled : g.replaced !== undefined && answered(g.replaced.by))
    else ok = timed && resultDone
    const subjects = new Set(g.claimed?.jobs.map(j => j.subject) ?? [])
    nodes.set(groupNode(id), {
      keys: g.besides,
      last: g.offerKey !== undefined ? [g.offerKey] : [],
      ok: ok && !g.unread && !held.groups,
      needs: [
        ...passes.filter(p => p.v.offer === id || subjects.has(p.v.subject)).map(p => p.key),
        ...dispatches.filter(d => d.v.offers.includes(id)).map(d => d.key),
        ...[...owed.values()].filter(o => o.v.offer === id).map(o => o.key),
        ...handed.filter(h => h.v.released === id).map(h => h.key),
        ...[...groups].filter(([other, o]) => other !== id && o.replaced?.by === id).map(([other]) => groupNode(other)),
      ],
    })
  }

  for (const d of dispatches) nodes.set(d.key, { keys: [d.key], last: [], ok: aged(d.v.at) || shut([d.v.session]), needs: [] })

  for (const h of handed) {
    const pass = passes.find(p => p.v.subject === h.v.subject && p.v.lasting === h.v.lasting && (h.v.lasting || p.v.session === h.v.session))
    const stands = pass !== undefined && pass.v.at === h.v.at && pass.v.live
    const q = h.v.urgent !== undefined ? owed.get(h.v.urgent) : undefined
    nodes.set(h.key, { keys: [h.key], last: [], ok: !held.handed && aged(Date.parse(h.v.at)) && !stands && (q === undefined || q.v.answeredAt !== undefined || q.v.due), needs: [] })
  }

  // A result that names a question without his answer in it still reads the question for it.
  const unanswered = new Set([...groups.values()].flatMap(g => [...(g.result?.questions ?? []), ...(g.asked?.questions ?? [])].filter(q => !q.answered).map(q => q.owed)))
  for (const [id, o] of owed) {
    const v = o.v
    const releasedPasses = v.kind === 'released' && (held.passes || passes.some(p => p.v.live && p.v.kind === 'released' && p.v.subject === v.subject))
    const about = v.offer === undefined ? undefined : groups.get(v.offer)
    // An offer still waiting does not hold the question: his answer wrote its pick when he gave it,
    // and the offer waits for the question, so each holding the other would keep both for good.
    const offerUnread = about !== undefined && about.unread
    nodes.set(o.key, {
      keys: [o.key],
      last: [],
      ok: !held.owed && v.answeredAt !== undefined && at.now - v.answeredAt > ANSWERED_KEEP_DAYS * DAY_MS && !unanswered.has(id) && !releasedPasses && !offerUnread,
      needs: [],
    })
  }

  for (const a of asks) {
    const q = owed.get(a.v.question)
    nodes.set(a.key, { keys: [a.key], last: [], ok: !held.asks && (q === undefined || q.v.answeredAt !== undefined), needs: [] })
  }

  // A record leaves only with everything it needs gone, so one that needs a record that stays, stays.
  for (let changed = true; changed; ) {
    changed = false
    for (const n of nodes.values()) {
      if (!n.ok || !n.needs.some(d => nodes.get(d)?.ok === false)) continue
      n.ok = false
      changed = true
    }
  }

  // Records that need each other leave as one set.
  const root = new Map<string, string>()
  const find = (id: string): string => {
    let at = id
    for (let up = root.get(at); up !== undefined && up !== at; up = root.get(at)) at = up
    return at
  }
  for (const [id, n] of nodes) if (n.ok) root.set(id, id)
  for (const [id, n] of nodes) {
    if (!n.ok) continue
    for (const d of n.needs) if (root.has(d)) root.set(find(d), find(id))
  }
  const sets = new Map<string, { first: string[]; last: string[] }>()
  for (const [id, n] of nodes) {
    if (!n.ok) continue
    const top = find(id)
    const set = sets.get(top) ?? { first: [], last: [] }
    set.first.push(...n.keys)
    set.last.push(...n.last)
    sets.set(top, set)
  }
  const bundles = [...[...sets.values()].map(s => [...s.first, ...s.last]), ...retired.map(key => [key])].filter(b => b.length > 0)
  return { bundles, unread, closed, passes: passes.map(p => p.v), onDisk }
}

// ---- The clearing out ----

// What the archive line of a record holds: the record, without the words Dan typed, which are kept
// in the store alone and in no record file.
const forArchive = (key: string, value: unknown): unknown => {
  const kind = ruleOf(key)?.kind
  if (!isFields(value)) return value
  if (kind === 'owed' && isFields(value.parts) && 'typed' in value.parts) {
    const { typed: _typed, ...parts } = value.parts
    return { ...value, parts }
  }
  if (kind === 'asked' && 'typed' in value) {
    const { typed: _typed, ...rest } = value
    return rest
  }
  return value
}

type Stamp = { v: 1; began?: string; by?: string; chars?: number; unread?: number; closed: Record<string, string> }
const stampIn = (kept: unknown): Stamp => {
  const closed: Record<string, string> = {}
  if (!isFields(kept) || kept.v !== 1) return { v: 1, closed }
  if (isFields(kept.closed)) for (const [s, since] of Object.entries(kept.closed)) if (typeof since === 'string' && !Number.isNaN(Date.parse(since))) closed[s] = since
  return {
    v: 1,
    closed,
    ...(typeof kept.began === 'string' && !Number.isNaN(Date.parse(kept.began)) && typeof kept.by === 'string' ? { began: kept.began, by: kept.by } : {}),
    ...(typeof kept.chars === 'number' ? { chars: kept.chars } : {}),
    ...(typeof kept.unread === 'number' ? { unread: kept.unread } : {}),
  }
}

// What one record adds to the store's size: its key, the colon, its value and the comma after it.
const charsOf = (key: string, value: unknown): number => JSON.stringify(key).length + 1 + (JSON.stringify(value) ?? 'null').length + 1
// The store's size from the sum of its records: the two braces, less the comma the last record has none of.
const wholeOf = (sum: number): number => Math.max(2, sum + 1)

/**
 * Why a clearing out is run: `start` and `write` are the daily one, at a session start or after a
 * write of a session that has been open past a day; `full` is for a write that found the store
 * full, inside the time a hook has; `late` carries a `full` one on, off the hook's path.
 */
export type Mode = 'start' | 'write' | 'full' | 'late'
/**
 * What a clearing out came to. `short` is set where it stopped before going through everything
 * settled (out of time, or an archive line could not be written), and it then runs again at the
 * next start. `chars` is the size of the store after it, counted as the store counts it.
 */
export type Cleared =
  | { ran: false; why: 'nothing-kept' | 'not-due' | 'busy' }
  | { ran: true; short: boolean; archived: Record<string, number>; raced: number; unread: number; idle: PassView[]; keptPasses: number; keptOffers: number; chars: number; keys: number; ms: number }

const settledRef = { plugin: 'bigger-is-better', key: 'settled' } as const

// The line a session is told once the store is past STORE_WARN_SHARE.
export const fullLine = (chars: number, unread: number): string =>
  `${GUARD_SAID}'s store is filling: it holds about ${chars.toLocaleString('en-US')} of the ${STORE_LIMIT.toLocaleString('en-US')} characters it can (${Math.round((chars / STORE_LIMIT) * 100)}%), after everything finished was moved out to its archive file. Once it is full no new offer, pass or question can be kept. What is left still waits on something: a pick of a bigger version with no result recorded, a pass on a branch still open, a question not yet answered.${unread > 0 ? ` ${unread === 1 ? '1 record in it does not read, and holds' : `${unread} records in it do not read, and hold`} back the records beside ${unread === 1 ? 'it' : 'them'}.` : ''} Tell Dan.`

// Says once to a session that the store is filling. Never throws.
async function fullSaid($: EngineInterface, chars: number, unread: number): Promise<void> {
  if (chars < STORE_LIMIT * STORE_WARN_SHARE) return
  try {
    const session = await $.session.id()
    const held = (await $.state.get(settledRef)).value
    if (held?.session === session && held.fullTold) return
    await $.state.set(settledRef, { session, looked: held?.session === session ? held.looked : await $.clock.now(), fullTold: true })
  } catch {
    // A session whose state cannot be kept is told again: a line said twice costs less than one never said.
  }
  await $.ui.log(fullLine(chars, unread))
}

/**
 * Clears the store out: reads every record once, judges which are settled, writes each settled set
 * to the archive file and then removes it, at the version it was read at just before. One session
 * clears out at a time. Throws where the store fails; a record is never removed unarchived.
 */
export async function clearedOut($: EngineInterface, mode: Mode): Promise<Cleared> {
  const began = await $.clock.now()
  const keys = await $.store.keys()
  if (!keys.some(k => ruleOf(k)?.whole !== true)) return { ran: false, why: 'nothing-kept' }
  if (mode === 'start' || mode === 'write') {
    const last: unknown = await $.store.get(SWEPT_KEY)
    if (typeof last === 'number' && began >= last && began - last < SWEEP_EVERY_MS) return { ran: false, why: 'not-due' }
  }
  const mine = await $.session.id()
  // The lease is itself a write, and a store with no room left refuses it. The clearing out then
  // starts without one and takes it once the first records have left: until then another session
  // doing the same can write a second archive line for a record, and never remove one unarchived.
  const leased = async (): Promise<{ stamp: Stamp; held: 'mine' | 'theirs' | 'no-room' }> => {
    const lease = await readAt($, SETTLED_KEY)
    const stamp = stampIn(lease.value)
    if (stamp.began !== undefined && began - Date.parse(stamp.began) < LEASE_MS && began >= Date.parse(stamp.began)) return { stamp, held: 'theirs' }
    try {
      return { stamp, held: (await wroteAt($, SETTLED_KEY, { ...stamp, began: new Date(began).toISOString(), by: mine }, lease.version)) ? 'mine' : 'theirs' }
    } catch (err) {
      if (overLimit(err) === undefined) throw err
      return { stamp, held: 'no-room' }
    }
  }
  const first = await leased()
  if (first.held === 'theirs') return { ran: false, why: 'busy' }
  const stamp = first.stamp
  let hasLease = first.held === 'mine'
  let isTheirs = false

  const deadline = mode === 'full' ? began + RELIEF_MS : undefined
  const late = async () => deadline !== undefined && (await $.clock.now()) > deadline
  const archived: Record<string, number> = {}
  let raced = 0
  let short = false
  let sum = 0
  let judging: Judged | undefined
  const values = new Map<string, unknown>()
  try {
    for (const [i, key] of keys.entries()) {
      if (i % 25 === 24 && (await late())) {
        short = true
        break
      }
      const value: unknown = await $.store.get(key)
      if (value === undefined || value === null) continue
      values.set(key, value)
      sum += charsOf(key, value)
    }
    if (!short) {
      // The sessions open now. Where they cannot be read no session is taken for closed, so every
      // record waits out its days.
      let open: Set<string> | null
      try {
        const read = await openSessions($)
        // A record that does not read as a session may be the record of an open one.
        open = read.unread > 0 ? null : new Set(read.sessions.map(s => s.id))
      } catch {
        open = null
      }
      const found = (judging = judged([...values].map(([key, value]) => ({ key, value })), { now: began, mine, open, closed: stamp.closed }))
      const bundles = [...found.bundles]
      for (const w of found.onDisk) {
        // A worktree whose folder cannot be looked for is taken to be there still.
        const there = await $.fs.exists(w.root).catch(() => true)
        if (!there) bundles.push([w.key])
      }
      let chunk: { key: string; value: unknown; version: number; set: number }[] = []
      const flushed = async (): Promise<boolean> => {
        const moving = chunk
        chunk = []
        if (moving.length === 0) return true
        const kept = await step($, 'write the archive lines of records it is moving out of its store', 'those records stay in the store, and the next clearing out moves them', () =>
          archivedAway($, moving.map(m => ({ key: m.key, value: forArchive(m.key, m.value) }))),
        )
        if ('said' in kept) return false
        // A set whose removal another write beat stops there: what was to leave after the record
        // that stayed, its offer last of all, stays with it, so nothing left names a record gone.
        const stopped = new Set<number>()
        for (const m of moving) {
          if (stopped.has(m.set)) continue
          if (!(await deleteAt($, m.key, m.version))) {
            raced += 1
            stopped.add(m.set)
            continue
          }
          const prefix = ruleOf(m.key)?.key ?? m.key
          archived[prefix] = (archived[prefix] ?? 0) + 1
          sum -= charsOf(m.key, m.value)
          values.delete(m.key)
        }
        if (!hasLease) {
          const next = await leased()
          if (next.held === 'theirs') {
            isTheirs = true
            return false
          }
          hasLease = next.held === 'mine'
        }
        return true
      }
      for (const [set, bundle] of bundles.entries()) {
        if (await late()) {
          short = true
          break
        }
        // Read again at its version just before its line is written: a record another write has
        // changed since it was judged stays, with everything that was to leave with it.
        const fresh: { key: string; value: unknown; version: number; set: number }[] = []
        for (const key of bundle) {
          const now = await readAt($, key)
          if (JSON.stringify(now.value) !== JSON.stringify(values.get(key))) break
          fresh.push({ key, value: now.value, version: now.version, set })
        }
        if (fresh.length !== bundle.length) {
          raced += 1
          continue
        }
        chunk.push(...fresh)
        if (chunk.length >= (hasLease ? CHUNK : 1) && !(await flushed())) {
          short = true
          break
        }
      }
      if (!(await flushed())) short = true
    }
  } finally {
    // The lease is given up however the clearing out ended, so a failed one runs again at once.
    // One that never held it writes only over a record no session has taken since it was read.
    const closed = judging?.closed ?? stamp.closed
    const left = { v: 1, closed, ...(short ? {} : { chars: wholeOf(sum), unread: judging?.unread ?? 0 }) } satisfies Stamp
    if (hasLease) await wrote($, SETTLED_KEY, left).catch(() => undefined)
    else if (!isTheirs)
      await readAt($, SETTLED_KEY)
        .then(now => (stampIn(now.value).began === stamp.began ? wroteAt($, SETTLED_KEY, left, now.version) : false))
        .catch(() => undefined)
  }
  // Written once the store has been gone through, so one cut short runs again at the next start.
  if (!short) await wrote($, SWEPT_KEY, began)
  const passes = judging?.passes ?? []
  const count = (prefix: string) => [...values.keys()].filter(k => k.startsWith(prefix)).length
  const chars = wholeOf(sum)
  const done: Cleared = {
    ran: true,
    short,
    archived,
    raced,
    unread: judging?.unread ?? 0,
    idle: passes.filter(p => p.live && p.lasting),
    keptPasses: count('pass:'),
    keptOffers: count('offer:'),
    chars,
    keys: values.size,
    ms: (await $.clock.now()) - began,
  }
  if (!short) await fullSaid($, chars, done.unread)
  return done
}

/** The line of the events file a clearing out writes: what it moved out by kind, what it left, and how full the store is after it. */
export async function clearedSaid($: EngineInterface, mode: Mode, c: Cleared & { ran: true }, idle: number): Promise<void> {
  const of = (prefix: string) => c.archived[prefix] ?? 0
  await event($, 'swept', {
    mode,
    offers: of('offer:'),
    passes: of('pass:'),
    jobs: of('claimed:'),
    offeredAgain: of('replaced:'),
    results: of('result:'),
    dispatches: of('dispatch:'),
    handed: of('handed:'),
    owed: of('owed:'),
    other: Object.entries(c.archived).reduce((n, [prefix, moved]) => (['offer:', 'pass:', 'claimed:', 'replaced:', 'result:', 'dispatch:', 'handed:', 'owed:'].includes(prefix) ? n : n + moved), 0),
    unread: c.unread,
    idle,
    kept: c.keptPasses + c.keptOffers,
    raced: c.raced,
    short: c.short,
    chars: c.chars,
    limit: STORE_LIMIT,
    keys: c.keys,
    ms: c.ms,
    keepDays: KEEP_DAYS,
  })
}

/**
 * The daily clearing out, at a session start or after a write of a session open past a day, and
 * what goes with it once a day: the count of lasting passes gone idle, and the pruning of the
 * archive file. Never throws.
 */
export async function clearedDaily($: EngineInterface, mode: 'start' | 'write'): Promise<void> {
  await step($, 'clear out its store', 'nothing more was moved out, and the store grows until a later clearing out', async () => {
    const cleared = await clearedOut($, mode)
    if (!cleared.ran) return
    const now = await $.clock.now()
    const idle = cleared.idle.filter(p => now - p.usedAt > PASS_IDLE_DAYS_TEST_BAR * DAY_MS).map(p => p.subject)
    await clearedSaid($, mode, cleared, idle.length)
    if (idle.length) await event($, 'pass-idle', { count: idle.length, days: PASS_IDLE_DAYS_TEST_BAR, subjects: idle.slice(0, 20) })
    const pruned = await step($, 'prune its archive file', 'the file keeps lines past their keep until a later clearing out prunes it', () => archivePruned($))
    if ('value' in pruned && pruned.value > 0) await event($, 'archive-pruned', { lines: pruned.value, keepDays: ARCHIVE_KEEP_DAYS })
  })
}

// The rest of a clearing out a full store began, off any hook's path. Never throws.
async function clearedLater($: EngineInterface): Promise<void> {
  const s = await step($, 'clear out its store', 'nothing more was moved out, and the store grows until a later clearing out', () => clearedOut($, 'late'))
  if ('value' in s && s.value.ran) await clearedSaid($, 'late', s.value, 0)
}

/** What the store said of a write it refused for size: how many characters the store would hold, and how many it can. */
export const overLimit = (err: unknown): { chars: number; limit: number } | undefined => {
  const m = /\$\.store\.set: the store would be (\d+) characters, over the (\d+) limit/.exec(err instanceof Error ? err.message : typeof err === 'string' ? err : '')
  return m === null ? undefined : { chars: Number(m[1]), limit: Number(m[2]) }
}

/** A write the store refused for size twice: once as it stood, and once more after what was settled had been moved out. */
export class StoreFull extends Error {
  constructor(over: { chars: number; limit: number }, clearing: boolean) {
    super(
      `its store is full: this write would bring it to ${over.chars.toLocaleString('en-US')} characters, and it can hold ${over.limit.toLocaleString('en-US')}. ` +
        (clearing ? 'It is moving finished records out to its archive file now, which can take a few minutes: send this again then' : 'Nothing in it is finished and could be moved out to make room, so tell Dan'),
    )
  }
}

/**
 * Makes room for a write the store refused for size: clears the store out inside the time a hook
 * has, and where that is not enough carries on off the hook's path. Answers whether a clearing out
 * is still under way, here or in another session. Never throws.
 */
export async function relieved($: EngineInterface): Promise<boolean> {
  const s = await step($, 'move finished records out of its full store', 'the write that found it full is tried once more with the store as it stands', () => clearedOut($, 'full'))
  if ('said' in s) return false
  if (!s.value.ran) return s.value.why === 'busy'
  await clearedSaid($, 'full', s.value, 0)
  if (!s.value.short) return false
  $.clock.after(0, () => {
    void clearedLater($)
  })
  return true
}

/**
 * What a write owes after it lands: a clearing out, off the write's own path, where this session
 * has been open SWEEP_EVERY_MS since it last looked. A session start clears out by itself, so the
 * first write of a session only notes the time. Never throws: a write never fails for it.
 */
export async function looked($: EngineInterface): Promise<void> {
  try {
    const now = await $.clock.now()
    const session = await $.session.id()
    const held = (await $.state.get(settledRef)).value
    const mine = held?.session === session ? held : undefined
    if (mine !== undefined && now - mine.looked < SWEEP_EVERY_MS && now >= mine.looked) return
    await $.state.set(settledRef, { session, looked: now, fullTold: mine?.fullTold ?? false })
    if (mine === undefined) return
    $.clock.after(0, () => {
      void clearedDaily($, 'write')
    })
  } catch {
    // The look is tried again at the next write.
  }
}

/** Notes that this session's start has cleared out, so its writes look again only SWEEP_EVERY_MS later. Never throws. */
export async function lookedAtStart($: EngineInterface): Promise<void> {
  try {
    const session = await $.session.id()
    const held = (await $.state.get(settledRef)).value
    await $.state.set(settledRef, { session, looked: await $.clock.now(), fullTold: held?.session === session ? held.fullTold : false })
  } catch {
    // A write looks for itself where the note could not be kept.
  }
}
