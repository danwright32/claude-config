import { counted } from './counted.ts'
import { askFault } from './mod-kit/shown.ts'
import { ASK_TOOL, QUESTION_MARK, blocksOf, recordsIn, textOf, turnIn, type Rec } from './turn.ts'

export const TAIL_MAX = 250
export const NOT_FOR_DAN = 'Not a question for Dan.'
const RUN_MAX = 5

const FENCE = /^\s*(?:```|~~~)/
const QUOTE_LINE = /^\s*>/
const CLOSERS = /^["'\u201d)\]*_\s]*$/
const SENTENCE_END = /[.!?]["'\u201d)\]*_]*\s+|\n/g
const ENDS_ASKING = /\?["'\u201d)\]*_]*$/
const TO_DAN =
  /^(?:[-*]\s+|\d+[.)]\s+)?(?:\*\*[^*\n]{0,60}\*\*:?\s*)?(?:\*\*)?(?:(?:and|or|so|also|then),?\s+)?(?:do you|did you|would you|will you|can you|could you|are you|have you|should i|shall i|may i|can i|could i|should we|shall we|want me to|what would you like|which (?:one|option)|is (?:it|that) ok|ok(?:ay)? (?:to|if)|may the|should the)\b/i
const SECOND_PERSON = /\byou(?:r|rs)?\b/i
const ASKS_LEAVE = /\b(?:should|shall|may|can|could) i\b|\b(?:should|shall) we\b|\b(?:for|want|need|like) me to\b/i
const BARE_ASK =
  /^(?:proceed|merge|push|ship|deploy|continue|go ahead|ready|sounds? good|ok(?:ay)?|any (?:preference|objections?|thoughts|concerns)|thoughts|agreed?|make sense|good to go|which)\b/i
const LEANS = /^(?:i(?:'d| would)? (?:recommend|suggest|lean|go with|pick)|my (?:recommendation|pick|suggestion|vote|lean)|recommended|happy to|if so|either way|both (?:pass|work)|say the word)\b/i
const ANSWERS =
  /^(?:(?:yes|yep|no|nope)(?:[.,;:!)]|\s*$|\s+(?:i|it|we|you|that|this|there|they|he|she)\b)|not\s+(?:yet|really|any\s?more|quite|necessarily|at all|currently|now|here|there|in|on|until|unless|without|since|if)\b|because\b)/i
const ABBREVIATED = /\b(?:e\.g|i\.e|vs|cf)\.$/i
const ABBREVIATED_MAX = 5

const blank = (s: string): string => ' '.repeat(s.length)
const CODE_FILL = '_'
const filled = (s: string, open: string, close: string): string => `${open}${'x'.repeat(Math.max(s.length - open.length - close.length, 0))}${close}`

const withoutCode = (text: string): string => {
  let isFenced = false
  const lines = text.split('\n').map(line => {
    const isFence = counted(FENCE).test(line)
    const isCode = isFenced || isFence
    if (isFence) isFenced = !isFenced
    return isCode ? CODE_FILL.repeat(line.length) : line
  })
  return lines
    .join('\n')
    .replace(counted(/`[^`\n]*`/g), m => filled(m, '`', '`'))
    .replace(counted(/\]\([^()\s]*\)/g), m => filled(m, '](', ')'))
    .replace(counted(/https?:\/\/\S+/g), m => filled(m, '', ''))
}

const lastParagraph = (masked: string): { from: number; text: string } | null => {
  const lines = masked.split('\n')
  let end = lines.length - 1
  while (end >= 0 && !(lines[end] as string).trim()) end--
  if (end < 0) return null
  let start = end
  while (start > 0 && (lines[start - 1] as string).trim()) start--
  const own = lines.slice(start, end + 1)
  if (own.every(line => counted(QUOTE_LINE).test(line))) return null
  const from = lines.slice(0, start).reduce((n, line) => n + line.length + 1, 0)
  return { from, text: own.map(line => (counted(QUOTE_LINE).test(line) ? blank(line) : line)).join('\n') }
}

