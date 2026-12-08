// The morning picker (claude-config#4561): after a night of sleep mode, every row that needs Dan is
// asked in one AskUserQuestion call of up to four questions, which scope modes builds and hands the
// session. Each question of it is asked under the source of the guard that worded it, named for
// its place in `metadata.parts`, so a guard records what Dan ticked in its own question exactly as
// it records its own picker, and reads nothing of any other question.
//
// What every reader of that call shares is here: which call is the morning picker, which question
// is whose, whether a question or a call is to the letter the one a mod built, and what Dan ticked
// in a question, read from the dialog's own result. Pure. Kept here once and copied byte for byte
// into each mod that reads it (hooks/mod-kit/morningpicker.ts, which
// tools/check-mod-shared-parts.sh holds to this one), since a mod cannot import another mod's files.

/** `metadata.source` of the morning picker, followed by `:<its id>`. */
export const MORNING_SOURCE = 'scope-modes-morning'

/** The morning picker a `metadata.source` names, or undefined for any other picker and for a source that names none. */
export const morningId = (source: unknown): string | undefined =>
  typeof source === 'string' && source.startsWith(`${MORNING_SOURCE}:`) && source.length > MORNING_SOURCE.length + 1 ? source.slice(MORNING_SOURCE.length + 1) : undefined

/** The most questions one call holds: what the dialog takes. */
export const MORNING_QUESTIONS = 4
/**
 * The most rows one question of ticks holds: the dialog takes four answers, and the last is the
 * answer that ticks none. A question left with no tick comes back the same as one Dan never
 * reached, so "none of these" is an answer he gives, never one read from an empty result.
 */
export const TICK_ROWS = 3

/** One question as the dialog takes it. */
export type MorningQuestion = { question: string; header: string; multiSelect: boolean; options: { label: string; description: string }[] }
/** The call: its questions, and the source each is asked under, in the same order. */
export type MorningCall = { questions: MorningQuestion[]; metadata: { source: string; parts: string[] } }

const isFields = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v)
const hasOnly = (v: Record<string, unknown>, keys: readonly string[]): boolean => Object.keys(v).every(k => keys.includes(k))

/**
 * The source each question of a call is asked under, in order, or undefined for a call that is no
 * morning picker: its source is another's, or its parts do not name one source for each of one to
 * four questions.
 */
export const morningParts = (ask: Record<string, unknown>): string[] | undefined => {
  const meta = isFields(ask.metadata) ? ask.metadata : {}
  if (morningId(meta.source) === undefined || !Array.isArray(ask.questions) || !Array.isArray(meta.parts)) return undefined
  const parts: unknown[] = meta.parts
  if (parts.length < 1 || parts.length > MORNING_QUESTIONS || parts.length !== ask.questions.length) return undefined
  return parts.every((p): p is string => typeof p === 'string' && p !== '') ? parts : undefined
}

/** Whether a question sent is, to the letter, the one a mod built: its words, its chip, its answers in order, and no other field. */
export const sameQuestion = (sent: unknown, own: MorningQuestion): boolean => {
  if (!isFields(sent) || !hasOnly(sent, ['question', 'header', 'options', 'multiSelect'])) return false
  if (sent.question !== own.question || sent.header !== own.header || sent.multiSelect !== own.multiSelect) return false
  const options: unknown = sent.options
  if (!Array.isArray(options) || options.length !== own.options.length) return false
  return options.every((o: unknown, i) => isFields(o) && hasOnly(o, ['label', 'description']) && o.label === own.options[i]?.label && o.description === own.options[i]?.description)
}

// The fields of a call the engine adds, which the dialog never draws. An agent's id is not among
// them: only the main session asks the morning picker.
const ENGINE_FIELDS = ['tool', 'tool_use_id', 'requestMeta', 'consent']

/**
 * Whether a call is, to the letter, the morning picker `kept`: the same questions in order under
 * the same source and parts, with no answer filled in, nothing else the dialog would draw, and
 * sent by the main session. `kept` is whatever a mod's own state holds, so anything there that is
 * no morning picker is the same as nothing kept.
 */
export const sameCall = (kept: unknown, call: Record<string, unknown>): boolean => {
  if (!isFields(kept) || !isFields(kept.metadata)) return false
  const parts = morningParts(kept)
  const sent = morningParts(call)
  if (parts === undefined || sent === undefined || !isFields(call.metadata)) return false
  if (!hasOnly(call, [...ENGINE_FIELDS, 'questions', 'metadata', 'answers']) || !hasOnly(call.metadata, ['source', 'parts'])) return false
  if (call.answers !== undefined && (!isFields(call.answers) || Object.keys(call.answers).length > 0)) return false
  if (call.metadata.source !== kept.metadata.source || sent.length !== parts.length || sent.some((p, i) => p !== parts[i])) return false
  const own = kept.questions as MorningQuestion[]
  return (call.questions as unknown[]).every((q, i) => own[i] !== undefined && isFields(own[i]) && sameQuestion(q, own[i]))
}

/**
 * What Dan gave one question: the labels he picked, words he typed in place of picking, or
 * nothing. Read by whole labels, so one label inside another is never read as both, and anything
 * that is not exactly labels of this question is his own words, which tick nothing.
 */
export type Ticks = { state: 'unanswered' } | { state: 'picked'; labels: string[] } | { state: 'typed'; words: string }

// The labels one string of them names, where it is exactly some of them in the order offered.
const joinedLabels = (given: string, labels: readonly string[]): string[] | undefined => {
  for (let set = 1; set < 1 << labels.length; set++) {
    const some = labels.filter((_, i) => (set & (1 << i)) !== 0)
    if (some.join(', ') === given) return some
  }
  return undefined
}

/** What the dialog's `answers` hold for question `q`. */
export const ticksIn = (q: MorningQuestion, answers: unknown): Ticks => {
  const given: unknown = isFields(answers) ? answers[q.question] : undefined
  const labels = q.options.map(o => o.label)
  const list = Array.isArray(given) ? given.filter((g): g is string => typeof g === 'string').map(g => g.trim()).filter(Boolean) : typeof given === 'string' && given.trim() ? [given.trim()] : []
  if (!list.length) return { state: 'unanswered' }
  const words = list.join(', ')
  const picked = list.every(g => labels.includes(g)) ? [...new Set(list)] : list.length === 1 ? joinedLabels(list[0] ?? '', labels) : undefined
  if (picked === undefined || (!q.multiSelect && picked.length !== 1)) return { state: 'typed', words }
  return { state: 'picked', labels: labels.filter(l => picked.includes(l)) }
}
