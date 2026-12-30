import { TICKED_ONLY, TICK_ROWS, noneLabel, plainLabel, rowsTicked, settleQuestion, type MorningQuestion, type Ticks } from './mod-kit/morningpicker.ts'
import { bare } from './passes.ts'

export const BATCH_FORMAT = 2
type Format = 1 | 2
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
export type Batch = { v: Format; id: string; at: string; session: string; form: 'ticks' | 'stated'; rows: BatchRow[]; recommended: string[]; left?: LeftRows; settles?: string[]; why: string; question: MorningQuestion }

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

type Words = {
  went: (n: number, choosing: boolean) => string
  unticked: string
  leaveEach: (n: number) => string
  leaveOthers: (n: number) => string
  leaveAll: (n: number) => string
  rest: string
  ticked: (r: BatchRow) => string
  listed: (r: BatchRow) => string
}
const WORDS: Record<Format, Words> = {
  1: {
    went: (n, choosing) => (choosing ? 'built' : n === 1 ? 'was built' : 'were built'),
    unticked: 'kept as built',
    leaveEach: n => `keep ${n === 1 ? 'it' : 'each'} as built`,
    leaveOthers: n => `keep the other ${n} as built`,
    leaveAll: n => `keep all ${n} as built`,
    rest: 'The rest are kept as built.',
    ticked: () => '',
    listed: () => '',
  },
  2: {
    went: () => 'went ahead',
    unticked: 'left as it stands',
    leaveEach: n => `leave ${n === 1 ? 'it' : 'each'} as it stands`,
    leaveOthers: n => `leave the other ${n} as ${stand(n)}`,
    leaveAll: n => `leave all ${n} as they stand`,
    rest: 'The rest are left as they stand.',
    ticked: r => `${capital(REACHED[r.reached])}. `,
    listed: r => ` (${REACHED[r.reached]})`,
  },
}

export const batchQuestion = (rows: readonly BatchRow[], recommended: readonly string[], why: string, left?: LeftRows, format: Format = BATCH_FORMAT): { form: Batch['form']; question: MorningQuestion } => {
  const words = WORDS[format]
  const n = rows.length
  const names = namesOf(rows)
  const name = (r: BatchRow) => names.get(r.id) ?? r.id
  const inOrder = ordered(rows, recommended)
  const reason = bare(why)
  if (n <= TICK_ROWS) {
    const none = { label: `${noneLabel(n, words.leaveEach(n))}${recommended.length ? '' : RECOMMENDED}`, description: 'No bigger version is built.' }
    const ticks = inOrder.map(r => ({ label: `${name(r)}${recommended.includes(r.id) ? RECOMMENDED : ''}`, description: clipEnd(`${words.ticked(r)}You get: ${bare(r.gets)}`, GETS_MAX) }))
    const says = recommended.length ? `tick ${listOf(inOrder.filter(r => recommended.includes(r.id)).map(name))}` : `tick None, and ${words.leaveEach(n)}`
    const more = left?.ids.length ?? 0
    const went = `${n === 1 ? '1 job' : `${n} jobs`} ${words.went(n, left !== undefined)} as you asked while you were gone`
    const tickEach = `Tick each bigger version to build next. One left unticked is ${words.unticked}.`
    const asks =
      left !== undefined
        ? `${went}${more ? `, with ${more} more to choose after ${n === 1 ? 'it' : 'these'}` : ''}. ${n === 1 ? 'Build its bigger version next?' : tickEach}`
        : n === 1
          ? `${went}, with a bigger version on offer. Build the bigger version next?`
          : `${went}, each with a bigger version on offer. ${tickEach}`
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
  const says = offered ? `${build.replace('Build', 'build')}${others ? `, and ${words.leaveOthers(others)}` : ''}` : recommended.length ? `choose ${recommended.length} yourself` : words.leaveAll(n)
  const choose = { label: `${CHOOSE}${recommended.length && !offered ? RECOMMENDED : ''}`, description: 'Nothing is recorded yet. They are asked next, up to three at a time.' }
  const keep = { label: `${capital(words.leaveAll(n))}${recommended.length ? '' : RECOMMENDED}`, description: 'No bigger version is built.' }
  return {
    form: 'stated',
    question: {
      question: [
        `${n} jobs ${words.went(n, false)} as you asked while you were gone, each with a bigger version on offer:`,
        ...listed.map((r, i) => `${i + 1}. ${name(r)}${words.listed(r)}`),
        ...(n > listed.length ? [`and ${n - listed.length} more, named in the guard's line above.`] : []),
        '',
        `Recommended: ${says}. ${reason}.`,
      ].join('\n'),
      header: HEADER,
      multiSelect: false,
      options: offered ? [{ label: `${build}${RECOMMENDED}`, description: `Each is a new job, offered to you first.${others ? ` ${words.rest}` : ''}` }, keep, choose] : recommended.length ? [choose, keep] : [keep, choose],
    },
  }
}

export const batchOf = (x: { id: string; at: string; session: string; rows: readonly BatchRow[]; recommended: readonly string[]; why: string; left?: LeftRows; settles?: readonly string[]; v?: Format }): Batch => {
  const format = x.v ?? BATCH_FORMAT
  const { form, question: asks } = batchQuestion(x.rows, x.recommended, x.why, x.left, format)
  const names = namesOf(x.rows)
  const question = x.settles === undefined ? asks : settleQuestion(asks, [...names.values()], x.settles.map(id => names.get(id) ?? id))
  return { v: format, id: x.id, at: x.at, session: x.session, form, rows: [...x.rows], recommended: [...x.recommended], ...(x.left !== undefined ? { left: { ids: [...x.left.ids], bigger: [...x.left.bigger] } } : {}), ...(x.settles !== undefined ? { settles: [...x.settles] } : {}), why: x.why, question }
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
    return all(plain[0] === capital(WORDS[b.v].leaveAll(n)) ? [] : b.recommended)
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
  if (!isFields(kept) || (kept.v !== 1 && kept.v !== BATCH_FORMAT)) return undefined
  const { v, id, at, session, why, rows, recommended, left, settles } = kept
  if (typeof id !== 'string' || typeof at !== 'string' || typeof session !== 'string' || typeof why !== 'string' || !Array.isArray(rows) || !rows.length || !isIds(recommended)) return undefined
  if (left !== undefined && (!isFields(left) || !isIds(left.ids) || !isIds(left.bigger))) return undefined
  const read: BatchRow[] = []
  for (const r of rows as unknown[]) {
    if (!isFields(r) || typeof r.id !== 'string' || typeof r.job !== 'string' || typeof r.gets !== 'string' || typeof r.wording !== 'number') return undefined
    const reached = v === 1 ? 'unknown' : r.reached
    if (!isReached(reached)) return undefined
    read.push({ id: r.id, wording: r.wording, job: r.job, gets: r.gets, reached })
  }
  const ids = read.map(r => r.id)
  if (new Set(ids).size !== ids.length || !recommended.every(x => ids.includes(x))) return undefined
  if (settles !== undefined && (!isIds(settles) || !settles.length || !settles.every(x => ids.includes(x)))) return undefined
  const b = batchOf({ v, id, at, session, rows: read, recommended, why, ...(left !== undefined ? { left: left as LeftRows } : {}), ...(settles !== undefined ? { settles } : {}) })
  return b.form === kept.form && JSON.stringify(b.question) === JSON.stringify(kept.question) ? b : undefined
}
