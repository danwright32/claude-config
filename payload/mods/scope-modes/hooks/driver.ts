// Sleep mode phase 8 (#844): keeping an enrolled session working overnight, safely.
//
// The overnight driver is the scope modes mod's classic.Stop and classic.StopFailure handlers for a
// session the sleep record names in `workers`. Everything it decides is decided here, from recorded
// state only (#839): the driver's own counter file, this session's notes, its own commits and
// merges (#5787), the claim sleep-queue.sh holds (#842) and the usage reading. Never from the order
// of its own blocks or from what the model says it did, since after a compaction the model works
// ahead of its blocks and answers them "already complete".
//
// Nothing here touches the engine: register.ts reads, calls these, and carries out what they return.
//
// Every limit fails safe. A counter that cannot be read stops the driver rather than looping on a
// count it cannot keep; a progress reading that cannot be taken counts as no progress, so the
// breaker still trips; a usage reading missing for an hour finishes the current issue and stops.

import { overnightData } from './overnightdata.ts'

const MIN = 60_000

/** The limits, each one place (L428). */
export const LIMITS = {
  breakerBlocks: 3,
  breakerMs: 20 * MIN,
  /** Blocks one session may take in a night, whatever else holds. */
  nightCap: 120,
  /** Active time on one claim before it is parked. */
  stuckMs: 2 * 60 * MIN,
  /** Attempts an issue gets in a night: a claim past this is parked at once. */
  attempts: 2,
  /** The weekly usage percent at which work stops (Dan, 2026-10-07). */
  weeklyStop: 95,
  /** How long with no weekly reading before the session stops after its current issue. */
  unmeasuredMs: 60 * MIN,
  /** The waits after a rate limit or a server error, in minutes: then an hour each, all night (Dan, 2026-10-07). */
  waitsMin: [5, 10, 20, 40, 60] as readonly number[],
  /** Reads of the claims in a row that may fail before the night stops: one failed read never does. */
  claimReadFails: 3,
  /** How long a worker whose mods are out of step rests, idle, so a reload it is owed can land (#1281). */
  skewRestMs: MIN,
  /**
   * How long a worker rests while its own subagent or kept job is still working before it is started
   * again to check on it (#2511). The work's own report starts it sooner; this is for when none comes.
   */
  busyRestMs: 10 * MIN,
}

/** The errors worth waiting out: a usage limit, and the server being busy or failing (overloaded arrives as server_error, #839). */
const RETRY = new Set(['rate_limit', 'overloaded', 'server_error'])

/** The kinds of note that are not progress: the driver's own bookkeeping, written whatever the work did. */
const BOOKKEEPING = new Set(['heartbeat', 'wait', 'usage', 'stopped', 'start', 'woke', 'limit'])

/** One wait, from and until in ms, so active time can leave it out. */
export type Wait = { from: number; until: number }

/** The driver's own record for one session in one night: its loop counter (stop_hook_active is true from the second Stop on, #839). */
export type DriverRecord = {
  v: 1
  generation: string
  session: string
  /** When the driver first saw this session tonight. */
  since: number
  /** Blocks taken tonight. */
  blocks: number
  /** Blocks in a row with no progress. */
  idleBlocks: number
  /** When progress was last seen, or `since`. */
  progressAt: number
  /** What progress read as at the last Stop; null before any reading. */
  fingerprint: string | null
  /** Which wait comes next after a failure; back to 0 after a turn that ended well. */
  waitStep: number
  /** When the session is to be started again after a wait, or null. */
  resumeAt: number | null
  waits: Wait[]
  /** When a weekly reading was last seen. */
  weeklyAt: number | null
  /** Set once the usage went unmeasured: finish the issue in hand, claim nothing new. */
  finishing: boolean
  /** Failed reads of the claims in a row; a good read starts it over. */
  claimFails: number
  /** An issue the watchdog parked between Stops, said at the next one. */
  parked: string | null
  /** Why the driver let this session stop for the night; once set, it never blocks again. */
  stopped: string | null
  /** A rest for mods out of step was taken and no Stop since has been clear of it (#1281); absent in a counter from before. */
  rested?: boolean
  /** The wait now running is that rest, so the session is started again with the words for it (#1281). */
  restDue?: boolean
  /** The background work the rest now running waits on, as counted (#2511); null or absent for none. */
  waitingOn?: string | null
}

export type DriverReading = { state: 'none' } | { state: 'ok'; record: DriverRecord } | { state: 'unreadable'; why: string }

const isNum = (x: unknown): x is number => typeof x === 'number' && Number.isFinite(x)

export const freshDriver = (generation: string, session: string, now: number): DriverRecord => ({
  v: 1, generation, session, since: now, blocks: 0, idleBlocks: 0, progressAt: now, fingerprint: null,
  waitStep: 0, resumeAt: null, waits: [], weeklyAt: null, finishing: false, claimFails: 0, parked: null, stopped: null, rested: false, restDue: false, waitingOn: null,
})

