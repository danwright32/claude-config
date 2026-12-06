import type { ClaimReading, Note } from './driver.ts'
import type { HeldDelivery } from './nightheld.ts'
import { endSaid, type SessionReading, type SleepRecord } from './sleep.ts'
import { morningPrompt } from './wake.ts'

// /wake-here (#4437): one session leaves the night, and every other session sleeps on. Dan,
// 2026-12-04: "I need a way to turn sleep mode off for just a single session without waking every
// other session". What leaving does, in what order, and every word it says are decided here;
// register.ts hands in the calls that reach the Mac, and sleep.ts holds how the mark is read
// (readingFor). The record is never touched: the night's summary, its proposals and the Mac's keep
// awake hold all wait for the night's own end.

/** What the mark holds: who left which night, and when. Only its being there is read; the fields are for a person looking in the folder. */
export const awakeMark = (generation: string, session: string, at: number) => JSON.stringify({ v: 1, generation, session, at })

export const HERE_NOT_ON = 'Sleep mode is not on, so there is nothing to take this session out of.'
export const hereUnreadable = (why: string) => `The sleep record cannot be read (${why}), so this session was not taken out of sleep mode. /wake clears the record for every session.`
export const HERE_NO_NIGHT = 'The sleep record names no night, so one session cannot be taken out of it. /wake ends sleep mode for every session.'
export const hereUnwritten = (why: string) => `This session could not be taken out of sleep mode: its mark could not be written (${why}). It is still asleep.`

const issuesSaid = (issues: readonly number[]) => {
  const named = issues.map(i => `#${i}`)
  return named.length < 2 ? (named[0] ?? '') : `${named.slice(0, -1).join(', ')} and ${named[named.length - 1]}`
}

/** What became of a night worker's claims when it left: given back, refused by the queue, or not readable at all. */
export type QueueLeft = { freed: number[]; unfreed: { issue: number; why: string }[]; unread?: string }

// The queue answers in tab separated fields led by its verdict; Dan reads only the reason.
const reasonOf = (answer: string) => answer.replace(/^(?:refused|not-released)\t[^\t]*\t/, '').split(/\s+/).filter(Boolean).join(' ')

const queueSaid = (q: QueueLeft, stopped: boolean): string[] => {
  const said: string[] = []
  if (stopped) said.push("It was working the night's queue and has stopped.")
  if (q.freed.length) said.push(`${issuesSaid(q.freed)} went back to the queue for another session.`)
  for (const u of q.unfreed) said.push(`#${u.issue} could not be given back to the queue (${reasonOf(u.why)}), so it stays claimed by this session; type /wake-here again to try once more.`)
  if (q.unread !== undefined) said.push(`Which issue it held could not be read (${reasonOf(q.unread)}), so none was given back; type /wake-here again to try once more.`)
  if (stopped && !q.freed.length && !q.unfreed.length && q.unread === undefined) said.push('It held no issue.')
  return said
}

/**
 * What /wake-here answers once the session is out of the night. `already` is a session that had
 * left before this call, which is told so and has only what was left undone tried again; `queue`
 * is given for a session the record names a night worker; `held` is how many things it held
 * overnight that are put to Dan now.
 */
export const hereSaid = (o: { until: number; now: number; already: boolean; queue?: QueueLeft; held: number; trouble?: { queue?: string; shown?: string; held?: string } }): string =>
  [
    o.already ? 'This session is already out of sleep mode.' : 'This session is out of sleep mode: it asks and delivers again.',
    `Every other session sleeps on, and sleep mode still ends at ${endSaid(o.until, o.now)}, or sooner with /wake.`,
    ...(o.queue ? queueSaid(o.queue, !o.already) : []),
    ...(o.trouble?.queue !== undefined ? [`Whether it was working the night's queue could not be settled (${o.trouble.queue}); type /wake-here again to try once more.`] : []),
    ...(o.trouble?.shown !== undefined ? [`The band and the held card could not be drawn again (${o.trouble.shown}).`] : []),
    ...(o.held ? [`What it held overnight (${o.held === 1 ? 'one thing' : `${o.held} things`}) is put to you now.`] : []),
    ...(o.trouble?.held !== undefined ? [`What it held overnight could not be put to you (${o.trouble.held}); type /wake-here again to have it put to you, or it comes with this session's morning when sleep mode ends.`] : []),
  ].join(' ')

