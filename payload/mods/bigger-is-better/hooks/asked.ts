// A question the guard asks Dan, built from its parts by one constructor (asked), and the two texts
// made from those parts: what the dialog shows (dialogText) and what a record keeps (recordText).
// No other code makes text from the parts, so a question cannot be worded one way for Dan and
// recorded another.
//
// A caller can rely on: asked never throwing, and handing back either the question or a fault that
// says why it cannot be worded; a question it hands back passing the dialog's own limit (askFault)
// with its question, every answer line and its recommendation in view in a window WINDOW_ROWS
// tall; text Dan or the store supplied (the about line, the facts, his typed words) being cut with
// a mark or said as words that could not be shown, never refusing the question; the dialog text
// holding a blank line between its parts only while its first line stays in view in that window,
// so the blank lines never cut a fact or refuse a question (#4501); and
// the record text holding no typed words, no reply, no reason for a recommendation and no blank
// line.

import { isFields } from './offer-format-3.ts'
import { ROWS_ABOVE_QUESTION, WINDOW_ROWS, pickerRows, type Picker } from './offer.ts'
import { MAX_QUESTION, MAX_QUESTION_ROWS, askFault, rowsAt, shownFault } from './mod-kit/shown.ts'
import { RECOMMENDED_MARK, partsText, recommendLine, recommendedFirst, shownLabel } from './mod-kit/questionlayout.ts'

/** The most rows each fixed part of the dialog text takes. Each answer line takes one. The facts take what is left under MAX_QUESTION_ROWS. */
export const ASKED_ROWS = { about: 2, typed: 2, reply: 2, question: 1, recommendation: 3 } as const
/** Where text was cut to its rows. */
export const CUT_MARK = ' (cut)'
export { RECOMMENDED_MARK }
/** What stands in a line for text the dialog would not show as written. */
export const NOT_SHOWN = 'words that could not be shown'

const ANSWERS_MIN = 2
const ANSWERS_MAX = 4
const FACTS_MAX = 8
const TYPED_MAX = 3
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
const isTime = (v: unknown): v is string => typeof v === 'string' && /^\d{4}-\d\d-\d\dT/.test(v) && !Number.isNaN(Date.parse(v))
const isCount = (v: unknown): v is number => typeof v === 'number' && Number.isInteger(v) && v >= 0
const words = (v: unknown): v is string => typeof v === 'string' && v.trim() !== ''
const quote = (s: string): string => {
  const c = Array.from(s)
  return JSON.stringify(c.length > QUOTE_MAX ? `${c.slice(0, QUOTE_MAX).join('')}...` : s)
}
const cutFault = (s: string): string => (s.length > FAULT_MAX ? `${s.slice(0, FAULT_MAX - 3)}...` : s)
// A line break in text a line shows becomes a space, so one part is one line.
const flat = (s: string): string => s.replace(/\s*\n\s*/g, ' ').trim()

/**
 * `prefix`, `text` and `suffix` as one line of at most `rows` rows, the text cut with CUT_MARK where
 * the whole is longer, at a space where one is near the cut.
 */
