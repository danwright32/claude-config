// A question the guard asks Dan, built from its parts by one constructor (asked), and the two texts
// made from those parts: what the dialog shows (dialogText) and what a record keeps (recordText).
// No other code makes text from the parts, so a question cannot be worded one way for Dan and
// recorded another.
//
// The dialog text is laid out by mod-kit's hooks/questionlayout.ts: what Dan typed and the reply
// to it, where there is any; the sentence that asks; each fact; then the recommendation. Each is a
// line the surface wraps for itself, and a fact stored as "Label: value" is drawn as that line. A
// fact made by rowsFact is drawn a row an entry, with no blank line between two of its rows.
//
// A caller can rely on: asked never throwing, and handing back either the question or a fault that
// says why it cannot be worded; a question it hands back passing the dialog's own limit (askFault)
// with every row of its text in view in a window WINDOW_ROWS tall, the row a recommendation takes
// kept free until one is given; text Dan or the store supplied (what it is about, the facts, his
// typed words) being cut with a mark or said as words that could not be shown, never refusing the
// question; the dialog text holding a blank line between its parts only while its first row stays
// in view in that window, so the blank lines never cut a fact or refuse a question (#4501); and
// the record text holding no typed words, no reply, no reason for a recommendation and no blank
// line.

import { isCount, isTime, isWords as words } from './kept-values.ts'
import { isFields } from './offer-format-4.ts'
import { ROWS_ABOVE_QUESTION, WINDOW_ROWS, pickerRows, type Picker } from './offer.ts'
import { MAX_QUESTION, QUESTION_COLUMNS, askFault, columnsIn, rowsAt, shownFault } from './mod-kit/shown.ts'
import { RECOMMENDED_MARK, partsText, recommendLine, recommendedFirst, shownLabel } from './mod-kit/questionlayout.ts'

/**
 * The most rows each part of the dialog text takes: the sentence that asks, the line of what a
 * question is about where that is a fact, what Dan typed, the reply, the question inside the
 * sentence, and the recommendation. The facts take the rows the window leaves.
 */
export const ASKED_ROWS = { sentence: 2, about: 2, typed: 1, reply: 1, question: 1, recommendation: 1 } as const
// The most rows of a reply and of a recommendation a stored question may hold. The dialog draws
// each in its ASKED_ROWS, cut with a mark, and the tool that takes them refuses what would be cut.
const KEPT_ROWS = { reply: 2, recommendation: 3 } as const
/** Where text was cut to its rows. */
export const CUT_MARK = ' (cut)'
export { RECOMMENDED_MARK }
/** What stands in a line for text the dialog would not show as written. */
export const NOT_SHOWN = 'words that could not be shown'

const ANSWERS_MIN = 2
const ANSWERS_MAX = 4
const FACTS_MAX = 8
/** How many typed entries a question holds, the newest last. */
export const TYPED_MAX = 3
// The dialog's chip over the question.
const HEADER_MAX = 12
const CHOSE = /^[a-z][a-z-]{0,30}$/
// Text from the parts quoted in a fault, and the fault itself.
const QUOTE_MAX = 60
const FAULT_MAX = 300

/**
 * What a question is about, the line it opens with. `picked`: the sentence Dan read when he picked,
 * the label he picked and the day. `happened`: what happened and the day, where he decided nothing
 * yet. `unkept`: the job's subject and the day, where the sentence he picked under is no longer
 * kept, said in the guard's words and marked as not his.
 */
export type About =
  | { kind: 'picked'; sentence: string; label: string; day: string }
  | { kind: 'happened'; what: string; day: string }
  | { kind: 'unkept'; subject: string; day: string }

