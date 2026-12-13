// The keep or build bigger questions of one night, asked together (claude-config#4561). Each job
// built as asked while Dan was gone, with a bigger version on offer, owes him one question. Asked
// one at a time they were a morning of pickers, so the guard words them as one question: up to
// three as tick boxes, more as one stated answer he records, or changes by choosing the rows himself and then records
// from the read back. Either way each row's answer is recorded on its own question, as a single
// pick is.
//
// Pure: the words Dan reads, and what his answer chooses for each row. A row left without a tick is
// kept as built only where he gave an answer that says so: a question with no answer, and words he
// typed, choose nothing.
import { TICK_ROWS, type MorningQuestion, type Ticks } from './mod-kit/morningpicker.ts'
import { bare } from './passes.ts'

export const BATCH_FORMAT = 1
/** The most rows a stated answer lists in the dialog: with its answers under it, what fits a question's height. */
export const LISTED_ROWS = 8
/** The most rows one batch holds; the rest wait for the next. */
export const BATCH_MAX = 40
const LABEL_MAX = 60
const GETS_MAX = 100
const HEADER = 'On return'
const RECOMMENDED = ' (Recommended)'
export const ON_PAGE = 'Choose which myself'
export const RECORD = 'Record it'
export const CHANGE = 'Change my choice'

/** One question of the batch: its id, the wording number it stood at, the job in the offer's words and what its bigger version gets. */
export type BatchRow = { id: string; wording: number; job: string; gets: string }
/**
 * A batch as the guard keeps it while it is asked: its rows, the ids whose bigger version the
 * session recommends, why, the ids Dan ticked on the page where this is their read back, and the
 * question exactly as he is asked it.
 */
export type Batch = { v: 1; id: string; at: string; session: string; form: 'ticks' | 'stated' | 'readback'; rows: BatchRow[]; recommended: string[]; ticked?: string[]; why: string; question: MorningQuestion }

// Unlike passes.ts's `clip`, it trims the space a cut leaves before the ellipsis.
const clipEnd = (text: string, max: number): string => (text.length > max ? `${text.slice(0, max - 3).trimEnd()}...` : text)
const capital = (s: string): string => `${s.slice(0, 1).toUpperCase()}${s.slice(1)}`
const listOf = (items: readonly (string | number)[]): string => (items.length <= 1 ? items.join('') : `${items.slice(0, -1).join(', ')} and ${items.at(-1)}`)

// What each row is called in the dialog: its job, cut to one row, and numbered where two would read the same.
const namesOf = (rows: readonly BatchRow[]): Map<string, string> => {
  const names = new Map<string, string>()
  const seen = new Map<string, number>()
  for (const r of rows) {
    const name = clipEnd(capital(bare(r.job)), LABEL_MAX - RECOMMENDED.length - 5)
    const n = (seen.get(name) ?? 0) + 1
    seen.set(name, n)
    names.set(r.id, n === 1 ? name : `${name} (${n})`)
  }
  return names
}

// The rows in the order Dan reads them: the recommended ones first, each group in the order kept.
const ordered = (rows: readonly BatchRow[], recommended: readonly string[]): BatchRow[] => [...rows.filter(r => recommended.includes(r.id)), ...rows.filter(r => !recommended.includes(r.id))]

const builtSaid = (n: number): string => `${n} ${n === 1 ? 'job' : 'jobs'} built as you asked while you were gone`
const keepAll = (n: number): string => `Keep all ${n} as built`
const noneLabel = (n: number): string => `None: keep ${n === 1 ? 'it' : 'each'} as built`

