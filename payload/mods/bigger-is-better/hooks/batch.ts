import { TICKED_ONLY, TICK_ROWS, noneLabel, plainLabel, rowsTicked, settleQuestion, type MorningQuestion, type Ticks } from './mod-kit/morningpicker.ts'
import { bare } from './passes.ts'

export const BATCH_FORMAT = 2
/** The most rows a stated answer lists in the dialog: with its answers under it, what fits a question's height. */
export const LISTED_ROWS = 8
/** The most rows one batch holds; the rest wait for the next. */
export const BATCH_MAX = 40
const LABEL_MAX = 60
const GETS_MAX = 100
const HEADER = 'On return'
const RECOMMENDED = ' (Recommended)'
export const CHOOSE = 'Choose which myself'

const REACHED = { merged: 'merged', committed: 'committed, not merged', started: 'started, not committed', unknown: 'how far it got is not known' } as const
export type Reached = keyof typeof REACHED

/** One question of the batch: its id, the wording number it stood at, the job in the offer's words, what its bigger version gets and how far the job got. */
export type BatchRow = { id: string; wording: number; job: string; gets: string; reached: Reached }
export type LeftRows = { ids: string[]; bigger: string[] }
export type Batch = { v: 2; id: string; at: string; session: string; form: 'ticks' | 'stated'; rows: BatchRow[]; recommended: string[]; left?: LeftRows; settles?: string[]; why: string; question: MorningQuestion }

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

export const stand = (n: number): string => (n === 1 ? 'it stands' : 'they stand')
const keepAll = (n: number): string => `Leave all ${n} as they stand`

/** The question a batch asks, and the form it takes. */
export const batchQuestion = (rows: readonly BatchRow[], recommended: readonly string[], why: string, left?: LeftRows): { form: Batch['form']; question: MorningQuestion } => {
  const n = rows.length
  const names = namesOf(rows)
  const name = (r: BatchRow) => names.get(r.id) ?? r.id
  const inOrder = ordered(rows, recommended)
  const reason = bare(why)
  if (n <= TICK_ROWS) {
    const none = { label: `${noneLabel(n, `leave ${n === 1 ? 'it' : 'each'} as it stands`)}${recommended.length ? '' : RECOMMENDED}`, description: 'No bigger version is built.' }
    const ticks = inOrder.map(r => ({ label: `${name(r)}${recommended.includes(r.id) ? RECOMMENDED : ''}`, description: clipEnd(`${capital(REACHED[r.reached])}. You get: ${bare(r.gets)}`, GETS_MAX) }))
    const says = recommended.length ? `tick ${listOf(inOrder.filter(r => recommended.includes(r.id)).map(name))}` : `tick None, and leave ${n === 1 ? 'it' : 'each'} as it stands`
    const more = left?.ids.length ?? 0
    const asks =
      left !== undefined
        ? `${n === 1 ? '1 job' : `${n} jobs`} went ahead as you asked while you were gone${more ? `, with ${more} more to choose after ${n === 1 ? 'it' : 'these'}` : ''}. ${n === 1 ? 'Build its bigger version next?' : 'Tick each bigger version to build next. One left unticked is left as it stands.'}`
        : n === 1
        ? '1 job went ahead as you asked while you were gone, with a bigger version on offer. Build the bigger version next?'
        : `${n} jobs went ahead as you asked while you were gone, each with a bigger version on offer. Tick each bigger version to build next. One left unticked is left as it stands.`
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
  const says = offered ? `${build.replace('Build', 'build')}${others ? `, and leave the other ${others} as ${stand(others)}` : ''}` : recommended.length ? `choose ${recommended.length} yourself` : `leave all ${n} as they stand`
  const choose = { label: `${CHOOSE}${recommended.length && !offered ? RECOMMENDED : ''}`, description: 'Nothing is recorded yet. They are asked next, up to three at a time.' }
  const keep = { label: `${keepAll(n)}${recommended.length ? '' : RECOMMENDED}`, description: 'No bigger version is built.' }
  return {
    form: 'stated',
    question: {
      question: [
        `${n} jobs went ahead as you asked while you were gone, each with a bigger version on offer:`,
        ...listed.map((r, i) => `${i + 1}. ${name(r)} (${REACHED[r.reached]})`),
        ...(n > listed.length ? [`and ${n - listed.length} more, named in the guard's line above.`] : []),
        '',
        `Recommended: ${says}. ${reason}.`,
      ].join('\n'),
      header: HEADER,
      multiSelect: false,
      options: offered ? [{ label: `${build}${RECOMMENDED}`, description: `Each is a new job, offered to you first.${others ? ' The rest are left as they stand.' : ''}` }, keep, choose] : recommended.length ? [choose, keep] : [keep, choose],
    },
  }
}

/** A batch, with the question it asks. */
export const batchOf = (x: { id: string; at: string; session: string; rows: readonly BatchRow[]; recommended: readonly string[]; why: string; left?: LeftRows; settles?: readonly string[] }): Batch => {
  const { form, question: asks } = batchQuestion(x.rows, x.recommended, x.why, x.left)
  const names = namesOf(x.rows)
  const question = x.settles === undefined ? asks : settleQuestion(asks, [...names.values()], x.settles.map(id => names.get(id) ?? id))
  return { v: BATCH_FORMAT, id: x.id, at: x.at, session: x.session, form, rows: [...x.rows], recommended: [...x.recommended], ...(x.left !== undefined ? { left: { ids: [...x.left.ids], bigger: [...x.left.bigger] } } : {}), ...(x.settles !== undefined ? { settles: [...x.settles] } : {}), why: x.why, question }
}

export const namedRows = (b: Batch): { key: string; label: string; reached: string }[] => {
  const names = namesOf(b.rows)
  return ordered(b.rows, b.recommended).map(r => ({ key: r.id, label: names.get(r.id) ?? r.id, reached: REACHED[r.reached] }))
}

export type BatchChoice = { chose: Record<string, 'bigger' | 'keep'> } | { none: 'unanswered' | 'choose' } | { none: 'mixed'; ticked: string[] } | { none: 'typed'; words: string }

export const batchChoices = (b: Batch, ticks: Ticks): BatchChoice => {
  if (ticks.state === 'unanswered') return { none: 'unanswered' }
  if (ticks.state === 'typed') return { none: 'typed', words: ticks.words }
  const n = b.rows.length
  const all = (bigger: readonly string[]): BatchChoice => ({ chose: Object.fromEntries(b.rows.map(r => [r.id, bigger.includes(r.id) ? 'bigger' : 'keep'])) })
  if (b.settles !== undefined) return all(ticks.labels[0] === TICKED_ONLY ? b.settles : [])
  const plain = ticks.labels.map(plainLabel)
  if (b.form === 'stated') {
    if (plain[0] === CHOOSE) return { none: 'choose' }
    return all(plain[0] === keepAll(n) ? [] : b.recommended)
  }
  const names = namesOf(b.rows)
  const { rows, mixed } = rowsTicked([...names.values()], ticks.labels)
  const ticked = b.rows.filter(r => rows.includes(names.get(r.id) ?? '')).map(r => r.id)
  return mixed ? { none: 'mixed', ticked } : all(ticked)
}

const isFields = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v)
const isReached = (v: unknown): v is Reached => typeof v === 'string' && Object.hasOwn(REACHED, v)
const isIds = (v: unknown): v is string[] => Array.isArray(v) && v.every(x => typeof x === 'string' && x !== '')

