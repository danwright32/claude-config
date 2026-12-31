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
const tellingApart = (text: string): Set<string> => {
  const numbers = wordsOf(text).filter(word => /\p{N}/u.test(word) || (word.length === 1 && word !== 'a' && word !== 'i'))
  return new Set([...numbers, ...wordsOf([...text.matchAll(NAMED_MID_SENTENCE)].join(' ')).filter(word => word.length > 1)])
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
const A_PICKER = '(?:a|the|any|that|this|my|your|another|more|those|these|some|such) '
const PICKERS = 'pickers?(?! (?:manners|mods?|guards?|code|files?|rules?|tests?|hooks?|issues?|limits?|counts?|designs?|text|wording|layout|looks?|styles?|colors?|pr|prs|branch|per)\\b)'
const NOT_GIVEN = '(?:no|not|never|without|didnt|dont|doesnt|wasnt|werent|isnt|arent|havent|hasnt|wont|cant|refused|blocked|missing|hidden|gone|dropped|instead of)'
const anyOf = (...patterns: readonly string[]): RegExp => new RegExp(`\\b(?:${patterns.join('|')})(?= |$)`)

const WHY_NONE = anyOf(`why (?:\\w+ )*?(?:${NOT_GIVEN} (?:\\w+ )*?${PICKERS}|${PICKERS} (?:\\w+ )*?${NOT_GIVEN})`)
const WANTS_NONE = anyOf(
  `no ${PICKERS} (?:needed|necessary|required|please|tonight|today|ok|okay|thanks)`,
  `(?:dont|do not|never|stop|quit|no need to) (?:ever |just |please )?(?:show|give|giving|ask|use|using|send|bring|make|making|want|need|open|raise|raising)\\w* ${few(5)}${PICKERS}`,
  `(?:dont|do not|never|stop|quit) (?:do|doing) (?:${A_PICKER})?${PICKERS}`,
  `(?:skip|turn off|no more|no need for|without|instead of|rather than) ${few(3)}${PICKERS}`,
)
const HAD_NONE = anyOf(
  `(?:there (?:was|is|were|are)|theres|there has been|still|i (?:got|saw|see|have)) (?:still )?no ${PICKERS}`,
  `there (?:wasnt|isnt|werent|was not|is not) ${few(1)}${PICKERS}`,
  `i (?:still )?(?:didnt|dont|cant|cannot|never|havent|did not|do not|have not) (?:ever |even )?(?:see|seen|saw|get|got|gotten|have|had|find|receive|received) (?:${A_PICKER})?${PICKERS}`,
  `${PICKERS} (?:is|was|are|were|got|went) ${few(1)}(?:missing|refused|blocked|gone|hidden)`,
  `${PICKERS} (?:never|didnt|did not|hasnt|has not|doesnt|isnt|wasnt|was not|is not) ${few(1)}(?:show|shown|showed|appear|appeared|came|come|open|opened|there)`,
  `(?:where|wheres) (?:is |are |was |were )?(?:${A_PICKER})?${PICKERS}(?= (?:gone|now|for)|$)`,
  `where did (?:${A_PICKER})?${PICKERS} go`,
)
const ASKS_FOR_ONE = anyOf(
  `(?:give|giving|show|send|bring|get) (?:me|us) (?:${A_PICKER}${few(2)})?${PICKERS}`,
  `ask(?:ing)? ${few(6)}(?:in|with|as|via|using|through|by) (?:${A_PICKER})?${PICKERS}`,
  `(?:can|could|may) i (?:have|get|see) (?:${A_PICKER})?${PICKERS}`,
  `i(?:d| would)? (?:want|need|like) (?:${A_PICKER})?${PICKERS}(?! to )`,
  `use (?:${A_PICKER})?${PICKERS}`,
  `put ${few(3)}(?:in|into) (?:${A_PICKER})?${PICKERS}`,
  `${PICKERS} please`,
)
const NO_PICKER = new RegExp(`\\bno ${PICKERS}(?= |$)(.*)$`)
const STILL_ASKING = /^(?: (?:here|there|again|yet|now|this time|for (?:\w+ ?){1,4}))?$/

const inSentence = (words: string, isQuestion: boolean): 'wants' | 'declines' | 'neither' => {
  if (WHY_NONE.test(words)) return 'wants'
  if (WANTS_NONE.test(words)) return 'declines'
  if (HAD_NONE.test(words)) return 'wants'
  const none = NO_PICKER.exec(words)
  if (none !== null) return isQuestion && STILL_ASKING.test(none[1] ?? '') ? 'wants' : 'declines'
  return ASKS_FOR_ONE.test(words) ? 'wants' : 'neither'
}

const SENTENCE_READ = 1000
export const asksForPicker = (text: string): 'wants' | 'declines' | 'neither' => {
  const sentences = text.replace(/\[Image #\d+\]/g, ' ').match(/[^.!?\n]+[.!?]*/g) ?? []
  const read = sentences.map(sentence => inSentence(wordsOf(sentence.slice(0, SENTENCE_READ)).join(' '), sentence.trimEnd().endsWith('?')))
  return read.includes('declines') ? 'declines' : read.includes('wants') ? 'wants' : 'neither'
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