/** The counter as stored. Anything but a whole record for this night and session is unreadable, never a fresh start (L105). */
export const readDriver = (text: string | null, generation: string, session: string): DriverReading => {
  if (text === null) return { state: 'none' }
  let j: unknown
  try {
    j = JSON.parse(text)
  } catch {
    return { state: 'unreadable', why: "the driver's counter is not JSON" }
  }
  const r = j as Partial<DriverRecord> | null
  if (!r || typeof r !== 'object' || r.v !== 1) return { state: 'unreadable', why: "the driver's counter has no version this reader knows" }
  if (r.generation !== generation || r.session !== session) return { state: 'unreadable', why: "the driver's counter belongs to another night or session" }
  const nums = [r.since, r.blocks, r.idleBlocks, r.progressAt, r.waitStep, r.claimFails]
  const numOrNull = (x: unknown) => x === null || isNum(x)
  const strOrNull = (x: unknown) => x === null || typeof x === 'string'
  if (!nums.every(isNum) || !Array.isArray(r.waits) || !numOrNull(r.resumeAt) || !numOrNull(r.weeklyAt)) {
    return { state: 'unreadable', why: "the driver's counter is missing a count" }
  }
  // Each wait's two ends, and every other field, so a damaged one never reads as sound (L50).
  if (!r.waits.every(w => !!w && typeof w === 'object' && isNum((w as Wait).from) && isNum((w as Wait).until))) {
    return { state: 'unreadable', why: "the driver's counter has a wait it cannot read" }
  }
  const boolOrAbsent = (x: unknown) => x === undefined || typeof x === 'boolean'
  const strOrNullOrAbsent = (x: unknown) => x === undefined || strOrNull(x)
  if (typeof r.finishing !== 'boolean' || !strOrNull(r.stopped) || !strOrNull(r.parked) || !strOrNull(r.fingerprint) || !boolOrAbsent(r.rested) || !boolOrAbsent(r.restDue) || !strOrNullOrAbsent(r.waitingOn)) {
    return { state: 'unreadable', why: "the driver's counter has a field it cannot read" }
  }
  return { state: 'ok', record: r as DriverRecord }
}

/** Where the counter lives: one file per night and session, under the sleep folder (this Mac only). */
export const driverPath = (sleepDir: string, generation: string, session: string) =>
  `${sleepDir}/driver/${generation.replace(/[^\w.-]/g, '_')}/${session.replace(/[^\w.-]/g, '_')}.json`

/** Milliseconds of `waits` that fall inside [from, to]. */
export const waitedIn = (waits: Wait[], from: number, to: number) =>
  waits.reduce((sum, w) => sum + Math.max(0, Math.min(w.until, to) - Math.max(w.from, from)), 0)

/** Active time between two moments: waits on a limit do not count (M2, L737). */
export const activeMs = (waits: Wait[], from: number, to: number) => Math.max(0, to - from - waitedIn(waits, from, to))

/**
 * What progress reads as now: this session's own notes that are not bookkeeping, and the work on the
 * issue it holds as `sleep-queue.sh work` reads it, the tip of its sleep/ branch and the commits made
 * in its reserved worktree, whoever made them (#1119), never another worker's claim, whose commits
 * are not its own. Either reading missing makes the whole reading null, which counts as no
 * progress (a breaker that trips on an unreadable reading stops; one that resets on it loops).
 */
export const progressOf = (notesText: string | null, self: string, refsText: string | null): string | null => {
  if (notesText === null || refsText === null) return null
  let notes = 0
  for (const line of notesText.split('\n')) {
    if (!line.trim()) continue
    try {
      const n = JSON.parse(line) as { by?: unknown; kind?: unknown; driver?: unknown }
      if (n.by === self && n.driver !== true && typeof n.kind === 'string' && !BOOKKEEPING.has(n.kind)) notes++
    } catch {
      // A line that cannot be read is no progress of anybody's.
    }
  }
  const refs = refsText.split('\n').map(s => s.trim()).filter(Boolean).sort().join(',')
  return `notes=${notes};refs=${refs}`
}

/** Whether this session said it stopped (`stopped` note by it), the one way the model ends its own night. */
export const saidStopped = (notesText: string | null, self: string, since: number): boolean =>
  (notesText ?? '').split('\n').some(line => {
    try {
      const n = JSON.parse(line) as { by?: unknown; kind?: unknown; at?: unknown; driver?: unknown }
      return n.by === self && n.driver !== true && n.kind === 'stopped' && (!isNum(n.at) || n.at >= since)
    } catch {
      return false
    }
  })

/** `since` is the claim entry's own time, null when it carries none: never judged stuck by time then. */
export type Claim = { repo: string; issue: number; attempts: number; since: number | null }
/**
 * `claim` is the newest claim held, the one being worked; `all` is every claim held, oldest first,
 * each timed from its own start (#3330). A reading made by hand with no `all` holds `claim` alone.
 */
export type ClaimReading = { state: 'none' } | { state: 'held'; claim: Claim; all?: Claim[] } | { state: 'unknown'; why: string }

/**
 * Whether this session noted the claim's issue done since it claimed it (#3330): a done note it
 * wrote, naming the claim's repository (in any case, as GitHub and a claim folder may differ) and
 * issue, at or after the claim's start. Such a claim is ended, released or not: the note is the
 * session's word the work is finished, so it is neither timed nor parked, and never the claim in
 * hand. Notes that cannot be read (null) let off nothing, so a stuck claim is still parked.
 */
const notedDone = (notesText: string | null, self: string, c: Claim): boolean => {
  if (!notesText) return false
  for (const line of notesText.split('\n')) {
    if (!line.includes('"done"')) continue
    let n: { kind?: unknown; by?: unknown; repo?: unknown; issue?: unknown; at?: unknown }
    try {
      n = JSON.parse(line)
    } catch {
      continue
    }
    if (n?.kind !== 'done' || n.by !== self || n.issue !== c.issue) continue
    if (typeof n.repo !== 'string' || n.repo.toLowerCase() !== c.repo.toLowerCase()) continue
    if (c.since === null || (isNum(n.at) && n.at >= c.since)) return true
  }
  return false
}