/** One answer: the choice it records (`chose`), its label, what it does (in the question), and what the session is told once Dan chose it (`tells`, which completes "Dan chose <label>: "). */
export type Answer = { chose: string; label: string; does: string; tells: string }
/** The answer the session recommends, its one line of why, and when and in which session it was given. */
export type Recommend = { chose: string; why: string; at: string; session: string }
/** Words Dan typed in place of choosing, when (`at`, and his `day`), the wording number he typed at, and the session's reply to them. `words` is absent where they could not be kept. */
export type Typed = { at: string; day: string; words?: string; wording?: number; reply?: { at: string; text: string } }
/** When the question was last asked, at which wording, in which session. */
export type LastAsked = { at: string; wording: number; session: string }
/** The two steps of a result the guard could not judge. */
export type Step = 'judge' | 'decide'

/** What a caller hands the constructor. */
export type Parts = {
  header: string
  about: About
  facts: string[]
  question: string
  answers: Answer[]
  step?: Step
  /** Drawn with no blank line between its parts: for a question whose rows, with them, would put the dialog's chip above the window's edge. */
  closed?: true
  recommend?: Recommend
  typed?: Typed[]
  wording?: number
  lastAsked?: LastAsked
}

/** A question as the constructor hands it back and the store keeps it: the parts, read and copied, with its wording number. */
export type Asked = Omit<Parts, 'typed' | 'wording'> & { typed: Typed[]; wording: number }

const STEPS: readonly Step[] = ['judge', 'decide']
const DAY = /^\d{4}-\d\d-\d\d$/
const isDay = (v: unknown): v is string => typeof v === 'string' && DAY.test(v) && !Number.isNaN(Date.parse(`${v}T00:00:00Z`))
const quote = (s: string): string => {
  const c = Array.from(s)
  return JSON.stringify(c.length > QUOTE_MAX ? `${c.slice(0, QUOTE_MAX).join('')}...` : s)
}
const cutFault = (s: string): string => (s.length > FAULT_MAX ? `${s.slice(0, FAULT_MAX - 3)}...` : s)
const rowsSaid = (n: number): string => `${n} ${n === 1 ? 'row' : 'rows'}`
// A line break in text a line shows becomes a space, so one part is one line.
const flat = (s: string): string => s.replace(/\s*\n\s*/g, ' ').trim()

// A line as the dialog draws it: a run of white space is one space, so no stored text sets words
// in columns.
const spaced = (s: string): string => s.replace(/\s+/g, ' ').trim()

// What stands between two rows of a fact drawn a row each: a line separator, which no other text
// of a question keeps, then a line break, so a reader that knows no such fact takes the fact for
// one line.
const LINE_SEPARATOR = ' '
const ROW_BREAK = `${LINE_SEPARATOR}\n`
/** One fact the dialog draws a row per entry, in the order given, with no blank line between two of them. */
export const rowsFact = (rows: readonly string[]): string => rows.map(r => flat(r.replaceAll(LINE_SEPARATOR, ' '))).join(ROW_BREAK)

/**
 * `prefix`, `text` and `suffix` as one line of at most `rows` rows, the text cut with CUT_MARK
 * where the whole is longer, at a space where one is near the cut.
 */
const cutTo = (prefix: string, text: string, suffix: string, rows: number): string => {
  // A character takes a column or more, so text of more characters than the rows have columns
  // cannot fit them, and only that many are measured however long the text is.
  const most = Math.max(1, rows) * QUESTION_COLUMNS
  const said = spaced(text)
  const whole = spaced(`${prefix}${said}${suffix}`)
  if (said.length <= 2 * most && rowsAt(whole) <= rows) return whole
  const chars = Array.from(said.slice(0, 2 * most + 2)).slice(0, most + 1)
  const at = (k: number) => spaced(`${prefix}${chars.slice(0, k).join('').trimEnd()}${CUT_MARK}${suffix}`)
  let lo = 0
  let hi = chars.length
  while (lo < hi) {
    const mid = Math.ceil((lo + hi) / 2)
    if (rowsAt(at(mid)) <= rows) lo = mid
    else hi = mid - 1
  }
  const space = chars.slice(0, lo).lastIndexOf(' ')
  return space > lo - 16 && space > 0 ? at(space) : at(lo)
}

