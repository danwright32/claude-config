// What a dispatched agent's claim keeps beside its pass: the release or the urgent patch its branch
// is built under, which a pass has no field for. The merge of that branch is read against it, so a
// job an agent built is judged at its merge as the main session's own is: an urgent patch's
// question comes due (owed.ts), and a released job is sized against the version asked for
// (results.ts).
//
// A record names the format that wrote it (`v`) and is read by that format's reader and no other.

import type { EngineInterface } from 'claude-code'
import { isTime } from './kept-values.ts'
import { isFields } from './offer-format-4.ts'
import { passOf, sha256 } from './passes.ts'
import { TRIES, deleteAt, readAt, setAt } from './versions.ts'

export const HANDED_FORMAT = 1
export const HANDED_PREFIX = 'handed:'

/** An agent's branch, by its subject, and the release (an offer id) or urgent patch (a question id) it is built under. */
export type Handed = {
  v: 1
  subject: string
  main: string
  branch: string | null
  lasting: boolean
  session: string
  at: string
  released?: string
  urgent?: string
}

export const handedKey = async (subject: string): Promise<string> => `${HANDED_PREFIX}${await sha256(subject)}`

const words = (v: unknown): v is string => typeof v === 'string' && v.trim() !== ''

/** A stored record read for `subject`, or why it does not read as one. */
export const readHanded = (subject: string, kept: unknown): { handed: Handed } | { unread: string } => {
  if (!isFields(kept)) return { unread: 'it is not a record' }
  if (kept.v !== HANDED_FORMAT) return { unread: `it was written under format ${String(kept.v)}, and this version of the guard reads only format ${HANDED_FORMAT}` }
  if (kept.subject !== subject) return { unread: 'it is the record of another subject' }
  if (typeof kept.main !== 'string' || !kept.main.startsWith('/') || (kept.branch !== null && !words(kept.branch)) || typeof kept.lasting !== 'boolean' || !words(kept.session) || !isTime(kept.at))
    return { unread: 'it does not say whose branch it is or when it was kept' }
  if ((kept.released === undefined) === (kept.urgent === undefined)) return { unread: 'it names neither a release nor an urgent patch, or both' }
  if (kept.released !== undefined && !words(kept.released)) return { unread: 'its release names no offer' }
  if (kept.urgent !== undefined && !words(kept.urgent)) return { unread: 'its urgent patch names no question' }
  const base = { v: HANDED_FORMAT, subject, main: kept.main, branch: kept.branch as string | null, lasting: kept.lasting, session: kept.session, at: kept.at } as const
  return { handed: kept.released !== undefined ? { ...base, released: kept.released as string } : { ...base, urgent: kept.urgent as string } }
}

/** Keeps `h` for its subject over whatever the store held, and reads it back. Throws when the store fails or does not keep it. */
export async function keepHanded($: EngineInterface, h: Handed): Promise<void> {
  const key = await handedKey(h.subject)
  for (let i = 0; i < TRIES; i++) {
    const held = await readAt($, key)
    if (!(await setAt($, key, h, held.version))) continue
    const back = readHanded(h.subject, (await readAt($, key)).value)
    if (!('handed' in back) || back.handed.at !== h.at) throw new Error('the store did not keep it')
    return
  }
  throw new Error('the record was changed by another write each time it was tried')
}

/** The record kept for `subject`, or undefined where none is. Throws when the store fails or what it keeps does not read. */
export async function handedOf($: EngineInterface, subject: string): Promise<Handed | undefined> {
  const r = await readAt($, await handedKey(subject))
  if (r.value === undefined || r.value === null) return undefined
  const read = readHanded(subject, r.value)
  if ('unread' in read) throw new Error(`what the store holds for ${subject} ${read.unread}`)
  return read.handed
}

/**
 * Every record kept for the urgent patch under question `owed`, and each record that does not
 * read, by its store key, with why. Those are listed, not thrown on: one stays in the store for
 * good, and failing on it would stop every urgent patch an agent built from coming due by its merge.
 * Throws when the store fails.
 */
export async function handedUrgent($: EngineInterface, owed: string): Promise<{ handed: Handed[]; unread: { key: string; why: string }[] }> {
  return handedWhere($, h => h.urgent === owed)
}

/**
 * Every record kept for a branch built under the release of offer `offer`, and each record that
 * does not read, as handedUrgent lists them. Throws when the store fails.
 */
export async function handedReleased($: EngineInterface, offer: string): Promise<{ handed: Handed[]; unread: { key: string; why: string }[] }> {
  return handedWhere($, h => h.released === offer)
}

async function handedWhere($: EngineInterface, mine: (h: Handed) => boolean): Promise<{ handed: Handed[]; unread: { key: string; why: string }[] }> {
  const handed: Handed[] = []
  const unread: { key: string; why: string }[] = []
  for (const key of (await $.store.keys()).filter(k => k.startsWith(HANDED_PREFIX))) {
    const r = await readAt($, key)
    const subject = isFields(r.value) && typeof r.value.subject === 'string' ? r.value.subject : undefined
    const read = subject !== undefined ? readHanded(subject, r.value) : { unread: 'names no subject' }
    if ('unread' in read) unread.push({ key, why: `what the store holds ${subject !== undefined ? `for ${subject}` : `under ${key}`} ${read.unread}` })
    else if (mine(read.handed)) handed.push(read.handed)
  }
  return { handed, unread }
}

/**
 * Removes each record older than `keepMs` at `now` whose pass is gone, replaced or ended, and
 * answers how many it removed, kept and could not read. A record whose pass still passes is kept
 * at any age, since its merge is still to be judged. What cannot be read is left where it is.
 * Throws when the store fails.
 */
export async function sweptHanded($: EngineInterface, now: number, keepMs: number): Promise<{ removed: number; kept: number; unread: number }> {
  const count = { removed: 0, kept: 0, unread: 0 }
  for (const key of (await $.store.keys()).filter(k => k.startsWith(HANDED_PREFIX))) {
    const r = await readAt($, key)
    const read = isFields(r.value) && typeof r.value.subject === 'string' ? readHanded(r.value.subject, r.value) : { unread: 'it names no subject' }
    if ('unread' in read) {
      count.unread++
      continue
    }
    const h = read.handed
    const pass = now - Date.parse(h.at) > keepMs ? await passOf($, h.subject, h.lasting, h.session) : undefined
    const stands = pass !== undefined && pass.at === h.at && pass.ended === undefined
    if (now - Date.parse(h.at) > keepMs && !stands && (await deleteAt($, key, r.version))) count.removed++
    else count.kept++
  }
  return count
}