const isQuoted = (paragraph: string, at: number): boolean => {
  const line = paragraph.slice(paragraph.lastIndexOf('\n', at - 1) + 1, at)
  const count = (rx: RegExp) => (line.match(counted(rx)) ?? []).length
  return count(/"/g) % 2 === 1 || count(/\u201c/g) > count(/\u201d/g)
}

const sentenceStart = (paragraph: string, before: number): number => {
  let start = 0
  for (const m of paragraph.slice(0, before).matchAll(counted(SENTENCE_END))) {
    const ended = (m.index ?? 0) + 1
    if (!counted(ABBREVIATED).test(paragraph.slice(Math.max(ended - ABBREVIATED_MAX, 0), ended))) start = (m.index ?? 0) + m[0].length
  }
  return start
}

const asWritten = (s: string): string =>
  s
    .replace(counted(/\*\*|__/g), '')
    .replace(counted(/^\s*(?:[-*]\s+|\d+[.)]\s+)/), '')
    .replace(counted(/\s+/g), ' ')
    .trim()

const isPutToDan = (sentence: string, more: string): boolean => {
  if (counted(ANSWERS).test(more)) return false
  const asked = asWritten(sentence)
  return counted(TO_DAN).test(sentence.trim()) || counted(SECOND_PERSON).test(asked) || counted(ASKS_LEAVE).test(asked) || counted(BARE_ASK).test(asked) || counted(LEANS).test(more)
}

export type Ask = { question: string; kind: 'ends' | 'then-more' }

const lastAsked = (p: string): number => {
  let found = -1
  let straight = 0
  let opened = 0
  let shut = 0
  for (let i = 0; i < p.length; i++) {
    const c = p[i]
    if (c === '\n') straight = opened = shut = 0
    else if (c === '"') straight++
    else if (c === '\u201c') opened++
    else if (c === '\u201d') shut++
    else if (c === '?' && straight % 2 === 0 && opened <= shut) found = i
  }
  return found
}

const markedAsk = (text: string, from: number, p: string): Ask | null => {
  const at = lastAsked(p)
  if (at < 0) return null
  const after = p.slice(at + 1)
  const isLast = counted(CLOSERS).test(after)
  let start = sentenceStart(p, at)
  if (!isLast && !(after.trim().length <= TAIL_MAX && isPutToDan(p.slice(start, at + 1), after.trim()))) return null
  for (let i = 1; i < RUN_MAX && start > 0; i++) {
    const earlier = p.slice(0, start).trimEnd()
    const mark = earlier.lastIndexOf('?')
    if (!counted(ENDS_ASKING).test(earlier) || mark < 0 || isQuoted(p, mark)) break
    start = sentenceStart(p, mark)
  }
  const question = asWritten(text.slice(from + start, from + at + 1))
  return question ? { question, kind: isLast ? 'ends' : 'then-more' } : null
}

export const askAtEnd = (reply: string): Ask | null => {
  const text = reply.trimEnd()
  const paragraph = lastParagraph(withoutCode(text))
  if (!paragraph) return null
  return markedAsk(text, paragraph.from, paragraph.text)
}

export const questionAtEnd = (reply: string): string | null => askAtEnd(reply)?.question ?? null

export type Asking = {
  isAsked: boolean
  askedOf: string | null
  heldFor: string | null
  saidAfterAsk: string[]
  answeredSince: string[]
  answeredAfterAsk: string[]
  shown: number
  refused: number
  unanswered: number
}

const SHOWN_TO_DAN = 'user-rejected'
const NOT_A_REFUSAL = ['interrupted', 'cancelled']

type Picked = { questions?: unknown; answers?: unknown; afkTimeoutMs?: unknown; response?: unknown }

const pickedOf = (result: unknown): Picked | null => (typeof result === 'object' && result !== null ? (result as Picked) : null)