/**
 * The claims this session holds, from `sleep-queue.sh claims`: one JSON line per issue claimed
 * tonight. Read with tonight's notes, a claim this session noted done is not held (notedDone). The
 * notes are a required argument, so no caller can leave them out and park finished work unawares;
 * null is only for notes that could not be read.
 */
export const heldClaim = (claimsText: string, self: string, notesText: string | null): ClaimReading => {
  const all: Claim[] = []
  for (const line of claimsText.split('\n')) {
    if (!line.trim()) continue
    let c: { repo?: unknown; issue?: unknown; attempts?: unknown; entries?: unknown }
    try {
      c = JSON.parse(line)
    } catch {
      return { state: 'unknown', why: 'a line of the claims could not be read' }
    }
    const es = Array.isArray(c.entries) ? (c.entries as { kind?: unknown; session?: unknown; at?: unknown }[]) : []
    const last = es[es.length - 1]
    if (last?.kind === 'claim' && last.session === self && typeof c.repo === 'string' && isNum(c.issue)) {
      const claim: Claim = { repo: c.repo, issue: c.issue, attempts: isNum(c.attempts) ? c.attempts : 1, since: isNum(last.at) ? last.at : null }
      if (!notedDone(notesText, self, claim)) all.push(claim)
    }
  }
  if (!all.length) return { state: 'none' }
  // Oldest first, a claim with no start of its own first of all; the newest is the one being worked.
  all.sort((a, b) => (a.since ?? -1) - (b.since ?? -1))
  return { state: 'held', claim: all[all.length - 1] as Claim, all }
}

/**
 * The held claim past the active time an issue gets, if any (#3330): every claim timed from its own
 * start, never only the newest, and of several past it the one held longest, so a minute's tick
 * parks the oldest first and the next tick the one after. A claim with no start is never timed.
 */
export const overdueClaim = (reading: ClaimReading, waits: Wait[], now: number): { claim: Claim; active: number } | null => {
  if (reading.state !== 'held') return null
  let worst: { claim: Claim; active: number } | null = null
  for (const claim of reading.all ?? [reading.claim]) {
    if (claim.since === null) continue
    const active = activeMs(waits, claim.since, now)
    if (active >= LIMITS.stuckMs && (!worst || active > worst.active)) worst = { claim, active }
  }
  return worst
}

/** Why a claim held past its active time is parked, in the one form the Stop and the watchdog say. */
export const stuckWhy = (active: number) => `${mins(active)} of active work on it, past the ${LIMITS.stuckMs / MIN / 60} hours an issue gets`

/** A note for the night's report, as sleep_note writes it (the writer adds v, generation). */
export type Note = Record<string, unknown> & { kind: string }

/** A claim the driver ends through sleep-queue.sh, which writes the matching note itself (one writer, #844). */
export type Release = { issue: number; state: 'parked' | 'failed'; why: string }

/**
 * Every claim a stopping session holds, each ended (#3342): a stopped session is no longer working,
 * so none is left held by it, and each is ended with the stop's own state and reason. The claim in
 * hand comes first, then the older ones, oldest first. `own` is a release already decided for one
 * claim on its own terms (a park past the night's attempts), kept as decided for that claim. Each
 * issue is ended once. Claims that cannot be read end nothing, since none can be named.
 */
export const endEvery = (reading: ClaimReading | undefined, state: Release['state'], why: string, own?: Release): Release[] => {
  const held = reading?.state === 'held' ? [reading.claim, ...(reading.all ?? []).filter(c => c.issue !== reading.claim.issue)] : []
  const out: Release[] = own ? [own] : []
  for (const c of held) if (!out.some(r => r.issue === c.issue)) out.push({ issue: c.issue, state, why })
  return out
}

/**
 * A block's reason leaves out what its release came to, known only after the queue answers: say it
 * with blockTold (#925). A block ends at most one claim; a stop ends every claim held (#3342).
 */
export type StopDecision =
  | { kind: 'block'; reason: string; record: DriverRecord; notes: Note[]; release?: Release }
  | { kind: 'stop'; record: DriverRecord | null; notes: Note[]; releases: Release[]; why: string; release?: undefined }
  /**
   * Let the session stop, idle, until `record.resumeAt`, keeping its claim, then start it again: for
   * mods out of step, with `reload` true, so they load again (#1281); or while its own background
   * work is still working, with `reload` false (#2511).
   */
  | { kind: 'rest'; record: DriverRecord; notes: Note[]; why: string; reload: boolean; release?: undefined }

export type StopInput = {
  workAt?: number | null
  workUnread?: string
  now: number
  self: string
  generation: string
  /** The session's repository as owner/name, for notes not tied to a claim. */
  repo: string | null
  driver: DriverReading
  fingerprint: string | null
  notesText: string | null
  weekly: number | null
  claim: ClaimReading
  /** The goal this session works toward tonight, as the sleep record keeps it (#1242); null for none. */
  goal: string | null
  /** The rules every block carries, so they survive compaction. */
  rules: string
  /**
   * The sentence of a skew this load of the mod met (#1281): a member another mod's loaded copy
   * lacks, so every call is refused. Null or absent for none.
   */
  skew?: string | null
  /**
   * The background work this session started that is still working, counted by busyWords ("1
   * subagent and 1 kept job"), never in the session's own words (#2511). Null or absent for none,
   * and for work that stopped, hung or could not be read, so the breaker still trips on those.
   */
  busy?: string | null
}

/**
 * What the claim queue answered, set apart as data (#922): a failed read prints the claims before
 * it, and a refused release quotes the claim's last entry, so either can carry a reason an overnight
 * session wrote. Followed by a line break, so what comes after starts a line of its own.
 */
