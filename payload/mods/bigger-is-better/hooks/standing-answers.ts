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

const MACHINE_WORK = 'runs?|checks?|readings?|reads?|jobs?|tests?|suites?|hooks?|scans?|sweeps?|crons?|quer(?:y|ies)|builds?|agents?'
const ONE_OF_MACHINE_WORK = 'run|check|reading|read|job|test|suite|hook|scan|sweep|cron|query|build|agent'
const BETWEEN = "(?:(?!(?:for|the|of|on|to|in|with|and|or|at|by|from|that|which|when|whose|per|as|is|are)\\b)[\\w'-]+\\s+){0,3}?"
const NOT_DONE_TO = '(?!\\s+(?:the|this|that|these|those|it|them|what|whether|how)\\b)'

const AMOUNT_OF_TIME =
  /\d\s?(?:ms|s|secs?|mins?|h|hrs?|second)\b|\b(?:milliseconds?|seconds|minutes?|mins?|hours?)\b|\bsecond(?=$|[,;.)]|\s+(?:or|per|each|every|more|longer|of|on|an?|at)\b)/i

const BY_A_MACHINE = new RegExp(
  `\\b(?:(?:${MACHINE_WORK})\\b${NOT_DONE_TO}|(?:ci|mac|machine|processor|cpu|launchd|model|lint(?:ing)?|compil(?:e|ing)|rebuil[dt]s?|push(?:es)?|merges?|pull requests?|prs?|deploys?|commits?|prompts?|tool calls?|hand backs?|sessions?)\\b)`,
  'i',
)

