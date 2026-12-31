import { MORNING_SOURCE, TICKED_ONLY, TICK_ROWS, noneLabel, rowsTicked, settleQuestion, ticksIn, type MorningCall, type MorningQuestion } from './mod-kit/morningpicker.ts'
import { ROW_NEEDS, needsRead, untrueReason, type Heard } from './mod-kit/needsdan.ts'

export const MORNING_TOOL = 'mcp__scope-modes__morning_picker'
const RECOMMENDED = ' (Recommended)'
const SAYS_MAX = 160
const LABEL_SAYS = 44
const ANSWER_MAX = 300
const KINDS = ['merge', 'do', 'look'] as const
export type RowKind = (typeof KINDS)[number]

export type SettledRow = { n: string; says: string; does: boolean; answer?: string }
export type HisWords = Pick<Heard, 'said' | 'unheard'> & { pasted?: readonly string[]; interview: boolean }
export type TickRow = { n: string; kind: RowKind; says: string; recommend: boolean; pr?: number; control?: string; workCount?: boolean; yes?: string; no?: string; fact?: boolean; of?: string }
export type WaitingRow = { n: string; says: string; on: string }
export type Offered = { required: ReadonlyMap<string, readonly string[] | undefined>; built?: ReadonlySet<string>; put?: ReadonlySet<string>; facts?: ReadonlySet<string>; hisQuestions?: ReadonlySet<string>; mustAsk?: ReadonlyMap<string, string> }
export type AskedMorning = MorningCall & { rows: TickRow[]; before?: boolean; settles?: string[] }
export type KeptMorning = AskedMorning & { id: string; later: AskedMorning[] }

const isFields = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v)
const oneLine = (v: unknown, max: number): v is string => typeof v === 'string' && v.trim() !== '' && !/[\r\n]/.test(v) && v.length <= max
const clip = (text: string, max: number): string => (text.length > max ? `${text.slice(0, max - 3).trimEnd()}...` : text)
export const listOf = (items: readonly string[]): string => (items.length <= 1 ? items.join('') : `${items.slice(0, -1).join(', ')} and ${items.at(-1)}`)
const ROW_N = /^(?:3|4|7|8|9)\.\d{1,3}$/

const reasonFault = (r: Record<string, unknown>, n: string, { said, pasted, unheard }: HisWords): string | undefined => {
  const needs = needsRead(r.needs).kind
  if (needs === undefined) return `row ${n} gives "needs" as ${JSON.stringify(r.needs)}, which is no reason to ask Dan (the reasons are ${ROW_NEEDS.join(', ')}): leave "needs" out and the row is settled on your recommendation`
  if (!ROW_NEEDS.includes(needs))
    return `row ${n} gives "needs" as "${needs}", which no morning row is asked under (the reasons of a row are ${ROW_NEEDS.join(', ')}): its proof is the words of a tool, which a row does not carry. ${n.startsWith('3.') ? 'Give the kind that is true of what its answer would do, or, where it was noted with more or fewer than two choices, name it in "alone": settled as a row, it would record an answer Dan never gave' : 'Leave "needs" out and give "recommend" as false, so nothing is done on it, then ask it in an AskUserQuestion picker of its own, with those words as "quote"'}`
  const says = String(r.says ?? '')
  const untrue = untrueReason(needs, { recommends: r.recommend === true, ...(n.startsWith('3.') ? {} : { does: { text: says, taken: r.recommend === true } }), question: says, labels: [], whole: [says, r.control, r.yes, r.no].filter(x => typeof x === 'string').join('\n'), quote: r.quote, said, pasted, unheard })
  return untrue === undefined ? undefined : `row ${n}: "${needs}" is not true of it. ${untrue} ${needs === 'he-asked' ? 'Where another kind is true of it, give that one. Where none is, leave' : 'Leave'} "needs" out and the row is settled on your recommendation`
}