export const queueData = (answer: string) =>
  `${overnightData({ holds: "what the claim queue answered, which can quote a reason an overnight session wrote", offer: 'read as the reason the queue gave; it is offered to Dan through no picker', lines: [answer] })}\n`

/** One piece of a block's reason followed by the next: a space after a sentence, nothing after a line break. */
export const thenNext = (s: string) => (s.endsWith('\n') ? s : `${s} `)

/**
 * A park's words joined to the ones not yet said. A park the queue refused leaves the claim held
 * and overdue, so the watchdog tries it again each minute: its new words take the place of that
 * issue's earlier refusal (`earlier`), so one failure is said once, not once a minute (#3330).
 */
export const parkedWith = (unsaid: string | null | undefined, told: string, earlier?: string): string => {
  if (!unsaid) return told
  // Joining the same words twice changes nothing, so a join that runs again cannot double them.
  if (unsaid.includes(told)) return unsaid
  if (earlier && unsaid.includes(earlier)) return unsaid.replace(earlier, () => told)
  return `${thenNext(unsaid)}${told}`
}

/** A park whose record could not be saved: its words, and the saved refusal they are a second try at. */
export type UnsavedPark = { told: string; earlier?: string }

/**
 * The saved words not yet said, with every park the record could not take joined in, each once.
 * What could not be saved is kept by issue, never as joined words, so this is the one place the
 * two are put together, by the same rule the watchdog joins by (#3330).
 */
export const parkedWithUnsaved = (saved: string | null | undefined, unsaved: Iterable<UnsavedPark>): string | null => {
  let all = saved ?? ''
  for (const u of unsaved) all = parkedWith(all, u.told, u.earlier)
  return all || null
}

const pct = (n: number) => `${Math.round(n * 10) / 10}%`
const mins = (ms: number) => `${Math.round(ms / MIN)} minutes`

/** Why a worker with no goal stops at once (#1242): no goal is no work, never anything open. */
export const NO_GOAL_WHY = 'no goal was set for this session before bed, so it does no work tonight'

const CLOCK_SLACK_MS = MIN
const isNewWork = (progressAt: number, workAt: number | null | undefined, now: number): workAt is number =>
  typeof workAt === 'number' && workAt > progressAt && workAt <= now + CLOCK_SLACK_MS

export const seesProgress = (d: Pick<DriverRecord, 'fingerprint' | 'progressAt'>, fingerprint: string | null, workAt: number | null | undefined, now: number): boolean =>
  (fingerprint !== null && fingerprint !== d.fingerprint) || isNewWork(d.progressAt, workAt, now)

/**
 * One Stop of an enrolled session while the Mac sleeps. Blocks to keep it working, or lets it stop
 * with a note saying why, or lets it rest. The order is the order of what matters most: an
 * unreadable counter, no goal, the weekly limit, the night's cap, mods out of step, the breaker
 * (passed over while the session's own work still runs, #2511), the stuck claim, a rest on that
 * work, the unmeasured usage.
 */