// Whether the dialog shows a line as written, judged in overlapping pieces, so a line a record keeps
// whole is judged by what it holds and never by its length.
const PIECE = 600
const OVERLAP = 40
const showable = (line: string): boolean => {
  const c = Array.from(line)
  for (let i = 0; i === 0 || i + OVERLAP < c.length; i += PIECE - OVERLAP) if (shownFault(c.slice(i, i + PIECE).join('')) !== undefined) return false
  return true
}

// A line of text Dan or the store supplied: as it is where the dialog shows it as written, said as
// words that could not be shown where it does not.
const shownOr = (line: string, instead: string): string => (showable(line) ? line : instead)

// ---- Reading the parts ----

type Fault = { fault: string; unquoted: string }
const fault = (s: string, unquoted: string = s): Fault => ({ fault: cutFault(s), unquoted: cutFault(unquoted) })

// A text the session words: one line, shown as written, with no question mark.
const sessionText = (what: string, v: unknown, mayAsk = false): string | Fault => {
  if (!words(v)) return fault(`its ${what} is not words`)
  if (v.includes('\n')) return fault(`its ${what} is more than one line`)
  if (!mayAsk && v.includes('?')) return fault(`its ${what} holds a question mark, and a question asks one question, in its question line`)
  const why = shownFault(v)
  if (why !== undefined) return fault(`its ${what} would not reach Dan as written: ${why}`, `its ${what} would not reach Dan as written`)
  return v
}

const aboutIn = (v: unknown): About | Fault => {
  if (!isFields(v)) return fault('it has no about line, which says what the question is about and the day')
  if (!isDay(v.day)) return fault('its about line names no day as YYYY-MM-DD')
  if (v.kind === 'picked') {
    if (!words(v.sentence) || !words(v.label)) return fault('its about line for a pick holds no sentence or no label')
    return { kind: 'picked', sentence: v.sentence, label: v.label, day: v.day }
  }
  if (v.kind === 'happened') return words(v.what) ? { kind: 'happened', what: v.what, day: v.day } : fault('its about line says nothing of what happened')
  if (v.kind === 'unkept') return words(v.subject) ? { kind: 'unkept', subject: v.subject, day: v.day } : fault('its about line names no job')
  return fault('its about line is of no kind an about line has')
}

const answersIn = (v: unknown): Answer[] | Fault => {
  if (!Array.isArray(v) || v.length < ANSWERS_MIN || v.length > ANSWERS_MAX) return fault('it does not offer two to four answers')
  const out: Answer[] = []
  for (const [i, p] of v.entries()) {
    const n = `answer ${i + 1}`
    if (!isFields(p)) return fault(`its ${n} is no answer`)
    if (typeof p.chose !== 'string' || !CHOSE.test(p.chose)) return fault(`its ${n} records a chose that is not a short name in lower case`)
    const label = sessionText(`${n}'s label`, p.label)
    if (typeof label !== 'string') return label
    if (label.includes(RECOMMENDED_MARK.trim())) return fault(`its ${n}'s label holds "Recommended", which only the recommended answer is given, by the guard`)
    if (!words(p.does)) return fault(`its ${n} does not say what it does`)
    const does = sessionText(`${n}'s line of what it does`, p.does)
    if (typeof does !== 'string') return does
    if (!words(p.tells)) return fault(`its ${n} does not say what the session is told once Dan chose it (tells)`)
    const { chose } = p
    if (out.some(q => q.chose === chose || q.label === label)) return fault('two of its answers read alike')
    const line = `${label}: ${does}`
    if (rowsAt(line) > 1) return fault(`its ${n}'s line ${quote(line)} takes ${rowsAt(line)} rows, and an answer's line is one row`, `its ${n}'s line takes ${rowsAt(line)} rows, and an answer's line is one row`)
    out.push({ chose, label, does, tells: p.tells })
  }
  return out
}