const isGiven = (answer: unknown): boolean => (typeof answer === 'string' ? answer.trim() !== '' : Array.isArray(answer) && answer.length > 0)

export const answeredIn = (result: unknown): string[] => {
  const out = pickedOf(result)
  if (!out || out.afkTimeoutMs !== undefined || typeof out.answers !== 'object' || out.answers === null) return []
  return Object.entries(out.answers).flatMap(([question, answer]) => (isGiven(answer) ? [question] : []))
}

const isSaid = (response: unknown): boolean => typeof response === 'string' && counted(/[^ \t\n\r\f]/).test(response)

const tickBoxOf = (question: unknown): unknown => (typeof question === 'object' && question !== null ? (question as { multiSelect?: unknown }).multiSelect : undefined)

const isTickBoxes = (questions: unknown): boolean => Array.isArray(questions) && questions.some(q => tickBoxOf(q) === true) && !questions.some(q => tickBoxOf(q) === false)

const isLeftUnanswered = (result: unknown): boolean => {
  const out = pickedOf(result)
  if (!out) return false
  if (out.afkTimeoutMs !== undefined) return true
  return typeof out.answers === 'object' && out.answers !== null && Object.keys(out.answers).length === 0 && !isSaid(out.response) && !isTickBoxes(out.questions)
}

type Shown = { question?: unknown; header?: unknown; options?: unknown }
type Choice = { label?: unknown }

const saidIn = (parts: readonly unknown[]): string => parts.filter((part): part is string => typeof part === 'string' && part !== '').join('\n')

const choiceLabels = (options: unknown): unknown[] => (Array.isArray(options) ? options.map((o: unknown) => (typeof o === 'object' && o !== null ? (o as Choice).label : undefined)) : [])

const pickerWords = (input: unknown): string => {
  const questions = typeof input === 'object' && input !== null ? (input as { questions?: unknown }).questions : undefined
  if (!Array.isArray(questions)) return ''
  return saidIn(questions.flatMap((q: unknown) => (typeof q === 'object' && q !== null ? [(q as Shown).question, (q as Shown).header, ...choiceLabels((q as Shown).options)] : [])))
}

const isReadWhole = (input: unknown): boolean => typeof input === 'object' && input !== null && askFault(input as Record<string, unknown>) === undefined

const pickersIn = (r: Rec): { id: string; words: string }[] =>
  r.isAsking === true
    ? Array.isArray(r.callIds)
      ? r.callIds.flatMap(id => (typeof id === 'string' ? [{ id, words: '' }] : []))
      : []
    : blocksOf(r).flatMap(b => (b.type === 'tool_use' && b.name === ASK_TOOL && typeof b.id === 'string' ? [{ id: b.id, words: isReadWhole(b.input) ? pickerWords(b.input) : '' }] : []))

type Result = { id: string; isError: boolean; isUnanswered: boolean }

const resultsIn = (r: Rec): Result[] =>
  typeof r.resultOf === 'string'
    ? [{ id: r.resultOf, isError: r.isError === true, isUnanswered: r.isAway === true || r.isEmpty === true }]
    : blocksOf(r).flatMap(b =>
        b.type === 'tool_result' && typeof b.tool_use_id === 'string' ? [{ id: b.tool_use_id, isError: b.is_error === true, isUnanswered: isLeftUnanswered(r.toolUseResult) }] : [],
      )

const turnStart = (recs: readonly Rec[]): number => {
  let promptId: string | null = null
  for (let i = recs.length - 1; i >= 0; i--) {
    const r = recs[i] as Rec
    if (r.type !== 'user' || typeof r.promptId !== 'string') continue
    if (promptId === null) promptId = r.promptId
    else if (r.promptId !== promptId) return i + 1
  }
  return 0
}