const TIME_OF = /(?:\d\s?(?:ms|s|secs?|mins?|h|hrs?)|\b(?:milliseconds?|seconds?|minutes?|mins?|hours?))\s+(?:(?:more|extra|added)\s+)?of\s+((?:(?!(?:per|on|in|for|each|every|at)\b)[\w'-]+\s*){1,5})/gi

const TIME_TO_DO = /(?:\d\s?(?:ms|s|secs?|mins?|h|hrs?)|\b(?:milliseconds?|seconds?|minutes?|mins?|hours?))\s+(?:(?:more|extra)\s+)?to\s+(?!(?:run|build|test|check|scan|deploy|lint|compile|finish|start|each|every)\b)\w/i

const TIME_OF_A_MACHINE = /\b(?:checks?|ci|tests?|build|push|machine|processor|cpu|run|suite|job|database|browser) time\b/i

const COUNT_OF_MACHINE_WORK = new RegExp(
  `\\b(?:(?:an?|one|another)\\s+${BETWEEN}(?:${ONE_OF_MACHINE_WORK})|(?:\\d[\\d,.]*|two|three|four|five|six|seven|eight|nine|ten|twelve|dozen|few|several|some|more|fewer|extra|additional|nightly|daily|hourly|weekly|scheduled)\\s+${BETWEEN}(?:${MACHINE_WORK}))\\b${NOT_DONE_TO}`,
  'i',
)

const ofAMachine = (text: string): boolean => TIME_OF_A_MACHINE.test(text) || BY_A_MACHINE.test(text)

const saysMachineTime = (cost: string): boolean =>
  (TIME_OF_A_MACHINE.test(cost) || COUNT_OF_MACHINE_WORK.test(cost) || (AMOUNT_OF_TIME.test(cost) && BY_A_MACHINE.test(cost))) && [...cost.matchAll(TIME_OF)].every(time => ofAMachine(time[0])) && !TIME_TO_DO.test(cost)

const CLAUSES = /[,;()]/
const PARTS = /[,;()]|\s+(?:and|plus|with|but)\s+/i
const ONLY_QUALIFIES = /^(?:where|when|until|on|in|for|per|each|every|like|usually|estimated|measured|under|inside|within|as|while|once|if|at|over|of)\b/i
const NAMES_A_THING = /^(?:an?|one|another|the|some|more|two|three|its|their)\b/i

const onlyMachineTime = (read: string): boolean =>
  read.split(PARTS).every(said => {
    const part = said.trim()
    if (ONLY_QUALIFIES.test(part) || AMOUNT_OF_TIME.test(part) || TIME_OF_A_MACHINE.test(part) || COUNT_OF_MACHINE_WORK.test(part)) return true
    return part.split(/\s+/).length <= 2 && !NAMES_A_THING.test(part)
  })

const NO_CHARGE =
  /\b(?:(?:at )?no|without(?: any)?|zero|free of)\s+(?:(?:new|extra|added|more|further|additional)\s+)?(?:paid \w+|bills?|billing|charges?|fees?|costs?|money|spend(?:ing)?|pric(?:e|ing)|subscriptions?)(?:\s+(?:by|per|for)\s+use)?\b|\b(?:nothing|not|never)\s+(?:(?:is|are)\s+)?(?:billed|charged|metered)\b/gi

const without = (text: string, said: RegExp): string => text.replace(said, ' ')

const FREE = /\bfree\b/i

const LIMITS_A_NO_CHARGE =
  /\b(?:this (?:year|month|week|quarter)|for now|right now|now|yet|so far|today|currently|at first|initially|for the first|first \d+|until|till|up to|unless|except|beyond|while|during|as long as|then|after|afterwards|later|to us|for us|if|once|when)\b/i

const limitedNoCharge = (cost: string): boolean => cost.split(CLAUSES).some(clause => (FREE.test(clause) || without(clause, NO_CHARGE) !== clause) && LIMITS_A_NO_CHARGE.test(clause))

const PLAN_KEPT =
  /\b(?:(?:within|inside|under|on)\s+)?(?:the|a|our|its|this|that)\s+(?:(?:existing|current|same)\s+)?(?:plan|subscription)\b[^.;]{0,40}?\balready\s+(?:paid(?:\s+for)?|pa(?:y|ys)\s+for|uses?|used|in use|ha(?:ve|s)|covers?|includes?)\b|\b(?:within|inside|under|on)\s+(?:the|our|its|this)\s+(?:(?:existing|current|same)\s+)?plan\b/gi

const NAMED_IN_THE_CODE =
  /\b(?:the|per|each|every)\s+(?:(?!(?:paid|billed|billable|metered|hosted|licensed|purchased|rented|manual|manually|hand|on|of|for|to|in|at|a|an|the|and|or|per|by|from|with)\b)[\w-]+\s+){1,4}?(?:tests?|fixtures?|scan|page|table|guard|card|screen)\b/gi

const NAMES_A_PRICE = [
  /[$\u20ac\u00a3\u00a5\u00a2]|\d\s?c\b|\bat\s+[\d.,]+\s+[a-z]+\s+(?:each|apiece|an?|per)\b/i,
  /\b(?:usd|eur|gbp|cad|aud|inr|jpy|dollars?|cents?|bucks?|euros?|pounds?|pence|penn(?:y|ies)|quid|yen|rupees?|francs?|pesos?|kron[ae]r?)\b/i,
  /\b(?:month(?:ly)?|year(?:ly)?|annual(?:ly)?|annum|quarter(?:ly)?)\b/i,
  /\b(?:costs?|bill(?:s|ed|ing|able)?|invoic(?:e[sd]?|ing)|subscri(?:be[sd]?|ptions?)|pric(?:e[sd]?|ing)|fees?|charg(?:e[sd]?|ing)|metered|overages?|purchas(?:e[sd]?|ing)|bu(?:y|ys|ying)|bought|licen[sc](?:e[sd]?|ing)|pay[- ]as[- ]you[- ]go|seats?|spend(?:s|ing)?|paid (?!for\b)\w+|pa(?:y|ys|ying))\b/i,
  /\b(?:plans?|tiers?|upgrad\w+|downgrad\w+|quotas?|add[- ]ons?|trials?|rent(?:s|al|ed|ing)?|leas(?:e[sd]?|ing)|storage|bandwidth|egress|capacity|compute|hosted|hosting|providers?|vendors?|included|private repo(?:s|sitory|sitories)?)\b/i,
  /\b(?:larger|bigger|higher|faster|wider|second|third|fourth|fifth|another|extra|additional|new|more)\s+(?:[\w-]+\s+)?(?:runners?|instances?|servers?|machines?|databases?|nodes?|workers?|box(?:es)?|cores?|gpus?|replicas?|clusters?|monitors?|domains?|accounts?)\b(?!\s+(?:runs?|jobs?|checks?|reads?|quer(?:y|ies)|time)\b)/i,
  /\b(?:usage|(?:by|per) use|scal(?:es?|ing) with|grows? with|apis?|tokens?|credits?|free (?:for|until|till|up to|while|tier|trial)|at (?:the|its|an?) (?:\w+ )?rates?|warehouses?|snowflake|bigquery|redshift|lambda|invocations?|sms|lookups?|pulls|pull(?!\s+requests?\b))\b/i,
  /\b(?:runner|actions|github|ci|hosted|billable|workflow|windows|macos|linux)[- ](?:min(?:ute)?s?|hours?)\b|\b(?:min(?:ute)?s?|hours?) of (?:actions|runners?|workflows?)\b/i,
]

const NEEDS_A_PERSON = [
  /\b(?:some(?:one|body)|any(?:one|body)|person|people|humans?|dan|you|your|he|she|his|her)\b/i,
  /\b(?:engineers?|operators?|managers?|teammates?|reviewers?|developers?|maintainers?|owners?|admins?|staff|team|designers?|analysts?|clients?|customers?|on[- ]call)\b/i,
  /\b[\w-]+'s time\b|\bops (?:time|team|staff)\b|\b(?:for|by) ops\b/i,
  /\b(?:upkeep|maintenance|maintain(?:s|ed|ing)?|keep(?:ing)?|by hand|hand (?!backs?\b|offs?\b|overs?\b)\w+|manual(?:ly)?|renew\w*|rotat\w+|approv\w+|sign(?:s|ed|ing)? off|sign[- ]ins?|triag\w+|pastes?|must|ha(?:s|ve) to|needs? to|requires?|alerts?|paged?|pager)\b/i,
  /(?<!\b(?:model|claude)\s)\bto (?:review|approve|watch|write|read|confirm|answer|update|fix|pick|flip|rerun|restart|say|raise|swap|copy)\b/i,
  /\b(?:read|watch|review|answer|confirm|approve|fix|update|swap|cop(?:y|ie)|write|flip|pick|raise|rerun|restart)s?\s+(?:the|it|them|this|that|these|those|what|how|whether)\b|\blooks?\s+(?:at|over|through|into)\b/i,
  /\b(?:watch|check|review|monitor|inspect|babysitt|look|answer|confirm|updat|fix|copy|past|swapp|writ|edit|rerunn|restart|refresh)ing\b|\breading\s+(?!(?:per|on|an?|each|every|of|for|in|at|by|and|or|with|from|through)\b)\w/i,
  /\b(?:updated|refreshed|rewritten|edited|changed|swapped) (?:when|whenever|as|by|each|every)\b|\b(?:reviews?|audits?|calls?|meetings?) (?:of|with)\b/i,
]

const machineTimeAlone = (cost: string): boolean => {
  if (!saysMachineTime(cost) || limitedNoCharge(cost)) return false
  const read = without(without(without(cost, NO_CHARGE), PLAN_KEPT), NAMED_IN_THE_CODE)
  return onlyMachineTime(read) && ![...NAMES_A_PRICE, ...NEEDS_A_PERSON].some(said => said.test(read))
}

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