const recommendIn = (v: unknown, answers: readonly Answer[]): Recommend | Fault => {
  if (!isFields(v)) return fault('its recommendation is no recommendation')
  const picked = answers.find(a => a.chose === v.chose)
  if (picked === undefined) return fault('it recommends none of its answers')
  const why = sessionText('reason for its recommendation', v.why)
  if (typeof why !== 'string') return why
  const line = recommendLine(picked.label, why)
  if (rowsAt(line) > KEPT_ROWS.recommendation) return fault(`its recommendation takes ${rowsAt(line)} rows, and one is kept up to ${rowsSaid(KEPT_ROWS.recommendation)}`)
  if (!isTime(v.at) || !words(v.session)) return fault('its recommendation does not say when or in which session it was given')
  return { chose: picked.chose, why, at: v.at, session: v.session }
}

const typedIn = (v: unknown): Typed[] | Fault => {
  if (v === undefined) return []
  if (!Array.isArray(v) || v.length > TYPED_MAX) return fault(`its typed entries are no list of at most ${TYPED_MAX}`)
  const out: Typed[] = []
  for (const t of v) {
    if (!isFields(t) || !isTime(t.at) || !isDay(t.day)) return fault('one of its typed entries does not say when it was typed')
    if (t.words !== undefined && typeof t.words !== 'string') return fault('one of its typed entries holds words that are not text')
    if (t.wording !== undefined && !isCount(t.wording)) return fault('one of its typed entries names no wording number')
    const entry: Typed = { at: t.at, day: t.day, ...(t.words !== undefined ? { words: t.words } : {}), ...(t.wording !== undefined ? { wording: t.wording } : {}) }
    if (t.reply !== undefined) {
      const r = isFields(t.reply) ? t.reply : {}
      const text = sessionText('reply to what Dan typed', r.text)
      if (typeof text !== 'string') return text
      if (rowsAt(replyLine(text)) > KEPT_ROWS.reply) return fault(`its reply to what Dan typed takes ${rowsAt(replyLine(text))} rows, and one is kept up to ${rowsSaid(KEPT_ROWS.reply)}`)
      if (!isTime(r.at)) return fault('its reply to what Dan typed does not say when it was given')
      entry.reply = { at: r.at, text }
    }
    out.push(entry)
  }
  return out
}

const lastAskedIn = (v: unknown): LastAsked | Fault =>
  isFields(v) && isTime(v.at) && isCount(v.wording) && words(v.session) ? { at: v.at, wording: v.wording, session: v.session } : fault('its record of when it was last asked does not read')

/** The parts read and copied, field by field, or why they are not a question. */
const partsIn = (p: unknown): Asked | Fault => {
  if (!isFields(p)) return fault('it is handed no parts of a question, which come as fields')
  const header = sessionText('header', p.header)
  if (typeof header !== 'string') return header
  if (Array.from(header).length > HEADER_MAX)
    return fault(`its header ${quote(header)} is longer than the ${HEADER_MAX} characters the dialog's chip holds`, `its header, of ${Array.from(header).length} characters, is longer than the ${HEADER_MAX} characters the dialog's chip holds`)
  const about = aboutIn(p.about)
  if ('fault' in about) return about
  if (!Array.isArray(p.facts) || p.facts.length > FACTS_MAX || !p.facts.every(f => typeof f === 'string')) return fault(`its facts are no list of at most ${FACTS_MAX} lines of text`)
  // Where the opening names no day, the first fact is the line that does.
  if (about.kind === 'happened' && !String(p.facts[0] ?? '').includes(about.day)) return fault(`its first fact does not name the day (${about.day}) of what it is about`)
  const question = sessionText('question', p.question, true)
  if (typeof question !== 'string') return question
  if (question.indexOf('?') !== question.length - 1 || question.trim() !== question) return fault(`its question ${quote(question)} is not one question ending in its only question mark`, 'its question is not one question ending in its only question mark')
  if (rowsAt(question) > ASKED_ROWS.question) return fault(`its question takes ${rowsAt(question)} rows, and a question is one row`)
  const answers = answersIn(p.answers)
  if ('fault' in answers) return answers
  if (p.step !== undefined && !STEPS.includes(p.step as Step)) return fault('its step is neither judge nor decide')
  const typed = typedIn(p.typed)
  if ('fault' in typed) return typed
  if (p.wording !== undefined && !isCount(p.wording)) return fault('its wording number is no whole number from 0')
  const out: Asked = { header, about, facts: [...(p.facts as string[])], question, answers, typed, wording: p.wording ?? 0 }
  if (p.step !== undefined) out.step = p.step as Step
  if (p.closed !== undefined && p.closed !== true) return fault('its mark for being drawn with no blank line is not true')
  if (p.closed === true) out.closed = true
  if (p.recommend !== undefined) {
    const r = recommendIn(p.recommend, answers)
    if ('fault' in r) return r
    out.recommend = r
  }
  if (p.lastAsked !== undefined) {
    const l = lastAskedIn(p.lastAsked)
    if ('fault' in l) return l
    out.lastAsked = l
  }
  return out
}

