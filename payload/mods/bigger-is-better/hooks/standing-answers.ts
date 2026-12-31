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

export type Form =
  | { one: readonly string[]; startingWith: ReadonlyMap<string, readonly (readonly string[])[]> }
  | { number: true }
  | { inOrder: readonly Form[] }
  | { either: readonly Form[] }
  | { repeat: Form; least: number; most: number }

type Opens = { words: readonly string[]; number: boolean; orNothing: boolean }

export type Shape = { form: Form; namesMachineWork: boolean; endsThePart: boolean; opens: Opens }

const one = (...words: string[]): Form => {
  const startingWith = new Map<string, string[][]>()
  for (const said of words.map(word => word.split(' '))) {
    const first = said[0] ?? ''
    startingWith.set(first, [...(startingWith.get(first) ?? []), said])
  }
  return { one: words, startingWith }
}
const inOrder = (...forms: Form[]): Form => ({ inOrder: forms })
const either = (...forms: Form[]): Form => ({ either: forms })
const upTo = (most: number, form: Form, least = 0): Form => ({ repeat: form, least, most })
const maybe = (form: Form): Form => upTo(1, form)
const NUMBER: Form = { number: true }

const ABOUT = one('about', 'roughly', 'around', 'up to', 'at most', 'at least', 'well under', 'just under', 'under', 'over', 'less than', 'nearly', 'only', 'usually')
const COUNTS_IN_WORDS = ['a', 'an', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten', 'twelve', 'a few', 'a couple of', 'half a', 'half an', 'a second', 'a third', 'few', 'several', 'some']
const COUNTS_WITHOUT_A_NUMBER = ['a few', 'a couple of', 'few', 'several', 'some']
const COUNT_IN_WORDS = one(...COUNTS_IN_WORDS)
const BETWEEN_NUMBERS = one('to', 'or')
const IN_FIGURES = inOrder(NUMBER, maybe(inOrder(BETWEEN_NUMBERS, NUMBER)))
const COUNT = either(IN_FIGURES, COUNT_IN_WORDS)
const A_NUMBER_IN_WORDS = one(...COUNTS_IN_WORDS.filter(each => !COUNTS_WITHOUT_A_NUMBER.includes(each)))
const COUNT_WITH_A_NUMBER = either(IN_FIGURES, A_NUMBER_IN_WORDS)
const MORE = one('more', 'extra', 'additional', 'another')
const UNIT = one('ms', 'millisecond', 'milliseconds', 'sec', 'secs', 'second', 'seconds', 'min', 'mins', 'minute', 'minutes', 'hr', 'hrs', 'hour', 'hours', 's', 'h')
const AFTER_A_TIME = inOrder(maybe(one('or two')), maybe(one('more', 'extra', 'longer', 'added')))
const TIME = inOrder(maybe(ABOUT), maybe(COUNT), maybe(MORE), UNIT, AFTER_A_TIME)
const PERIOD = one('day', 'night', 'hour', 'minute', 'week', 'weekday', 'morning', 'evening', 'month', 'release')

const WHEN_IT_RUNS = one('nightly', 'daily', 'hourly', 'weekly', 'scheduled')
const WHAT_IT_DOES = one('read only', 'lint', 'type', 'unit', 'browser', 'build', 'deploy', 'push', 'merge', 'database', 'ci', 'load')
const ITS_SIZE = one('short', 'small', 'quick', 'whole', 'full', 'single')
const DESCRIBES = either(WHEN_IT_RUNS, WHAT_IT_DOES, ITS_SIZE)
const TESTS_AND_RUNS = ['test file', 'test files', 'test case', 'test cases', 'test', 'tests', 'suite', 'suites', 'run', 'runs', 'check', 'checks', 'gate', 'gates', 'build', 'builds', 'ci']
const JOBS_AND_READS = ['job', 'jobs', 'cron', 'crons', 'hook', 'hooks', 'scan', 'scans', 'sweep', 'sweeps', 'readings', 'reads', 'query', 'queries']
const WORK_OF_A_MACHINE = one(...TESTS_AND_RUNS, ...JOBS_AND_READS)
const A_PERSONS_WORK_TOO = one('reading', 'read')
const WORK = either(WORK_OF_A_MACHINE, A_PERSONS_WORK_TOO)
const MACHINE_EVENT = one('tool call', 'tool calls', 'hand back', 'hand backs', 'session start', 'session starts', 'push', 'pushes', 'commit', 'commits')
const OCCASION = one('pull request', 'pull requests', 'pr', 'prs', 'deploy', 'deploys', 'merge', 'merges', 'prompt', 'prompts', 'offer', 'offers', 'session', 'sessions', 'turn', 'turns')
const NAMED = inOrder(upTo(2, DESCRIBES), upTo(2, WORK), WORK)
const NAMED_OF_A_MACHINE = inOrder(upTo(2, DESCRIBES), upTo(2, WORK_OF_A_MACHINE), WORK_OF_A_MACHINE)
const NAMED_A_PERSONS_TOO = inOrder(maybe(DESCRIBES), A_PERSONS_WORK_TOO)
const WHOSE_TIME = one('check', 'ci', 'test', 'build', 'push', 'machine', 'processor', 'cpu', 'run', 'suite', 'job', 'browser', 'database', 'hook')
const SAID_AS_TIME = one('time')
const MACHINE_TIME = inOrder(maybe(DESCRIBES), upTo(2, WHOSE_TIME, 1), SAID_AS_TIME)
const A_PROCESSOR = one('cpu', 'processor')
const CI_ALONE = one('ci')

const HOW_OFTEN = either(one('per', 'each', 'every'), inOrder(one('on', 'for', 'in', 'at'), one('each', 'every')))
const WHENEVER = either(inOrder(one('each', 'every'), one('time')), one('when'))
const WHICH = one('the', 'a', 'an', 'each', 'every', 'this', 'that')
const KEPT = maybe(one('existing', 'same'))

const PLAN_KEPT = inOrder(
  one('on', 'within', 'inside', 'under'),
  one('the', 'a', 'an', 'our', 'this', 'that'),
  maybe(one('same', 'existing', 'current')),
  one('plan'),
  maybe(one('that', 'which')),
  maybe(either(one('we', 'it', 'they'), inOrder(one('these', 'the', 'those', 'this'), one('checks', 'sessions', 'runs', 'jobs', 'tests', 'readings', 'reviews', 'suites', 'work')))),
  maybe(one('is', 'are')),
  one('already'),
  one('paid for', 'pay for', 'pays for', 'use', 'uses', 'used', 'in use'),
)
const NO_CHARGE = either(
  inOrder(
    maybe(one('at')),
    one('no'),
    maybe(one('new', 'extra', 'added', 'more')),
    one('cost', 'costs', 'charge', 'charges', 'bill', 'bills', 'money', 'fee', 'fees', 'spending', 'paid service'),
    maybe(one('by use')),
  ),
  one('free of charge', 'none'),
  inOrder(one('nothing'), maybe(one('is')), one('billed')),
)
const UNTIL_SWITCHED = inOrder(one('until', 'while'), one('it', 'this', 'that'), one('is', 'stays'), maybe(one('switched')), one('on', 'off', 'live', 'enabled'))
const PAST_A_SIZE = inOrder(one('over', 'under', 'above'), NUMBER, one('kb', 'mb', 'gb', 'lines', 'files', 'bytes'))
const HOW_IT_WAS_FOUND = one('estimated', 'measured')

const opensOf = (form: Form): Opens => {
  if ('one' in form) return { words: [...form.startingWith.keys()], number: false, orNothing: false }
  if ('number' in form) return { words: [], number: true, orNothing: false }
  if ('repeat' in form) return { ...opensOf(form.repeat), orNothing: form.least === 0 || opensOf(form.repeat).orNothing }
  const all = 'either' in form ? form.either.map(opensOf) : form.inOrder.map(opensOf)
  const first = 'either' in form ? all : all.slice(0, all.findIndex(each => !each.orNothing) + 1 || all.length)
  return { words: first.flatMap(each => each.words), number: first.some(each => each.number), orNothing: 'either' in form ? all.some(each => each.orNothing) : all.every(each => each.orNothing) }
}

const shape = (namesMachineWork: boolean, ...forms: Form[]): Shape => ({ form: inOrder(...forms), namesMachineWork, endsThePart: false, opens: opensOf(inOrder(...forms)) })
const endingThePart = (made: Shape): Shape => ({ ...made, endsThePart: true })

const STARTS_A_PART: readonly Shape[] = [
  shape(true, TIME, either(inOrder(one('of'), maybe(MORE), either(MACHINE_TIME, NAMED_OF_A_MACHINE, A_PROCESSOR)), MACHINE_TIME, CI_ALONE)),
  shape(true, maybe(ABOUT), COUNT, maybe(MORE), WHOSE_TIME, UNIT),
  shape(false, TIME),
  shape(true, maybe(ABOUT), COUNT, maybe(MORE), NAMED_OF_A_MACHINE),
  shape(true, maybe(ABOUT), COUNT_WITH_A_NUMBER, maybe(MORE), NAMED),
  shape(true, one('a little', 'some'), maybe(MORE), MACHINE_TIME),
  shape(true, one('slightly', 'a little', 'somewhat'), one('longer', 'slower'), NAMED_OF_A_MACHINE),
  shape(true, one('the', 'that', 'this'), NAMED_OF_A_MACHINE, one('takes'), TIME),
]

const QUALIFIES_A_PART: readonly Shape[] = [
  shape(true, HOW_OFTEN, either(NAMED_OF_A_MACHINE, MACHINE_EVENT)),
  shape(false, HOW_OFTEN, either(OCCASION, NAMED_A_PERSONS_TOO)),
  shape(true, one('added to'), one('each', 'every'), MACHINE_EVENT),
  shape(false, one('added to'), one('each', 'every'), OCCASION),
  shape(true, one('a', 'an'), either(WORK_OF_A_MACHINE, MACHINE_EVENT)),
  shape(false, one('a', 'an'), either(OCCASION, A_PERSONS_WORK_TOO)),
  shape(true, one('at'), one('session start')),
  shape(false, one('on'), one('the', 'this', 'a'), one('public'), one('repo', 'repository')),
  shape(false, one('per', 'each', 'every', 'a', 'an'), PERIOD),
  shape(false, one('every'), NUMBER, one('seconds', 'minutes', 'hours')),
  shape(false, WHENEVER, one('it runs')),
  shape(true, WHENEVER, one('the', 'that', 'this', 'a', 'an'), NAMED, one('runs', 'is run', 'is rebuilt')),
  shape(true, one('added to', 'of'), WHICH, KEPT, NAMED_OF_A_MACHINE),
  shape(false, one('added to', 'of'), WHICH, KEPT, NAMED_A_PERSONS_TOO),
  shape(false, one('to', 'in', 'inside', 'within', 'during', 'on', 'for'), WHICH, KEPT, NAMED),
  shape(false, one('on', 'of'), one('this', 'the'), one('mac')),
  shape(false, one('of', 'that takes'), TIME),
  shape(false, UNTIL_SWITCHED),
  shape(false, PAST_A_SIZE),
  endingThePart(shape(false, PLAN_KEPT)),
  shape(false, one('each', 'together', 'in all')),
]

const BESIDE_MACHINE_WORK: readonly Form[] = [NO_CHARGE, PLAN_KEPT, HOW_IT_WAS_FOUND]
const HOW_LONG_IT_TAKES = inOrder(TIME, maybe(one('each', 'together', 'in all')))

export const MACHINE_TIME_FORMS = { starts: STARTS_A_PART, qualifiers: QUALIFIES_A_PART, beside: BESIDE_MACHINE_WORK, duration: HOW_LONG_IT_TAKES }

const THE_REST = 'the rest'
const GROUPS_OF_WORDS: readonly (readonly [string, readonly Form[] | typeof THE_REST])[] = [
  ['before an amount', [ABOUT]],
  ['a count in words', [COUNT_IN_WORDS, A_NUMBER_IN_WORDS]],
  ['between two numbers', [BETWEEN_NUMBERS]],
  ['more of it', [MORE]],
  ['a unit of time', [UNIT]],
  ['after a time', [AFTER_A_TIME]],
  ['when the work runs', [WHEN_IT_RUNS]],
  ['what the work does', [WHAT_IT_DOES]],
  ['the size of the work', [ITS_SIZE]],
  ['machine work', [WORK_OF_A_MACHINE]],
  ['work a person does too', [A_PERSONS_WORK_TOO]],
  ['whose time it is', [WHOSE_TIME, SAID_AS_TIME, A_PROCESSOR, CI_ALONE]],
  ['an event of a machine', [MACHINE_EVENT]],
  ['an occasion a person may be at', [OCCASION]],
  ['a period', [PERIOD]],
  ['how often and where', THE_REST],
  ['until it is switched', [UNTIL_SWITCHED]],
  ['past a size', [PAST_A_SIZE]],
  ['no charge', [NO_CHARGE]],
  ['a plan already paid for', [PLAN_KEPT]],
  ['how it was found', [HOW_IT_WAS_FOUND]],
]
const HEADS_A_GROUP: ReadonlySet<Form> = new Set(GROUPS_OF_WORDS.flatMap(([, forms]) => (forms === THE_REST ? [] : forms)))

const phrasesOf = (form: Form): string[] => {
  if ('one' in form) return [...form.one]
  if ('number' in form) return []
  const within = 'inOrder' in form ? form.inOrder : 'either' in form ? form.either : [form.repeat]
  return within.flatMap(each => (HEADS_A_GROUP.has(each) ? [] : phrasesOf(each)))
}

const EVERY_FORM = inOrder(...STARTS_A_PART.map(each => each.form), ...QUALIFIES_A_PART.map(each => each.form), ...BESIDE_MACHINE_WORK, HOW_LONG_IT_TAKES)

export const MACHINE_TIME_GROUPS: readonly (readonly [string, readonly string[]])[] = GROUPS_OF_WORDS.map(([says, forms]) => [says, [...new Set((forms === THE_REST ? [EVERY_FORM] : forms).flatMap(phrasesOf))]])

const wordsOf = (form: Form): string[] => {
  if ('one' in form) return form.one.flatMap(word => word.split(' '))
  if ('number' in form) return []
  if ('inOrder' in form) return form.inOrder.flatMap(wordsOf)
  if ('either' in form) return form.either.flatMap(wordsOf)
  return wordsOf(form.repeat)
}

export const MACHINE_TIME_WORDS: readonly string[] = [
  ...new Set([...STARTS_A_PART, ...QUALIFIES_A_PART].flatMap(each => wordsOf(each.form)).concat(BESIDE_MACHINE_WORK.flatMap(wordsOf), wordsOf(HOW_LONG_IT_TAKES))),
].sort()

type Reading = { tokens: readonly string[]; stopsAt: number }

const A_NUMBER = /^\d[\d,.]*$/
const mayOpen = ({ words, number, orNothing }: Opens, token: string | undefined): boolean =>
  orNothing || (token !== undefined && (words.includes(token) || (number && A_NUMBER.test(token))))
const once = (ends: readonly number[]): number[] => [...new Set(ends)]

const endsOf = (form: Form, reading: Reading, at: number): number[] => {
  const { tokens } = reading
  if ('number' in form) {
    if (A_NUMBER.test(tokens[at] ?? '')) return [at + 1]
    reading.stopsAt = Math.max(reading.stopsAt, at)
    return []
  }
  if ('one' in form) {
    const ends: number[] = []
    for (const words of form.startingWith.get(tokens[at] ?? '') ?? []) {
      let read = 1
      while (read < words.length && tokens[at + read] === words[read]) read++
      if (read === words.length) ends.push(at + read)
      else reading.stopsAt = Math.max(reading.stopsAt, at + read)
    }
    if (ends.length === 0) reading.stopsAt = Math.max(reading.stopsAt, at)
    return ends
  }
  if ('either' in form) return once(form.either.flatMap(each => endsOf(each, reading, at)))
  if ('inOrder' in form) return form.inOrder.reduce((from, each) => once(from.flatMap(start => endsOf(each, reading, start))), [at])
  const ends = form.least === 0 ? [at] : []
  for (let times = 1, from = [at]; times <= form.most && from.length > 0; times++) {
    from = once(from.flatMap(start => endsOf(form.repeat, reading, start)))
    if (times >= form.least) ends.push(...from)
  }
  return once(ends)
}

const readPart = (part: string): { namesMachineWork: boolean; unread?: string } => {
  const words = part.split(' ')
  const tokens: string[] = []
  const wordOf: number[] = []
  words.forEach((word, index) => {
    for (const token of word.toLowerCase().replace(/(\d)([a-z])/g, '$1 $2').split(' ')) {
      tokens.push(token)
      wordOf.push(index)
    }
  })
  const reading: Reading = { tokens, stopsAt: 0 }
  const whole = (form: Form) => endsOf(form, reading, 0).includes(tokens.length)
  if (BESIDE_MACHINE_WORK.some(whole) || whole(HOW_LONG_IT_TAKES)) return { namesMachineWork: false }
  const reached = new Map<number, boolean>()
  const reach = (shapes: readonly Shape[], at: number, named: boolean) => {
    reading.stopsAt = Math.max(reading.stopsAt, at)
    for (const { form, namesMachineWork, endsThePart, opens } of shapes) {
      if (!mayOpen(opens, tokens[at])) continue
      for (const to of endsOf(form, reading, at)) {
        if (endsThePart && to < tokens.length) reading.stopsAt = Math.max(reading.stopsAt, to)
        else if (to > at) reached.set(to, named || namesMachineWork || reached.get(to) === true)
      }
    }
  }
  reach(STARTS_A_PART, 0, false)
  for (let at = 1; at < tokens.length; at++) {
    const named = reached.get(at)
    if (named !== undefined) reach(QUALIFIES_A_PART, at, named)
  }
  const named = reached.get(tokens.length)
  if (named === true) return { namesMachineWork: true }
  if (named === false) return { namesMachineWork: false, unread: `"${part}" (it names no machine work: say whose time it is, as in "3 s of check time")` }
  const readTo = Math.max(0, ...reached.keys())
  const left = words.slice(wordOf[readTo]).join(' ')
  const stopsAt = words[wordOf[reading.stopsAt] ?? -1]
  return { namesMachineWork: false, unread: `"${left}" (it ${stopsAt === undefined ? 'wants more words after these' : `stops at "${stopsAt}"`})` }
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
  const unread = parts.flatMap(part => (part.unread === undefined ? [] : [part.unread]))
  if (unread.length > 0) return unread
  return parts.some(part => part.namesMachineWork) ? [] : [`"${said}" (it names no machine work: say whose time it is, as in "3 s of check time")`]
}

const allOf = (said: readonly string[]): string => (said.length < 2 ? said.join('') : `${said.slice(0, -1).join(', ')} and ${said.at(-1)}`)

const notMachineTimeSaid = (costPath: string, unread: readonly string[]): string =>
  `"${costPath}" is labeled machine time and does not read as machine time alone, for these words of it: ${allOf(unread)}. ` +
  'A cost of machine time is read word by word against a fixed list that holds no name of a thing, a service or a person, in the bigger-is-better skill under "Wording a cost of machine time". ' +
  'Either word it as the amount of time or the count of runs, checks or readings it is, such as "About 3 min of check time per gate run", leaving out a name that only says which run, check or test it is, ' +
  'or say its true kind, "new spending" or "upkeep", which Dan is then asked about: a price, a paid service, a bigger machine and a person\'s work are never names. ' +
  'Never leave a cost out, or word it as less than it is, to get past this'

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
