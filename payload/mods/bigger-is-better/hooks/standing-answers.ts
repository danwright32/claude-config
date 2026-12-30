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

const VERSION_NAMES = ['asked', 'bigger'] as const

export const COST_KINDS = ['none', 'machine time', 'new spending', 'upkeep'] as const

export type CostKind = (typeof COST_KINDS)[number]

export type CostKinds = { asked?: CostKind; bigger?: CostKind }

export const COST_KIND = 'recurringCostKind'

const COST_KIND_SAID = `what kind of cost that is, one of: ${COST_KINDS.join('; ')}`

const NOT_CHARGED = /\b(?:no|without(?: any)?|zero)\s+(?:(?:new|extra|added|more|further|additional)\s+)?(?:paid \w+|bills?|billing|charges?|fees?|costs?|money|spend(?:ing)?|pric(?:e|ing)|subscriptions?)\b/gi

const NAMES_A_PRICE =
  /[$\u20ac\u00a3\u00a5]\s?\d|\b(?:usd|eur|gbp|dollars?|cents?|bucks?|bill(?:s|ed|ing|able)?|invoic(?:e[sd]?|ing)|subscri(?:be[sd]?|ptions?)|pric(?:e[sd]?|ing)|fees?|charg(?:e[sd]?|ing)|metered|overages?|purchas(?:e[sd]?|ing)|licen[sc](?:e[sd]?|ing)|pay[- ]as[- ]you[- ]go|seats?|spend(?:s|ing)?|paid (?!for\b)\w+|pa(?:y|ys|ying) (?:for|per)|costs? (?:real )?money|(?:runner|actions|github|ci|hosted|billable|windows|macos|linux)[- ](?:min(?:ute)?s?|hours?))\b/i

const NEEDS_A_PERSON =
  /\b(?:upkeep|by hand|hand (?!backs?\b|offs?\b|overs?\b)\w+|manual(?:ly)?|renew(?:s|ed|als?|ing)?|to (?:review|approve)|(?:ops|staff|team|people|person) time|(?:some(?:one|body)|a person) (?:must|has to|needs? to|will need to))\b/i

const machineTimeAlone = (cost: string): boolean => !NAMES_A_PRICE.test(cost.replace(NOT_CHARGED, ' ')) && !NEEDS_A_PERSON.test(cost)

const costTaken = (cost: string, kind: CostKind | undefined): boolean => {
  const none = saysNone(cost, 'none')
  if (kind === undefined || kind === 'none') return none
  return kind === 'machine time' && !none && machineTimeAlone(cost)
}

const SHOWN_MOST = 60

const shownAs = (said: unknown): string => {
  const text = JSON.stringify(said) ?? String(said)
  return text.length > SHOWN_MOST ? `${text.slice(0, SHOWN_MOST - 3)}...` : text
}

export const readCostKinds = (input: Record<string, unknown>): { offer: Record<string, unknown>; costKinds: CostKinds; problems: string[] } => {
  const offer = { ...input }
  const costKinds: CostKinds = {}
  const problems: string[] = []
  for (const name of VERSION_NAMES) {
    const version = input[name]
    if (!isFields(version)) continue
    const { [COST_KIND]: said, ...rest } = version
    offer[name] = rest
    const path = `${name}.${COST_KIND}`
    const costPath = `${name}.recurringCost`
    const cost = typeof rest.recurringCost === 'string' ? rest.recurringCost : undefined
    const kind = COST_KINDS.find(known => known === said)
    if (said !== undefined && kind === undefined) problems.push(`"${path}" is ${shownAs(said)}, and it must say ${COST_KIND_SAID}`)
    else if (cost === undefined) continue
    else if (kind === undefined && saysNone(cost, 'none')) costKinds[name] = 'none'
    else if (kind === undefined) problems.push(`it is missing "${path}" (beside the cost in "${costPath}", ${COST_KIND_SAID})`)
    else if (kind === 'none' && !saysNone(cost, 'none')) problems.push(`"${path}" is "none" and "${costPath}" names a cost: write that cost as "none" alone, or say ${COST_KIND_SAID}`)
    else if (kind !== 'none' && saysNone(cost, 'none')) problems.push(`"${path}" is "${kind}" and "${costPath}" says there is none: name the cost there, or say ${COST_KIND_SAID}`)
    else costKinds[name] = kind
  }
  return { offer, costKinds, problems }
}

export const costKindsKept = (kept: unknown): { costKinds?: CostKinds } | undefined => {
  if (kept === undefined) return {}
  if (!isFields(kept)) return undefined
  const costKinds: CostKinds = {}
  for (const [name, said] of Object.entries(kept)) {
    const version = VERSION_NAMES.find(known => known === name)
    const kind = COST_KINDS.find(known => known === said)
    if (version === undefined || kind === undefined) return undefined
    costKinds[version] = kind
  }
  return { costKinds }
}

const judged = (offer: AnyOffer, name: VersionName): VersionName => ('bigger' in offer ? name : 'asked')

export const machineTimeOf = (offer: AnyOffer, name: VersionName, costKinds?: CostKinds): string | undefined => {
  const version = 'bigger' in offer ? offer[name] : offer.asked
  return costKinds?.[judged(offer, name)] === 'machine time' ? version.recurringCost : undefined
}

export const standingTakes = (offer: AnyOffer, name: VersionName, sentTo?: SentTo, costKinds?: CostKinds): boolean => {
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
    costTaken(version.recurringCost, costKinds?.[judged(offer, name)]) &&
    saysNone(version.safetyControls, 'none touched') &&
    ![version.what, version.risk, ...version.removes, 'plan' in version ? version.plan : '', 'breaks' in version ? version.breaks : ''].some(text => CANNOT_BE_PUT_BACK.test(String(text)))
  )
}

const recommendedOf = (offer: AnyOffer): VersionName => ('bigger' in offer ? offer.recommended : 'asked')

export const settledPick = (offer: AnyOffer, sentTo?: SentTo, costKinds?: CostKinds): StoredPick | undefined => {
  if (!standingTakes(offer, recommendedOf(offer), sentTo, costKinds)) return undefined
  return 'bigger' in offer ? offer.recommended : 'none-bigger-confirmed'
}