const cutTo = (prefix: string, text: string, suffix: string, rows: number): string => {
  const whole = `${prefix}${text}${suffix}`
  if (rowsAt(whole) <= rows) return whole
  const chars = Array.from(text)
  const at = (k: number) => `${prefix}${chars.slice(0, k).join('').trimEnd()}${CUT_MARK}${suffix}`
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

type Fault = { fault: string }
const fault = (s: string): Fault => ({ fault: cutFault(s) })

// A text the session words: one line, shown as written, with no question mark.
const sessionText = (what: string, v: unknown, mayAsk = false): string | Fault => {
  if (!words(v)) return fault(`its ${what} is not words`)
  if (v.includes('\n')) return fault(`its ${what} is more than one line`)
  if (!mayAsk && v.includes('?')) return fault(`its ${what} holds a question mark, and a question asks one question, in its question line`)
  const why = shownFault(v)
  if (why !== undefined) return fault(`its ${what} would not reach Dan as written: ${why}`)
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
    if (rowsAt(line) > 1) return fault(`its ${n}'s line ${quote(line)} takes ${rowsAt(line)} rows, and an answer's line is one row`)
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
  if (rowsAt(line) > ASKED_ROWS.recommendation) return fault(`its recommendation takes ${rowsAt(line)} rows, and it is given ${ASKED_ROWS.recommendation} rows`)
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
      if (rowsAt(replyLine(text)) > ASKED_ROWS.reply) return fault(`its reply to what Dan typed takes ${rowsAt(replyLine(text))} rows, and it is given ${ASKED_ROWS.reply} rows`)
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
  if (Array.from(header).length > HEADER_MAX) return fault(`its header ${quote(header)} is longer than the ${HEADER_MAX} characters the dialog's chip holds`)
  const about = aboutIn(p.about)
  if ('fault' in about) return about
  if (!Array.isArray(p.facts) || p.facts.length > FACTS_MAX || !p.facts.every(f => typeof f === 'string')) return fault(`its facts are no list of at most ${FACTS_MAX} lines of text`)
  const question = sessionText('question', p.question, true)
  if (typeof question !== 'string') return question
  if (question.indexOf('?') !== question.length - 1 || question.trim() !== question) return fault(`its question ${quote(question)} is not one question ending in its only question mark`)
  if (rowsAt(question) > ASKED_ROWS.question) return fault(`its question takes ${rowsAt(question)} rows, and a question is one row`)
  const answers = answersIn(p.answers)
  if ('fault' in answers) return answers
  if (p.step !== undefined && !STEPS.includes(p.step as Step)) return fault('its step is neither judge nor decide')
  const typed = typedIn(p.typed)
  if ('fault' in typed) return typed
  if (p.wording !== undefined && !isCount(p.wording)) return fault('its wording number is no whole number from 0')
  const out: Asked = { header, about, facts: [...(p.facts as string[])], question, answers, typed, wording: p.wording ?? 0 }
  if (p.step !== undefined) out.step = p.step as Step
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

// The about line, whole (for a record) or cut to its rows (for the dialog).
const aboutLine = (a: About, rows?: number): string => {
  const line = (prefix: string, text: string, suffix = '') => (rows === undefined ? `${prefix}${flat(text)}${suffix}` : cutTo(prefix, flat(text), suffix, rows))
  const said =
    a.kind === 'picked'
      ? line(`You picked "${flat(a.label)}" on ${a.day} for: `, a.sentence)
      : a.kind === 'happened'
        ? line(`On ${a.day}: `, a.what)
        : line(`In the guard's words, since the sentence you picked under is no longer kept (${a.day}): the bigger version for `, a.subject)
  return shownOr(said, `About ${a.day}: ${NOT_SHOWN}`)
}

const typedLine = (t: Typed): string => {
  const head = `You typed on ${t.day}: `
  const text = t.words === undefined ? '' : flat(t.words)
  if (text === '') return `${head}${NOT_SHOWN}.`
  return shownOr(cutTo(`${head}"`, text, '"', ASKED_ROWS.typed), `${head}${NOT_SHOWN}.`)
}

// Each rows apart from the facts' rows, so the facts are given what is left.
const fixedOf = (a: Asked) => {
  const newest = a.typed.at(-1)
  const about = aboutLine(a.about, ASKED_ROWS.about)
  const typed = newest === undefined ? [] : [typedLine(newest)]
  const reply = newest?.reply === undefined ? [] : [replyLine(newest.reply.text)]
  const order = recommendedFirst(a.answers, a.recommend?.chose)
  const answers = order.map(x => `${x.label}: ${x.does}`)
  const recommended = a.recommend === undefined ? undefined : a.answers.find(x => x.chose === a.recommend?.chose)
  const recommendation = recommended === undefined || a.recommend === undefined ? [] : [recommendLine(recommended.label, a.recommend.why)]
  return { about, typed, reply, answers, recommendation, order }
}

const rowsIn = (lines: readonly string[]): number => lines.reduce((n, l) => n + rowsAt(l), 0)

/**
 * The facts in `left` rows: each a line, whole where they fit, and where they do not each given a
 * fair share of the rows and cut with CUT_MARK. Where there are more facts than rows, the first
 * take one row each and the last row says how many were left out.
 */
const factsIn = (facts: readonly string[], left: number): string[] => {
  const lines = facts.map(flat)
  if (left <= 0) return []
  if (lines.length > left) {
    const kept = lines.slice(0, left - 1)
    return [...kept.map(l => shownOr(cutTo('', l, '', 1), NOT_SHOWN)), `(${lines.length - kept.length} more lines cut)`]
  }
  const need = lines.map(l => (l === '' ? 1 : rowsAt(l)))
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
  return lines.map((l, i) => (l === '' ? NOT_SHOWN : shownOr(cutTo('', l, '', Math.max(1, given[i] ?? 1)), NOT_SHOWN)))
}

// `text` is the dialog text, and `tail` the rows of it from the question down.
type Laid = { text: string; tail: number; rows: Rows; order: Answer[] }
// Where the question stands among the parts of the dialog text: after the about line, the facts,
// and what was typed with its reply. Its answers are the part after it, then the recommendation.
const QUESTION_PART = 3
/** The rows each part of a question's dialog text takes. */
export type Rows = { about: number; facts: number; factsLeft: number; typed: number; reply: number; question: number; answers: number; recommendation: number; total: number; hidden: number }

const laid = (a: Asked): Laid => {
  const f = fixedOf(a)
  const fixed = rowsAt(f.about) + rowsIn(f.typed) + rowsIn(f.reply) + rowsAt(a.question) + rowsIn(f.answers) + rowsIn(f.recommendation)
  const factsLeft = MAX_QUESTION_ROWS - fixed
  // A row of facts is given back until the text is within what the dialog shows whole.
  const closedUp = (parts: readonly string[][]): string => parts.flat().join('\n')
  let parts: string[][] = []
  let facts: string[] = []
  for (let budget = factsLeft; ; budget--) {
    facts = factsIn(a.facts, budget)
    parts = [[f.about], facts, [...f.typed, ...f.reply], [a.question], f.answers, f.recommendation]
    if (closedUp(parts).length <= MAX_QUESTION || budget <= 0) break
  }
  // Blank lines are drawn only while the question's first line stays in a window WINDOW_ROWS tall:
  // between every two parts, then only around the question with its answers, then none. So a
  // blank line never takes a row from the facts and never makes a question too tall to ask.
  const [above, asks, recommends] = [parts.slice(0, QUESTION_PART).flat(), parts.slice(QUESTION_PART, QUESTION_PART + 2).flat(), parts.slice(QUESTION_PART + 2).flat()]
  type Way = { whole: readonly string[][]; tail: readonly string[][] }
  const none: Way = { whole: [parts.flat()], tail: [[...asks, ...recommends]] }
  const blank: Way[] = [
    { whole: parts, tail: parts.slice(QUESTION_PART) },
    { whole: [above, asks, recommends], tail: [asks, recommends] },
  ]
  const inView = (text: string) => text.length <= MAX_QUESTION && pickerRows(pickerFrom(a.header, text, f.order, a.recommend?.chose)).hidden <= ROWS_ABOVE_QUESTION
  const way = blank.find(w => inView(partsText(w.whole))) ?? none
  const text = partsText(way.whole)
  const tail = rowsAt(partsText(way.tail))
  const picker = pickerFrom(a.header, text, f.order, a.recommend?.chose)
  const rows: Rows = {
    about: rowsAt(f.about),
    facts: rowsIn(facts),
    factsLeft,
    typed: rowsIn(f.typed),
    reply: rowsIn(f.reply),
    question: rowsAt(a.question),
    answers: rowsIn(f.answers),
    recommendation: rowsIn(f.recommendation),
    total: rowsAt(text),
    hidden: pickerRows(picker).hidden,
  }
  return { text, tail, rows, order: f.order }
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
export const asked = (p: Parts): { asked: Asked } | { fault: string } => {
  try {
    const a = partsIn(p)
    if ('fault' in a) return { fault: cutFault(`The question cannot be worded: ${a.fault}.`) }
    const { text, tail, rows } = laid(a)
    if (rows.total > MAX_QUESTION_ROWS || rows.factsLeft < 0) return { fault: cutFault(`The question cannot be worded: its parts take ${rows.total} rows, and a question is asked up to ${MAX_QUESTION_ROWS}.`) }
    if (rows.total - rows.hidden < tail) return { fault: cutFault(`The question cannot be worded: in a window ${WINDOW_ROWS} rows tall its question, answers or recommendation would be above the top edge.`) }
    const unread = askFault({ questions: [askedPicker(a)] })
    if (unread !== undefined) return { fault: cutFault(`The question cannot be worded: ${unread.what} would not reach Dan as written: ${unread.fault}.`) }
    if (text.length > MAX_QUESTION) return { fault: cutFault(`The question cannot be worded: it is ${text.length} UTF-16 code units, past the ${MAX_QUESTION} the dialog shows whole.`) }
    return { asked: a }
  } catch (err) {
    return { fault: cutFault(`The question cannot be worded: reading its parts failed (${err instanceof Error ? err.message : String(err)}).`) }
  }
}

/**
 * What the dialog shows: the about line, the facts, the newest typed entry and its reply, the
 * question, one line an answer with the recommended first, and the recommendation last. One blank
 * line stands between each two of those parts (mod-kit's partsText) while the first line stays in
 * view in a window WINDOW_ROWS tall. Where it would not, a blank line stands only above the
 * question and under its answers, and where that would lose the first line too, nowhere.
 */
export const dialogText = (a: Asked): string => laid(a).text

/** What a record keeps: the about line and the facts whole, the question and the answers in the order they were handed over. Never typed words, a reply or the reason for a recommendation. */
export const recordText = (a: Asked): string =>
  [aboutLine(a.about), ...a.facts.map(f => shownOr(flat(f), NOT_SHOWN)), a.question, ...a.answers.map(x => `${x.label}: ${x.does}`)].join('\n')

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

/** The rows each part of the dialog text takes, and how many rows of the whole picker a window WINDOW_ROWS tall hides. */
export const rowsOf = (a: Asked): Rows => laid(a).rows