/** The question a batch asks, and the form it takes. */
export const batchQuestion = (rows: readonly BatchRow[], recommended: readonly string[], why: string, ticked?: readonly string[]): { form: Batch['form']; question: MorningQuestion } => {
  const n = rows.length
  const names = namesOf(rows)
  const name = (r: BatchRow) => names.get(r.id) ?? r.id
  const inOrder = ordered(rows, recommended)
  const reason = bare(why)
  if (ticked !== undefined) {
    const bigger = rows.filter(r => ticked.includes(r.id))
    const was = recommended.length ? `build the bigger version of ${recommended.length === n ? 'every one' : listOf(rows.filter(r => recommended.includes(r.id)).map(name))}` : `keep all ${n} as built`
    const lines = bigger.length
      ? [`As you chose, of the ${builtSaid(n)}, build the bigger version of ${bigger.length}:`, ...bigger.map((r, i) => `${i + 1}. ${name(r)}`), n - bigger.length ? `The other ${n - bigger.length} ${n - bigger.length === 1 ? 'is' : 'are'} kept as built.` : 'None is kept as built.']
      : [`As you chose, no bigger version is built: all ${builtSaid(n)} are kept as built.`]
    return {
      form: 'readback',
      question: {
        question: [...lines, '', `The session recommended: ${was}. ${reason}.`].join('\n'),
        header: HEADER,
        multiSelect: false,
        options: [
          { label: RECORD, description: 'Each bigger version named is a new job, offered to you first.' },
          { label: CHANGE, description: 'Nothing is recorded, and you choose again.' },
        ],
      },
    }
  }
  if (n <= TICK_ROWS) {
    const none = { label: `${noneLabel(n)}${recommended.length ? '' : RECOMMENDED}`, description: 'No bigger version is built.' }
    const ticks = inOrder.map(r => ({ label: `${name(r)}${recommended.includes(r.id) ? RECOMMENDED : ''}`, description: clipEnd(`You get: ${bare(r.gets)}`, GETS_MAX) }))
    const says = recommended.length ? `tick ${listOf(inOrder.filter(r => recommended.includes(r.id)).map(name))}` : `tick None, and keep ${n === 1 ? 'it' : 'each'} as built`
    const asks =
      n === 1
        ? '1 job was built as you asked while you were gone, with a bigger version on offer. Build the bigger version next?'
        : `${n} jobs were built as you asked while you were gone, each with a bigger version on offer. Tick each bigger version to build next.`
    return {
      form: 'ticks',
      question: { question: [asks, '', `Recommended: ${says}. ${reason}.`].join('\n'), header: HEADER, multiSelect: n > 1, options: recommended.length ? [...ticks, none] : [none, ...ticks] },
    }
  }
  const listed = inOrder.slice(0, LISTED_ROWS)
  // The answer that builds what is recommended is offered only where Dan can read each row it builds.
  const offered = recommended.length > 0 && recommended.length <= listed.length
  const numbers = recommended.map((_, i) => i + 1)
  const build = `Build the bigger version of ${listOf(numbers)}`
  const others = n - recommended.length
  const says = offered ? `${build.replace('Build', 'build')}${others ? `, and keep the other ${others} as built` : ''}` : recommended.length ? `choose ${recommended.length} yourself` : `keep all ${n} as built`
  const page = { label: `${ON_PAGE}${recommended.length && !offered ? RECOMMENDED : ''}`, description: 'Nothing is recorded yet: you tick or name them, then confirm that here.' }
  const keep = { label: `${keepAll(n)}${recommended.length ? '' : RECOMMENDED}`, description: 'No bigger version is built.' }
  return {
    form: 'stated',
    question: {
      question: [
        `${n} jobs were built as you asked while you were gone, each with a bigger version on offer:`,
        ...listed.map((r, i) => `${i + 1}. ${name(r)}`),
        ...(n > listed.length ? [`and ${n - listed.length} more, named in the guard's line above.`] : []),
        '',
        `Recommended: ${says}. ${reason}.`,
      ].join('\n'),
      header: HEADER,
      multiSelect: false,
      options: offered ? [{ label: `${build}${RECOMMENDED}`, description: `Each is a new job, offered to you first.${others ? ' The rest are kept as built.' : ''}` }, keep, page] : recommended.length ? [page, keep] : [keep, page],
    },
  }
}

