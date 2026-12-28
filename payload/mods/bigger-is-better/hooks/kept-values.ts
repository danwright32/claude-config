// The checks a stored value passes as one of the guard's records is read back. Pure, and it imports
// nothing but a type, so the reader of any record can import it without a cycle.

import type { StoredPick } from './offer-format-4.ts'

/** Every pick a claim can be stored with. */
export const PICKS: readonly StoredPick[] = ['asked', 'bigger', 'none-bigger-confirmed']

export const isTime = (v: unknown): v is string => typeof v === 'string' && /^\d{4}-\d\d-\d\dT/.test(v) && !Number.isNaN(Date.parse(v))
export const isCount = (v: unknown): v is number => typeof v === 'number' && Number.isInteger(v) && v >= 0
export const isWords = (v: unknown): v is string => typeof v === 'string' && v.trim() !== ''
export const among = <T extends string>(list: readonly T[], v: unknown): v is T => list.some(x => x === v)

export const otherFormat = (v: unknown, readsOnly: number): string =>
  typeof v === 'number' && Number.isInteger(v) ? `it was written under format ${v}, and this version of the guard reads only format ${readsOnly}` : 'it names no format it was written under'

/**
 * Whether a stored value names a format later than `latest`, the latest this version of the guard
 * reads for that kind of record. A newer guard wrote such a value, so a session running that guard
 * reads it, and nothing here may write over it.
 */
export const writtenLater = (kept: unknown, latest: number): boolean => {
  const format: unknown = typeof kept === 'object' && kept !== null ? (kept as { v?: unknown }).v : undefined
  return typeof format === 'number' && Number.isInteger(format) && format > latest
}
