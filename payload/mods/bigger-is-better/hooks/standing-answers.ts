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

const END = "(?![\\w'-])"
const UNIT = `(?:ms|milliseconds?|secs?|seconds?|mins?|minutes?|hrs?|hours?|s|h)${END}`
const DIGITS = '\\d[\\d,.]*(?:\\s+(?:to|or)\\s+\\d[\\d,.]*)?'
const COUNT_WORD = `(?:a few|a couple of|a little|half an?|a second|a third|an?|one|two|three|four|five|six|seven|eight|nine|ten|twelve|few|several|some)${END}`
const ABOUT = '(?:(?:about|roughly|around|up to|at most|at least|well under|just under|under|over|less than|nearly|only|usually)\\s+)?'
const MORE = '(?:(?:more|extra|additional|another)\\s+)?'
const TIME = `${ABOUT}(?:${DIGITS}\\s*|${COUNT_WORD}\\s+)?${MORE}${UNIT}(?:\\s+or two${END})?(?:\\s+(?:more|extra|longer|added)${END})?`
const PERIOD = `(?:day|night|hour|minute|week|weekday|morning|evening|month|release)${END}`

const WORK = `(?:test files?|test cases?|runs?|checks?|readings?|reads?|jobs?|tests?|suites?|hooks?|scans?|sweeps?|crons?|quer(?:y|ies)|builds?|gates?|ci)${END}`
const OCCASION = `(?:pull requests?|tool calls?|hand backs?|session starts?|deploys?|push(?:es)?|merges?|commits?|prs?|prompts?|offers?|sessions?|turns?)${END}`

const JOINS_WORDS =
  'a|an|the|this|that|these|those|it|its|their|each|every|per|for|to|of|on|in|at|by|as|with|from|into|onto|over|under|past|beyond|against|through|via|about|and|or|plus|but|not|no|is|are|was|be|who|whoever|whose|which|when|whenever|where|while|until|once|if|then|than|after|before|since|because|so'
const MONEY_WORDS = 'free|paid|unpaid|prepaid|billed|billable|metered|priced|purchased|bought|rented|leased|licensed|charged|chargeable|costly|expensive|premium|usage'
const PLAN_WORDS = 'plans?|tiers?|pro|enterprise|business|scale|upgraded|dedicated|private|hosted|managed|cloud|larger|bigger|faster|higher|gpu|spot|reserved|on-demand'
const PERSON_WORDS =
  'manual|manually|human|persons?|people|staff|team|qa|support|someone|somebody|anyone|dan|engineers?|operators?|managers?|teammates?|reviewers?|developers?|designers?|analysts?|clients?|customers?|owners?|admins?|authors?|maintainers?|interns?|contractors?|vendors?|on-call|oncall|your|our|my|his|her'

const NAME_WORD = `(?!(?:${JOINS_WORDS}|${MONEY_WORDS}|${PLAN_WORDS}|${PERSON_WORDS})${END})(?![\\w./-]*'s${END})[a-z][\\w./-]*${END}`
const NAMED = `(?:${NAME_WORD}\\s+){0,2}${WORK}`
const ON_AN_OCCASION = `(?:${NAME_WORD}\\s+){0,2}${OCCASION}`
const OF_A_MACHINE = '(?:check|ci|test|build|push|machine|processor|cpu|run|suite|job|browser|database)'
const MACHINE_TIME = `(?:${NAME_WORD}\\s+){0,2}${OF_A_MACHINE}\\s+time${END}`

const PLAN_KEPT = `(?:on|within|inside|under)\\s+(?:the|an?|our|this|that)\\s+(?:(?:same|existing|current)\\s+)?plan\\s+(?:(?:that|which)\\s+)?(?:(?:we|it|they|(?:these|the|those|this)\\s+(?:checks|sessions|runs|jobs|tests|readings|reviews|suites|work))\\s+)?(?:(?:is|are)\\s+)?already\\s+(?:paid for|pay for|pays for|uses?|used|in use)${END}`

type Piece = { reads: RegExp; namesMachineWork: boolean }

const piece = (source: string, namesMachineWork: boolean): Piece => ({ reads: new RegExp(`\\s*(?:${source})`, 'iy'), namesMachineWork })

const STARTS_A_PART: readonly Piece[] = [
  piece(`${TIME}(?:\\s+of\\s+(?:${MACHINE_TIME}|${NAMED}|cpu${END}|processor${END})|\\s+${MACHINE_TIME}|\\s+ci${END})`, true),
  piece(`${ABOUT}(?:${DIGITS}|${COUNT_WORD})\\s+${MORE}${OF_A_MACHINE}\\s+${UNIT}`, true),
  piece(TIME, false),
  piece(`${ABOUT}(?:${DIGITS}|${COUNT_WORD})\\s+${MORE}${NAMED}`, true),
  piece(`(?:a little|some)\\s+${MORE}${MACHINE_TIME}`, true),
  piece(`(?:slightly|a little|somewhat)\\s+(?:longer|slower)\\s+${NAMED}`, true),
  piece(`(?:the|that|this)\\s+${NAMED}\\s+takes\\s+${TIME}`, true),
  piece(`(?:at\\s+)?no\\s+(?:(?:new|extra|added|more)\\s+)?(?:costs?|charges?|bills?|money|fees?|spending|paid service)${END}(?:\\s+by use${END})?|free of charge${END}|nothing\\s+(?:is\\s+)?billed${END}|none${END}`, false),
  piece(PLAN_KEPT, false),
  piece(`estimated${END}|measured${END}`, false),
]