/** A batch, with the question it asks. */
export const batchOf = (x: { id: string; at: string; session: string; rows: readonly BatchRow[]; recommended: readonly string[]; why: string; ticked?: readonly string[] }): Batch => {
  const { form, question } = batchQuestion(x.rows, x.recommended, x.why, x.ticked)
  return { v: BATCH_FORMAT, id: x.id, at: x.at, session: x.session, form, rows: [...x.rows], recommended: [...x.recommended], ...(x.ticked !== undefined ? { ticked: [...x.ticked] } : {}), why: x.why, question }
}

/** Each row as a page offers it for ticking: its id, its name and what its bigger version gets. */
export const pageRows = (b: Batch): { key: string; label: string; description: string; recommended: boolean }[] => {
  const names = namesOf(b.rows)
  return ordered(b.rows, b.recommended).map(r => ({ key: r.id, label: names.get(r.id) ?? r.id, description: clipEnd(`You get: ${bare(r.gets)}`, GETS_MAX), recommended: b.recommended.includes(r.id) }))
}

/**
 * What Dan's answer chooses for each row of a batch, or why it chooses nothing: the question was
 * left without an answer, he typed in place of choosing, he ticked a row beside the answer that
 * ticks none, he asked for the page, or he asked to change his ticks.
 */
export type BatchChoice = { chose: Record<string, 'bigger' | 'keep'> } | { none: 'unanswered' | 'mixed' | 'page' | 'change' } | { none: 'typed'; words: string }

export const batchChoices = (b: Batch, ticks: Ticks): BatchChoice => {
  if (ticks.state === 'unanswered') return { none: 'unanswered' }
  if (ticks.state === 'typed') return { none: 'typed', words: ticks.words }
  const n = b.rows.length
  const all = (bigger: readonly string[]): BatchChoice => ({ chose: Object.fromEntries(b.rows.map(r => [r.id, bigger.includes(r.id) ? 'bigger' : 'keep'])) })
  const plain = ticks.labels.map(l => (l.endsWith(RECOMMENDED) ? l.slice(0, -RECOMMENDED.length) : l))
  if (b.form === 'readback') return plain[0] === RECORD ? all(b.ticked ?? []) : { none: 'change' }
  if (b.form === 'stated') {
    if (plain[0] === ON_PAGE) return { none: 'page' }
    return all(plain[0] === keepAll(n) ? [] : b.recommended)
  }
  if (plain.includes(noneLabel(n))) return plain.length === 1 ? all([]) : { none: 'mixed' }
  const names = namesOf(b.rows)
  return all(b.rows.filter(r => plain.includes(names.get(r.id) ?? '')).map(r => r.id))
}

const isFields = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v)
const isIds = (v: unknown): v is string[] => Array.isArray(v) && v.every(x => typeof x === 'string' && x !== '')

/** A batch as it was kept, or undefined for anything that does not read as one: the question is worded again from its rows, and must be the one kept. */
export const readBatch = (kept: unknown): Batch | undefined => {
  if (!isFields(kept) || kept.v !== BATCH_FORMAT) return undefined
  const { id, at, session, why, rows, recommended, ticked } = kept
  if (typeof id !== 'string' || typeof at !== 'string' || typeof session !== 'string' || typeof why !== 'string' || !Array.isArray(rows) || !rows.length || !isIds(recommended)) return undefined
  if (ticked !== undefined && !isIds(ticked)) return undefined
  const read: BatchRow[] = []
  for (const r of rows as unknown[]) {
    if (!isFields(r) || typeof r.id !== 'string' || typeof r.job !== 'string' || typeof r.gets !== 'string' || typeof r.wording !== 'number') return undefined
    read.push({ id: r.id, wording: r.wording, job: r.job, gets: r.gets })
  }
  const ids = read.map(r => r.id)
  if (new Set(ids).size !== ids.length || ![...recommended, ...(ticked ?? [])].every(x => ids.includes(x))) return undefined
  const b = batchOf({ id, at, session, rows: read, recommended, why, ...(ticked !== undefined ? { ticked } : {}) })
  return b.form === kept.form && JSON.stringify(b.question) === JSON.stringify(kept.question) ? b : undefined
}