export const decideStop = (i: StopInput): StopDecision => {
  const { now, self } = i
  if (i.driver.state === 'unreadable') {
    const why = `${i.driver.why}, so the driver cannot count its blocks and stopped rather than loop`
    // Every claim held is ended too, as on every other stop, never left held by a stopped session.
    return { kind: 'stop', record: null, why, releases: endEvery(i.claim, 'failed', why), notes: [{ kind: 'stopped', text: why }] }
  }
  const d: DriverRecord = i.driver.state === 'ok' ? { ...i.driver.record, waits: [...i.driver.record.waits] } : freshDriver(i.generation, self, now)
  if (d.stopped) return { kind: 'stop', record: d, why: d.stopped, releases: [], notes: [] }
  // A turn that ended (rather than failed) starts the waits over.
  d.waitStep = 0
  d.resumeAt = null
  d.restDue = false
  d.waitingOn = null
  if (i.weekly !== null) d.weeklyAt = now
  const progressed = seesProgress(d, i.fingerprint, i.workAt, now)
  if (progressed) {
    d.fingerprint = i.fingerprint ?? d.fingerprint
    d.idleBlocks = 0
    d.progressAt = isNewWork(d.progressAt, i.workAt, now) ? Math.max(now, i.workAt) : now
  }
  const claim = i.claim.state === 'held' ? i.claim.claim : null
  const where = claim ? { repo: claim.repo, issue: claim.issue } : i.repo ? { repo: i.repo } : {}
  // Every claim held is ended at a stop (#3342), each by the queue, which writes its note.
  const stop = (why: string, releases: Release[], extra: Note[] = []): StopDecision => {
    d.stopped = why
    // A stop with no claim to end still leaves a failed note when it is a fault, so it shows in the report.
    return { kind: 'stop', record: d, why, releases, notes: [...extra, { kind: 'stopped', ...where, text: why }] }
  }

  // Dan, 2026-10-16: "If there's no goal set ... only work the goal. No random issues." A worker
  // left without one at bedtime does nothing, and a claim it somehow holds is given up.
  if (i.goal === null) return stop(NO_GOAL_WHY, endEvery(i.claim, 'parked', NO_GOAL_WHY))

  if (saidStopped(i.notesText, self, d.since)) {
    return stop('the session said it stopped (its stopped note)', endEvery(i.claim, 'parked', 'the session said it stopped while still holding this issue'))
  }

  if (i.weekly !== null && i.weekly >= LIMITS.weeklyStop) {
    const why = `the weekly limit is at ${pct(i.weekly)}, past the ${LIMITS.weeklyStop}% the night stops at`
    return stop(why, endEvery(i.claim, 'parked', why))
  }
  if (d.blocks >= LIMITS.nightCap) {
    const why = `this session reached the night's cap of ${LIMITS.nightCap} blocks`
    return stop(why, endEvery(i.claim, 'failed', why), claim ? [] : [{ kind: 'failed', ...where, text: why }])
  }
  // #1281: mods out of step refuse every call, and a busy session never loads its mods again (a
  // reload lands only once it is idle, measured on 2.1.302). One rest lets it idle so the reload can
  // land, its claim kept; a skew still met after that rest stops it for the night, the claim parked.
  const skew = i.skew ?? null
  if (skew !== null) {
    if (!d.rested) {
      d.rested = true
      d.restDue = true
      d.resumeAt = now + LIMITS.skewRestMs
      d.waits.push({ from: now, until: d.resumeAt })
      const why = `${skew} Every call was refused, since none could be checked for a merge or deploy, so this session rests a minute to load its mods again.`
      return { kind: 'rest', record: d, why, reload: true, notes: [{ kind: 'finding', ...where, text: why }] }
    }
    const why = `${skew} Loading its mods again did not mend it, so this session stops for the night: every call it makes is refused, since none can be checked for a merge or deploy.`
    return stop(why, endEvery(i.claim, 'parked', why))
  }
  d.rested = false
  // Claims that cannot be read just now judge nothing stuck and park nothing, and the work goes on:
  // one failed read never stops the night. A run of them does, said, since a claim nobody can read
  // cannot be ended either (the breaker and the night's cap still bound the run).
  let unread = ''
  if (i.claim.state === 'unknown') {
    d.claimFails++
    if (d.claimFails >= LIMITS.claimReadFails) {
      const why = `the claims could not be read ${d.claimFails} times in a row (${i.claim.why})`
      return stop(why, [], [{ kind: 'failed', ...where, text: why }])
    }
    unread = `The claims could not be read just now, so carry on with the issue in hand.\n${queueData(i.claim.why)}`
  } else {
    d.claimFails = 0
  }
  // #2511: a turn ended while the session's own subagent or kept job is still working is a wait on
  // that work, never idleness, so the breaker does not judge it (a rest below). Work that stopped,
  // hung or could not be read arrives here as none, so the breaker still fails such a claim.
  const busy = i.busy ?? null
  const idleMs = activeMs(d.waits, d.progressAt, now)
  const idle = progressed ? 0 : d.idleBlocks
  if (busy === null && (idle >= LIMITS.breakerBlocks || idleMs >= LIMITS.breakerMs)) {
    const why = `circuit breaker: ${idle >= LIMITS.breakerBlocks ? `${idle} blocks in a row` : `${mins(idleMs)} of active time`} with no new commit, merge, claim or note${i.workUnread ? ` (${i.workUnread})` : ''}`
    return stop(why, endEvery(i.claim, 'failed', why), claim ? [] : [{ kind: 'failed', ...where, text: why }])
  }

  let release: Release | undefined
  let told = ''
  if (claim && claim.attempts > LIMITS.attempts) {
    release = { issue: claim.issue, state: 'parked', why: `attempt ${claim.attempts}: an issue is parked after ${LIMITS.attempts} attempts in a night` }
  } else {
    const over = overdueClaim(i.claim, d.waits, now)
    if (over) release = { issue: over.claim.issue, state: 'parked', why: stuckWhy(over.active) }
  }
  // #2511: with nothing to end, a session whose own work is still working rests until that work
  // reports (its report starts a turn) or busyRestMs passes, rather than being blocked into turns
  // that can only wait. The rest is counted against the night's cap, so work that never reports
  // cannot rest the night away, and it is no wait on a limit, so the claim's active time still runs
  // toward its stuck limit. The breaker counts afresh from here. A park the watchdog made is kept
  // for the next block to say.
  if (busy !== null && !release) {
    d.blocks++
    d.idleBlocks = 0
    d.progressAt = now
    d.resumeAt = now + LIMITS.busyRestMs
    d.waitingOn = busy
    const why = `its own background work is still working (${busy}), so it rests until that reports back, ${mins(LIMITS.busyRestMs)} at most`
    return { kind: 'rest', record: d, why, reload: false, notes: [{ kind: 'heartbeat', ...where }] }
  }
  // What the release says is not written here: whether it ended is known only once the queue has
  // answered, so blockTold puts it in front of this reason then (#925).
  if (d.parked) {
    told += thenNext(d.parked)
    d.parked = null
  }

  const measuredAt = d.weeklyAt ?? d.since
  if (d.finishing || now - measuredAt >= LIMITS.unmeasuredMs) {
    const first = !d.finishing
    d.finishing = true
    const why = `the weekly usage has had no reading for ${mins(now - measuredAt)}, so the night stops after the issue in hand (unmeasured)`
    const unmeasured: Note[] = first ? [{ kind: 'finding', ...where, text: why }] : []
    // Claims that cannot be read just now may still hold one: blocked on rather than stopped on it.
    // It stops once nothing is left to finish, or the claim in hand is itself ended, every older
    // claim then ended with it (#3342). An older claim parked past its time leaves the claim in hand
    // to finish: that park is said in this block, never a stop that leaves the claim in hand held.
    if ((!claim && i.claim.state !== 'unknown') || (release && release.issue === claim?.issue)) return stop(why, endEvery(i.claim, 'parked', why, release), unmeasured)
    d.blocks++
    if (!progressed) d.idleBlocks++
    return {
      kind: 'block', record: d, ...(release ? { release } : {}), notes: [...unmeasured, { kind: 'heartbeat', ...where }],
      reason: `${told}${unread}Finish ${claim ? `#${claim.issue}` : 'the issue in hand'} and release it, then claim nothing new: ${why}. ${i.rules}`,
    }
  }

  d.blocks++
  if (!progressed) d.idleBlocks++
  // A release says the next step itself, ended or not, so no status is given beside it.
  const status = unread ? unread : release ? '' : claim ? `You hold #${claim.issue} in ${claim.repo} (attempt ${claim.attempts}): carry on with it. ` : 'You hold no issue: work toward the goal, claiming the next of its issues if it names any. '
  return { kind: 'block', record: d, ...(release ? { release } : {}), notes: [{ kind: 'heartbeat', ...where }], reason: `${told}${status}${i.rules}` }
}