const whyOf = (err: unknown): string => (err instanceof Error ? err.message : String(err))

/** Why the queue is told a claim is given back, and what the night's report says of the worker that left. */
export const HERE_FREE_WHY = 'Dan took this session out of sleep mode with /wake-here'
const hereStopped = (freed: readonly number[]) => `${HERE_FREE_WHY}, so it stopped working the queue${freed.length ? ` and gave back ${issuesSaid(freed)}` : ''}`

/** What every prompt carries in the session that left, in place of the asleep note. */
export const hereNote = (until: number, now: number, worker: boolean) =>
  `Sleep mode is still on for the rest of this Mac until ${endSaid(until, now)}, but Dan took this session out of it with /wake-here: he is at this session, so ask him and deliver to him as when he is awake.${
    worker ? ' This session no longer works the overnight queue: claim nothing from it.' : ''
  } Its summary of the night and the night's proposals wait until sleep mode ends.`

/** What /sleep answers in a session that left the night still running: `where` is startedWhere's words. */
export const sleepWhileHere = (where: string) => `Sleep mode is already on: ${where}. This session left it with /wake-here and stays out of it until the night ends; /sleep does not put it back. Nothing changed.`

/** Said when the turn putting to Dan what the session held could not start. */
export const hereUndelivered = (why: string) =>
  `This session is out of sleep mode, but what it held overnight could not be put to you (${why}). Type /wake-here again to have it put to you; otherwise it comes with this session's morning when sleep mode ends.`

// ---- The mark ----

/** The three calls placing a mark needs, each the caller's own. */
export type MarkIo = { run: (argv: string[]) => Promise<{ exitCode: number; stderr: string }>; write: (path: string, text: string) => Promise<unknown>; read: (path: string) => Promise<string> }

/**
 * Puts a mark in place whole: written beside its name, read back, then renamed onto it, so a reader
 * never meets half a mark and a second /wake-here only replaces one mark with the same. Null once
 * it is in place, else why not; either way nothing is left beside it.
 */
export const placeMark = async (io: MarkIo, mark: string, text: string): Promise<string | null> => {
  const folder = mark.slice(0, mark.lastIndexOf('/'))
  // No reader takes it for a mark: a mark's name ends in .json.
  const beside = `${folder}/.${Math.random().toString(36).slice(2, 10)}.tmp`
  try {
    await io.run(['mkdir', '-p', folder])
    await io.write(beside, text)
    if ((await io.read(beside)) !== text) return 'it did not read back as written'
    const mv = await io.run(['mv', beside, mark])
    return mv.exitCode === 0 ? null : mv.stderr.trim() || `mv exited ${mv.exitCode}`
  } catch (err) {
    return whyOf(err)
  } finally {
    await io.run(['rm', '-f', beside]).catch(() => undefined)
  }
}

// ---- A night worker leaving the queue ----

/** What giving back needs: the claims this session holds, the queue's own release of one as free, the night's notes, and its repository. */
export type QueueIo = { claims: () => Promise<ClaimReading>; free: (issue: number, why: string) => Promise<string | null>; note: (notes: Note[]) => Promise<void>; repo: string | null }

/**
 * A night worker that leaves gives back every issue it holds, as free, so another worker can take
 * it tonight, and the night's report says it stopped because Dan took it out, never that it ended
 * unexpectedly. `fresh` is the call that took it out: one typed again only tries what was left
 * undone, and writes no second stopped note. A claim the queue would not give back is a finding in
 * the report as well as said to Dan, since nobody is working it.
 */
export const giveBack = async (io: QueueIo, fresh: boolean): Promise<QueueLeft> => {
  const left: QueueLeft = { freed: [], unfreed: [] }
  const reading = await io.claims()
  if (reading.state === 'unknown') left.unread = reading.why
  else if (reading.state === 'held') {
    for (const claim of reading.all ?? [reading.claim]) {
      const refused = await io.free(claim.issue, HERE_FREE_WHY)
      if (refused === null) left.freed.push(claim.issue)
      else left.unfreed.push({ issue: claim.issue, why: refused })
    }
  }
  const where = io.repo ? { repo: io.repo } : {}
  await io.note([
    ...(fresh ? [{ kind: 'stopped', ...where, text: hereStopped(left.freed) }] : []),
    ...left.unfreed.map(u => ({ kind: 'finding', ...where, issue: u.issue, text: `the claim on #${u.issue} could not be given back to the queue when Dan took this session out of sleep mode: ${reasonOf(u.why)}` })),
    ...(left.unread !== undefined ? [{ kind: 'finding', ...where, text: `which issue this session held could not be read when Dan took it out of sleep mode (${reasonOf(left.unread)}), so none was given back` }] : []),
  ])
  return left
}

