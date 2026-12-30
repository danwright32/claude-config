import { counted } from './counted.ts'
import { ASK_TOOL, QUESTION_MARK, blocksOf, recordsIn, textOf, turnIn, type Rec } from './turn.ts'

export const TAIL_MAX = 250
const RUN_MAX = 5

const FENCE = /^\s*(?:```|~~~)/
const QUOTE_LINE = /^\s*>/
const CLOSERS = /^["'\u201d)\]*_\s]*$/
const SENTENCE_END = /[.!?]["'\u201d)\]*_]*\s+|\n/g
const ENDS_ASKING = /\?["'\u201d)\]*_]*$/
const TO_DAN =
  /^(?:[-*]\s+|\d+[.)]\s+)?(?:\*\*[^*\n]{0,60}\*\*:?\s*)?(?:\*\*)?(?:(?:and|or|so|also|then),?\s+)?(?:do you|did you|would you|will you|can you|could you|are you|have you|should i|shall i|may i|can i|could i|should we|shall we|want me to|what would you like|which (?:one|option)|is (?:it|that) ok|ok(?:ay)? (?:to|if)|may the|should the)\b/i

const blank = (s: string): string => ' '.repeat(s.length)
const filled = (s: string, open: string, close: string): string => `${open}${'x'.repeat(Math.max(s.length - open.length - close.length, 0))}${close}`

const withoutCode = (text: string): string => {
  let isFenced = false
  const lines = text.split('\n').map(line => {
    const isFence = counted(FENCE).test(line)
    const isCode = isFenced || isFence
    if (isFence) isFenced = !isFenced
    return isCode ? blank(line) : line
  })
  return lines
    .join('\n')
    .replace(counted(/`[^`\n]*`/g), m => filled(m, '`', '`'))
    .replace(counted(/\]\([^)\s]*\)/g), m => filled(m, '](', ')'))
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
  for (const m of paragraph.slice(0, before).matchAll(counted(SENTENCE_END))) start = (m.index ?? 0) + m[0].length
  return start
}

const asWritten = (s: string): string =>
  s
    .replace(counted(/\*\*|__/g), '')
    .replace(counted(/^\s*(?:[-*]\s+|\d+[.)]\s+)/), '')
    .replace(counted(/\s+/g), ' ')
    .trim()

export const questionAtEnd = (reply: string): string | null => {
  const text = reply.trimEnd()
  const paragraph = lastParagraph(withoutCode(text))
  if (!paragraph) return null
  const p = paragraph.text
  const at = p.lastIndexOf('?')
  if (at < 0 || isQuoted(p, at)) return null
  const after = p.slice(at + 1)
  let start = sentenceStart(p, at)
  if (!counted(CLOSERS).test(after) && !(counted(TO_DAN).test(p.slice(start, at + 1).trim()) && after.trim().length <= TAIL_MAX)) return null
  for (let i = 1; i < RUN_MAX && start > 0; i++) {
    const earlier = p.slice(0, start).trimEnd()
    const mark = earlier.lastIndexOf('?')
    if (!counted(ENDS_ASKING).test(earlier) || mark < 0 || isQuoted(p, mark)) break
    start = sentenceStart(p, mark)
  }
  const question = asWritten(text.slice(paragraph.from + start, paragraph.from + at + 1))
  return question || null
}

export type Asking = {
  isAsked: boolean
  askedOf: string | null
  isAnsweredSince: boolean
  isAnsweredAfterAsk: boolean
  shown: number
  refused: number
  refusedAfterAsk: number
}

const SHOWN_TO_DAN = 'user-rejected'
const NOT_A_REFUSAL = ['interrupted', 'cancelled']

const pickerIds = (r: Rec): string[] =>
  r.isAsking === true
    ? Array.isArray(r.callIds)
      ? r.callIds.filter((id): id is string => typeof id === 'string')
      : []
    : blocksOf(r).flatMap(b => (b.type === 'tool_use' && b.name === ASK_TOOL && typeof b.id === 'string' ? [b.id] : []))

