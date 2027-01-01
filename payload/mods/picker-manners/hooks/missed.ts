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

const SAID_FIRST = '(?:ok|okay|yes|please|just|actually|from now on)'
const wholly = (...patterns: readonly string[]): RegExp => new RegExp(`^(?:${SAID_FIRST} ){0,3}(?:${patterns.join('|')})$`)
const ONE = `(?:(?:a|the|any|more|any more) )?${PICKERS}(?: (?:please|thanks|here|tonight|today))?`
const TO_HIM = '(?:(?:me|us) )?(?:(?:with|in) )?'
const WANTS_NONE = wholly(
  `(?:dont|do not|never) (?:show|give|use|ask|send) ${TO_HIM}${ONE}(?: again)?`,
  `(?:stop|quit|skip|forget|avoid|never mind) (?:(?:showing|giving|using|asking) ${TO_HIM})?${ONE}`,
  `no (?:more )?${PICKERS} (?:needed|necessary|required|please|thanks|from now on)`,
  `i (?:dont|do not) (?:want|need) ${ONE}`,
)
const NO_PICKER = wholly(`no ${PICKERS}`)
const JUST_DO_IT = /^just (?:ask|decide|do|go|pick|choose|build)(?: (?:me|it|that|this|one|ahead|yourself))*$/
const LEADS_IN = new RegExp(`^(?:${SAID_FIRST}|never mind)?$`)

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
const SENTENCE_READ = 1000
export const asksForPicker = (text: string): Said => {
  let said: Said = 'neither'
  let noneGiven = false
  for (const sentence of text.replace(/\[Image #\d+\]/g, ' ').replace(/\.{2,}|\u2026/g, ',').match(/[^.!?\n]+[.!?]*/g) ?? []) {
    const isQuestion = /\?[.!?]*$/.test(sentence)
    let opens = true
    for (const clause of sentence.slice(0, SENTENCE_READ).split(/[,;:]/)) {
      const words = wordsOf(clause).join(' ')
      const declines: boolean = !isQuestion && ((opens && WANTS_NONE.test(words)) || (noneGiven && JUST_DO_IT.test(words)))
      const asks: boolean = !declines && (COMPLAINS.test(words) || (ASKS_FOR_ONE.test(words) && !NOT_A_REQUEST.test(words)))
      said = declines ? 'declines' : asks ? 'wants' : said
      noneGiven = !isQuestion && ((opens && NO_PICKER.test(words)) || (noneGiven && !asks && !/\b(?:again|why|where)\b/.test(words)))
      opens &&= LEADS_IN.test(words)
    }
  }
  return said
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
