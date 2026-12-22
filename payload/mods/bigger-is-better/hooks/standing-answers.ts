import type { EngineInterface } from 'claude-code'
import { isFields, type StoredPick } from './offer-format-4.ts'
import type { AnyOffer } from './offer.ts'
import { standingAnswer, type StandingAnswer, type StandingChoice } from './mod-kit/standing.ts'

export type ByStanding = { by: 'standing'; on: string }

export async function standingFor($: EngineInterface, choice: StandingChoice): Promise<StandingAnswer | undefined> {
  return standingAnswer({ home: () => $.env.get('HOME'), exists: path => $.fs.exists(path), read: path => $.fs.read(path) }, choice)
}

export const byStanding = (answer: StandingAnswer): ByStanding => ({ by: 'standing', on: answer.on })

export const standingSince = (kept: unknown): string | undefined => (isFields(kept) && kept.by === 'standing' && typeof kept.on === 'string' ? kept.on : undefined)

export const whoChose = (kept: unknown): string => {
  const since = standingSince(kept)
  return since === undefined ? 'Dan chose' : `Dan's standing answer of ${since} chose`
}

const saysNone = (text: string, none: string): boolean => text.trim().replace(/\.$/, '').toLowerCase() === none

export const settledPick = (offer: AnyOffer): StoredPick | undefined => {
  if (offer.kindOfWork === 'visual design') return undefined
  const version = 'bigger' in offer ? offer[offer.recommended] : offer.asked
  const undoable =
    version.removes.length === 0 &&
    'removesPaths' in version &&
    Array.isArray(version.removesPaths) &&
    version.removesPaths.length === 0 &&
    saysNone(version.recurringCost, 'none') &&
    saysNone(version.safetyControls, 'none touched')
  if (!undoable) return undefined
  return 'bigger' in offer ? offer.recommended : 'none-bigger-confirmed'
}