/** Where a refused release is run from: the repository the session is in (null when none) and the session. */
export type ReleaseAt = { root: string | null; self: string }

/**
 * What a block says about a claim the driver or its watchdog ended through the queue, built only
 * once the queue has answered (#925), so one block never says both that it failed and that it is
 * ended. `failed` is null when it ended, else the queue's answer, which reaches Claude only as data
 * (#922). A refused one names the one command that ends it.
 */
export const releaseTold = (by: 'driver' | 'watchdog', rel: Release, failed: string | null, at: ReleaseAt): string => {
  const [did, todo] = rel.state === 'parked' ? ['parked #N', 'park #N'] : ['ended #N as failed', 'end #N as failed']
  const n = (s: string) => s.replace('#N', `#${rel.issue}`)
  if (failed === null) return `The ${by} ${n(did)} (${rel.why}); its claim is ended, so leave it and claim the next issue.`
  const run = at.root === null
    ? 'sleep-queue.sh release as the overnight rules say'
    : `\`bash ~/.claude/hooks/lib/sleep-queue.sh release ${shellWord(at.root)} ${rel.issue} ${shellWord(at.self)} ${rel.state} ${shellWord(rel.why)}\``
  return `The ${by} could not ${n(todo)} (${rel.why}), so end its claim yourself with ${run}, then claim the next issue.\n${queueData(failed)}`
}

/** A block's whole reason: what its release came to, from the queue's answer (#925), then the decided reason. */
export const blockTold = (d: Extract<StopDecision, { kind: 'block' }>, failed: string | null, at: ReleaseAt): string =>
  d.release ? `${thenNext(releaseTold('driver', d.release, failed, at))}${d.reason}` : d.reason

export type FailureDecision =
  | { kind: 'wait'; record: DriverRecord; minutes: number; notes: Note[] }
  | { kind: 'stop'; record: DriverRecord | null; why: string; notes: Note[]; releases: Release[] }

/**
 * A turn that ended on an API error (classic.StopFailure). It carries no reset time and calls an
 * overloaded server server_error (#839), so a usage limit and a busy server are both waited out:
 * 5, 10, 20, 40 minutes, then an hour between tries, all night, each wait noted (Dan, 2026-10-07).
 * Anything else (sign in, billing, a refused request) is noted and the session stops (H2, L365).
 */
export const decideFailure = (i: { now: number; self: string; generation: string; repo: string | null; driver: DriverReading; error: string; message: string; weekly: number | null; claim?: ClaimReading }): FailureDecision => {
  const where = i.repo ? { repo: i.repo } : {}
  const said = i.message.replace(/\s+/g, ' ').trim().slice(0, 200)
  if (i.driver.state === 'unreadable') {
    const why = `${i.driver.why}, so after the ${i.error} error the driver stopped rather than retry on a count it cannot keep`
    return { kind: 'stop', record: null, why, releases: endEvery(i.claim, 'failed', why), notes: [{ kind: 'stopped', ...where, text: why }] }
  }
  const d: DriverRecord = i.driver.state === 'ok' ? { ...i.driver.record, waits: [...i.driver.record.waits] } : freshDriver(i.generation, i.self, i.now)
  if (d.stopped) return { kind: 'stop', record: d, why: d.stopped, releases: [], notes: [] }
  if (i.weekly !== null) d.weeklyAt = i.now
  // A stop ends every claim held as Stop's own stops do (#3342): parked at the weekly limit, failed
  // on an error waiting does not cure, through the queue, which writes each note (one writer, #905).
  const claim = i.claim?.state === 'held' ? i.claim.claim : null
  const stop = (why: string, failed: boolean): FailureDecision => {
    d.stopped = why
    const own: Note[] = failed && !claim ? [{ kind: 'failed', ...where, text: why }] : []
    return { kind: 'stop', record: d, why, releases: endEvery(i.claim, failed ? 'failed' : 'parked', why), notes: [...own, { kind: 'stopped', ...where, text: why }] }
  }
  if (i.weekly !== null && i.weekly >= LIMITS.weeklyStop) return stop(`the weekly limit is at ${pct(i.weekly)}, past the ${LIMITS.weeklyStop}% the night stops at`, false)
  if (!RETRY.has(i.error)) return stop(`the API answered ${i.error}${said ? ` (${said})` : ''}, which waiting does not cure`, true)
  const minutes = LIMITS.waitsMin[Math.min(d.waitStep, LIMITS.waitsMin.length - 1)] as number
  d.waitStep++
  d.resumeAt = i.now + minutes * MIN
  d.restDue = false
  // The wait now running is the API error's, never a rest on background work (#2511 lessons review).
  d.waitingOn = null
  d.waits.push({ from: i.now, until: d.resumeAt })
  return { kind: 'wait', record: d, minutes, notes: [{ kind: 'wait', ...where, minutes, error: i.error, ...(said ? { text: said } : {}) }] }
}

