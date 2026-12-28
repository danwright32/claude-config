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

const OUTSIDE_SLACK = [
  /\b(?:e-?mail(?:s|ed|ing)?|sms|text(?:s|ed|ing)|text messages?|(?:by|via|a) text|letters?|push notifications?)\b/i,
  /(?:^|[.;:,] *|\b(?:to|and|or|then|will|it|that) )text (?:the|a|an|each|every|whoever|them|him|her)\b/i,
  /(?:^|[.;:,] *|\b(?:to|and|or|then|will|it|that) )page (?:the (?:on|person|team|owner|engineer)|whoever|somebody|someone|them)\b/i,
  /\b(?:phone calls?|voice ?mails?|pagers?|pagerduty|whatsapp|microsoft teams|teams (?:post|message|channel)s?)\b/i,
  /\b(?:to|send|sends|tell|tells|notify|notifies|message|messages|remind|reminds|reach|reaches) (?:(?:the|a|an|each|every|our|all) )?(?:customer|client|borrower|consumer|applicant)s?\b/i,
]

const textsIn = (value: unknown): string[] => (typeof value === 'string' ? [value] : typeof value === 'object' && value !== null ? Object.values(value).flatMap(textsIn) : [])

const wordingUnseen = (offer: AnyOffer): boolean => {
  if (offer.whatItIsFor !== 'alert or automated message') return false
  const texts = textsIn(offer)
  return !texts.some(text => /\bslack\b/i.test(text)) || texts.some(text => OUTSIDE_SLACK.some(way => way.test(text)))
}

export const settledPick = (offer: AnyOffer): StoredPick | undefined => {
  if (offer.kindOfWork === 'visual design' || wordingUnseen(offer)) return undefined
  const version = 'bigger' in offer ? offer[offer.recommended] : offer.asked
  const other = 'bigger' in offer ? offer[offer.recommended === 'bigger' ? 'asked' : 'bigger'] : undefined
  const goneEitherWay = new Set(other?.removes.map(plainly))
  const undoable =
    version.removes.every(entry => goneEitherWay.has(plainly(entry))) &&
    'removesPaths' in version &&
    Array.isArray(version.removesPaths) &&
    version.removesPaths.length === 0 &&
    saysNone(version.recurringCost, 'none') &&
    saysNone(version.safetyControls, 'none touched') &&
    ![version.what, version.risk, ...version.removes, 'plan' in version ? version.plan : '', 'breaks' in version ? version.breaks : ''].some(text => CANNOT_BE_PUT_BACK.test(String(text)))
  if (!undoable) return undefined
  return 'bigger' in offer ? offer.recommended : 'none-bigger-confirmed'
}