/** A batch as it was kept, or undefined for anything that does not read as one: the question is worded again from its rows, and must be the one kept. */
export const readBatch = (kept: unknown): Batch | undefined => {
  if (!isFields(kept) || kept.v !== BATCH_FORMAT) return undefined
  const { id, at, session, why, rows, recommended, left, settles } = kept
  if (typeof id !== 'string' || typeof at !== 'string' || typeof session !== 'string' || typeof why !== 'string' || !Array.isArray(rows) || !rows.length || !isIds(recommended)) return undefined
  if (left !== undefined && (!isFields(left) || !isIds(left.ids) || !isIds(left.bigger))) return undefined
  const read: BatchRow[] = []
  for (const r of rows as unknown[]) {
    if (!isFields(r) || typeof r.id !== 'string' || typeof r.job !== 'string' || typeof r.gets !== 'string' || typeof r.wording !== 'number' || !isReached(r.reached)) return undefined
    read.push({ id: r.id, wording: r.wording, job: r.job, gets: r.gets, reached: r.reached })
  }
  const ids = read.map(r => r.id)
  if (new Set(ids).size !== ids.length || !recommended.every(x => ids.includes(x))) return undefined
  if (settles !== undefined && (!isIds(settles) || !settles.length || !settles.every(x => ids.includes(x)))) return undefined
  const b = batchOf({ id, at, session, rows: read, recommended, why, ...(left !== undefined ? { left: left as LeftRows } : {}), ...(settles !== undefined ? { settles } : {}) })
  return b.form === kept.form && JSON.stringify(b.question) === JSON.stringify(kept.question) ? b : undefined
}