/** Whether a wait is over and the session is due to be started again. */
export const resumeDue = (d: DriverRecord, now: number) => !d.stopped && d.resumeAt !== null && now >= d.resumeAt

/**
 * What /sleep sends each other worker with a goal (#1242): a worker idle at its prompt has no turn to
 * end, so the driver, which acts at a Stop, would never reach it. Its own scope modes takes the
 * message and starts the night's work with startPrompt, so the words a model reads are this mod's.
 */
export const SLEEP_START = 'Sleep mode is on: start the night\'s work toward your goal.'

/**
 * Why a start message was not delivered, as one of three things (#2062, L11): auto mode's check
 * refused it, it gave no verdict on it (it could not judge it, which is not a judgement that it is
 * unsafe), or the send failed for any other reason (a hook, a session gone, a throw). Read from the
 * reason's words, as Claude Code 2.1.316 writes them: "Auto mode classifier gave no verdict for",
 * "was not reviewed", "classifier unavailable", "transcript too long" for no verdict, and "Auto mode
 * classifier blocked", "blocked by auto mode" for a refusal. Anything else claims neither.
 */
export const startFailKind = (reason: string): 'refused' | 'no-verdict' | 'error' => {
  if (/no verdict|not reviewed|classifier unavailable|transcript (?:was )?too long|exceeded its context window/i.test(reason)) return 'no-verdict'
  if (/classifier blocked|blocked by auto mode|classifier (?:denied|refused)/i.test(reason)) return 'refused'
  return 'error'
}

/** What happened to one worker's start message, said in a clause, with the reason as given. */
export const startFailBecause = (reason: string): string => {
  const kind = startFailKind(reason)
  if (kind === 'no-verdict') return `auto mode's safety check gave no verdict on its start message (${reason})`
  if (kind === 'refused') return `auto mode's safety check refused its start message (${reason})`
  return `its start message could not be sent (${reason})`
}

/** One worker /sleep could not tell to start: who, and the reason its send came back with. */
export type Unstarted = { who: string; why: string }

/**
 * What Dan reads at /sleep about the workers that were not told to start (#2062): each named with
 * what happened, and how he starts it himself before he goes to bed. An idle worker has no turn to
 * end, so the driver never reaches it; a message typed in that session starts a turn, and the
 * driver keeps it working from its first Stop. Empty when every worker was told.
 */
export const unstartedSaid = (list: readonly Unstarted[]): string => {
  if (!list.length) return ''
  const one = list.length === 1
  const each = list.map(u => `${u.who}, because ${startFailBecause(u.why)}`).join('; ')
  const how = `To start ${one ? 'it' : 'one'}, type "start the night's work" in that session before you sleep.`
  return `Not started, so ${one ? 'it' : 'they'} may do no work tonight unless you start ${one ? 'it' : 'them'}: ${each}. ${how}`
}

/**
 * What Claude is asked to do for the workers whose start message got no verdict (#2062): send the
 * same message itself, with SendMessage, in its reply to /sleep. A send from inside the command
 * belongs to no request of Claude's, which is where Claude Code says a verdict comes from, so the
 * check had nothing to judge it with; Claude's own send is judged by that same check as any other,
 * so nothing goes round it. Only a no verdict is handed on: a refusal is the check's verdict and is
 * never asked again, and a send that failed some other way was never the check's. Arriving from a
 * model, the message reaches that session's Claude as a message rather than through this mod, and
 * starts a turn the driver keeps working from its first Stop. Empty when there is none to ask.
 */
export const sendItselfAsk = (list: readonly (Unstarted & { id: string })[]): string => {
  const ask = list.filter(u => startFailKind(u.why) === 'no-verdict')
  if (!ask.length) return ''
  const each = ask.map(u => `${u.who} (session id ${u.id})`).join('; ')
  return (
    `Auto mode's safety check gave no verdict on the start message /sleep sent to ${each}, because a message sent from inside a command belongs to no request of yours. ` +
    `After your acknowledgement, send it yourself in this reply: find ${ask.length === 1 ? 'that session' : 'each of those sessions'} with ListAgents and send it, with SendMessage, exactly this message: "${SLEEP_START}". ` +
    `Auto mode's check judges your send as it judges any other. If it is refused, never send it again; if it gets no verdict, do only what Claude Code's own message says, once. ` +
    'Never deliver it any other way (a file, a shell command, another tool). ' +
    `Then tell Dan in one line which sessions were started after all, and that any still not started needs him to type "start the night's work" in it before he sleeps.`
  )
}

/** The turn a worker told to start begins with: the overnight rules, its goal among them. */
export const startPrompt = (self: string, root: string, goal: string) =>
  `Sleep mode is on and Dan is asleep: start the night's work now. ${overnightRules(self, root, goal)}`

/** What the session is told when it is started again after a wait. */
export const RESUME = 'Sleep mode: the wait after the API error is over. Carry on with the overnight work where it stopped, checking the claim and the branch before redoing anything.'

/** What a worker is told when its rest for mods out of step is over (#1281). */
export const REST_RESUME = 'Sleep mode: this session rested so its mods could load again. Carry on with the overnight work where it stopped, checking the claim and the branch before redoing anything.'

/**
 * The background work still working, counted (#2511): a subagent the job watcher has seen move in
 * the last twenty minutes, a job this session kept that has not stalled, and a Monitor this session
 * started that Claude Code lists as running with the stop (#2897, #4580), named by its tool. Null for none.
 */
