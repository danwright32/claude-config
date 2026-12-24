// The morning picker (claude-config#4561): after a night, every row that still needs Dan is asked in
// one AskUserQuestion call of up to four questions, in place of one picker a row. Rows of one kind
// are tick boxes, three to a question with an answer that ticks none; rows past the four questions
// go onto one page he ticks, and what he ticked there is read back to him in a second picker, which
// alone records it. A question another guard worded (`beside`) is carried under that guard's source
// and read by that guard only.
//
// Pure: which rows the tool takes, the call it builds, the page, and what Dan's answer ticks. A row
// is ticked or left only by an answer he gave: a question with no answer, words he typed, and a row
// ticked beside the answer that ticks none leave every row of that question still to ask.
import { MORNING_QUESTIONS, MORNING_SOURCE, TICK_ROWS, sameQuestion, ticksIn, type MorningCall, type MorningQuestion } from './mod-kit/morningpicker.ts'
import { NEEDS, isNeedsKind, untrueReason } from './mod-kit/needsdan.ts'

export const MORNING_TOOL = 'mcp__scope-modes__morning_picker'
export const RECORD_TICKS = 'Record these ticks'
export const CHANGE_TICKS = 'Change the ticks'
const RECOMMENDED = ' (Recommended)'
const SAYS_MAX = 160
const LABEL_SAYS = 44
const ANSWER_MAX = 300
const READ_BACK_ROWS = 8
const KINDS = ['merge', 'do', 'look'] as const
export type RowKind = (typeof KINDS)[number]

/**
 * One row for Dan to tick: its number in the morning's block, what it is in plain words, and
 * whether the session recommends ticking it. A merge names its pull request, the control it
 * changes and whether it also needs the work MacBook count. A row that is a question noted
 * overnight (3.n) names the noted choice a tick records (`yes`) and the one no tick records (`no`).
 */
export type SettledRow = { n: string; says: string; does: boolean; answer?: string }
/** What only the session holds that a row's reason is checked against: what Dan typed, and whether an interview he asked for is running. */
export type HisWords = { said: readonly string[]; interview: boolean }
export type TickRow = { n: string; kind: RowKind; says: string; recommend: boolean; pr?: number; control?: string; workCount?: boolean; yes?: string; no?: string }
/** A question another guard worded, with the rows it offers on the page where it has more than it can list. */
export type Beside = { source: string; question: MorningQuestion; rows?: { key: string; label: string; description: string }[] }
/** What the morning offered: the rows that must be asked, a question noted overnight with the choices its note gave. */
export type Offered = { required: ReadonlyMap<string, readonly string[] | undefined> }
/**
 * The picker as scope modes keeps it while it is asked: the call to the letter, its rows, which
 * rows each question holds (none for a question that is another guard's), the rows on the page,
 * and, for a read back, what Dan ticked there.
 */
export type KeptMorning = MorningCall & { id: string; rows: TickRow[]; asked: string[][]; page: string[]; besideRows?: Beside['rows']; readback?: string[] }

const isFields = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v)
const oneLine = (v: unknown, max: number): v is string => typeof v === 'string' && v.trim() !== '' && !/[\r\n]/.test(v) && v.length <= max
const clip = (text: string, max: number): string => (text.length > max ? `${text.slice(0, max - 3).trimEnd()}...` : text)
const listOf = (items: readonly string[]): string => (items.length <= 1 ? items.join('') : `${items.slice(0, -1).join(', ')} and ${items.at(-1)}`)
const ROW_N = /^(?:3|4|7|8|9)\.\d{1,3}$/

/** A question as another guard handed it, or undefined for anything else. */
export const besideOf = (v: unknown): Beside | undefined => {
  if (!isFields(v) || typeof v.source !== 'string' || v.source.startsWith(`${MORNING_SOURCE}:`) || !/^[a-z][a-z-]*:[A-Za-z0-9_-]{1,80}$/.test(v.source)) return undefined
  const q = v.question as MorningQuestion
  if (!isFields(q) || !Array.isArray(q.options) || !sameQuestion(q, q) || typeof q.multiSelect !== 'boolean') return undefined
  const rows: unknown = v.rows
  if (rows !== undefined && !(Array.isArray(rows) && rows.every(r => isFields(r) && typeof r.key === 'string' && /^[A-Za-z0-9_-]{1,80}$/.test(r.key) && typeof r.label === 'string' && typeof r.description === 'string'))) return undefined
  return { source: v.source, question: q, ...(rows !== undefined ? { rows: (rows as { key: string; label: string; description: string }[]).map(r => ({ key: r.key, label: r.label, description: r.description })) } : {}) }
}