// ---- The lines ----

const replyLine = (text: string) => `Reply: ${text}`

const lowerFirst = (s: string): string => `${s.slice(0, 1).toLowerCase()}${s.slice(1)}`

// What a question is about, where that stands as a fact of its own: whole (for a record) or cut to
// its rows (for the dialog). A question about something that happened says it in its sentence.
const aboutFact = (a: Exclude<About, { kind: 'happened' }>, rows?: number): string => {
  const [prefix, text] =
    a.kind === 'picked' ? [`You picked "${flat(a.label)}" on ${a.day} for: `, a.sentence] : [`In the guard's words, since the sentence you picked under is no longer kept (${a.day}): the bigger version for `, a.subject]
  return shownOr(rows === undefined ? `${prefix}${flat(text)}` : cutTo(prefix, flat(text), '', rows), `About ${a.day}: ${NOT_SHOWN}`)
}

// The sentence that asks: what happened and the question, or the question alone where what it is
// about is a fact. Whole (for a record) or cut to its rows (for the dialog), the question kept.
const sentenceOf = (a: Asked, rows?: number): string => {
  if (a.about.kind !== 'happened') return a.question
  const ask = `: ${lowerFirst(a.question)}`
  const what = flat(a.about.what)
  // What is said of the thing, from the last " is " on, is kept where the name before it is cut.
  const is = what.lastIndexOf(' is ')
  const [name, state] = is > 0 && what.length - is <= STATE_MAX ? [what.slice(0, is), what.slice(is)] : [what, '']
  return shownOr(rows === undefined ? `${what}${ask}` : cutTo('', name, `${state}${ask}`, rows), `Words that could not be shown${ask}`)
}
// The longest ending of what happened that a cut keeps whole.
const STATE_MAX = 48

const typedLine = (t: Typed, rows: number): string => {
  const head = `You typed on ${t.day}: `
  const text = t.words === undefined ? '' : flat(t.words)
  if (text === '') return `${head}${NOT_SHOWN}.`
  return shownOr(cutTo(`${head}"`, text, '"', rows), `${head}${NOT_SHOWN}.`)
}

/** The rows the guard's own reader of what Dan typed gives his words and the reply to them. */
export const READER_ROWS = { typed: 2, reply: 2 } as const

/**
 * What Dan typed and the reply he was given, a line each, cut to `rows` with CUT_MARK: the lines a
 * question opens with at its next asking, and the ones the guard's reader shows him.
 */
export const typedSaid = (t: Typed, rows: { typed: number; reply: number }): string[] => [
  typedLine(t, rows.typed),
  ...(t.reply === undefined ? [] : [cutTo(replyLine(''), t.reply.text, '', rows.reply)]),
]

// A fact as the dialog draws it whole, a line for each of its rows, and the rows that takes.
type FactLine = { lines: string[]; rows: number }
const factLine = (stored: string): FactLine => {
  const lines = stored.split(ROW_BREAK).map(row => (flat(row) === '' ? NOT_SHOWN : shownOr(spaced(flat(row)), NOT_SHOWN)))
  return { lines, rows: rowsIn(lines) }
}