export const busyWords = (subagents: number, keptJobs: number, monitors = 0): string | null => {
  const part = (n: number, one: string) => (n > 0 ? [`${n} ${one}${n === 1 ? '' : 's'}`] : [])
  const parts = [...part(subagents, 'subagent'), ...part(keptJobs, 'kept job'), ...part(monitors, 'Monitor')]
  return parts.length > 1 ? `${parts.slice(0, -1).join(', ')} and ${parts[parts.length - 1]}` : (parts[0] ?? null)
}

/** The words a session is started again with once its wait is over: after a rest for mods out of step, a rest on its own work (#2511), or an API error. */
export const resumeWords = (d: DriverRecord): string =>
  d.restDue
    ? REST_RESUME
    : d.waitingOn
      ? `Sleep mode: this session rested while its own background work ran (${d.waitingOn}), and nothing has reported back yet. Check on that work before redoing anything, then carry on with the overnight work.`
      : RESUME

/**
 * The overnight rules, carried in every block so they survive compaction (#844). `self` and `root`
 * fill in the commands, and `goal` is what this session works toward tonight and nothing else
 * (#1242): the queue is only ever asked for the goal's issues, since a bare `next` once claimed the
 * most urgent open issue in the repository. Nothing here names a phase that is not built.
 */
// A word for a shell command line: left as it is when plain, else single quoted, so a repository
// path with a space or an apostrophe (Dan's work MacBook has both) runs as written.
const shellWord = (s: string) => (/^[\w@%+=:,./-]+$/.test(s) ? s : `'${s.replace(/'/g, "'\\''")}'`)

// The goal as one quoted sentence: its own double quotes made single and its lines joined, so it can
// neither end the quotation early nor break the rules into pieces.
const quoted = (goal: string) => `"${goal.replace(/"/g, "'").split(/\s+/).filter(Boolean).join(' ')}"`

export const overnightRules = (self: string, rootPath: string, goal: string) => {
  const root = shellWord(rootPath)
  const me = shellWord(self)
  return [
    'Overnight rules (sleep mode): Dan is asleep and asks nothing tonight.',
    `Tonight's goal, as Dan set it: ${quoted(goal)}. Work only toward it: never any other issue or task, however urgent.`,
    `If the goal names issues, or a milestone, its open issues (read them with gh issue list --milestone), claim them with \`bash ~/.claude/hooks/lib/sleep-queue.sh next ${root} ${me} <the goal's issue numbers>\`, naming every one of them each time; it claims the first one free, prints the issue and a worktree of its own, and claims nothing without them. Work only in that worktree, never switch branches in the primary checkout.`,
    // #2011: the report credits a merge only from a done note naming its repository and number (a
    // claim's release writes one; a goal naming no issue has no claim), so the rules ask for it, by
    // an example (L270), and sleep_note refuses a done note without them.
    'If the goal names no issue, work the task itself in a worktree of its own (git worktree add under .claude/worktrees), never in the primary checkout, committing as you go and noting each step done with sleep_note (kind progress, with text), since only a claim\'s commits are read as progress; note each pull request you merge as done, as in `sleep_note \'{"kind":"done","repo":"owner/name","pr":<its number>,"text":"<what it did>"}\'` (an issue closed with no pull request: issue in place of pr), or the report calls it unaccounted for.',
    `If \`next\` prints attempts=${LIMITS.attempts + 1} or more, release that issue as parked at once and claim the next.`,
    'Work it test first, open a pull request, and follow the repository\'s own merge rules.',
    // #3330: a done note ends its writer's claim (sleep-queue.sh done-noted), so the rules say so.
    `When an issue is finished, or cannot be, end the claim with \`bash ~/.claude/hooks/lib/sleep-queue.sh release ${root} <issue> ${me} done|parked|failed "<why>"\` (it writes the note for the report), then claim the next of the goal's issues. A done note you write yourself with sleep_note naming the issue ends your claim on it as done too, so a finished issue is never left held and timed.`,
    // #1771, #4734: a question is asked before bed in a dialog, so it is a real question carrying
    // the answers Dan picks from and the one recommended with why, shown in an example (a rule an
    // example breaks is the one copied, L270), and sleep_note refuses one without them.
    'Write anything for Dan with sleep_note from ~/.claude/hooks/lib/sleep.sh: a question about an issue (kind question, with repo as owner/name, issue as its number, text as the question itself ending in a question mark, options as two or three answers Dan can pick that each say what picking it does, recommended as the one you think best, word for word, and reason as one line of why; where the choice is only Dan\'s preference, preference as true in place of recommended and reason; sleep_note refuses one missing any of these), which is asked before bed next time, as in `sleep_note \'{"kind":"question","repo":"owner/name","issue":<its number>,"text":"<the question>","options":["<the answer you recommend>","<another answer>"],"recommended":"<the answer you recommend>","reason":"<why, in one line>"}\'`; information that asks nothing is a finding, never a question; a proposed issue (kind issue, with repo as owner/name, title, priority as p0 to p4, labels as a list, milestone, and text); a lesson (kind lesson, with the rule word for word as its text); or anything noticed (kind finding). The morning session files the proposed issues worth filing and offers Dan the lessons; never file issues, add lessons or ask him.',
    `When the goal is met, \`next\` prints none, or nothing more toward it can be done tonight, write \`sleep_note '{"kind":"stopped","by":"${self}","text":"<why>"}'\` and stop.`,
    'What is done is judged from commits and notes, never from what you say, so commit and note as you go.',
  ].join(' ')
}