export const askingIn = (out: string): Asking => {
  const recs = recordsIn(out)
  const asking: Asking = { isAsked: false, askedOf: null, heldFor: null, saidAfterAsk: [], answeredSince: [], answeredAfterAsk: [], shown: 0, refused: 0, unanswered: 0 }
  const open = new Map<string, string>()
  let written: string | null = null
  for (const r of recs.slice(turnStart(recs))) {
    if (r.isSidechain === true) continue
    if (r.type === 'assistant') {
      const text = textOf(r)
      if (text !== null) {
        written = text
        asking.answeredSince = []
        if (asking.isAsked) asking.saidAfterAsk.push(text)
      }
      for (const picker of pickersIn(r)) open.set(picker.id, picker.words)
      continue
    }
    if (r.type !== 'user') continue
    const kind = typeof r.denial === 'string' ? r.denial : typeof r.toolDenialKind === 'string' ? r.toolDenialKind : null
    for (const result of resultsIn(r)) {
      const words = open.get(result.id)
      if (words === undefined) continue
      open.delete(result.id)
      if (kind === SHOWN_TO_DAN || (!result.isError && !result.isUnanswered)) {
        asking.shown++
        asking.answeredSince.push(words)
        if (asking.isAsked) asking.answeredAfterAsk.push(words)
      } else if (!result.isError) asking.unanswered++
      else if (kind !== null && !NOT_A_REFUSAL.includes(kind)) asking.refused++
    }
    if (r.isHook === true && r.isAsked === true && !asking.isAsked) {
      asking.isAsked = true
      asking.askedOf = written
      asking.heldFor = written === null ? null : questionAtEnd(written)
    }
  }
  return asking
}

const WORD = /[\p{L}\p{N}]+/gu
const WORD_MIN = 4
const ABOUT_MIN = 3
const ASKED_MIN = 2
const ASKED_ALL = 4
const CUT = '...'
const CLIP = 120
const SAID_OF_ANYTHING = new Set(['want', 'with', 'this', 'that', 'these', 'those', 'have', 'will', 'would', 'should', 'could', 'shall', 'from', 'them', 'they', 'your', 'what', 'which', 'when', 'then', 'into', 'also', 'both', 'using'])

const wordsOf = (text: string): Set<string> => new Set((text.toLowerCase().match(counted(WORD)) ?? []).filter(w => w.length >= WORD_MIN && !SAID_OF_ANYTHING.has(w)))

export const isAbout = (pinned: string, asked: string): boolean => {
  const shown = pinned.trimEnd()
  const ours = wordsOf(shown.endsWith(CUT) ? shown.slice(0, -CUT.length).replace(counted(/[\p{L}\p{N}]+$/u), '') : shown)
  if (ours.size < ABOUT_MIN) return false
  const theirs = wordsOf(asked)
  return [...ours].every(w => theirs.has(w))
}

export const clipped = (question: string, max: number): string => (question.length > max ? `${question.slice(0, max - CUT.length).trimEnd()}${CUT}` : question)

const MARK = new Set('*_>`"\'\u2018\u2019\u201c\u201d\u00ab\u00bb')
const ENDS_A_SENTENCE = new Set('.!?:')
const IN_A_WORD = /[\p{L}\p{N}]/u
const LISTED = /^\s*(?:[-*+]|\d+[.)])\s+/

const isInAWord = (letter: string | undefined): boolean => letter !== undefined && counted(IN_A_WORD).test(letter)

const quotable = (text: string): string =>
  [...text.toLowerCase()]
    .filter(letter => !MARK.has(letter))
    .join('')
    .replace(counted(/\s+/g), ' ')
    .trim()

type Spoken = { text: string; opens: boolean[] }

const OPENS_A_BRACKET = new Set('([')