// ---- Leaving ----

export type HereIo = {
  /** This session's own reading, taken now. */
  reading: SessionReading
  now: number
  /** Places this session's mark for a night: null once in place, else why not. */
  mark: (night: string) => Promise<string | null>
  /** For a session the record names a night worker, gives back what it holds; undefined for any other. */
  queue: (record: SleepRecord, fresh: boolean) => Promise<QueueLeft | undefined>
  /** The band, the held card and this session's reminder, drawn again for a session that is out. */
  shown: (record: SleepRecord) => Promise<void>
  /** Starts putting to Dan what this session held in that night and has not yet been put to him: how many things. */
  held: (night: string) => Promise<number>
}
/** `left` is whether this call took the session out, the only case acknowledged as a switch; `out` is the night it is out of, by this call or an earlier one. */
export type HereOutcome = { said: string; left: boolean; out?: SleepRecord; held: number }

/**
 * One session out of the night. The mark is the one step that takes it out, so it comes first and a
 * mark that cannot be placed changes nothing else: the session is still asleep and, if a worker,
 * still holds its claims. Once it is placed the session is out whatever a later step does, so each
 * later step that fails is said to Dan, who is at the session, and the rest still run; a second
 * /wake-here tries again whatever was left undone.
 */
export const leaveNight = async (io: HereIo): Promise<HereOutcome> => {
  const r = io.reading
  if (r.state === 'unreadable') return { said: hereUnreadable(r.why), left: false, held: 0 }
  if (r.state !== 'asleep' && r.state !== 'awake-here') return { said: HERE_NOT_ON, left: false, held: 0 }
  const night = r.record.generation
  if (typeof night !== 'string' || !night) return { said: HERE_NO_NIGHT, left: false, held: 0 }
  const already = r.state === 'awake-here'
  if (!already) {
    const unwritten = await io.mark(night).catch(whyOf)
    if (unwritten !== null) return { said: hereUnwritten(unwritten), left: false, held: 0 }
  }
  const trouble: { queue?: string; shown?: string; held?: string } = {}
  const queue = await io.queue(r.record, !already).catch((err: unknown) => {
    trouble.queue = whyOf(err)
    return undefined
  })
  await io.shown(r.record).catch((err: unknown) => {
    trouble.shown = whyOf(err)
  })
  const held = await io.held(night).catch((err: unknown) => {
    trouble.held = whyOf(err)
    return 0
  })
  return { said: hereSaid({ until: r.record.until, now: io.now, already, ...(queue ? { queue } : {}), held, trouble }), left: !already, out: r.record, held }
}

// ---- What the session held ----

type Held = HeldDelivery & { why?: string; banned?: true }

/**
 * The turn that puts to Dan what the session held overnight, and only that: what it would have
 * handed him, the merges the night's lists held and the actions refused as banned, in the morning's
 * own words for each, under an opening line that says the night goes on.
 */
export const herePrompt = (held: readonly Held[]): string =>
  morningPrompt({
    lead:
      "Dan took this session out of sleep mode with /wake-here: he is at this session now, while the rest of the Mac sleeps on. Put to him only what this session held overnight, as set out below. Its summary of the night and the night's proposals wait until sleep mode ends, so say nothing of them yet.",
    worker: false,
    offers: false,
    issues: [],
    lessons: [],
    held: held.filter(h => h.why === undefined && !h.banned),
    merges: held.filter((h): h is Held & { why: string } => h.why !== undefined && !h.banned),
    banned: held.filter(h => h.banned).map(h => ({ label: h.label, call: h.call })),
  })

/** What /wake-here put to Dan from a session's held list, by the night it was held in. */
export type PutHere = { generation: string; calls: string[] }

/**
 * What is still to be put to Dan in a night's morning: the held list less what /wake-here already
 * put to him that same night. A record from another night takes nothing away, since the same call
 * can be held again on a later night.
 */
export const notPutHere = <H extends { call: string }>(put: PutHere | null, generation: string | null, held: readonly H[]): H[] =>
  put && put.generation === generation ? held.filter(h => !put.calls.includes(h.call)) : [...held]