const resultsIn = (r: Rec): { id: string; isError: boolean }[] =>
  typeof r.resultOf === 'string'
    ? [{ id: r.resultOf, isError: r.isError === true }]
    : blocksOf(r).flatMap(b => (b.type === 'tool_result' && typeof b.tool_use_id === 'string' ? [{ id: b.tool_use_id, isError: b.is_error === true }] : []))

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
  const asking: Asking = { isAsked: false, askedOf: null, isAnsweredSince: false, isAnsweredAfterAsk: false, shown: 0, refused: 0, refusedAfterAsk: 0 }
  const open = new Set<string>()
  let written: string | null = null
  for (const r of recs.slice(turnStart(recs))) {
    if (r.isSidechain === true) continue
    if (r.type === 'assistant') {
      const text = textOf(r)
      if (text !== null) {
        written = text
        asking.isAnsweredSince = false
      }
      for (const id of pickerIds(r)) open.add(id)
      continue
    }
    if (r.type !== 'user') continue
    const kind = typeof r.denial === 'string' ? r.denial : typeof r.toolDenialKind === 'string' ? r.toolDenialKind : null
    for (const result of resultsIn(r)) {
      if (!open.delete(result.id)) continue
      if (!result.isError || kind === SHOWN_TO_DAN) {
        asking.shown++
        asking.isAnsweredSince = true
        if (asking.isAsked) asking.isAnsweredAfterAsk = true
      } else if (kind !== null && !NOT_A_REFUSAL.includes(kind)) {
        asking.refused++
        if (asking.isAsked) asking.refusedAfterAsk++
      }
    }
    if (r.isHook === true && r.isAsked === true && !asking.isAsked) {
      asking.isAsked = true
      asking.askedOf = written
    }
  }
  return asking
}

export type QuestionEnd = { does: 'nothing' } | { does: 'hold'; question: string } | { does: 'pin'; question: string }

export const questionEnd = (last: string | null, asking: Asking, isLastRead: boolean): QuestionEnd => {
  const question = last === null ? null : questionAtEnd(last)
  if (!asking.isAsked) return question === null || (isLastRead && asking.isAnsweredSince) ? { does: 'nothing' } : { does: 'hold', question }
  if (question !== null) return isLastRead && asking.isAnsweredSince ? { does: 'nothing' } : { does: 'pin', question }
  const heldFor = asking.refusedAfterAsk > 0 && !asking.isAnsweredAfterAsk && asking.askedOf !== null ? questionAtEnd(asking.askedOf) : null
  return heldFor === null ? { does: 'nothing' } : { does: 'pin', question: heldFor }
}

export const questionAtStop = (out: string, last: string | null, wasAsked: (promptId: string | null) => boolean = () => false): QuestionEnd & { promptId: string | null } => {
  const turn = turnIn(out)
  const read = turn.texts.at(-1) ?? null
  const asking = askingIn(out)
  const end = questionEnd(last ?? read, wasAsked(turn.promptId) ? { ...asking, isAsked: true } : asking, last === null || last === read)
  return { ...end, promptId: turn.promptId }
}

const WORD = /[\p{L}\p{N}]+/gu
const WORD_MIN = 4
const SAID_OF_ANYTHING = new Set(['want', 'with', 'this', 'that', 'these', 'those', 'have', 'will', 'would', 'should', 'could', 'shall', 'from', 'them', 'they', 'your', 'what', 'which', 'when', 'then', 'into', 'also', 'both', 'using'])

const wordsOf = (text: string): Set<string> => new Set((text.toLowerCase().match(counted(WORD)) ?? []).filter(w => w.length >= WORD_MIN && !SAID_OF_ANYTHING.has(w)))

export const isAbout = (pinned: string, asked: string): boolean => {
  const ours = wordsOf(pinned)
  if (ours.size < 2) return false
  const theirs = wordsOf(asked)
  const shared = [...ours].filter(w => theirs.has(w)).length
  return shared >= Math.max(2, Math.ceil(ours.size / 2))
}

const isGiven = (answer: unknown): boolean => (typeof answer === 'string' ? answer.trim() !== '' : Array.isArray(answer) && answer.length > 0)

export const answeredIn = (result: unknown): string[] => {
  if (typeof result !== 'object' || result === null) return []
  const out = result as { answers?: unknown; afkTimeoutMs?: unknown }
  if (out.afkTimeoutMs !== undefined || typeof out.answers !== 'object' || out.answers === null) return []
  return Object.entries(out.answers).flatMap(([question, answer]) => (isGiven(answer) ? [question] : []))
}

const CLIP = 120

export const clipped = (question: string, max: number): string => (question.length > max ? `${question.slice(0, max - 3).trimEnd()}...` : question)

export const questionHold = (question: string): string =>
  `${QUESTION_MARK} ("${clipped(question, CLIP)}"), where he can miss it. Take your own recommendation, do it and list it under "Decided for you" with how to reverse it, or ask it in a picker with a reason that is true. A turn that ends on the question again has it pinned on his steps card. Not a question for him: end the turn without it.`