const reasonFault = (r: Record<string, unknown>, n: string, said: readonly string[]): string | undefined => {
  if (!isNeedsKind(r.needs)) return `row ${n} gives "needs" as ${JSON.stringify(r.needs)}, which is no reason to ask Dan (the reasons are ${Object.keys(NEEDS).join(', ')}): leave "needs" out and the row is settled on your recommendation`
  const says = String(r.says ?? '')
  const untrue = untrueReason(r.needs, { question: says, labels: r.recommend === true ? [RECOMMENDED] : [], whole: [says, r.control, r.yes, r.no].filter(x => typeof x === 'string').join('\n'), quote: r.quote, said })
  return untrue === undefined ? undefined : `row ${n}: "${r.needs}" is not true of it. ${untrue} Leave "needs" out and the row is settled on your recommendation`
}

/**
 * The rows a call to the tool names, or what is wrong with them: every row the morning offered is
 * there once, as a row to tick, as one asked alone, or as one settled without Dan because nothing
 * about it needs him.
 */
export const rowsOf = (input: Record<string, unknown>, offered: Offered, his: HisWords = { said: [], interview: false }): { rows: TickRow[]; alone: string[]; settled: SettledRow[] } | { problem: string } => {
  const faults: string[] = []
  const given: unknown[] = Array.isArray(input.rows) ? input.rows : []
  const alone = Array.isArray(input.alone) && input.alone.every(a => typeof a === 'string') ? (input.alone as string[]) : input.alone === undefined ? [] : null
  if (!Array.isArray(input.rows)) faults.push('"rows" must be a list of rows')
  if (alone === null) faults.push('"alone" must be a list of row numbers')
  const rows: TickRow[] = []
  const settled: SettledRow[] = []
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
    // A row that is no row this morning offered is refused above.
    const noted = n.startsWith('3.')
    if (r.needs === undefined && !(noted && his.interview)) {
      const choices = offered.required.get(n) ?? []
      const answer = r.answer ?? (r.recommend === true ? r.yes : r.no)
      if (noted && offered.required.has(n) && !(oneLine(answer, ANSWER_MAX) && (!choices.length || choices.includes(answer))))
        faults.push(`row ${n}, a question noted overnight that you settle, needs "answer": ${choices.length ? `one of its noted choices, word for word (${choices.join(' / ')})` : 'what you settled on, in one plain line'}`)
      settled.push({ n, says: String(r.says ?? '').trim(), does: r.recommend === true, ...(noted ? { answer: String(answer ?? '').trim() } : {}) })
      continue
    }
    const reason = r.needs === undefined ? undefined : reasonFault(r, n, his.said)
    if (reason !== undefined) faults.push(reason)
    if (noted && offered.required.has(n)) {
      // A tick records one of the two choices the note itself gave, and a question noted with none
      // has no words of its own to record.
      const choices = offered.required.get(n) ?? []
      const fits = typeof r.yes === 'string' && typeof r.no === 'string' && r.yes !== r.no && choices.includes(r.yes) && choices.includes(r.no)
      if (choices.length !== 2) faults.push(`row ${n} was noted with ${choices.length || 'no'} choices, so it is no row to tick: name it in "alone" and ask it in its own picker`)
      else if (!fits) faults.push(`row ${n}, a question noted overnight, needs "yes" and "no": the choice a tick records and the one no tick records, word for word from its two (${choices.join(' / ')})`)
    }
    rows.push({
      n,
      kind: r.kind as RowKind,
      says: String(r.says ?? '').trim(),
      recommend: r.recommend === true,
      ...(merge ? { pr: r.pr as number, control: String(r.control ?? '').trim(), workCount: r.workCount === true } : {}),
      ...(n.startsWith('3.') ? { yes: String(r.yes ?? ''), no: String(r.no ?? '') } : {}),
    })
  }
  for (const a of alone ?? []) {
    const choices = offered.required.get(a)
    if (!a.startsWith('3.') || !offered.required.has(a) || seen.has(a)) faults.push(`"alone" names ${a}, which is no question noted overnight still to ask`)
    else if (choices?.length === 2) faults.push(`row ${a} has two choices, so it is a row to tick, not one asked alone`)
  }
  const missing = [...offered.required.keys()].filter(n => !seen.has(n) && !(alone ?? []).includes(n))
  if (missing.length) faults.push(`every row this morning offered is asked or settled: ${listOf(missing)} ${missing.length === 1 ? 'is' : 'are'} missing`)
  return faults.length ? { problem: `The morning picker was not built: ${[...new Set(faults)].join('; ')}.` } : { rows, alone: alone ?? [], settled }
}