export const rowsOf = (input: Record<string, unknown>, offered: Offered, his: HisWords = { said: [], interview: false }): { rows: TickRow[]; alone: string[]; settled: SettledRow[]; waiting: WaitingRow[] } | { problem: string } => {
  const faults: string[] = []
  const given: unknown[] = Array.isArray(input.rows) ? input.rows : []
  const alone = Array.isArray(input.alone) && input.alone.every(a => typeof a === 'string') ? (input.alone as string[]) : input.alone === undefined ? [] : null
  if (!Array.isArray(input.rows)) faults.push('"rows" must be a list of rows')
  if (alone === null) faults.push('"alone" must be a list of row numbers')
  const rows: TickRow[] = []
  const settled: SettledRow[] = []
  const waiting: WaitingRow[] = []
  const seen = new Set<string>()
  for (const r of given) {
    const n = isFields(r) && typeof r.n === 'string' ? r.n : ''
    if (!isFields(r) || !ROW_N.test(n)) {
      faults.push('each row needs "n", its number in the morning\'s block (3.1, 4.2, 7.1, 8.1 or 9.1 and on)')
      continue
    }
    if (seen.has(n)) faults.push(`row ${n} is given twice`)
    seen.add(n)
    if (!offered.required.has(n)) faults.push(`row ${n} is no row this morning offered`)
    if (!KINDS.includes(r.kind as RowKind)) faults.push(`row ${n} needs "kind": merge, do or look`)
    if (!oneLine(r.says, SAYS_MAX)) faults.push(`row ${n} needs "says": what it is in one plain line of at most ${SAYS_MAX} characters`)
    if (typeof r.recommend !== 'boolean') faults.push(`row ${n} needs "recommend": true where you recommend ticking it, false where you do not`)
    const merge = r.kind === 'merge'
    if (merge && !(typeof r.pr === 'number' && Number.isInteger(r.pr) && r.pr > 0 && oneLine(r.control, 80) && typeof r.workCount === 'boolean'))
      faults.push(`row ${n}, a merge, needs "pr" (its number), "control" (the control it changes, in a few words) and "workCount" (whether it also needs the work MacBook count)`)
    const noted = n.startsWith('3.')
    const alreadyHis = offered.put?.has(n) === true || offered.built?.has(n) === true || offered.hisQuestions?.has(n) === true || (noted && his.interview)
    const heldBecause = offered.mustAsk?.get(n)
    const asksOfHim = heldBecause !== undefined && needsRead(r.needs).kind === 'cannot-be-undone'
    if (heldBecause !== undefined && !asksOfHim && !alreadyHis) {
      faults.push(`row ${n} is a database change sleep mode held because ${heldBecause}, so it is asked of Dan every time and never settled or left out on your recommendation: give it "needs" as "cannot-be-undone", whatever you recommend, and say in "says" that it deletes data or that nothing could tell whether it does`)
      continue
    }
    if (r.waitsOn !== undefined && r.needs === undefined && !alreadyHis) {
      if (!n.startsWith('8.')) faults.push(`row ${n} gives "waitsOn", which only a parked row (8.n) takes`)
      else if (!oneLine(r.waitsOn, SAYS_MAX)) faults.push(`row ${n} needs "waitsOn" in one plain line of at most ${SAYS_MAX} characters: what it waits on that has not happened yet`)
      else waiting.push({ n, says: String(r.says ?? '').trim(), on: r.waitsOn.trim() })
      continue
    }
    if (r.needs === undefined && !alreadyHis) {
      const choices = offered.required.get(n) ?? []
      const answer = r.answer ?? (r.recommend === true ? r.yes : r.no)
      if (noted && offered.required.has(n) && !(oneLine(answer, ANSWER_MAX) && (!choices.length || choices.includes(answer))))
        faults.push(`row ${n}, a question noted overnight that you settle, needs "answer": ${choices.length ? `one of its noted choices, word for word (${choices.join(' / ')})` : 'what you settled on, in one plain line'}`)
      settled.push({ n, says: String(r.says ?? '').trim(), does: r.recommend === true, ...(noted ? { answer: String(answer ?? '').trim() } : {}) })
      continue
    }
    const reason = alreadyHis || asksOfHim ? undefined : reasonFault(r, n, his)
    if (reason !== undefined) faults.push(reason)
    if (noted && offered.required.has(n)) {
      const choices = offered.required.get(n) ?? []
      const fits = typeof r.yes === 'string' && typeof r.no === 'string' && r.yes !== r.no && choices.includes(r.yes) && choices.includes(r.no)
      if (choices.length !== 2) faults.push(`row ${n} was noted with ${choices.length || 'no'} choices, so it is no row to tick: name it in "alone" and ask it in its own picker`)
      else if (!fits) faults.push(`row ${n}, a question noted overnight, needs "yes" and "no": the choice a tick records and the one no tick records, word for word from its two (${choices.join(' / ')})`)
    }
    const fact = needsRead(r.needs).kind === 'only-dan-knows' || offered.facts?.has(n) === true
    rows.push({
      n,
      kind: r.kind as RowKind,
      says: String(r.says ?? '').trim(),
      recommend: r.recommend === true && !fact,
      ...(merge ? { pr: r.pr as number, control: String(r.control ?? '').trim(), workCount: r.workCount === true } : {}),
      ...(n.startsWith('3.') ? { yes: String(r.yes ?? ''), no: String(r.no ?? '') } : {}),
      ...(fact ? { fact: true } : {}),
    })
  }
  for (const a of alone ?? []) {
    const choices = offered.required.get(a)
    if (!a.startsWith('3.') || !offered.required.has(a) || seen.has(a)) faults.push(`"alone" names ${a}, which is no question noted overnight still to ask`)
    else if (choices?.length === 2) faults.push(`row ${a} has two choices, so it is a row to tick, not one asked alone`)
  }
  const missing = [...offered.required.keys()].filter(n => !seen.has(n) && !(alone ?? []).includes(n) && !offered.put?.has(n) && !offered.built?.has(n))
  if (missing.length) faults.push(`every row this morning offered is asked or settled: ${listOf(missing)} ${missing.length === 1 ? 'is' : 'are'} missing`)
  return faults.length ? { problem: `The morning picker was not built: ${[...new Set(faults)].join('; ')}.` } : { rows, alone: alone ?? [], settled, waiting }
}

