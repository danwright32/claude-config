import { named } from './mod-kit/needsdan.ts'
import { putPlainly, sameChoice, wordsOf } from './mod-kit/samequestion.ts'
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

const COMPLAINS = anyOf(
  `${NONE_GIVEN} (?:\\w+ )*?${PICKERS}`,
  `${PICKERS} (?:\\w+ )*?${NONE_GIVEN}`,
  `what(?:ever)? happened to ${A_PICKER}${PICKERS}`,
  `i (?:was |am |had |have )?expect(?:ed|ing) ${A_PICKER}${PICKERS}(?! to be )`,
)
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

const SENTENCE_READ = 1000
export const asksForPicker = (text: string): boolean =>
  text
    .replace(/\[Image #\d+\]/g, ' ')
    .split(/[.!?\n\u2026]+/)
    .flatMap(sentence => sentence.slice(0, SENTENCE_READ).split(/[,;:]/))
    .map(clause => wordsOf(clause).join(' '))
    .some(words => COMPLAINS.test(words) || (ASKS_FOR_ONE.test(words) && !NOT_A_REQUEST.test(words)))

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
  if (event.kind === 'typed') return asksForPicker(withoutPasted(event.text)) && (put.refused.length > 0 || put.plain !== undefined) ? { ...put, wanted: put } : missed
  const whole = event.whole ?? event.question
  const spent = wanted !== undefined && holds(wanted, event.question, whole)
  return { ...without(put, event.question, whole), ...(wanted === undefined || spent ? {} : { wanted }) }
}

const SHOWN_LONGEST = 200
export const askAgainNote = (before: Missed, now: Missed): string | undefined => {
  const { wanted } = now
  if (wanted === undefined || wanted === before.wanted) return undefined
  const { refused, plain } = wanted
  const questions = [...refused, ...(plain === undefined || refused.some(question => putPlainly(plain, question, question)) ? [] : [plain])].map(question => `"${named(question, SHOWN_LONGEST)}"`)
  const [one] = questions
  const which = questions.length === 1 ? `The question he got no picker for, ${one},` : `Whichever he means of the questions he got no picker for, ${questions.join(' or ')},`
  return `Picker manners: Dan's message reads as asking where a picker went. ${which} now goes through once, whatever it was refused for. Ask it again now with AskUserQuestion, in the same words, by itself in the call. If his message says he wants no question, do not ask it.`
}

const putFrom = (kept: unknown): Put => {
  const { refused, plain } = (typeof kept === 'object' && kept !== null ? kept : {}) as { refused?: unknown; plain?: unknown }
  return { refused: Array.isArray(refused) ? refused.filter((text): text is string => typeof text === 'string') : [], ...(typeof plain === 'string' ? { plain } : {}) }
}
export const missedFrom = (kept: unknown): Missed => {
  const wanted = putFrom((kept as { wanted?: unknown } | null | undefined)?.wanted)
  return { ...putFrom(kept), ...(wanted.refused.length > 0 || wanted.plain !== undefined ? { wanted } : {}) }
}