const spoken = (raw: string): Spoken => {
  const letters: string[] = []
  const opens: boolean[] = []
  const say = (letter: string, isOpening: boolean): void => {
    letters.push(letter)
    opens.push(isOpening, ...Array<boolean>(letter.length - 1).fill(false))
  }
  const gap = (): void => {
    if (letters.length > 0 && letters.at(-1) !== ' ') say(' ', false)
  }
  for (const line of raw.toLowerCase().split('\n')) {
    let isOpening = true
    let hasEnded = false
    let isAfterAGap = true
    gap()
    for (const letter of line.replace(counted(LISTED), '')) {
      if (MARK.has(letter)) {
        isOpening ||= isAfterAGap
      } else if (counted(/\s/).test(letter)) {
        isOpening ||= hasEnded
        hasEnded = false
        isAfterAGap = true
        gap()
      } else {
        say(letter, isOpening)
        hasEnded = ENDS_A_SENTENCE.has(letter)
        isAfterAGap = OPENS_A_BRACKET.has(letter)
        isOpening = isAfterAGap || (isOpening && !hasEnded && !isInAWord(letter))
      }
    }
  }
  return { text: letters.join('').trimEnd(), opens }
}

const standsIn = (said: string, question: string): boolean => {
  const quoted = spoken(question).text
  if (!counted(IN_A_WORD).test(quoted)) return false
  const theirs = spoken(said)
  for (let at = theirs.text.indexOf(quoted); at >= 0; at = theirs.text.indexOf(quoted, at + 1)) {
    if (theirs.opens[at] === true && !isInAWord(theirs.text[at + quoted.length])) return true
  }
  return false
}

const CLOSING = new Set(' ?!.:;,')

const withoutClosing = (text: string): string => {
  let end = text.length
  while (end > 0 && CLOSING.has(text[end - 1] as string)) end--
  return text.slice(0, end)
}

const asQuoted = (question: string): string[] =>
  (question.length > CLIP ? [question, clipped(question, CLIP).slice(0, -CUT.length).replace(counted(/[\p{L}\p{N}]+$/u), '')] : [question])
    .map(shown => withoutClosing(quotable(shown)))
    .filter(shown => counted(IN_A_WORD).test(shown))

const holds = (said: string, quoted: string): boolean => {
  for (let at = said.indexOf(quoted); at >= 0; at = said.indexOf(quoted, at + 1)) {
    if (!isInAWord(said[at - 1]) && !isInAWord(said[at + quoted.length])) return true
  }
  return false
}

const isQuotedIn = (question: string, said: string): boolean => {
  const theirs = quotable(said)
  return asQuoted(question).some(quoted => holds(theirs, quoted))
}

export const isAskedIn = (question: string, said: string): boolean => {
  const ours = wordsOf(question)
  if (ours.size < ASKED_MIN) return standsIn(said, question)
  if (isQuotedIn(question, said)) return true
  const theirs = wordsOf(said)
  const shared = [...ours].filter(w => theirs.has(w)).length
  return shared >= Math.min(ours.size, ASKED_ALL) && shared * 2 >= ours.size
}