// One fact in the rows it is given. A fact of one line is cut to them with CUT_MARK. A fact drawn
// a row each keeps its first rows: each cut to one row where there are no rows to spare, and where
// there are more of them than rows the last row says how many were cut.
const factIn = (f: FactLine, rows: number): string[] => {
  if (rows >= f.rows) return f.lines
  if (f.lines.length === 1) return f.lines.map(l => cutTo('', l, '', rows))
  if (f.lines.length > rows) {
    const kept = f.lines.slice(0, Math.max(0, rows - 1))
    const cut = f.lines.length - kept.length
    return [...kept.map(l => cutTo('', l, '', 1)), kept.length ? `(${cut} more cut)` : `(${cut} lines cut)`]
  }
  let spare = rows - f.lines.length
  return f.lines.map(l => {
    const more = Math.min(rowsAt(l) - 1, spare)
    spare -= more
    return cutTo('', l, '', 1 + more)
  })
}

/**
 * The facts in `left` rows, each as its lines: whole where they fit, and where they do not each
 * given a fair share of the rows and cut to it. Where there are more facts than rows, the first
 * take one row each and the last row says how many were left out.
 */
const factsIn = (facts: readonly FactLine[], left: number): string[][] => {
  if (left <= 0) return []
  if (facts.length > left) {
    const kept = facts.slice(0, left - 1)
    return [...kept.map(f => factIn(f, 1)), [`(${facts.length - kept.length} more facts cut)`]]
  }
  const need = facts.map(f => f.rows)
  const given = need.map(() => 0)
  let rest = left
  let open = need.map((_, i) => i)
  while (open.length && rest > 0) {
    const share = Math.floor(rest / open.length)
    if (share === 0) {
      for (const i of open.slice(0, rest)) given[i] = (given[i] ?? 0) + 1
      break
    }
    for (const i of open) {
      const more = Math.min((need[i] ?? 0) - (given[i] ?? 0), share)
      given[i] = (given[i] ?? 0) + more
      rest -= more
    }
    open = open.filter(i => (given[i] ?? 0) < (need[i] ?? 0))
  }
  return facts.map((f, i) => factIn(f, Math.max(1, given[i] ?? 1)))
}

type Laid = { text: string; rows: Rows; order: Answer[]; fits: boolean }
/**
 * The rows each part of a question's dialog text takes, blank lines apart: what he typed and the
 * reply (`lead`), the sentence, the facts as drawn and as they would be whole, and the
 * recommendation; then the rows of the whole text, and how many rows of the whole picker a window
 * WINDOW_ROWS tall hides once the recommendation's rows are counted, given or not.
 */
export type Rows = { lead: number; sentence: number; facts: number; factsWhole: number; recommendation: number; total: number; hidden: number }

// The most rows of facts a text that fits can hold: the window's own and the rows that may be above it.
const FACT_ROWS_MOST = WINDOW_ROWS + ROWS_ABOVE_QUESTION
// The line a recommendation not yet given will take, so the rows it needs are kept free.
const RESERVED = { label: 'x', why: 'x' }

const rowsIn = (lines: readonly string[]): number => lines.reduce((n, l) => n + rowsAt(l), 0)

// The lines of a question, each part's own, and each fact's.
type Lines = { lead: readonly string[]; sentence: string; facts: readonly (readonly string[])[]; recommendation: readonly string[] }
// The parts a blank line stands between.
type Way = (l: Lines) => readonly (readonly string[])[]
// No blank line anywhere.
const closedUp: Way = l => [[...l.lead, l.sentence, ...l.facts.flat(), ...l.recommendation]]
// Where blank lines stand, the most of them first: between every two parts, each fact a part of
// its own, then with the facts closed up. No way puts one between two rows of a fact.
const BLANK_WAYS: readonly Way[] = [l => [l.lead, [l.sentence], ...l.facts, l.recommendation], l => [l.lead, [l.sentence], l.facts.flat(), l.recommendation]]
const drawn = (way: Way, l: Lines): string => partsText(way(l).map(part => part.map(spaced)))