const waitsLine = (waiting: readonly WaitingRow[]): string => `${waiting.map(r => `${r.n} (${r.says}), waiting on ${r.on.replace(/[.\s]+$/, '')}`).join('; ')}.`
const notYet = (waiting: readonly WaitingRow[]): string => `since what ${waiting.length === 1 ? 'it waits' : 'each waits'} on has not happened yet`

export const waitingTold = (waiting: readonly WaitingRow[]): string => `Not asked this morning, ${notYet(waiting)}: ${waitsLine(waiting)}`

export const waitingSaid = (waiting: readonly WaitingRow[]): string =>
  waiting.length ? `Left out of the pickers, ${notYet(waiting)}. He was shown which: do nothing more about ${waiting.length === 1 ? 'it' : 'them'}. ${waitsLine(waiting)}` : ''

const settledRow = (s: SettledRow): string => `${s.n} (${s.says})${s.answer === undefined ? '' : `: ${s.answer}`}`

export const settledSaid = (settled: readonly SettledRow[]): string => {
  if (!settled.length) return ''
  const answered = settled.filter(s => s.answer !== undefined)
  const does = settled.filter(s => s.answer === undefined && s.does)
  const left = settled.filter(s => s.answer === undefined && !s.does)
  return [
    `${settled.length === 1 ? 'One row is' : `${settled.length} rows are`} settled on your own recommendation, since nothing about ${settled.length === 1 ? 'it' : 'them'} needs Dan.`,
    answered.length ? `Go by each answer you settled on, and do what it calls for: ${answered.map(settledRow).join('; ')}.` : '',
    does.length ? `Do now, checking first that each is still needed: ${does.map(settledRow).join('; ')}.` : '',
    left.length ? `Leave as they are: ${left.map(settledRow).join('; ')}.` : '',
    'Tell him each under "Decided for you" in your reply, with what was not chosen and how to reverse it. If doing one turns out to change or delete something that cannot be put back, reach other people, change the record of a real customer or lead, let somebody or something in, past a check or see data that could not before, or cost money, stop and ask him about that one.',
  ]
    .filter(Boolean)
    .join(' ')
}

