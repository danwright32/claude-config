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

export type PickedBy = { his: string; yours: string }
export type Since = string | null | undefined

export const whosePick = (since: Since): PickedBy =>
  since === null ? { his: 'the pick on record', yours: 'the pick on record' } : since === undefined ? { his: "Dan's pick", yours: 'your pick' } : { his: `the pick Dan's standing answer of ${since} made`, yours: 'the pick your standing answer made' }

export const standingKept =(kept: unknown): Partial<ByStanding> => {
  const since = standingSince(kept)
  return since === undefined ? {} : { by: 'standing', on: since }
}

export const judgedBy = (since: string | undefined): string => (since === undefined ? 'You judged' : `Your standing answer of ${since} judged`)

const CANNOT_BE_PUT_BACK = /\b(?:irreversibl[ey]|not reversible|unrecoverabl[ey]|permanent(?:ly)?|for good|for ever|forever|(?:cannot|can['\u2019]t|can not|no way to) (?:be )?(?:undone|undo|reversed|reverse|recovered|recover|restored|restore|put back)|(?:(?:delet|eras|wip|purg|destroy|truncat)(?:es?|ed|ing|s)?|drop(?:s|ped|ping)?|overwr(?:it(?:es?|ing|ten)|ote)) (?:\w+ ){0,3}(?:data|rows?|records?|columns?|tables?|files?|history|backups?|users?|accounts?|customers?))\b/i

const plainly = (text: string): string => text.trim().replace(/\.$/, '').toLowerCase()

const saysNone = (text: string, none: string): boolean => plainly(text) === none

const MESSAGE = 'alert or automated message'

export const SENT_TO = ['our own Slack', 'anywhere else'] as const

export type SentTo = (typeof SENT_TO)[number]

export const readSentTo = (offer: Record<string, unknown>, sentTo: unknown): { sentTo?: SentTo } | { problem: string } => {
  if (sentTo === undefined && offer.whatItIsFor !== MESSAGE) return {}
  const known = SENT_TO.find(place => place === sentTo)
  if (known !== undefined) return { sentTo: known }
  return { problem: `${sentTo === undefined ? 'missing "sentTo"' : '"sentTo" is outside its list'}, which says where a message the job sends goes, one of: ${SENT_TO.join('; ')}` }
}

export type VersionName = 'asked' | 'bigger'

export const standingTakes = (offer: AnyOffer, name: VersionName, sentTo?: SentTo): boolean => {
  if (offer.kindOfWork === 'visual design' || sentTo === 'anywhere else' || (offer.whatItIsFor === MESSAGE && sentTo === undefined)) return false
  if (!('bigger' in offer) && name === 'bigger') return false
  const version = 'bigger' in offer ? offer[name] : offer.asked
  const other = 'bigger' in offer ? offer[name === 'bigger' ? 'asked' : 'bigger'] : undefined
  const goneEitherWay = new Set(other?.removes.map(plainly))
  return (
    version.removes.every(entry => goneEitherWay.has(plainly(entry))) &&
    'removesPaths' in version &&
    Array.isArray(version.removesPaths) &&
    version.removesPaths.length === 0 &&
    saysNone(version.recurringCost, 'none') &&
    saysNone(version.safetyControls, 'none touched') &&
    ![version.what, version.risk, ...version.removes, 'plan' in version ? version.plan : '', 'breaks' in version ? version.breaks : ''].some(text => CANNOT_BE_PUT_BACK.test(String(text)))
  )
}

export const settledPick = (offer: AnyOffer, sentTo?: SentTo): StoredPick | undefined => {
  if (!standingTakes(offer, 'bigger' in offer ? offer.recommended : 'asked', sentTo)) return undefined
  return 'bigger' in offer ? offer.recommended : 'none-bigger-confirmed'
}