const laid = (a: Asked): Laid => {
  const newest = a.typed.at(-1)
  const lead = newest === undefined ? [] : typedSaid(newest, ASKED_ROWS)
  const sentence = sentenceOf(a, ASKED_ROWS.sentence)
  const opening = a.about.kind === 'happened' ? [] : [aboutFact(a.about, ASKED_ROWS.about)]
  const whole = a.facts.map(factLine)
  const order = recommendedFirst(a.answers, a.recommend?.chose)
  const recommended = a.recommend === undefined ? undefined : a.answers.find(x => x.chose === a.recommend?.chose)
  const before = recommended === undefined ? '' : spaced(recommendLine(recommended.label, ''))
  const recommend =
    recommended === undefined || a.recommend === undefined
      ? undefined
      : { label: recommended.label, why: cutTo(`${before} `, a.recommend.why, '', ASKED_ROWS.recommendation).slice(before.length).trimStart() }
  // The recommendation's line stands in every text that is measured, given or not.
  const kept = recommend ?? RESERVED
  const lines = (facts: readonly string[][], recommendation: readonly string[]): Lines => ({ lead, sentence, facts: [...opening.map(o => [o]), ...facts], recommendation })
  const measured = (facts: readonly string[][]): Lines => lines(facts, [recommendLine(kept.label, kept.why)])
  // One measuring of the whole picker: the rows a window hides, and whether every row of the text
  // is in it.
  const seen = (way: Way, facts: readonly string[][]): { hidden: number; fits: boolean } => {
    const text = drawn(way, measured(facts))
    const { hidden } = pickerRows(pickerFrom(a.header, text, order, a.recommend?.chose))
    return { hidden, fits: hidden <= ROWS_ABOVE_QUESTION && text.length <= MAX_QUESTION }
  }
  // A row of facts is given back until every row of the text is in the window, the text drawn
  // with no blank line, so a blank line never takes a row from a fact. The facts drawn take the
  // rows they are given, so no text holding more of them than FACT_ROWS_MOST fits, and the first
  // try is at that many however long a fact is.
  const factsWhole = whole.reduce((n, f) => n + f.rows, 0)
  let facts: string[][] = []
  let at = { hidden: 0, fits: false }
  for (let budget = Math.min(factsWhole, FACT_ROWS_MOST); ; budget--) {
    facts = factsIn(whole, budget)
    at = seen(closedUp, facts)
    if (at.fits || budget <= 0) break
  }
  const { fits } = at
  // Blank lines are then drawn the first way that still keeps every row in the window, so they
  // never make a question too tall to ask. A question marked closed takes none.
  let way = closedUp
  if (fits && a.closed !== true)
    for (const blank of BLANK_WAYS) {
      const blanked = seen(blank, facts)
      if (!blanked.fits) continue
      way = blank
      at = blanked
      break
    }
  const { hidden } = at
  const text = drawn(way, lines(facts, recommend === undefined ? [] : [recommendLine(recommend.label, recommend.why)]))
  const rows: Rows = {
    lead: rowsIn(lead),
    sentence: rowsAt(sentence),
    facts: rowsIn(facts.flat()),
    factsWhole,
    recommendation: recommend === undefined ? 0 : rowsAt(recommendLine(recommend.label, recommend.why)),
    total: rowsAt(text),
    hidden,
  }
  return { text, rows, order, fits: fits && (a.facts.length === 0 || facts.length > 0) }
}

const pickerFrom = (header: string, question: string, order: readonly Answer[], recommended?: string): Picker => ({
  question,
  header,
  options: order.map(x => ({ label: shownLabel(x, recommended), description: '' })),
  multiSelect: false,
})

// ---- What callers use ----

/**
 * The one constructor of a guard question: the parts read and copied, or why they cannot be a
 * question Dan can answer from the dialog alone. Never throws.
 */