const TICK: Record<RowKind, string> = {
  merge: 'Tick each pull request to merge once its checks are green.',
  do: 'Tick each held action to run now.',
  look: 'Tick each to have looked into now.',
}
const UNTICKED: Record<RowKind, string> = {
  merge: 'left unticked is held for you to read.',
  do: 'left unticked is not run.',
  look: 'left unticked stays as the report says it.',
}
const HEADER: Record<RowKind, string> = { merge: 'Merge', do: 'Held', look: 'Look' }
const NONE_DOES: Record<RowKind, string> = { merge: 'Nothing is merged.', do: 'Nothing is run.', look: 'Nothing more is done.' }
const noneDoes = (kind: RowKind, n: number, noted: boolean): string => {
  if (kind === 'merge') return `hold ${n === 1 ? 'it' : 'each one'}`
  if (kind === 'do') return n === 1 ? 'run nothing' : 'run none'
  return `leave ${n === 1 ? 'it' : 'each'} ${noted ? 'unticked' : 'as reported'}`
}

export const isNoted = (r: TickRow): boolean => r.n.startsWith('3.')

const asksOf = (kind: RowKind, rows: readonly TickRow[]): string => {
  const noted = rows.filter(isNoted)
  const others = rows.length - noted.length
  const one = noted.length === 1
  return [
    others || kind !== 'look' ? TICK[kind] : '',
    noted.length ? `${listOf(noted.map(r => r.n))} ${one ? 'is a question' : 'are questions'} from the night: ticked or unticked, ${one ? 'it' : 'each'} records the answer its line names as your decision.` : '',
    others ? `${noted.length ? 'Any other row' : 'One'} ${UNTICKED[kind]}` : '',
  ]
    .filter(Boolean)
    .join(' ')
}

/** A row's answer in a question of ticks, without the mark of a recommendation. */
export const tickLabel = (r: TickRow): string => (r.kind === 'merge' ? `${r.n} Merge #${r.pr}` : `${r.n} ${clip(r.says, LABEL_SAYS)}`)
const recordsOf = (r: TickRow): string => (r.yes !== undefined && r.no !== undefined ? ` Ticked records "${r.yes}", unticked "${r.no}".` : '')
const tickDoes = (r: TickRow): string => `${r.kind === 'merge' ? `Changes ${r.control?.replace(/[.\s]+$/, '')}.${r.workCount ? ' Also needs the work MacBook count.' : ''}` : clip(r.says, 110)}${recordsOf(r)}`

