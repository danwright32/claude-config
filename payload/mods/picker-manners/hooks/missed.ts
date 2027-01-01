import { named, stems } from './mod-kit/needsdan.ts'
import { shownFault } from './mod-kit/shown.ts'
import { heldToReadable, withoutPasted } from './pickers.ts'

const REFUSED_FOR = {
  reason: 'The refusal was for its reason.',
  several: 'The refusal was that the call held more than one question.',
  prefilled: 'The refusal was that the call came with answers already filled in.',
  unread: 'The refusal was that it would not reach him as written.',
} as const
export type RefusedFor = keyof typeof REFUSED_FOR
const isRefusedFor = (kept: unknown): kept is RefusedFor => typeof kept === 'string' && Object.hasOwn(REFUSED_FOR, kept)

type Put = { refused: readonly string[]; because?: RefusedFor; plain?: string }
export type Missed = Put & { wanted?: Put }
export type MissedEvent =
  | { kind: 'refused'; questions: readonly string[]; because?: RefusedFor }
  | { kind: 'said'; reply: string }
  | { kind: 'typed'; text: string }
  | { kind: 'answered'; question: string; whole?: string }

export const NOTHING_MISSED: Missed = { refused: [] }

const TEXT_LONGEST = 4000
const shortened = (text: string): string => text.replace(/\p{Cf}/gu, '').trim().slice(0, TEXT_LONGEST)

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

const ASKING_STEMS_MIN = 3
const CLOSING = '["\'\\u2019\\u201d)*_`]*'
const BETWEEN_SENTENCES = new RegExp(`(?<=[.!?\\u2026]${CLOSING})\\s+|\\n+`)
const ENDS_ASKING = new RegExp(`\\?${CLOSING}$`)
const sentencesOf = (text: string): string[] => text.split(BETWEEN_SENTENCES).map(sentence => sentence.trim()).filter(sentence => wordsOf(sentence).length > 0)
const sentencesThatAsk = (text: string): string[] => sentencesOf(text).filter(sentence => ENDS_ASKING.test(sentence) && stems(sentence).size >= ASKING_STEMS_MIN)
const inWords = (text: string): string => wordsOf(text).join(' ')
const isCutDownFrom = (refused: string, question: string): boolean => {
  const had = new Set(sentencesOf(refused).map(inWords))
  return sentencesThatAsk(question).length > 0 && sentencesOf(question).every(sentence => had.has(inWords(sentence)))
}
const couldNotBeRead = (refused: string, because: RefusedFor | undefined): boolean => because === 'unread' || (heldToReadable(refused, undefined) && shownFault(refused) !== undefined)
const isSameAsked = (refused: string, question: string, because: RefusedFor | undefined): boolean => sameChoice(refused, question) || (couldNotBeRead(refused, because) && isCutDownFrom(refused, question))

const holds = (put: Put, question: string, whole: string): boolean => put.refused.some(refused => isSameAsked(refused, question, put.because)) || (put.plain !== undefined && putPlainly(put.plain, question, whole))

export const isWanted = (missed: Missed, question: string, whole: string = question): boolean => missed.wanted !== undefined && holds(missed.wanted, question, whole)

const AFTER_ASKING_LONGEST = 800
export const lastAsked = (reply: string): string | undefined => {
  const prose = reply
    .replace(/^ *(`{3,}|~{3,})[\s\S]*?(?:^ *\1.*$|$(?![\s\S]))/gm, '\n')
    .replace(/^ *>.*$/gm, '')
    .trim()
  const end = [...prose.matchAll(new RegExp(`\\?(?=${CLOSING}(?:\\s|$))`, 'g'))].at(-1)?.index
  if (end === undefined || prose.length - end > AFTER_ASKING_LONGEST) return undefined
  const before = prose.slice(0, end)
  const from = [...before.matchAll(new RegExp(`[.!?]${CLOSING}\\s|\\n`, 'g'))].at(-1)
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
  `what(?:ever|s)? happened to ${A_PICKER}${PICKERS}`,
  `i(?:m|d|ve)? (?:(?:was|am|had|have|been) ){0,2}expect(?:ed|ing) ${A_PICKER}${PICKERS}(?! to be )`,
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
  refused: put.refused.filter(refused => !isSameAsked(refused, question, put.because)),
  ...(put.because === undefined ? {} : { because: put.because }),
  ...(put.plain === undefined || putPlainly(put.plain, question, whole) ? {} : { plain: put.plain }),
})

export const afterMissed = (missed: Missed, event: MissedEvent): Missed => {
  const { wanted, ...put } = missed
  if (event.kind === 'refused') {
    const { because: _before, ...rest } = missed
    return { ...rest, refused: event.questions.map(shortened).filter(question => question !== ''), ...(event.because === undefined ? {} : { because: event.because }) }
  }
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
  const { refused, because, plain } = wanted
  const questions = [...refused, ...(plain === undefined || refused.some(question => putPlainly(plain, question, question)) ? [] : [plain])].map(question => `"${named(question, SHOWN_LONGEST)}"`)
  const [one] = questions
  const which = questions.length === 1 ? `The question he got no picker for is ${one}.` : `He got no picker for ${questions.join(' or ')}: take the one he means.`
  const cut = refused.find(question => couldNotBeRead(question, because))
  const keep = cut === undefined ? undefined : sentencesThatAsk(cut).findLast(sentence => shownFault(sentence) === undefined)
  const isPassed = cut === undefined || keep !== undefined
  return [
    `Picker manners: Dan's message reads as asking where a picker went. ${which}`,
    ...(refused.length === 0 ? [] : [because === undefined ? 'Put right anything its refusal named besides its reason.' : REFUSED_FOR[because]]),
    ...(cut === undefined || because === 'unread' ? [] : [`${refused.length === 1 ? 'It' : `"${named(cut, SHOWN_LONGEST)}"`} would also be refused as one he could not read whole.`]),
    ...(cut === undefined
      ? []
      : [
          keep === undefined
            ? 'Change what could not be read, and give it a true reason.'
            : `Change only what could not be read: in the question itself leave out whole sentences, add and reword nothing, and keep this one word for word: "${keep}"`,
        ]),
    `Ask it now with AskUserQuestion, in the same words${cut === undefined ? '' : ' apart from that'}, by itself in the call and with no answers filled in.`,
    isPassed ? 'Its reason to need him is not checked this once; every other check still holds.' : 'Every check still holds.',
    'If his message says he wants no question, do not ask it.',
  ].join(' ')
}

const putFrom = (kept: unknown): Put => {
  const { refused, because, plain } = (typeof kept === 'object' && kept !== null ? kept : {}) as { refused?: unknown; because?: unknown; plain?: unknown }
  return { refused: Array.isArray(refused) ? refused.filter((text): text is string => typeof text === 'string') : [], ...(isRefusedFor(because) ? { because } : {}), ...(typeof plain === 'string' ? { plain } : {}) }
}
export const missedFrom = (kept: unknown): Missed => {
  const wanted = putFrom((kept as { wanted?: unknown } | null | undefined)?.wanted)
  return { ...putFrom(kept), ...(wanted.refused.length > 0 || wanted.plain !== undefined ? { wanted } : {}) }
}
