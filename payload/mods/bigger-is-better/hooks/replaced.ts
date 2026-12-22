import type { EngineInterface } from 'claude-code'
import { isTime, isWords } from './kept-values.ts'
import { OFFER_ID, isFields } from './offer-format-4.ts'
import { reads } from './settled.ts'
import { TRIES, readAt, setAt } from './versions.ts'

export const REPLACED_FORMAT = 1
export const REPLACED_PREFIX = 'replaced:'
export const replacedKey = (offer: string): string => `${REPLACED_PREFIX}${offer}`

/** The pick under `offer` and the offer `by` made in its place: when that offer was stored, and the session that made it. */
export type ReplacedPick = { v: 1; offer: string; by: string; at: string; session: string }

/** A stored value read as the record of the pick under `offer`, all of it, or why it does not read as one. */
export const readReplaced = (offer: string, kept: unknown): { replaced: ReplacedPick } | { unread: string } => {
  if (!isFields(kept)) return { unread: 'it is not a record' }
  if (kept.v !== REPLACED_FORMAT) return { unread: `it was written under format ${String(kept.v)}, and this version of the guard reads only format ${REPLACED_FORMAT}` }
  if (kept.offer !== offer) return { unread: 'it is the record of another offer' }
  if (typeof kept.by !== 'string' || !OFFER_ID.test(kept.by) || kept.by === offer) return { unread: 'it names no offer that took the place of the pick' }
  if (!isTime(kept.at)) return { unread: 'it holds no time' }
  if (!isWords(kept.session)) return { unread: 'it names no session' }
  return { replaced: { v: REPLACED_FORMAT, offer, by: kept.by, at: kept.at, session: kept.session } }
}

reads('replaced', (offer, kept) => {
  const read = readReplaced(offer, kept)
  return 'unread' in read ? undefined : { by: read.replaced.by, at: Date.parse(read.replaced.at), session: read.replaced.session }
})

export async function replacedAt($: EngineInterface, offer: string): Promise<{ replaced: ReplacedPick } | { unread: string } | undefined> {
  const held = await readAt($, replacedKey(offer))
  return held.value === undefined || held.value === null ? undefined : readReplaced(offer, held.value)
}

/** The record kept, over whatever the store held for that pick. Throws when the store fails or the write never lands. */
export async function keepReplaced($: EngineInterface, record: Omit<ReplacedPick, 'v'>): Promise<void> {
  const key = replacedKey(record.offer)
  for (let i = 0; i < TRIES; i++) {
    const held = await readAt($, key)
    if (await setAt($, key, { v: REPLACED_FORMAT, ...record }, held.version)) return
  }
  throw new Error('the record was changed by another write each time it was tried')
}