/** One question of ticks: up to three rows of one kind, the recommended ones first, and the answer that ticks none. */
export const tickQuestion = (kind: RowKind, rows: readonly TickRow[], part: number, parts: number, before = false): MorningQuestion => {
  const first = [...rows.filter(r => r.recommend), ...rows.filter(r => !r.recommend)]
  const any = rows.some(r => r.recommend)
  const facts = first.filter(r => r.fact)
  const judged = first.filter(r => !r.fact)
  const noted = rows.filter(isNoted).map(r => r.n)
  const none = {
    label: `${noneLabel(rows.length, noneDoes(kind, rows.length, noted.length > 0))}${any || facts.length ? '' : RECOMMENDED}`,
    description: `${NONE_DOES[kind]}${noted.length ? ` ${listOf(noted)} ${noted.length === 1 ? 'is' : 'are'} recorded as unticked.` : ''}`,
  }
  const ticks = first.map(r => ({ label: `${tickLabel(r)}${r.recommend ? RECOMMENDED : ''}`, description: tickDoes(r) }))
  const advice = any ? `tick ${listOf(first.filter(r => r.recommend).map(r => r.n))}` : facts.length ? `leave ${listOf(judged.map(r => r.n))} unticked` : 'tick None'
  const says = [judged.length ? `Recommended: ${advice}.` : '', facts.length ? `${listOf(facts.map(r => r.n))} ${facts.length === 1 ? 'is' : 'are'} yours to say.` : ''].filter(Boolean).join(' ')
  const names = listOf(rows.map(r => r.n))
  const which = [before ? `Still waiting from before: ${names}.` : '', parts > 1 ? `${HEADER[kind]}, part ${part} of ${parts}${before ? '.' : `: ${names}.`}` : ''].filter(Boolean).join(' ')
  return {
    question: `${which ? `${which}\n\n` : ''}${asksOf(kind, rows)}\n\n${says}`,
    header: parts > 1 ? `${HEADER[kind]} ${part}/${parts}` : HEADER[kind],
    multiSelect: rows.length > 1,
    options: any || facts.length ? [...ticks, none] : [none, ...ticks],
  }
}

const chunks = <T>(items: readonly T[], size: number): T[][] => Array.from({ length: Math.ceil(items.length / size) }, (_, i) => items.slice(i * size, (i + 1) * size))

export const morningPickers = (id: string, rows: readonly TickRow[], before = false): AskedMorning[] =>
  KINDS.flatMap(kind => {
    const split = chunks(
      rows.filter(r => r.kind === kind),
      TICK_ROWS,
    )
    return split.map((of, i): AskedMorning => ({ questions: [tickQuestion(kind, of, i + 1, split.length, before)], metadata: { source: `${MORNING_SOURCE}:${id}` }, rows: of, ...(before ? { before } : {}) }))
  })

export const pickersFromBefore = (id: string, rows: readonly TickRow[]): AskedMorning[] => [...new Set(rows.map(r => r.of))].flatMap(of => morningPickers(id, rows.filter(r => r.of === of), true))

export const keptOf = (id: string, pickers: readonly AskedMorning[]): KeptMorning | undefined => {
  const [now, ...later] = pickers
  return now === undefined ? undefined : { ...now, id, later }
}

export const rowsLeft = (kept: KeptMorning): TickRow[] => [kept, ...kept.later].flatMap(p => p.rows)

const RECORDS_MAX = 70
const settleRecords = (r: TickRow): string[] => (r.yes !== undefined && r.no !== undefined ? [`${r.n}: ticked records "${clip(r.yes, RECORDS_MAX)}", unticked "${clip(r.no, RECORDS_MAX)}".`] : [])

export const settling = (kept: KeptMorning, ticked: readonly string[]): KeptMorning => ({
  ...kept,
  questions: [settleQuestion(kept.questions[0], kept.rows.map(tickLabel), kept.rows.filter(r => ticked.includes(r.n)).map(tickLabel), kept.rows.flatMap(settleRecords))],
  settles: [...ticked],
})

export type Ticked = { ticked: string[]; left: string[] } | { open: 'unanswered' } | { open: 'mixed'; ticked: string[] } | { open: 'typed'; words: string }

export const tickedIn = (kept: KeptMorning, answers: unknown): Ticked => {
  const t = ticksIn(kept.questions[0], answers)
  if (t.state === 'unanswered') return { open: 'unanswered' }
  if (t.state === 'typed') return { open: 'typed', words: t.words }
  const { rows, mixed } = rowsTicked(kept.rows.map(tickLabel), t.labels)
  const ticked = kept.settles === undefined ? kept.rows.filter(r => rows.includes(tickLabel(r))).map(r => r.n) : t.labels[0] === TICKED_ONLY ? kept.settles : []
  if (mixed) return { open: 'mixed', ticked }
  return { ticked, left: kept.rows.map(r => r.n).filter(n => !ticked.includes(n)) }
}