const QUALIFIES_A_PART: readonly Piece[] = [
  piece(`(?:per|each|every|(?:on|for|in|at)\\s+(?:each|every))\\s+(?:${NAMED}|${ON_AN_OCCASION})|an?\\s+(?:${WORK}|${OCCASION})`, true),
  piece(`on\\s+(?:the|this|a)\\s+public\\s+repo(?:sitory)?${END}`, false),
  piece(`(?:per|each|every|an?)\\s+${PERIOD}|every\\s+\\d+\\s+(?:seconds|minutes|hours)${END}`, false),
  piece(`(?:each|every)\\s+time\\s+(?:it\\s+runs${END}|(?:the|that|this|an?)\\s+(?:${NAME_WORD}\\s+){1,3}(?:runs|is run|is rebuilt)${END})`, true),
  piece(`(?:added\\s+)?(?:to|in|inside|within|of|during)\\s+(?:the|an?|each|every|this|that)\\s+(?:(?:existing|same)\\s+)?${NAMED}|of\\s+(?:this|the)\\s+mac${END}`, true),
  piece(`(?:on|for)\\s+(?:the|an?|this|that)\\s+(?:(?:existing|same)\\s+)?${NAMED}|on\\s+(?:this|the)\\s+mac${END}`, false),
  piece(`of\\s+${TIME}`, false),
  piece(`(?:until|while)\\s+(?:it|this|that)\\s+(?:is|stays)\\s+(?:switched\\s+)?(?:on|off|live|enabled)${END}`, false),
  piece(`(?:over|under|above)\\s+\\d[\\d,.]*\\s*(?:kb|mb|gb|lines|files|bytes)${END}`, false),
  piece(PLAN_KEPT, false),
  piece(`(?:each|together|in all)${END}`, false),
]

const longest = (pieces: readonly Piece[], part: string, from: number): { to: number; namesMachineWork: boolean } | undefined => {
  let best: { to: number; namesMachineWork: boolean } | undefined
  for (const { reads, namesMachineWork } of pieces) {
    reads.lastIndex = from
    if (reads.exec(part) === null) continue
    const to = reads.lastIndex
    if (to > from && (best === undefined || to > best.to || (to === best.to && namesMachineWork))) best = { to, namesMachineWork }
  }
  return best
}

const readPart = (part: string): { unread: string; namesMachineWork: boolean } => {
  let at = 0
  let namesMachineWork = false
  for (let pieces = STARTS_A_PART; ; pieces = QUALIFIES_A_PART) {
    const read = longest(pieces, part, at)
    if (read === undefined) break
    at = read.to
    namesMachineWork ||= read.namesMachineWork
  }
  return { unread: part.slice(at).trim(), namesMachineWork }
}

const PARTS_OF_A_COST = /,(?!\d{3}(?!\d))|[;()]| (?:and|plus|with|but) /i
const MACHINE_TIME_LONGEST = 300

export const notMachineTime = (cost: string): string[] => {
  const said = cost.replace(/\s+/g, ' ').trim().replace(/\.$/, '')
  if (said.length > MACHINE_TIME_LONGEST) return [`${shownAs(said)} (a cost of machine time is said in at most ${MACHINE_TIME_LONGEST} characters)`]
  const parts = said
    .split(PARTS_OF_A_COST)
    .map(part => part.trim())
    .filter(part => part !== '')
    .map(readPart)
  const unread = parts.filter(part => part.unread !== '').map(part => `"${part.unread}"`)
  if (unread.length > 0) return unread
  return parts.some(part => part.namesMachineWork) ? [] : [`"${said}" (it names no machine work)`]
}

const allOf = (said: readonly string[]): string => (said.length < 2 ? said.join('') : `${said.slice(0, -1).join(', ')} and ${said.at(-1)}`)

const notMachineTimeSaid = (costPath: string, unread: readonly string[]): string =>
  `"${costPath}" is labeled machine time and does not read as machine time alone, for these words of it: ${allOf(unread)}. ` +
  'Either word it as the amount of time or the count of runs, checks or readings it is, such as "About 3 min of check time per gate run", ' +
  'or say its true kind, "new spending" or "upkeep", which Dan is then asked about. Never leave a cost out, or word it as less than it is, to get past this'

const costTaken = (cost: string, kind: CostKind | undefined): boolean => {
  const none = saysNone(cost, 'none')
  if (kind === undefined || kind === 'none') return none
  return kind === 'machine time' && !none && notMachineTime(cost).length === 0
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
    else if (kind === 'machine time' && notMachineTime(cost).length > 0) problems.push(notMachineTimeSaid(costPath, notMachineTime(cost)))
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