export const asked = (p: Parts): { asked: Asked } | Fault => {
  const unworded = (why: string, unquoted: string = why): Fault => fault(`The question cannot be worded: ${why}.`, `The question cannot be worded: ${unquoted}.`)
  try {
    const a = partsIn(p)
    if ('fault' in a) return unworded(a.fault, a.unquoted)
    const { text, fits } = laid(a)
    if (text.length > MAX_QUESTION) return unworded(`it is ${text.length} UTF-16 code units, past the ${MAX_QUESTION} the dialog shows whole`)
    if (!fits) return unworded(`in a window ${WINDOW_ROWS} rows tall its first rows would be above the top edge, with its facts cut to a row each`)
    const unread = askFault({ questions: [askedPicker(a)] })
    if (unread !== undefined) return unworded(`${unread.what} would not reach Dan as written: ${unread.fault}`, `${unread.what} would not reach Dan as written`)
    return { asked: a }
  } catch (err) {
    return unworded(`reading its parts failed (${err instanceof Error ? err.message : String(err)})`, 'reading its parts failed')
  }
}

/**
 * What the dialog shows: the newest typed entry and its reply, the sentence that asks, the facts,
 * and the recommendation last, where one is given. One blank line stands between each two of those
 * parts, each fact a part of its own (mod-kit's partsText), while the first row stays in view in a
 * window WINDOW_ROWS tall. Where it would not, the facts close up, and where that would lose the
 * first row too, no blank line stands anywhere. None stands in a question marked closed either.
 */
export const dialogText = (a: Asked): string => laid(a).text

/**
 * What a record keeps: the sentence that asks, what the question is about where that is a fact, the
 * facts whole as they are stored, and a line an answer saying what it does, in the order they were
 * handed over. Never typed words, a reply or the reason for a recommendation.
 */
export const recordText = (a: Asked): string =>
  [
    sentenceOf(a),
    ...(a.about.kind === 'happened' ? [] : [aboutFact(a.about)]),
    ...a.facts.flatMap(f => f.split(ROW_BREAK).map(row => (flat(row) === '' ? NOT_SHOWN : shownOr(flat(row), NOT_SHOWN)))),
    ...a.answers.map(x => `${x.label}: ${x.does}`),
  ].join('\n')

/** The AskUserQuestion question that asks it: the recommended answer first and marked, no descriptions. */
export const askedPicker = (a: Asked): Picker => {
  const { text, order } = laid(a)
  return pickerFrom(a.header, text, order, a.recommend?.chose)
}

/** The label the dialog shows for a choice, the recommended one's with its mark, or undefined for a choice the question does not offer. */
export const labelShown = (a: Asked, chose: string): string | undefined => {
  const x = a.answers.find(y => y.chose === chose)
  return x === undefined ? undefined : shownLabel(x, a.recommend?.chose)
}

/** An about line a record keeps, read by the rules the constructor reads one by, or undefined. */
export const readAbout = (v: unknown): About | undefined => {
  const r = aboutIn(v)
  return 'fault' in r ? undefined : r
}

/** One typed entry a record keeps, read by the rules the constructor reads one by, or undefined. */
export const readTyped = (v: unknown): Typed | undefined => {
  const r = typedIn([v])
  return 'fault' in r ? undefined : r[0]
}

/**
 * Which of the session's own words the dialog would cut to their row: `reply`, `why`, both or
 * neither, each with the columns its row leaves it (`room`). The tool that takes them refuses
 * these, so the session shortens what it wrote.
 */
export const sessionCuts = (a: Asked): { part: 'reply' | 'why'; room: number }[] => {
  const reply = a.typed.at(-1)?.reply
  const picked = a.recommend === undefined ? undefined : a.answers.find(x => x.chose === a.recommend?.chose)
  const room = (before: string) => QUESTION_COLUMNS - columnsIn(before)
  return [
    ...(reply !== undefined && rowsAt(spaced(replyLine(reply.text))) > ASKED_ROWS.reply ? [{ part: 'reply' as const, room: room(replyLine('')) }] : []),
    ...(picked !== undefined && a.recommend !== undefined && rowsAt(spaced(recommendLine(picked.label, a.recommend.why))) > ASKED_ROWS.recommendation
      ? [{ part: 'why' as const, room: room(recommendLine(picked.label, '')) }]
      : []),
  ]
}

/** The rows each part of the dialog text takes. */
export const rowsOf = (a: Asked): Rows => laid(a).rows