const settledRow = (s: SettledRow): string => `${s.n} (${s.says})${s.answer === undefined ? '' : `: ${s.answer}`}`

/** What the session is told of the rows settled without Dan: which to do, which to leave, and that he is told. */
export const settledSaid = (settled: readonly SettledRow[]): string => {
  if (!settled.length) return ''
  const does = settled.filter(s => s.does)
  const left = settled.filter(s => !s.does)
  return [
    `${settled.length === 1 ? 'One row is' : `${settled.length} rows are`} settled on your own recommendation, since nothing about ${settled.length === 1 ? 'it' : 'them'} needs Dan.`,
    does.length ? `Do now, checking first that each is still needed: ${does.map(settledRow).join('; ')}.` : '',
    left.length ? `Leave as they are: ${left.map(settledRow).join('; ')}.` : '',
    'Tell him each under "Decided for you" in your reply, with what was not chosen and how to reverse it. If doing one turns out to delete something for good, reach other people or cost money, stop and ask him about that one.',
  ]
    .filter(Boolean)
    .join(' ')
}

const NONE: Record<RowKind, (n: number) => string> = {
  merge: n => `None: hold ${n === 1 ? 'it' : 'each one'}`,
  do: n => `None: run ${n === 1 ? 'nothing' : 'none of these'}`,
  look: n => `None: leave ${n === 1 ? 'it' : 'each'} as reported`,
}
const ASKS: Record<RowKind, string> = {
  merge: 'Tick each pull request to merge once its checks are green. One left unticked is held for you to read.',
  do: 'Tick each held action to run now. One left unticked is not run.',
  look: 'Tick each to have looked into now. One left unticked stays as the report says it.',
}
const HEADER: Record<RowKind, string> = { merge: 'Merge', do: 'Held', look: 'Look' }
const NONE_DOES: Record<RowKind, string> = { merge: 'Nothing is merged.', do: 'Nothing is run.', look: 'Nothing more is done.' }

/** A row's answer in a question of ticks, without the mark of a recommendation. */
export const tickLabel = (r: TickRow): string => (r.kind === 'merge' ? `${r.n} Merge #${r.pr}` : `${r.n} ${clip(r.says, LABEL_SAYS)}`)
// A question noted overnight shows its two noted choices word for word: one of them is what his tick or its absence records.
const recordsOf = (r: TickRow): string => (r.yes !== undefined && r.no !== undefined ? ` Ticked records "${r.yes}", unticked "${r.no}".` : '')
const tickDoes = (r: TickRow): string => `${r.kind === 'merge' ? `Changes ${r.control?.replace(/[.\s]+$/, '')}.${r.workCount ? ' Also needs the work MacBook count.' : ''}` : clip(r.says, 110)}${recordsOf(r)}`

/** One question of ticks: up to three rows of one kind, the recommended ones first, and the answer that ticks none. */
export const tickQuestion = (kind: RowKind, rows: readonly TickRow[], part: number, parts: number): MorningQuestion => {
  const first = [...rows.filter(r => r.recommend), ...rows.filter(r => !r.recommend)]
  const any = rows.some(r => r.recommend)
  const none = { label: `${NONE[kind](rows.length)}${any ? '' : RECOMMENDED}`, description: NONE_DOES[kind] }
  const ticks = first.map(r => ({ label: `${tickLabel(r)}${r.recommend ? RECOMMENDED : ''}`, description: tickDoes(r) }))
  const says = any ? `tick ${listOf(first.filter(r => r.recommend).map(r => r.n))}` : 'tick None'
  // The dialog refuses a call whose question texts repeat, and answers are read back by that text,
  // so each part of a split kind names its part and its own rows.
  const which = parts > 1 ? `${HEADER[kind]}, part ${part} of ${parts}: ${listOf(rows.map(r => r.n))}.\n\n` : ''
  return {
    question: `${which}${ASKS[kind]}\n\nRecommended: ${says}.`,
    header: parts > 1 ? `${HEADER[kind]} ${part}/${parts}` : HEADER[kind],
    multiSelect: rows.length > 1,
    options: any ? [...ticks, none] : [none, ...ticks],
  }
}