const DECIDED = /^[ \t>*_#-]*decided for you\b/im
const HEADING = /^\s*(?:#{1,6}\s|\*\*[^*]+\*\*:?\s*$)/

const decidedIn = (text: string): string[] => {
  const heading = counted(DECIDED).exec(text)
  if (!heading) return []
  const [first = '', ...rest] = text.slice(heading.index + heading[0].length).split('\n')
  const items: string[] = [first]
  let isOpen = true
  let hasSaid = counted(/\w/).test(first)
  for (const line of rest) {
    if (counted(HEADING).test(line)) break
    if (line.trim() === '') {
      isOpen = false
      continue
    }
    const isItem = counted(LISTED).test(line)
    if (!isItem && !isOpen && hasSaid) break
    hasSaid = true
    if (!isItem && isOpen) {
      items[items.length - 1] += ` ${line}`
      continue
    }
    isOpen = true
    items.push(line)
  }
  return items
}

const decides = (text: string, question: string): boolean => decidedIn(text).some(item => isAskedIn(question, item))

const LET_GO = NOT_FOR_DAN.replace(counted(/\.$/), '').toLowerCase()

const isLetGo = (text: string): boolean =>
  text.split('\n').some(
    line =>
      line
        .replace(counted(/[*_>`]/g), '')
        .trim()
        .replace(counted(/^(?:[-+]|\d+[.)])\s+/), '')
        .replace(counted(/\.$/), '')
        .trim()
        .toLowerCase() === LET_GO,
  )

export type LetGo = { question: string; by: 'line' | 'picker' | 'list' }
export type QuestionEnd = { does: 'nothing'; letGo?: LetGo } | { does: 'hold'; question: string } | { does: 'pin'; question: string; held?: string; letGo?: LetGo }

const heldGone = (heldFor: string, asking: Asking, last: string | null): LetGo | null => {
  if (asking.answeredAfterAsk.some(words => isAskedIn(heldFor, words))) return { question: heldFor, by: 'picker' }
  const said = [...asking.saidAfterAsk, ...(last === null ? [] : [last])]
  if (said.some(isLetGo)) return { question: heldFor, by: 'line' }
  return said.some(text => decides(text, heldFor)) ? { question: heldFor, by: 'list' } : null
}

const isSameAsk = (one: string, other: string): boolean => isAskedIn(one, other) || isAskedIn(other, one)

const ASKS_FOR_LEAVE_TO = /^(?:(?:and|or|so|also|then),? )?(?:(?:should|shall|may|can|could) i|(?:do you )?want me to|would you like me to) /

const askedFor = (question: string): string => withoutClosing(quotable(question)).replace(counted(ASKS_FOR_LEAVE_TO), '')

export const isSameQuestion = (one: string, other: string): boolean => askedFor(one) === askedFor(other)

export const questionEnd = (last: string | null, asking: Asking, isLastRead: boolean): QuestionEnd => {
  const ask = last === null ? null : askAtEnd(last)
  const since = isLastRead ? asking.answeredSince : []
  if (!asking.isAsked) return ask === null || since.length > 0 ? { does: 'nothing' } : { does: 'hold', question: ask.question }
  const heldFor = ask !== null && asking.heldFor !== null && isSameAsk(asking.heldFor, ask.question) ? null : asking.heldFor
  const gone = heldFor === null ? null : heldGone(heldFor, asking, last)
  const held = gone === null ? heldFor : null
  if (ask === null) return held !== null ? { does: 'pin', question: held } : gone !== null ? { does: 'nothing', letGo: gone } : { does: 'nothing' }
  if (since.some(words => isAskedIn(ask.question, words))) {
    const letGo: LetGo = { question: ask.question, by: 'picker' }
    return held === null ? { does: 'nothing', letGo } : { does: 'pin', question: held, letGo }
  }
  return { does: 'pin', question: ask.question, ...(held === null ? {} : { held }), ...(gone === null ? {} : { letGo: gone }) }
}

export type Kept = { question: string | null }

export const questionAtStop = (out: string, last: string | null, wasAsked: (promptId: string | null) => Kept | null = () => null): QuestionEnd & { promptId: string | null } => {
  const turn = turnIn(out)
  const read = turn.texts.at(-1) ?? null
  const asking = askingIn(out)
  const kept = wasAsked(turn.promptId)
  const end = questionEnd(last ?? read, kept ? { ...asking, isAsked: true, heldFor: asking.heldFor ?? kept.question } : asking, last === null || last === read)
  return { ...end, promptId: turn.promptId }
}

export const questionHold = (question: string): string =>
  `${QUESTION_MARK} ("${clipped(question, CLIP)}"), where he can miss it. Take your own recommendation and list it under "Decided for you", quoting the question word for word, with how to reverse it, or ask it in a picker with a reason that is true. Otherwise it is pinned on his steps card. Not for him: write a line by itself: ${NOT_FOR_DAN}`
