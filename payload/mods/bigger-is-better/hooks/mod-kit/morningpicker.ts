export const MORNING_SOURCE = 'scope-modes-morning'

export const morningId = (source: unknown): string | undefined =>
  typeof source === 'string' && source.startsWith(`${MORNING_SOURCE}:`) && source.length > MORNING_SOURCE.length + 1 ? source.slice(MORNING_SOURCE.length + 1) : undefined

export const TICK_ROWS = 3

export type MorningQuestion = { question: string; header: string; multiSelect: boolean; options: { label: string; description: string }[] }
export type MorningCall = { questions: [MorningQuestion]; metadata: { source: string } }

const isFields = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v)
const hasOnly = (v: Record<string, unknown>, keys: readonly string[]): boolean => Object.keys(v).every(k => keys.includes(k))

export const sameQuestion = (sent: unknown, own: MorningQuestion): boolean => {
  if (!isFields(sent) || !hasOnly(sent, ['question', 'header', 'options', 'multiSelect'])) return false
  if (sent.question !== own.question || sent.header !== own.header || sent.multiSelect !== own.multiSelect) return false
  const options: unknown = sent.options
  if (!Array.isArray(options) || options.length !== own.options.length) return false
  return options.every((o: unknown, i) => isFields(o) && hasOnly(o, ['label', 'description']) && o.label === own.options[i]?.label && o.description === own.options[i]?.description)
}

const ENGINE_FIELDS = ['tool', 'tool_use_id', 'requestMeta', 'consent']

export const sameCall = (kept: unknown, call: Record<string, unknown>): boolean => {
  if (!isFields(kept) || !isFields(kept.metadata) || !isFields(call.metadata)) return false
  if (morningId(kept.metadata.source) === undefined || call.metadata.source !== kept.metadata.source) return false
  if (!hasOnly(call, [...ENGINE_FIELDS, 'questions', 'metadata', 'answers']) || !hasOnly(call.metadata, ['source'])) return false
  if (call.answers !== undefined && (!isFields(call.answers) || Object.keys(call.answers).length > 0)) return false
  if (!Array.isArray(kept.questions) || kept.questions.length !== 1 || !Array.isArray(call.questions) || call.questions.length !== 1) return false
  const own: unknown = kept.questions[0]
  return isFields(own) && Array.isArray(own.options) && sameQuestion(call.questions[0], own as MorningQuestion)
}

export type Ticks = { state: 'unanswered' } | { state: 'picked'; labels: string[] } | { state: 'typed'; words: string }

const quotedForms = (label: string): string[] => [`"${label}"`, JSON.stringify(label), `"${label.replaceAll('"', '""')}"`]
const isLabel = (given: string, label: string): boolean => given === label || quotedForms(label).includes(given)

const joinedLabels = (given: string, labels: readonly string[]): string[] | undefined => {
  for (const label of labels) {
    if (isLabel(given, label)) return [label]
    for (const form of new Set(label.includes(',') ? quotedForms(label) : [label, ...quotedForms(label)])) {
      if (!given.startsWith(`${form}, `)) continue
      const rest = joinedLabels(
        given.slice(form.length + 2),
        labels.filter(l => l !== label),
      )
      if (rest !== undefined) return [label, ...rest]
    }
  }
  return undefined
}

export const ticksIn = (q: MorningQuestion, answers: unknown): Ticks => {
  const given: unknown = isFields(answers) ? answers[q.question] : undefined
  const labels = q.options.map(o => o.label)
  const list = Array.isArray(given) ? given.filter((g): g is string => typeof g === 'string').map(g => g.trim()).filter(Boolean) : typeof given === 'string' && given.trim() ? [given.trim()] : []
  if (!list.length) return { state: 'unanswered' }
  const words = list.join(', ')
  const whole = list.map(g => labels.find(l => isLabel(g, l)))
  const picked = whole.every(l => l !== undefined) ? [...new Set(whole)] : list.length === 1 ? joinedLabels(list[0] ?? '', labels) : undefined
  if (picked === undefined || (!q.multiSelect && picked.length !== 1)) return { state: 'typed', words }
  return { state: 'picked', labels: labels.filter(l => picked.includes(l)) }
}

const RECOMMENDED = ' (Recommended)'
export const plainLabel = (label: string): string => (label.endsWith(RECOMMENDED) ? label.slice(0, -RECOMMENDED.length) : label)

export const noneLabel = (rows: number, does: string): string => `${rows === 1 ? 'None' : 'None of these'}: ${does}`

export const rowsTicked = (names: readonly string[], labels: readonly string[]): { rows: string[]; mixed: boolean } => {
  const rows = labels.map(plainLabel).filter(l => names.includes(l))
  return { rows, mixed: rows.length > 0 && rows.length < labels.length }
}

export const TICKED_ONLY = 'Only what I ticked'
export const NONE_OF_THEM = 'None of them'

export const settleQuestion = (asked: MorningQuestion, names: readonly string[], ticked: readonly string[], records: readonly string[] = []): MorningQuestion => ({
  question: [`You ticked None as well as the ${ticked.length === 1 ? 'row' : `${ticked.length} rows`} below, so nothing is recorded yet. Which did you mean?`, '', ...ticked, ...(records.length ? ['', ...records] : [])].join('\n'),
  header: asked.header,
  multiSelect: false,
  options: [
    { label: TICKED_ONLY, description: `${ticked.length === 1 ? 'The row' : 'Each row'} named above is ticked, and no other.` },
    { label: NONE_OF_THEM, description: asked.options.find(o => !names.includes(plainLabel(o.label)))?.description ?? 'None of the rows.' },
  ],
})