const chunks = <T>(items: readonly T[], size: number): T[][] => Array.from({ length: Math.ceil(items.length / size) }, (_, i) => items.slice(i * size, (i + 1) * size))

/** The morning picker for these rows: the other guard's question first, then each kind's rows three to a question, and every row past four questions on the page. */
export const morningCall = (id: string, rows: readonly TickRow[], beside?: Beside): KeptMorning | undefined => {
  const source = `${MORNING_SOURCE}:${id}`
  const free = MORNING_QUESTIONS - (beside ? 1 : 0)
  const groups = KINDS.flatMap(kind => {
    const of = rows.filter(r => r.kind === kind)
    const split = chunks(of, TICK_ROWS)
    return split.map((c, i) => ({ kind, rows: c, part: i + 1, parts: split.length }))
  })
  const shown = groups.slice(0, free)
  const page = groups.slice(free).flatMap(g => g.rows.map(r => r.n))
  if (!shown.length && !beside) return undefined
  // A kind split between the dialog and the page is numbered by the questions it has in the dialog.
  const inDialog = (kind: RowKind) => shown.filter(g => g.kind === kind).length
  return {
    id,
    questions: [...(beside ? [beside.question] : []), ...shown.map(g => tickQuestion(g.kind, g.rows, g.part, inDialog(g.kind)))],
    metadata: { source, parts: [...(beside ? [beside.source] : []), ...shown.map(() => source)] },
    rows: [...rows],
    asked: [...(beside ? [[]] : []), ...shown.map(g => g.rows.map(r => r.n))],
    page,
    ...(beside?.rows ? { besideRows: beside.rows } : {}),
  }
}

