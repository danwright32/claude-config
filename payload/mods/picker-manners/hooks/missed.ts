import { stems } from './mod-kit/needsdan.ts'
import { withoutPasted } from './pickers.ts'

type Put = { refused: readonly string[]; plain?: string }
export type Missed = Put & { wanted?: Put }
export type MissedEvent =
  | { kind: 'refused'; questions: readonly string[] }
  | { kind: 'said'; reply: string }
  | { kind: 'typed'; text: string }
  | { kind: 'answered'; question: string; whole?: string }

export const NOTHING_MISSED: Missed = { refused: [] }

const TEXT_LONGEST = 4000
const shortened = (text: string): string => text.trim().slice(0, TEXT_LONGEST)

const wordsOf = (text: string): string[] =>
  text
    .toLowerCase()
    .replace(/['\u2018\u2019]/g, '')
    .split(/[^\p{L}\p{N}]+/u)
    .filter(word => word !== '')

const NAMED_MID_SENTENCE = /(?<=[\p{L}\p{N},;'")`] )["'`(]*\p{Lu}[\p{L}\p{N}]*/gu
const QUOTED_NAME = /`[^`\n]{1,60}`|"[^"\n]{1,60}"|\u201c[^\u201d\n]{1,60}\u201d/g
const PATH_OR_FILE = /[\p{L}\p{N}_-]+(?:[/.][\p{L}\p{N}_-]+)+/gu
const tellingApart = (text: string): Set<string> => {
  const numbers = wordsOf(text).filter(word => /\p{N}/u.test(word) || (word.length === 1 && word !== 'a' && word !== 'i'))
  const names = [NAMED_MID_SENTENCE, QUOTED_NAME, PATH_OR_FILE].flatMap(named => text.match(named) ?? [])
  return new Set([...numbers, ...wordsOf(names.join(' ')).filter(word => word.length > 1)])
}
const namesAnother = (one: string, other: string): boolean => {
  const lacks = (from: string, to: string): boolean => {
    const there = new Set(wordsOf(to))
    return [...tellingApart(from)].some(word => !there.has(word))
  }
  return lacks(one, other) && lacks(other, one)
}

const SHARE_OF_SMALLER = 0.8
const SHARE_OF_BOTH = 0.5
const sameChoice = (one: string, other: string): boolean => {
  const [a, b] = [stems(one), stems(other)]
  if (a.size === 0 || b.size === 0) return one.trim() !== '' && wordsOf(one).join(' ') === wordsOf(other).join(' ')
  const shared = [...a].filter(word => b.has(word)).length
  return shared / Math.min(a.size, b.size) >= SHARE_OF_SMALLER && shared / (a.size + b.size - shared) >= SHARE_OF_BOTH && !namesAnother(one, other)
}

const PLAIN_SHARED_MIN = 5
const putPlainly = (plain: string, question: string, whole: string): boolean => {
  if (sameChoice(plain, question)) return true
  const [a, b] = [stems(plain), stems(whole)]
  const shared = [...a].filter(word => b.has(word)).length
  return shared >= PLAIN_SHARED_MIN && shared / a.size >= SHARE_OF_SMALLER && !namesAnother(plain, whole)
}

const holds = (put: Put, question: string, whole: string): boolean => put.refused.some(refused => sameChoice(refused, question)) || (put.plain !== undefined && putPlainly(put.plain, question, whole))

export const isWanted = (missed: Missed, question: string, whole: string = question): boolean => missed.wanted !== undefined && holds(missed.wanted, question, whole)

const AFTER_ASKING_LONGEST = 800
export const lastAsked = (reply: string): string | undefined => {
  const prose = reply
    .replace(/^ *(`{3,}|~{3,})[\s\S]*?(?:^ *\1.*$|$(?![\s\S]))/gm, '\n')
    .replace(/^ *>.*$/gm, '')
    .trim()
  const end = [...prose.matchAll(/\?(?=["'\u2019\u201d)*_`]*(?:\s|$))/g)].at(-1)?.index
  if (end === undefined || prose.length - end > AFTER_ASKING_LONGEST) return undefined
  const before = prose.slice(0, end)
  const from = [...before.matchAll(/[.!?]["'\u2019\u201d)*_`]*\s|\n/g)].at(-1)
  const asked = shortened(prose.slice(from === undefined ? 0 : from.index + from[0].length, end + 1))
  return wordsOf(asked).length === 0 ? undefined : asked
}

const few = (most: number): string => `(?:\\w+ ){0,${most}}`
const anyOf = (...patterns: readonly string[]): RegExp => new RegExp(`(?<![^ ])(?:${patterns.join('|')})(?= |$)`)
const A_PICKER = '(?:(?:a|the|any|that|this|my|your|another|more|those|these|some|such) )?'
const PICKERS = 'pickers?(?! (?:manners|mods?|guards?|code|files?|rules?|tests?|hooks?|issues?|limits?|counts?|designs?|text|wording|layout|looks?|styles?|colors?|pr|prs|branch|per)(?: |$))'
const NONE_GIVEN =
  '(?:no|not|never|without|cannot|cant|(?:did|do|does|was|were|is|are|have|has|had|wo|could|would|should)nt|missing|refused|blocked|hidden|hid|hiding|gone|lost|dropped|instead of|rather than|skip\\w*|stopp\\w+|turn(?:ed)? off|forg[eo]t|disappeared|vanished|should have|shouldve|supposed to)'

const TO_A_PICKER = `(?:(?:me|us|you|a|the|any|that|this|my|your|another|more|those|these|some|such|to|be|see|have|use|using|showing|giving|asking|with|in) )*${PICKERS}`
const PUT_ONE = '(?:show|give|ask|use|send|bring|make|open|raise|put|present|bother|worry)'
const LEADS_IN = '(?:(?:ok then|ok|okay|yes|no|please|just|actually|also|always|now|tonight|today|i said|from now on|(?:for|on|in) (?:(?!you )\\w+ ){0,3}\\w+) ){0,6}'
const TELLS_IT_TO = `(?:^${LEADS_IN}|(?:(?:can|could|would|will|rather) you|(?:told|asked|want|need) you(?: to)?|why (?:dont|cant|wont) (?:you|we)|why not) (?:(?:please|just) )*)`
const WANTS_NONE = anyOf(
  `${TELLS_IT_TO}(?:dont|do not|never) (?:ever |even |just |please )*${PUT_ONE} ${TO_A_PICKER}`,
  `${TELLS_IT_TO}(?:stop|quit|no more|enough|skip|drop|forget|never mind|turn off|avoid) ${TO_A_PICKER}`,
  `${TELLS_IT_TO}(?:do|decide|go|pick|choose|answer|tell|say|list|ask|write|put) (?:(?:it|that|this|them|me|us|in|plain|text|words|here|now|again|yourself) )*(?:instead of|rather than|without) ${TO_A_PICKER}`,
  `(?:dont|do not|doesnt|never|no) (?:really )?(?:want|need) (?:for )?${TO_A_PICKER}`,
  `(?:should|must|need)(?:nt| not) (?:be|${PUT_ONE}) ${TO_A_PICKER}`,
  `no ${PICKERS} (?:needed|necessary|required|please|thanks)`,
)
const AN_ORDER = '(?:ask|tell|say|go|do|decide|pick|choose|take|use|build|keep)(?! (?:you|we|i|they)(?: |$))(?!.* (?:again|why|where)(?: |$))(?= |$)'
const ORDERS = new RegExp(`^${LEADS_IN}${AN_ORDER}`)
const BARE = new RegExp(`^${LEADS_IN}no ${PICKERS}$`)
const PLAINLY_NONE = new RegExp(`^${LEADS_IN}(?:from now on no ${PICKERS}$|no ${PICKERS} (?:(?:tonight|today|from now on)(?:$| (?:please|thanks|just)(?: |$))|${few(5)}just ${AN_ORDER}))`)
const COMMA_INSIDE = /(from now on|\bno pickers?[\w' ]{0,30}),(?= (?:no pickers?|please|thanks|just)\b)/gi

const COMPLAINS = anyOf(`${NONE_GIVEN} (?:\\w+ )*?${PICKERS}`, `${PICKERS} (?:\\w+ )*?${NONE_GIVEN}`)
const NOT_A_REQUEST = /(?:^| )(?:why|keep|keeps|kept|you always|did you|do you)(?: |$)/
const ASKS_FOR_ONE = anyOf(
  `(?:where|wheres) (?:(?:is|are|was|were|did) )?${A_PICKER}${PICKERS}(?= (?:gone|go|now|for)|$)`,
  `(?:give|giving|show|send|bring|get) (?:me|us) (?:${A_PICKER}${few(2)})?${PICKERS}`,
  `ask(?:ing)? ${few(6)}(?:in|with|as|via|using|through|by) ${A_PICKER}${PICKERS}`,
  `(?:can|could|may) i (?:have|get|see) ${A_PICKER}${PICKERS}`,
  `i(?:d| would)? (?:want|need|like) ${A_PICKER}${PICKERS}(?! to )`,
  `use ${A_PICKER}${PICKERS}`,
  `put ${few(3)}(?:in|into) ${A_PICKER}${PICKERS}`,
  `${PICKERS} please`,
)

type Said = 'wants' | 'declines' | 'neither'
const inClause = (words: string, isQuestion: boolean, orderFollows: boolean): Said => {
  if (WANTS_NONE.test(words) || (!isQuestion && (PLAINLY_NONE.test(words) || (orderFollows && BARE.test(words))))) return 'declines'
  return COMPLAINS.test(words) || (ASKS_FOR_ONE.test(words) && !NOT_A_REQUEST.test(words)) ? 'wants' : 'neither'
}

const SENTENCE_READ = 1000
export const asksForPicker = (text: string): Said => {
  const clauses = (text.replace(/\[Image #\d+\]/g, ' ').replace(COMMA_INSIDE, '$1').match(/[^.!?\n]+[.!?]*/g) ?? []).flatMap(sentence =>
    (sentence.slice(0, SENTENCE_READ).match(/[^,;:]+/g) ?? []).map(clause => ({ words: wordsOf(clause).join(' '), isQuestion: sentence.trimEnd().endsWith('?') })),
  )
  const lastOrder = clauses.findLastIndex(({ words, isQuestion }) => !isQuestion && ORDERS.test(words))
  return clauses.map(({ words, isQuestion }, at) => inClause(words, isQuestion, at < lastOrder)).findLast(said => said !== 'neither') ?? 'neither'
}

const without = (put: Put, question: string, whole: string): Put => ({
  refused: put.refused.filter(refused => !sameChoice(refused, question)),
  ...(put.plain === undefined || putPlainly(put.plain, question, whole) ? {} : { plain: put.plain }),
})

export const afterMissed = (missed: Missed, event: MissedEvent): Missed => {
  const { wanted, ...put } = missed
  if (event.kind === 'refused') return { ...missed, refused: event.questions.map(shortened).filter(question => question !== '') }
  if (event.kind === 'said') {
    const plain = lastAsked(event.reply)
    return plain === undefined ? missed : { ...missed, plain }
  }
  if (event.kind === 'typed') {
    const asks = asksForPicker(withoutPasted(event.text))
    if (asks === 'declines') return wanted === undefined ? missed : put
    return asks === 'wants' && (put.refused.length > 0 || put.plain !== undefined) ? { ...put, wanted: put } : missed
  }
  const whole = event.whole ?? event.question
  const spent = wanted !== undefined && holds(wanted, event.question, whole)
  return { ...without(put, event.question, whole), ...(wanted === undefined || spent ? {} : { wanted }) }
}

const putFrom = (kept: unknown): Put => {
  const { refused, plain } = (typeof kept === 'object' && kept !== null ? kept : {}) as { refused?: unknown; plain?: unknown }
  return { refused: Array.isArray(refused) ? refused.filter((text): text is string => typeof text === 'string') : [], ...(typeof plain === 'string' ? { plain } : {}) }
}
export const missedFrom = (kept: unknown): Missed => {
  const wanted = putFrom((kept as { wanted?: unknown } | null | undefined)?.wanted)
  return { ...putFrom(kept), ...(wanted.refused.length > 0 || wanted.plain !== undefined ? { wanted } : {}) }
}
