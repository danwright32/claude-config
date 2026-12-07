// The checks a stored value passes as one of the guard's records is read back. Pure, and it imports
// nothing but a type, so the reader of any record can import it without a cycle.

import type { StoredPick } from './offer-format-3.ts'

/** Every pick a claim can be stored with. */
export const PICKS: readonly StoredPick[] = ['asked', 'bigger', 'none-bigger-confirmed']

export const isTime = (v: unknown): v is string => typeof v === 'string' && /^\d{4}-\d\d-\d\dT/.test(v) && !Number.isNaN(Date.parse(v))
export const isCount = (v: unknown): v is number => typeof v === 'number' && Number.isInteger(v) && v >= 0
export const isWords = (v: unknown): v is string => typeof v === 'string' && v.trim() !== ''
export const among = <T extends string>(list: readonly T[], v: unknown): v is T => list.some(x => x === v)