/** The read back of the page: what Dan ticked there, for him to record or change, beside the other guard's read back where it has one. */
export const readBackCall = (id: string, kept: KeptMorning, ticked: readonly string[], beside?: Beside): KeptMorning => {
  const source = `${MORNING_SOURCE}:${id}`
  // In the order the page showed them, which is the order he read them in.
  const on = kept.page.flatMap(n => kept.rows.filter(r => r.n === n))
  const yes = on.filter(r => ticked.includes(r.n))
  const no = on.filter(r => !ticked.includes(r.n))
  const lines = !yes.length
    ? [`From the page: you ticked none of its ${on.length} ${on.length === 1 ? 'row' : 'rows'}, so nothing on it is done.`]
    : [
        `From the page, you ticked ${yes.length} of its ${on.length} ${on.length === 1 ? 'row' : 'rows'}:`,
        ...(yes.length <= READ_BACK_ROWS ? yes.map(r => clip(`${r.n} ${r.kind === 'merge' ? `Merge #${r.pr}` : r.says}`, 72)) : [listOf(yes.map(r => r.n))]),
        ...(no.length ? [`Left unticked: ${listOf(no.map(r => r.n))}.`] : []),
      ]
  const question: MorningQuestion = {
    question: lines.join('\n'),
    header: 'Page',
    multiSelect: false,
    options: [
      { label: RECORD_TICKS, description: 'What you ticked is done now, and the rest is left.' },
      { label: CHANGE_TICKS, description: 'Nothing is recorded. Tick again on the page.' },
    ],
  }
  const own = on.length > 0
  return {
    id,
    questions: [...(beside ? [beside.question] : []), ...(own ? [question] : [])],
    metadata: { source, parts: [...(beside ? [beside.source] : []), ...(own ? [source] : [])] },
    rows: on,
    asked: [...(beside ? [[]] : []), ...(own ? [on.map(r => r.n)] : [])],
    page: [],
    readback: yes.map(r => r.n),
  }
}

/** What Dan's answers tick: the rows ticked, the rows left, and each question of rows that is still to ask, with why. */
export type Ticked = { ticked: string[]; left: string[]; open: { rows: string[]; why: 'unanswered' | 'typed' | 'mixed' | 'change'; words?: string }[] }

export const tickedIn = (kept: KeptMorning, answers: unknown): Ticked => {
  const out: Ticked = { ticked: [], left: [], open: [] }
  kept.questions.forEach((q, i) => {
    const rows = kept.asked[i] ?? []
    if (kept.metadata.parts[i] !== kept.metadata.source || !rows.length) return
    const t = ticksIn(q, answers)
    if (t.state === 'unanswered') return void out.open.push({ rows, why: 'unanswered' })
    if (t.state === 'typed') return void out.open.push({ rows, why: 'typed', words: t.words })
    const plain = t.labels.map(l => (l.endsWith(RECOMMENDED) ? l.slice(0, -RECOMMENDED.length) : l))
    if (kept.readback !== undefined) {
      if (plain[0] !== RECORD_TICKS) return void out.open.push({ rows, why: 'change' })
      out.ticked.push(...rows.filter(n => kept.readback?.includes(n)))
      out.left.push(...rows.filter(n => !kept.readback?.includes(n)))
      return
    }
    const of = kept.rows.filter(r => rows.includes(r.n))
    const none = plain.some(l => l.startsWith('None: '))
    if (none && plain.length > 1) return void out.open.push({ rows, why: 'mixed' })
    const yes = none ? [] : of.filter(r => plain.includes(tickLabel(r))).map(r => r.n)
    out.ticked.push(...yes)
    out.left.push(...rows.filter(n => !yes.includes(n)))
  })
  return out
}

const PASTED = /Morning ticks ([A-Za-z0-9_-]{1,80}): ([^|\n]*)\|\s*other: ([^\n]*)/

/** The line the page copies, for the ticks Dan made there: this morning's rows, and the other guard's rows by their keys. */
export const pastedLine = (id: string, rows: readonly string[], other: readonly string[]): string => `Morning ticks ${id}: ${rows.join(', ') || 'none'} | other: ${other.join(', ') || 'none'}`

/** What a pasted line says was ticked, or undefined where it holds no such line. */
export const pastedTicks = (text: string): { id: string; rows: string[]; other: string[] } | undefined => {
  const m = PASTED.exec(text)
  if (!m) return undefined
  const list = (s: string) => (s.trim() === 'none' ? [] : s.split(',').map(x => x.trim()).filter(Boolean))
  return { id: m[1] as string, rows: list(m[2] as string), other: list(m[3] as string) }
}

const esc = (s: string): string => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;')

/**
 * The page of rows past the picker: each a tick box, nothing ticked, the recommended ones marked.
 * Ticking records nothing: the page copies one line naming the ticks, which Dan pastes to the
 * session, and the picker that reads it back is what records them.
 */
export const pageOf = (kept: KeptMorning): string => {
  const own = kept.rows.filter(r => kept.page.includes(r.n))
  const group = (title: string, hint: string, items: { key: string; set: 'rows' | 'other'; label: string; does: string; recommended: boolean }[]) =>
    items.length
      ? `<section><h2>${esc(title)}</h2><p class="hint">${esc(hint)}</p>${items
          .map(
            i =>
              `<label class="row"><input type="checkbox" data-set="${i.set}" value="${esc(i.key)}"><span class="box" aria-hidden="true"></span><span class="text"><span class="name">${esc(i.label)}${i.recommended ? '<span class="rec">Recommended</span>' : ''}</span>${i.does ? `<span class="does">${esc(i.does)}</span>` : ''}</span></label>`,
          )
          .join('')}</section>`
      : ''
  // The page has room a picker's answer lacks, so a row is said whole and once.
  const of = (kind: RowKind) =>
    own
      .filter(r => r.kind === kind)
      .map(r => ({ key: r.n, set: 'rows' as const, label: r.kind === 'merge' ? tickLabel(r) : `${r.n} ${r.says}`, does: r.kind === 'merge' ? tickDoes(r) : recordsOf(r).trim(), recommended: r.recommend }))
  const body = [
    group('Pull requests to merge', 'Tick each to merge once its checks are green. One left unticked is held for you to read.', of('merge')),
    group('Held actions', 'Tick each to run now. One left unticked is not run.', of('do')),
    group('From the night\'s report', 'Tick each to have looked into now. One left unticked stays as the report says it.', of('look')),
    group('Bigger versions to build next', 'Only if you chose to pick these yourself in the picker. Tick each bigger version to build. One left unticked is kept as built.', (kept.besideRows ?? []).map(r => ({ key: r.key, set: 'other' as const, label: r.label, does: r.description, recommended: false }))),
  ].join('')
  return `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Morning ticks</title>
<style>
:root{color-scheme:light dark;--bg:#f6f5f1;--card:#ffffff;--ink:#1c1b18;--soft:#5d5a52;--line:#d9d6cc;--accent:#1f5fbf;--on-accent:#ffffff;--rec-bg:#e6efe3;--rec-ink:#22532b}
@media (prefers-color-scheme:dark){:root{--bg:#161614;--card:#201f1c;--ink:#ecebe6;--soft:#a9a69c;--line:#3a3833;--accent:#8ab4ff;--on-accent:#10203b;--rec-bg:#22342a;--rec-ink:#a8d8b0}}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--ink);font:16px/1.5 ui-sans-serif,system-ui,-apple-system,"Segoe UI",sans-serif}
main{max-width:720px;margin:0 auto;padding:40px 24px 140px}
h1{font-size:28px;line-height:1.2;margin:0 0 8px;letter-spacing:-0.01em}
.lead{color:var(--soft);margin:0 0 32px;max-width:60ch}
h2{font-size:17px;margin:32px 0 4px}
.hint{color:var(--soft);font-size:14px;margin:0 0 12px}
.row{display:flex;gap:14px;align-items:flex-start;background:var(--card);border:1px solid var(--line);border-radius:10px;padding:14px 16px;margin:0 0 8px;cursor:pointer}
.row:hover{border-color:var(--accent)}
.row input{position:absolute;opacity:0;width:22px;height:22px;margin:0}
.box{flex:none;width:22px;height:22px;margin-top:1px;border:2px solid var(--soft);border-radius:6px;background:var(--card);display:grid;place-items:center}
.row input:checked+.box{background:var(--accent);border-color:var(--accent)}
.row input:checked+.box::after{content:"";width:10px;height:6px;border-left:2.5px solid var(--on-accent);border-bottom:2.5px solid var(--on-accent);transform:translateY(-1px) rotate(-45deg)}
.row input:focus-visible+.box{outline:3px solid var(--accent);outline-offset:2px}
.text{display:flex;flex-direction:column;gap:2px;min-width:0}
.name{font-weight:600;overflow-wrap:anywhere}
.does{color:var(--soft);font-size:14px;overflow-wrap:anywhere}
.rec{display:inline-block;margin-left:8px;padding:1px 8px;border-radius:999px;background:var(--rec-bg);color:var(--rec-ink);font-size:12px;font-weight:600;vertical-align:1px}
footer{position:fixed;left:0;right:0;bottom:0;background:var(--card);border-top:1px solid var(--line)}
.bar{max-width:720px;margin:0 auto;padding:14px 24px;display:flex;gap:16px;align-items:center;flex-wrap:wrap}
button{font:inherit;font-weight:600;color:var(--on-accent);background:var(--accent);border:0;border-radius:8px;padding:10px 18px;cursor:pointer}
button:focus-visible{outline:3px solid var(--ink);outline-offset:2px}
#count{color:var(--soft);font-size:14px}
#done{flex-basis:100%;margin:0;font-size:14px}
#line{flex-basis:100%;font:13px/1.4 ui-monospace,SFMono-Regular,Menlo,monospace;color:var(--ink);background:var(--bg);border:1px solid var(--line);border-radius:6px;padding:8px 10px;overflow-wrap:anywhere;user-select:all}
[hidden]{display:none}
</style></head>
<body><main>
<h1>Morning ticks</h1>
<p class="lead">These rows did not fit in the picker. Tick what you want done, copy your selection, and paste it into the session. Nothing happens until you confirm the read back there.</p>
${body}
</main>
<footer><div class="bar"><button id="copy" type="button">Copy selection</button><span id="count" aria-live="polite">Nothing ticked</span><p id="done" role="status" hidden></p><div id="line" hidden></div></div></footer>
<script>
const id=${JSON.stringify(kept.id)};
const boxes=[...document.querySelectorAll('input[type=checkbox]')];
const of=set=>boxes.filter(b=>b.dataset.set===set&&b.checked).map(b=>b.value);
const line=()=>'Morning ticks '+id+': '+(of('rows').join(', ')||'none')+' | other: '+(of('other').join(', ')||'none');
const count=document.getElementById('count'),done=document.getElementById('done'),shown=document.getElementById('line');
const said=()=>{const n=boxes.filter(b=>b.checked).length;count.textContent=n?n+' ticked':'Nothing ticked';done.hidden=true;shown.hidden=true};
boxes.forEach(b=>b.addEventListener('change',said));
said();
document.getElementById('copy').addEventListener('click',async()=>{
  const text=line();shown.textContent=text;shown.hidden=false;done.hidden=false;
  try{await navigator.clipboard.writeText(text);done.textContent='Copied. Paste it into the session.'}
  catch(e){done.textContent='The selection could not be copied for you. Select the line below, copy it, and paste it into the session.'}
});
</script></body></html>
`
}
