// The offer feature: an offer of two versions of a job, the one Dan asked for and a bigger one,
// and the picker he chooses between them in. The first half is pure: what the offer tool takes, why
// it refuses one, and the picker worded from it. The second half is the tool and the dialog: it
// stores what readOffer gives back and asks Dan with what pickerOf words, so the text he reads and
// the fields on record are the same thing by construction.
//
// It holds and refuses no edit. What it refuses is its own tool's input and a picker under its own
// source. When the mod itself fails, the call goes ahead and a line says so to Dan, every time.
//
// A caller can rely on: offerProblem naming every fault of an input at once; readOffer giving the
// offer with its texts trimmed, or throwing where offerProblem would speak; pickerOf wording one
// fact per line, from the offer alone; samePicker being true only for that wording, to the
// character; and storedOffer giving an offer as the store holds it, with Dan's pick once he chose.

import type { EngineInterface, On } from 'claude-code'
import { GUARD, GUARD_SAID, MOD, type OffersTool } from './feature.ts'
import { cutCall, cutOwn, cutWhy, type Caught } from './mod-kit/hold.ts'
import { MAX_QUESTION_ROWS, askFault, rowsAt, shownFault } from './mod-kit/shown.ts'
import { AT_CEILING_LINE, BIGGER_IS_BETTER_SOURCE, CEILING_LINE, REASON_LINE, biggerOffer, biggerSpareRows } from './mod-kit/biggerisbetter.ts'
import { errorText } from './mod-kit/skew.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
import { DECISIONS, event, failed, headlessOf, logged, readRecords } from './records.ts'

/** The kind of work a job is. A fixed list: a label outside it is refused, so every pick on record can be counted by it. */
export const KINDS_OF_WORK = ['number goal', 'new feature', 'bug fix', 'visual design', 'upkeep'] as const
/** What the work is for. A fixed list, as above. */
export const WHAT_IT_IS_FOR = ['customer screen', 'internal tool screen', 'alert or automated message', 'background job', 'config and tooling', 'integration or data'] as const
export const CEILING_LABELS = ['measured', 'estimated'] as const
export const RECOMMENDED = ['asked', 'bigger'] as const
export const DIRECTIONS = ['higher', 'lower'] as const

export type Version = { what: string; size: { files: number; lines: number }; risk: string; removes: string[]; recurringCost: string; safetyControls: string }
export type Promises = { text: string; number?: number; unit?: string; direction?: (typeof DIRECTIONS)[number] }
export type Bigger = Version & { ceilingBasis: string; ceilingLabel: (typeof CEILING_LABELS)[number]; promises: Promises }
type Labels = { kindOfWork: (typeof KINDS_OF_WORK)[number]; whatItIsFor: (typeof WHAT_IT_IS_FOR)[number] }
export type TwoVersions = Labels & { asked: Version; bigger: Bigger; reason: string; recommended: (typeof RECOMMENDED)[number] }
export type NoBigger = Labels & { asked: Version; noBigger: { basis: string } }
export type Offer = TwoVersions | NoBigger
export type Picker = { question: string; header: string; options: { label: string; description: string }[]; multiSelect: false }
/** What Dan's choice of an answer means. `look-again` is his refusal of "no bigger version", and is no pick. */
export type Picked = 'asked' | 'bigger' | 'none-bigger-confirmed' | 'look-again'

const ASKED = 'the version Dan asked for'
const BIGGER = 'the bigger version'

// ---- What the tool takes ----

const words = (description: string) => ({ type: 'string', description })
const count = (description: string) => ({ type: 'integer', minimum: 0, description })
const versionProperties = (v: string) => ({
  what: words(`What ${v} does, in one sentence.`),
  size: { type: 'object', description: `The size of ${v}, as two whole numbers.`, properties: { files: count('How many files it changes.'), lines: count('About how many lines it changes.') } },
  risk: words(`What could go wrong with ${v}.`),
  removes: { type: 'array', items: { type: 'string' }, description: `What ${v} takes away that people use, one entry each; an empty list when it takes nothing away.` },
  recurringCost: words(`Any new cost of ${v} that recurs (a scheduled job, a paid service, upkeep somebody must do); "none" when there is none.`),
  safetyControls: words(`The security, permission, compliance or data safety controls ${v} touches; "none touched" when it touches none.`),
})

/**
 * The offer tool's input, its fields in the order they are to be written: the evidence (the labels,
 * each version, what the ceiling rests on) before the two verdicts (the reason, then which version
 * is recommended), so the recommendation is written after what it rests on. Only the three fields
 * every offer carries are marked required here; the mod itself refuses every other missing field,
 * in words that name it, and logs the refusal.
 */
export const OFFER_SCHEMA = {
  type: 'object',
  properties: {
    kindOfWork: { type: 'string', enum: [...KINDS_OF_WORK], description: 'The kind of work this job is.' },
    whatItIsFor: { type: 'string', enum: [...WHAT_IT_IS_FOR], description: 'What the work is for.' },
    asked: { type: 'object', description: 'The version Dan asked for, as he asked for it and not made weaker. Every field is needed.', properties: versionProperties(ASKED) },
    bigger: {
      type: 'object',
      description: 'The bigger version: the best this job could realistically be. Every field is needed. Leave it out only when sending noBigger.',
      properties: {
        ...versionProperties(BIGGER),
        ceilingBasis: words('What the ceiling rests on: what was measured, read or counted to know this is the best the job could realistically be. Write it before the label below.'),
        ceilingLabel: { type: 'string', enum: [...CEILING_LABELS], description: 'Whether that basis was measured or is an estimate.' },
        promises: {
          type: 'object',
          description: 'What the bigger version promises once built.',
          properties: {
            text: words('The promise in words.'),
            number: { type: 'number', description: 'Where the promise is a number, the number; then unit and direction are needed too.' },
            unit: words('The unit of that number.'),
            direction: { type: 'string', enum: [...DIRECTIONS], description: 'Whether a higher or a lower number is better.' },
          },
        },
      },
    },
    noBigger: {
      type: 'object',
      description: 'In place of bigger, when the version Dan asked for is already the best this job could realistically be.',
      properties: { basis: words('Why the version asked for is already at its ceiling: what was measured, read or counted.') },
    },
    reason: words('With bigger only: why the recommended version is the one to build, in a sentence that says more than its name.'),
    recommended: { type: 'string', enum: [...RECOMMENDED], description: 'With bigger only: your honest recommendation. Decide it last, after everything above is written.' },
  },
  required: ['kindOfWork', 'whatItIsFor', 'asked'],
}

export const OFFER_DESCRIPTION =
  'Offer Dan two versions of a job before it starts: the one he asked for and a bigger one, the best the job could realistically be. ' +
  'Each version states its size, its risk, what it removes, any new recurring cost and the safety controls it touches; the bigger one also states what its ceiling rests on, whether that was measured or estimated, and what it promises. ' +
  'Write the fields in the order given, the recommendation last. Where the version asked for is already at its ceiling, send noBigger with why, in place of bigger. ' +
  'An offer with a field missing, a label outside its list, a size that is not numbers, or a reason that says nothing is refused and nothing is stored. ' +
  'An accepted offer is stored, and the answer hands you the exact AskUserQuestion call to make: the guard words that picker itself and refuses any other text under its source. ' +
  'Only Dan choosing an answer in that dialog records a pick.'

// ---- Why an offer is refused ----

const about = (path: string): string => {
  const v = path.startsWith('bigger.') ? BIGGER : ASKED
  const named: Record<string, string> = {
    kindOfWork: 'the kind of work',
    whatItIsFor: 'what the work is for',
    asked: ASKED,
    reason: 'why the recommended version is the one to build',
    recommended: 'which version is recommended',
    'bigger.ceilingBasis': 'what the ceiling of the bigger version rests on',
    'bigger.ceilingLabel': 'whether that ceiling was measured or estimated',
    'bigger.promises': 'what the bigger version promises',
    'bigger.promises.text': 'what the bigger version promises, in words',
    'bigger.promises.number': 'the number the bigger version promises',
    'bigger.promises.unit': 'the unit of the number it promises',
    'bigger.promises.direction': 'whether a higher or a lower number is better',
    'noBigger.basis': `why ${ASKED} is already at its ceiling`,
  }
  const field: Record<string, string> = {
    what: `what ${v} does`,
    size: `the size of ${v}, as "files" and "lines"`,
    'size.files': `how many files ${v} changes`,
    'size.lines': `about how many lines ${v} changes`,
    risk: `what could go wrong with ${v}`,
    removes: `the list of what ${v} takes away that people use, empty when it takes nothing away`,
    recurringCost: `any new cost of ${v} that recurs, or "none"`,
    safetyControls: `the security, permission, compliance or data safety controls ${v} touches, or "none touched"`,
  }
  return named[path] ?? field[path.slice(path.indexOf('.') + 1)] ?? path
}

type Fields = Record<string, unknown>
const isFields = (v: unknown): v is Fields => typeof v === 'object' && v !== null && !Array.isArray(v)
const SHOWN_MAX = 80
const show = (v: unknown): string => {
  const s = JSON.stringify(v) ?? String(v)
  return s.length > SHOWN_MAX ? `${s.slice(0, SHOWN_MAX - 3)}...` : s
}

// One reading of an input: the problems it has, each in words that name its field, and the values
// read on the way. A reader returns undefined for a field it found fault with.
class Reading {
  readonly problems: string[] = []
  missing(path: string): undefined {
    this.problems.push(`it is missing "${path}" (${about(path)})`)
    return undefined
  }
  wrong(path: string, value: unknown, must: string): undefined {
    this.problems.push(`"${path}" is ${show(value)}, and it must be ${must}`)
    return undefined
  }
  says(problem: string): undefined {
    this.problems.push(problem)
    return undefined
  }
  /** One fact as Dan will read it: words, on one line, with nothing in them he could not see. */
  text(from: Fields, key: string, path: string): string | undefined {
    const v = from[key]
    if (v === undefined) return this.missing(path)
    if (typeof v !== 'string') return this.wrong(path, v, 'words')
    const t = v.trim()
    if (t === '') return this.missing(path)
    return this.line(path, t)
  }
  line(path: string, t: string): string | undefined {
    if (t.includes('\n')) return this.says(`"${path}" holds a line break, and each fact is one line of the picker`)
    const fault = shownFault(t)
    if (fault !== undefined) return this.says(`"${path}" would not reach Dan as written (${fault})`)
    return t
  }
  wholeNumber(from: Fields, key: string, path: string): number | undefined {
    const v = from[key]
    if (v === undefined) return this.missing(path)
    if (typeof v !== 'number' || !Number.isSafeInteger(v) || v < 0) return this.wrong(path, v, 'a whole number, 0 or more, written as a number')
    return v
  }
  oneOf<T extends string>(from: Fields, key: string, path: string, list: readonly T[]): T | undefined {
    const v = from[key]
    if (v === undefined) return this.missing(path)
    if (!list.some(l => l === v)) return this.wrong(path, v, `one of: ${list.join(', ')}`)
    return v as T
  }
  /** Fields the offer has no place for: said, never dropped quietly, or the session believes they were kept. */
  only(from: Fields, prefix: string, known: readonly string[]): void {
    for (const k of Object.keys(from)) if (!known.includes(k)) this.says(`"${prefix}${k}" is not a field of an offer`)
  }
}

// A reason or a basis has to say something Dan can weigh: it is more than one word, and more than
// its own label said back. What it begins with is not judged: a quoted word, a sum of money or a
// file's name in backticks begins a reason as well as a letter does.
const FILLERS = ['the', 'a', 'an', 'it', 'is', 'was', 'one', 'version', 'option', 'recommended', 'this', 'that', 'be', 'and', 'of']
const wordsOf = (text: string): string[] =>
  text
    .split(/\s+/)
    .map(t => t.toLowerCase().replace(/[^\p{L}\p{N}]/gu, ''))
    .filter(Boolean)
const saysSomething = (r: Reading, path: string, text: string | undefined, labels: readonly string[]): string | undefined => {
  if (text === undefined) return undefined
  const said = wordsOf(text)
  if (said.length < 2) return r.says(`"${path}" ${said.length ? 'is one word' : 'holds no word'}, which gives Dan nothing to weigh`)
  const empty = new Set([...FILLERS, ...labels.flatMap(wordsOf)])
  if (said.every(w => empty.has(w))) return r.says(`"${path}" only repeats its label, and says nothing more`)
  return text
}

const VERSION_KEYS = ['what', 'size', 'risk', 'removes', 'recurringCost', 'safetyControls'] as const
const readVersion = (r: Reading, from: Fields, key: 'asked' | 'bigger', extra: readonly string[] = []): Version | undefined => {
  const v = from[key]
  if (v === undefined) return r.missing(key)
  if (!isFields(v)) return r.wrong(key, v, 'the fields of a version')
  r.only(v, `${key}.`, [...VERSION_KEYS, ...extra])
  const what = r.text(v, 'what', `${key}.what`)
  let size: Version['size'] | undefined
  if (v.size === undefined) r.missing(`${key}.size`)
  else if (!isFields(v.size)) r.wrong(`${key}.size`, v.size, 'two whole numbers, "files" and "lines"')
  else {
    r.only(v.size, `${key}.size.`, ['files', 'lines'])
    const files = r.wholeNumber(v.size, 'files', `${key}.size.files`)
    const lines = r.wholeNumber(v.size, 'lines', `${key}.size.lines`)
    if (files !== undefined && lines !== undefined) size = { files, lines }
  }
  const risk = r.text(v, 'risk', `${key}.risk`)
  let removes: string[] | undefined
  if (v.removes === undefined) r.missing(`${key}.removes`)
  else if (!Array.isArray(v.removes)) r.wrong(`${key}.removes`, v.removes, 'a list, empty when the version takes nothing away')
  else {
    const read: (string | undefined)[] = v.removes.map((entry: unknown, i) =>
      typeof entry !== 'string' || entry.trim() === '' ? r.says(`"${key}.removes" holds an entry that says nothing (entry ${i + 1})`) : r.line(`${key}.removes`, entry.trim()),
    )
    if (read.every(e => e !== undefined)) removes = read as string[]
  }
  const recurringCost = r.text(v, 'recurringCost', `${key}.recurringCost`)
  const safetyControls = r.text(v, 'safetyControls', `${key}.safetyControls`)
  if (what === undefined || size === undefined || risk === undefined || removes === undefined || recurringCost === undefined || safetyControls === undefined) return undefined
  return { what, size, risk, removes, recurringCost, safetyControls }
}

const readPromises = (r: Reading, from: Fields): Promises | undefined => {
  const p = from.promises
  if (p === undefined) return r.missing('bigger.promises')
  if (!isFields(p)) return r.wrong('bigger.promises', p, 'the promise in words as "text", with a number, its unit and its direction where there is one')
  r.only(p, 'bigger.promises.', ['text', 'number', 'unit', 'direction'])
  const text = r.text(p, 'text', 'bigger.promises.text')
  if (p.number === undefined && p.unit === undefined && p.direction === undefined) return text === undefined ? undefined : { text }
  // A number without its unit and direction cannot be checked against a result later.
  let number: number | undefined
  if (p.number === undefined) r.missing('bigger.promises.number')
  else if (typeof p.number !== 'number' || !Number.isFinite(p.number)) r.wrong('bigger.promises.number', p.number, 'a number')
  else number = p.number
  const unit = r.text(p, 'unit', 'bigger.promises.unit')
  const direction = r.oneOf(p, 'direction', 'bigger.promises.direction', DIRECTIONS)
  if (text === undefined || number === undefined || unit === undefined || direction === undefined) return undefined
  return { text, number, unit, direction }
}

const TOP_KEYS = ['kindOfWork', 'whatItIsFor', 'asked', 'bigger', 'noBigger', 'reason', 'recommended'] as const

const read = (input: unknown): { offer?: Offer; problems: string[] } => {
  const r = new Reading()
  if (!isFields(input)) return { problems: [`it is ${show(input)}, and it must be the fields of an offer`] }
  r.only(input, '', TOP_KEYS)
  const kindOfWork = r.oneOf(input, 'kindOfWork', 'kindOfWork', KINDS_OF_WORK)
  const whatItIsFor = r.oneOf(input, 'whatItIsFor', 'whatItIsFor', WHAT_IT_IS_FOR)
  const asked = readVersion(r, input, 'asked')
  const hasBigger = input.bigger !== undefined
  const hasNone = input.noBigger !== undefined
  if (hasBigger === hasNone) {
    r.says(
      hasBigger
        ? 'it names both "bigger" and "noBigger": an offer carries a bigger version, or why there is none, never both'
        : 'it names neither "bigger" nor "noBigger": an offer carries a bigger version, or why the version asked for is already at its ceiling',
    )
    return { problems: r.problems }
  }
  if (hasNone) {
    const none = input.noBigger
    let basis: string | undefined
    if (!isFields(none)) r.wrong('noBigger', none, 'why there is no bigger version, as "basis"')
    else {
      r.only(none, 'noBigger.', ['basis'])
      basis = saysSomething(r, 'noBigger.basis', r.text(none, 'basis', 'noBigger.basis'), ['no bigger version', 'ceiling', 'as asked'])
    }
    for (const k of ['reason', 'recommended'] as const)
      if (input[k] !== undefined) r.says(`"${k}" does not belong on an offer of no bigger version, where there is nothing to choose between`)
    if (r.problems.length || kindOfWork === undefined || whatItIsFor === undefined || asked === undefined || basis === undefined) return { problems: r.problems }
    return { offer: { kindOfWork, whatItIsFor, asked, noBigger: { basis } }, problems: [] }
  }
  const version = readVersion(r, input, 'bigger', ['ceilingBasis', 'ceilingLabel', 'promises'])
  const more = isFields(input.bigger) ? input.bigger : {}
  const ceilingBasis = isFields(input.bigger) ? saysSomething(r, 'bigger.ceilingBasis', r.text(more, 'ceilingBasis', 'bigger.ceilingBasis'), [...CEILING_LABELS, 'ceiling']) : undefined
  const ceilingLabel = isFields(input.bigger) ? r.oneOf(more, 'ceilingLabel', 'bigger.ceilingLabel', CEILING_LABELS) : undefined
  const promises = isFields(input.bigger) ? readPromises(r, more) : undefined
  const reason = saysSomething(r, 'reason', r.text(input, 'reason', 'reason'), ['as asked', 'bigger', kindOfWork ?? '', whatItIsFor ?? ''])
  const recommended = r.oneOf(input, 'recommended', 'recommended', RECOMMENDED)
  if (
    r.problems.length ||
    kindOfWork === undefined ||
    whatItIsFor === undefined ||
    asked === undefined ||
    version === undefined ||
    ceilingBasis === undefined ||
    ceilingLabel === undefined ||
    promises === undefined ||
    reason === undefined ||
    recommended === undefined
  )
    return { problems: r.problems }
  return { offer: { kindOfWork, whatItIsFor, asked, bigger: { ...version, ceilingBasis, ceilingLabel, promises }, reason, recommended }, problems: [] }
}

const refusal = (problems: readonly string[]): string =>
  `The bigger is better guard refused this offer: ${problems.join('; ')}. Nothing was stored. Put ${problems.length === 1 ? 'that' : 'each of those'} right and send the whole offer again.`

/** Why an input is no offer, naming every field at fault, or undefined when it is one. */
export const offerProblem = (input: unknown): string | undefined => {
  const { offer, problems } = read(input)
  return offer !== undefined ? undefined : refusal(problems.length ? problems : ['it could not be read'])
}

/** The offer an input holds, its texts trimmed. Throws, in offerProblem's words, where the input is none. */
export const readOffer = (input: unknown): Offer => {
  const { offer, problems } = read(input)
  if (offer === undefined) throw new Error(refusal(problems.length ? problems : ['it could not be read']))
  return offer
}

// ---- The picker ----

const many = (n: number, one: string) => `${n} ${one}${n === 1 ? '' : 's'}`

type Line = { path?: string; text: string }
const versionLines = (key: 'asked' | 'bigger', name: string, v: Version): Line[] => [
  { path: `${key}.what`, text: `${name}: ${v.what}` },
  { path: `${key}.size`, text: `  Size: ${many(v.size.files, 'file')}, about ${many(v.size.lines, 'line')}` },
  { path: `${key}.risk`, text: `  Risk: ${v.risk}` },
  { path: `${key}.removes`, text: `  Removes: ${v.removes.length ? v.removes.join('; ') : 'nothing'}` },
  { path: `${key}.recurringCost`, text: `  New recurring cost: ${v.recurringCost}` },
  { path: `${key}.safetyControls`, text: `  Safety controls: ${v.safetyControls}` },
]
const promiseLine = (p: Promises): string => `  Promises: ${p.text}${p.number !== undefined ? ` (target ${p.number} ${p.unit ?? ''}, ${p.direction ?? ''} is better)` : ''}`

const ASKED_NAME = 'As asked'
const BIGGER_NAME = 'Bigger'

// Every line of the question, each beside the field it words, so a refusal can name the field
// that runs long. What a version removes and what it newly costs each have a line of their own in
// both versions, and no field is worded anywhere but here. The lines for what the ceiling rests on
// and for the reason begin as mod-kit's hooks/biggerisbetter.ts says, which is how their second
// rows are found (biggerSpareRows).
const linesOf = (offer: Offer): Line[] => {
  const labels = `${offer.kindOfWork}, ${offer.whatItIsFor}`
  if (!('bigger' in offer))
    return [
      { text: `No bigger version (${labels}). Go ahead?` },
      ...versionLines('asked', ASKED_NAME, offer.asked),
      { path: 'noBigger.basis', text: `${AT_CEILING_LINE}${offer.noBigger.basis}` },
    ]
  return [
    { text: `Which version of this job (${labels})?` },
    ...versionLines('asked', ASKED_NAME, offer.asked),
    ...versionLines('bigger', BIGGER_NAME, offer.bigger),
    { path: 'bigger.ceilingBasis', text: `${CEILING_LINE}${offer.bigger.ceilingLabel}: ${offer.bigger.ceilingBasis}` },
    { path: 'bigger.promises', text: promiseLine(offer.bigger.promises) },
    { path: 'reason', text: `${REASON_LINE}${offer.recommended === 'asked' ? ASKED_NAME : BIGGER_NAME}. ${offer.reason}` },
  ]
}

/**
 * The picker for an offer, worded from its fields and nothing else. The facts stand in the
 * question, one to a line, and the answers carry no description: Claude Code's dialog draws a
 * line break inside a description as a replacement mark and runs the lines together (seen drawn
 * in 2.1.334), so a fact could not have a line of its own there.
 */
export const pickerOf = (offer: Offer): Picker => {
  const question = linesOf(offer).map(l => l.text).join('\n')
  if (!('bigger' in offer))
    return { question, header: 'One version', options: [{ label: 'Go ahead as asked', description: '' }, { label: 'Look for a bigger version', description: '' }], multiSelect: false }
  const mark = (name: string, which: 'asked' | 'bigger') => (offer.recommended === which ? `${name} (Recommended)` : name)
  return { question, header: 'Two versions', options: [{ label: mark(ASKED_NAME, 'asked'), description: '' }, { label: mark(BIGGER_NAME, 'bigger'), description: '' }], multiSelect: false }
}

/**
 * The rows Claude Code's dialog draws beside a question and its answers, in a window 80 columns
 * wide: a blank row, a rule, the chip, a blank row, then under the question a blank row, the row
 * to type an answer on, a rule, the row to chat on, a blank row and the row of keys. Counted from
 * the dialog as 2.1.334 drew it; docs/mods-design.md holds the captures.
 */
export const DIALOG_OWN_ROWS = 10
/** The window the rows are judged against: 24 rows, which is what Apple Terminal opens at. */
export const WINDOW_ROWS = 24
// An answer's description is drawn under a 5 column indent in an 80 column window.
const DESCRIPTION_COLUMNS = 75

/**
 * The rows a picker takes as the dialog draws it, and how many of them a window of WINDOW_ROWS
 * leaves above its top edge. The dialog cuts from the top: the chip and the question's first
 * rows go, with a count of them above the row of keys, and the answers stay in view. An offer
 * of two versions is at least sixteen lines, so its picker never fits 24 rows whole; what is
 * hidden first is the line of labels and the start of the version Dan asked for himself.
 */
export const pickerRows = (picker: Picker): { question: number; options: number; dialog: number; total: number; hidden: number } => {
  const question = rowsAt(picker.question)
  const options = picker.options.reduce((n, o) => n + 1 + (o.description === '' ? 0 : rowsAt(o.description, DESCRIPTION_COLUMNS)), 0)
  const total = question + options + DIALOG_OWN_ROWS
  return { question, options, dialog: DIALOG_OWN_ROWS, total, hidden: Math.max(0, total - WINDOW_ROWS) }
}

// The fields whose line may run to a second row past the rows every picker is held to.
const TWO_ROW_PATHS: readonly string[] = ['bigger.ceilingBasis', 'noBigger.basis', 'reason']

/**
 * The rows past the limit every picker is held to that the guard's own picker may take: one where
 * the line for what the ceiling rests on runs to a second row, one where the reason's does, and
 * none for any other line. Read from the question by the one reader picker manners uses too.
 */
export const spareRows = (picker: Picker): number => biggerSpareRows(`${BIGGER_IS_BETTER_SOURCE}:`, picker.question)

/**
 * Why the picker for an offer would not reach Dan as written, or undefined when it would: the one
 * check every guard's picker is held to (mod-kit's askFault), with the picker's spare rows, asked
 * before the offer is stored, so an offer that could never be asked about is refused while the
 * session can still shorten it.
 */
export const pickerFault = (offer: Offer): string | undefined => {
  const picker = pickerOf(offer)
  const fault = askFault({ questions: [picker] }, [], spareRows(picker))
  if (fault === undefined) return undefined
  const lines = linesOf(offer)
  const long = lines.filter(l => l.path !== undefined && rowsAt(l.text) > (TWO_ROW_PATHS.includes(l.path) ? 2 : 1)).map(l => `"${l.path}" (${rowsAt(l.text)} rows)`)
  // The rows said to be left are this offer's own: an offer of no bigger version has fewer lines
  // than one of two versions, and no reason to give a second row to.
  const left = MAX_QUESTION_ROWS - lines.length
  const second = 'bigger' in offer ? "one each for a second row of the ceiling's basis and of the reason" : 'one for a second row of what its ceiling rests on'
  const shorten = long.length
    ? ` Past the first row of each fact the picker has ${left} more rows, and ${second}. These run past ${long.some(l => TWO_ROW_PATHS.some(p => l.startsWith(`"${p}"`))) ? 'their rows' : 'one row'}: ${long.join(', ')}. Shorten some of them.`
    : ''
  return `The bigger is better guard refused this offer: its picker would not reach Dan as written. ${fault.what}: ${fault.fault}.${shorten} Nothing was stored. Send the whole offer again.`
}

/** What choosing an answer means, by its exact label; undefined for anything else, which is words Dan typed. */
export const pickedBy = (offer: Offer, label: string): Picked | undefined => {
  const at = pickerOf(offer).options.findIndex(o => o.label === label)
  if (at === -1) return undefined
  if ('bigger' in offer) return at === 0 ? 'asked' : 'bigger'
  return at === 0 ? 'none-bigger-confirmed' : 'look-again'
}

const hasOnly = (v: Fields, keys: readonly string[]) => Object.keys(v).every(k => keys.includes(k))

/**
 * Whether the questions a session sent are the mod's own picker and nothing else: one question,
 * the same text, chip and answers to the character, and no field beside them that the dialog
 * would draw (a preview, a second description, a placeholder).
 */
export const samePicker = (sent: unknown, own: Picker): boolean => {
  if (!Array.isArray(sent) || sent.length !== 1) return false
  const q: unknown = sent[0]
  if (!isFields(q) || !hasOnly(q, ['question', 'header', 'options', 'multiSelect'])) return false
  if (q.question !== own.question || q.header !== own.header || (q.multiSelect !== undefined && q.multiSelect !== false)) return false
  const options: unknown = q.options
  if (!Array.isArray(options) || options.length !== own.options.length) return false
  return options.every((o: unknown, i) => isFields(o) && hasOnly(o, ['label', 'description']) && o.label === own.options[i]?.label && o.description === own.options[i]?.description)
}

export const SOURCE = BIGGER_IS_BETTER_SOURCE

/** The AskUserQuestion call that asks Dan about offer `id`: the mod's picker under the offer's own source. */
export const askInput = (id: string, picker: Picker): { questions: Picker[]; metadata: { source: string } } => ({ questions: [picker], metadata: { source: `${SOURCE}:${id}` } })

// ---- Offers in the store ----

export const OFFER_TOOL = `mcp__${MOD}__offer`
// An offer's id is its own call's id. It names a store key and is said back in sentences, so it is
// held to the characters a call id is made of.
const ID = /^[A-Za-z0-9_-]{1,80}$/

const msg = (err: unknown) => errorText(err, MOD)
const iso = (ms: number) => new Date(ms).toISOString()
// A field as a sentence quotes it inside its own punctuation.
const bare = (text: string) => text.replace(/[.\s]+$/, '')

const STATES = ['pending', 'picked', 'declined'] as const
type Recommended = 'asked' | 'bigger' | 'none-bigger'
/**
 * The format an offer is stored under now: what its fields may hold, and how the stored value is
 * laid out around them. A stored offer names the format that wrote it (`v`) and is read by that
 * format's reader and no other, so a rule a later format adds cannot unread an offer Dan already
 * answered. A change to either half is a new format with a reader of its own, and the reader of a
 * format already written stays as it is: tests/stored-format-1.ts holds offers as format 1 wrote
 * them, and they are read back under test.
 */
export const STORED_FORMAT = 1
/** An offer as the store holds it, under `offer:<id>`. `picked` is there once Dan chose a version, and `declined` once he refused that there is no bigger one, which is no pick. */
export type Stored = {
  v: typeof STORED_FORMAT
  id: string
  state: (typeof STATES)[number]
  at: string
  session: string
  headless: boolean | null
  agent: string | null
  offer: Offer
  picked?: { picked: Exclude<Picked, 'look-again'>; recommended: Recommended; at: string; session: string }
  declined?: { at: string; session: string }
}
const keyOf = (id: string) => `offer:${id}`
const recommendedOf = (offer: Offer): Recommended => ('bigger' in offer ? offer.recommended : 'none-bigger')

// The picks an offer has: a version of the two, or that the one version goes ahead.
const picksOf = (offer: Offer): readonly string[] => ('bigger' in offer ? ['asked', 'bigger'] : ['none-bigger-confirmed'])

type StoredReader = (id: string, x: Partial<Stored>) => Stored

// Format 1: the fields offerProblem takes, under the offer's id, a state and the record of Dan's answer.
const readFormat1: StoredReader = (id, x) => {
  const unread = (why: string) => new Error(`what the store holds under ${keyOf(id)} no longer reads as an offer: ${why}`)
  if (!STATES.some(s => s === x.state)) throw unread('its state is none an offer has')
  if (offerProblem(x.offer) !== undefined) throw unread('its fields are not those of an offer')
  if (x.id !== id) throw unread(`it carries the id ${typeof x.id === 'string' && ID.test(x.id) ? x.id : 'of no offer'}`)
  const offer = readOffer(x.offer)
  const pick: unknown = isFields(x.picked) ? x.picked.picked : undefined
  if (x.state === 'picked' && !picksOf(offer).some(p => p === pick)) throw unread('it is marked picked and holds no pick this offer has')
  if (x.state === 'declined' && !isFields(x.declined)) throw unread('it is marked declined and holds no record of that')
  if (x.state === 'declined' && 'bigger' in offer) throw unread('it is marked declined, which only an offer of no bigger version can be')
  return { ...(x as Stored), offer }
}
const STORED_READERS: ReadonlyMap<number, StoredReader> = new Map([[1, readFormat1]])

/**
 * An offer as the store holds it, or undefined where nothing is stored under the id. Anything else
 * there throws: a stored value is read as an offer again, its id and its answer with it, before
 * any of it is compared or worded. So what comes back under an id carries that id, a picked offer
 * carries a pick its own picker has, and a declined one is an offer of no bigger version with its
 * record: a record that lost its answer is never read as one that has an answer.
 *
 * It is read by the reader of the format it names. One that names a format with no reader here, or
 * none, throws in words of its own and is judged by no reader: its fields may mean something else
 * under the rules that wrote it.
 */
export async function storedOffer($: EngineInterface, id: string): Promise<Stored | undefined> {
  const v: unknown = await $.store.get(keyOf(id))
  if (v === undefined || v === null) return undefined
  const x = (typeof v === 'object' ? v : {}) as Partial<Stored>
  const format: unknown = x.v
  const reader = typeof format === 'number' ? STORED_READERS.get(format) : undefined
  if (reader === undefined) {
    const named = typeof format === 'number' && Number.isInteger(format) ? `was written under format ${format}` : 'names no format it was written under'
    throw new Error(`what the store holds under ${keyOf(id)} ${named}, and this version of the guard reads only format ${[...STORED_READERS.keys()].join(', ')}: nothing of it is read under another format's rules`)
  }
  return reader(id, x)
}

// The label Dan chose on an answered offer. An offer still waiting has none, and saying one for it
// would be an answer he never gave, so that throws.
const chose = (s: Stored): string => {
  const [first, second] = pickerOf(s.offer).options.map(o => o.label)
  const label = s.state === 'declined' ? second : s.state === 'picked' && s.picked !== undefined ? (s.picked.picked === 'bigger' ? second : first) : undefined
  if (label === undefined) throw new Error(`offer ${s.id} holds no answer`)
  return label
}
const answered = (s: Stored): string => `Offer ${s.id} was already answered: Dan chose ${chose(s)}.`
// What his refusal that there is no bigger version leaves: no pick, so nothing to build on, and a
// bigger version still to be offered. Every sentence about a declined offer ends in this one, so
// none of them reads as leave to build.
const declinedMeans = (id: string): string =>
  `he does not accept that there is no bigger version, so offer ${id} is closed with no pick and nothing is built on it. Work out a bigger version and what its ceiling rests on, then make a new offer with ${OFFER_TOOL}.`

// The decisions line for an answered offer, worded from what the store holds and nothing else, so
// the line and the store cannot say two things. Answers whether it was written; never throws.
const decisionLine = async ($: EngineInterface, s: Stored): Promise<boolean> => {
  const rest: Record<string, unknown> = { offer: s.id, kindOfWork: s.offer.kindOfWork, whatItIsFor: s.offer.whatItIsFor }
  try {
    if (s.state === 'picked' && s.picked !== undefined) Object.assign(rest, { picked: s.picked.picked, recommended: s.picked.recommended })
    Object.assign(rest, { label: chose(s), question: pickerOf(s.offer).question })
  } catch (err) {
    await failed($, `word the decisions line for Dan's choice on offer ${s.id}`, `his choice stands in the guard's store and is missing from ${DECISIONS}`, err)
    return false
  }
  return logged($, DECISIONS, s.state === 'declined' ? 'declined' : 'picked', rest, `write the decisions line for Dan's choice on offer ${s.id}`, `his choice stands in the guard's store and is missing from ${DECISIONS}`)
}

// What the session is told to build once an offer is answered, from what the store holds.
const builds = (s: Stored): string => {
  const said = `Dan chose ${chose(s)}`
  const offer = s.offer
  if (s.state === 'declined') return `${said}: ${declinedMeans(s.id)}`
  if (s.picked?.picked === 'bigger' && 'bigger' in offer) return `${said}: build the bigger version (${bare(offer.bigger.what)}). It promises: ${bare(offer.bigger.promises.text)}. Recorded on offer ${s.id}.`
  return `${said}: build the version he asked for (${bare(offer.asked.what)}).${s.picked?.picked === 'none-bigger-confirmed' ? ' He agrees there is no bigger version.' : ''} Recorded on offer ${s.id}.`
}

const HANDED = 'exactly this input:'

const takeOffer = async ($: EngineInterface, input: Record<string, unknown>, callId: unknown, agent: string | null): Promise<{ deny: string } | { result: string }> => {
  const id = typeof callId === 'string' && ID.test(callId) ? callId : `o${(await $.clock.now()).toString(36)}`
  // Refused at the first step that can answer, before anything is stored.
  const problem = offerProblem(input)
  const unreadable = problem === undefined ? pickerFault(readOffer(input)) : undefined
  const refusal = problem ?? unreadable
  if (refusal !== undefined) {
    await event($, 'refused', { offer: id, agent, problem: refusal })
    return { deny: refusal }
  }
  const offer = readOffer(input)
  try {
    const before = await storedOffer($, id)
    if (before !== undefined && before.state !== 'pending') return { deny: `${answered(before)} Nothing was changed${before.state === 'declined' ? `: ${declinedMeans(id)}` : '. A new job gets a new offer.'}` }
    const kept: Stored = { v: STORED_FORMAT, id, state: 'pending', at: iso(await $.clock.now()), session: await $.session.id(), headless: await headlessOf($), agent, offer }
    await $.store.set(keyOf(id), kept)
    const back = await storedOffer($, id)
    if (back === undefined || back.state !== 'pending') throw new Error('the store did not keep it')
  } catch (err) {
    const said = await failed($, 'store the offer', 'nothing was stored', err)
    return { deny: `${said} Send the offer again, and if it fails again tell Dan.` }
  }
  const picker = pickerOf(offer)
  await logged(
    $,
    DECISIONS,
    'offered',
    { offer: id, agent, kindOfWork: offer.kindOfWork, whatItIsFor: offer.whatItIsFor, recommended: recommendedOf(offer), fields: offer, rows: pickerRows(picker) },
    `write the decisions line for offer ${id}`,
    `the offer stands in the guard's store and is missing from ${DECISIONS}`,
  )
  const call = JSON.stringify(askInput(id, picker))
  const worded = 'The guard worded this picker from the offer and refuses any other text under its source, so send it as it is, with nothing added, and choose nothing for him.'
  return {
    result:
      agent === null
        ? `Offer ${id} is stored and waits on Dan's choice. ${worded} Ask him now: call AskUserQuestion with ${HANDED} ${call}`
        : `Offer ${id} is stored and waits on Dan's choice. Only the main session asks Dan: hand the id ${id} back in your report with both versions, and start no work on either. ${worded} The main session asks him by calling AskUserQuestion with ${HANDED} ${call}`,
  }
}

// ---- The picker ----

type AskInput = { questions?: unknown; answers?: unknown; metadata?: { source?: unknown } }
type AskResult = { answers?: Record<string, unknown>; questions?: { question?: unknown }[]; afkTimeoutMs?: unknown }
type Ready = { id: string; stored: Stored; own: Picker; call: string }
type Unready = { deny: string; why: string }

// What the mod must know before Dan is asked: the offer, still waiting, and that the call holds
// the mod's own picker and nothing beside it.
const readied = async ($: EngineInterface, e: Record<string, unknown>, id: string): Promise<Ready | Unready> => {
  const stored = await storedOffer($, id)
  if (stored === undefined) return { why: 'unknown-offer', deny: `No offer is stored under ${id}. Make the offer with ${OFFER_TOOL} first; its answer hands you the call to ask with.` }
  if (stored.state !== 'pending')
    return { why: 'already-answered', deny: `${answered(stored)} It is not asked again: ${stored.state === 'declined' ? declinedMeans(id) : 'build what he chose, and make a new offer for a new job.'}` }
  const own = pickerOf(stored.offer)
  const call = JSON.stringify(askInput(id, own))
  const args = toolArgs(e) as AskInput & Record<string, unknown>
  const again = `Nothing was asked and nothing is recorded. Call AskUserQuestion with ${HANDED} ${call}`
  if (args.answers !== undefined && (typeof args.answers !== 'object' || args.answers === null || Object.keys(args.answers).length > 0))
    return { why: 'prefilled', deny: `Ask Dan without answers already filled in: only his choice in the dialog decides this. ${again}` }
  if (!Object.keys(args).every(k => k === 'questions' || k === 'metadata' || k === 'answers') || !samePicker(args.questions, own))
    return {
      why: 'other-text',
      deny: `This is not the picker ${GUARD} worded for offer ${id}. Dan's choice is recorded against the words he reads, so under this source only the guard's own wording is asked, with nothing sent beside it. ${again}`,
    }
  return { id, stored, own, call }
}

// Dan's answer, read from the dialog's own result, the one place it comes from him.
const recorded = async <R extends { readonly result?: unknown; readonly context?: readonly string[] }>($: EngineInterface, r: R, ready: Ready): Promise<R> => {
  // The id is the one the picker's source named, never one read out of the stored value.
  const { id, stored, own, call } = ready
  const say = (text: string): R => ({ ...r, context: [...(r.context ?? []), text] })
  const out = (r.result ?? {}) as AskResult
  const waits = `offer ${id} is still waiting on his choice`
  if (out.afkTimeoutMs !== undefined) {
    await event($, 'unanswered', { offer: id, why: 'closed-by-itself' })
    return say(`Dan did not answer: the dialog closed by itself while he was away, so nothing is recorded and ${waits}. Ask him again when he is back, with the same call.`)
  }
  const shown = out.questions?.[0]?.question
  const chosen = out.answers?.[typeof shown === 'string' ? shown : own.question] ?? out.answers?.[own.question]
  if (typeof chosen !== 'string' || !chosen.trim()) {
    await event($, 'unanswered', { offer: id, why: 'empty' })
    return say(`Dan gave no answer, so nothing is recorded and ${waits}. Ask him again with the same call, or leave it.`)
  }
  const picked = pickedBy(stored.offer, chosen)
  if (picked === undefined) {
    // His own words are answered by the session and kept by no file of the mod's.
    await event($, 'unanswered', { offer: id, why: 'typed' })
    const parts = { still: waits, again: `ask him again with the same call: AskUserQuestion with ${call}` }
    try {
      return say(await $.modkit.typedAnswer({ guard: GUARD_SAID, typed: chosen, ...parts }))
    } catch (err) {
      return say(`Dan typed "${chosen}" instead of choosing, so nothing is recorded, and ${parts.still}; mod-kit could not tell him so (${msg(err)}). Tell him that in one line, answer what he said, then ${parts.again}.`)
    }
  }
  let kept: Stored
  try {
    // The dialog answers with the question it drew. Other words there mean he read something the
    // mod did not word, and that choice is not one of this offer.
    if (typeof shown === 'string' && shown !== own.question) throw new Error('the dialog answered for other words than the guard sent')
    const now = await storedOffer($, id)
    if (now === undefined) throw new Error('the offer is no longer in the store')
    if (now.state !== 'pending') throw new Error(`the offer was answered while this dialog was open (${answered(now)})`)
    if (JSON.stringify(now.offer) !== JSON.stringify(stored.offer)) throw new Error('the stored offer changed while this dialog was open')
    const at = iso(await $.clock.now())
    const session = await $.session.id()
    const next: Stored = picked === 'look-again' ? { ...now, state: 'declined', declined: { at, session } } : { ...now, state: 'picked', picked: { picked, recommended: recommendedOf(now.offer), at, session } }
    await $.store.set(keyOf(id), next)
    const back = await storedOffer($, id)
    if (back?.state !== next.state) throw new Error(`the store did not keep it: read back, the offer is ${back === undefined ? 'gone' : `still ${back.state}`}`)
    if (chose(back) !== chosen) throw new Error(`the store did not keep it: read back, the offer holds ${chose(back)}`)
    kept = back
  } catch (err) {
    const said = await failed($, `record Dan's choice on offer ${id}`, `his choice of ${chosen} is not recorded`, err)
    return say(`${said} Dan chose ${chosen}, and it is not recorded as his pick. Tell him so in one line; then, where the offer still waits, ask him again with the same call: AskUserQuestion with ${call}`)
  }
  await decisionLine($, kept)
  return say(builds(kept))
}

type Answered = { readonly result?: unknown; readonly context?: readonly string[]; readonly deny?: unknown; readonly isError?: unknown }

/**
 * What the picker's catch answers when the hook was cut after Dan had answered: the dialog's own
 * result, with a line for the session, said to Dan too, on where his answer stands. The cut can
 * land before his choice reached the store, or after it and before its decisions line, so the
 * store is read to find which, and a line the store's pick lacks is written here. Nothing is
 * recorded from the dialog's result at this point: a hook that could not finish once is not
 * trusted to on a second try, and asking again costs him one more key.
 */
const unfinished = async <E, R extends Answered>($: EngineInterface, e: E, next: ((e: E) => R | Promise<R>) & Caught): Promise<R> => {
  const r = await next(e)
  const id = offerOf(e)
  if (r.deny !== undefined || r.isError || id === undefined || !ID.test(id)) return r
  const say = (text: string): R => ({ ...r, context: [...(r.context ?? []), text] })
  const cut = new Error(cutWhy(next.error))
  const neither = 'start on neither version on the strength of this answer. Tell Dan so in one line'
  let s: Stored | undefined
  try {
    s = await storedOffer($, id)
  } catch {
    const said = await failed($, `record Dan's answer on offer ${id}`, 'whether his answer is recorded is not known', cut)
    return say(`${said} So ${neither}, then send the same call again: an offer still waiting is asked again, and one already answered is refused naming his answer.`)
  }
  if (s === undefined || s.state === 'pending') {
    await event($, 'unanswered', { offer: id, why: 'hook-cut' })
    const said = await failed($, `record Dan's answer on offer ${id}`, 'his answer is not recorded', cut)
    const again = s === undefined ? `make the offer again with ${OFFER_TOOL}` : `ask him again with the same call: AskUserQuestion with ${JSON.stringify(askInput(id, pickerOf(s.offer)))}`
    return say(`${said} So ${neither}, then ${again}`)
  }
  const out = (r.result ?? {}) as AskResult
  const own = pickerOf(s.offer).question
  const shown = out.questions?.[0]?.question
  const gave = out.answers?.[typeof shown === 'string' ? shown : own] ?? out.answers?.[own]
  if (gave !== chose(s)) {
    const said = await failed($, `record Dan's answer on offer ${id}`, 'his answer in this dialog is not recorded', cut)
    return say(`${said} For the store holds ${chose(s)} for offer ${id}, and this dialog answered ${typeof gave === 'string' && gave.trim() ? gave : 'nothing the guard can read'}. So ${neither}, with both answers, and build what he then says.`)
  }
  let line: string
  try {
    const there = (await readRecords($, DECISIONS)).lines.some(l => l.offer === id && (l.kind === 'picked' || l.kind === 'declined'))
    line = there ? 'his choice was recorded before that' : (await decisionLine($, s)) ? `his choice stands in the guard's store and its ${DECISIONS} line, which was missing, is now written` : `his choice stands in the guard's store and its ${DECISIONS} line is still missing`
  } catch {
    line = `his choice stands in the guard's store, and whether ${DECISIONS} holds its line could not be read`
  }
  const said = await failed($, `finish answering after Dan's choice on offer ${id}`, line, cut)
  return say(`${said} ${builds(s)}`)
}

// The offer a picker asks about, by its source; undefined for a picker that is not the guard's.
const offerOf = (e: unknown): string | undefined => biggerOffer((e as AskInput | undefined)?.metadata?.source)

/** The offer feature, as register.ts lists it: the offer tool, and the two hooks that take an offer and ask Dan about one. */
export const offer = (on: On, tool: OffersTool) => {
  // A headless session has it too: a subagent makes an offer with it.
  tool({ name: 'offer', description: OFFER_DESCRIPTION, inputSchema: OFFER_SCHEMA, isDeferred: false })

  on('tool.call', { tool: OFFER_TOOL }, async ($, e) => {
    const refused = await $.modkit.screen(e)
    if (refused) return refused
    const x = e as unknown as Record<string, unknown>
    return takeOffer($, toolArgs(x), x.tool_use_id, typeof x.agentId === 'string' ? x.agentId : null)
  }).catch(($, e, next) => cutOwn(GUARD, next))

  // Dan's choice between the versions, asked in Claude Code's own dialog. The hook sends the
  // picker it worded from the stored offer, and reads his choice from the dialog's own result.
  // The hook hears every picker and judges only the guard's own, so its catch answers nothing for
  // any other: a picker that is not the guard's is never refused because this hook was cut.
  on('tool.call', { tool: 'AskUserQuestion' }, async ($, e, next) => {
    const id = offerOf(e)
    if (id === undefined) return next(e)
    if (!ID.test(id)) return { deny: `This source names no offer. Make the offer with ${OFFER_TOOL}; its answer hands you the call to ask with.` }
    if (e.agentId !== undefined) {
      await event($, 'picker-refused', { offer: id, why: 'subagent' })
      return { deny: 'Only the main session asks Dan which version to build. Stop, and hand both versions and the offer id back to the main session in your report.' }
    }
    let ready: Ready | Unready
    try {
      ready = await readied($, e as unknown as Record<string, unknown>, id)
    } catch (err) {
      // The mod's own failure never holds the dialog: it goes ahead as it was sent, and says so.
      const said = await failed($, `check the picker for offer ${id}`, 'the picker went ahead unchecked and its answer is not recorded', err)
      const r = await next(e)
      if (r.deny !== undefined || r.isError) return r
      return { ...r, context: [...(r.context ?? []), `${said} Whatever Dan answered here is not recorded as his pick. Tell him so in one line, and make the offer again with ${OFFER_TOOL}.`] }
    }
    if ('deny' in ready) {
      await event($, 'picker-refused', { offer: id, why: ready.why })
      return { deny: ready.deny }
    }
    // He decides on the words he reads, so the call is judged as the dialog will get it, by the
    // one check of text a person approves in a picker, before he is asked. What is judged is the
    // call's own arguments with the mod's picker in place: a key the engine carries beside them is
    // never drawn, and judged it would be counted as rows of the question.
    const sent = { ...e, questions: [ready.own] } as typeof e
    const unread = askFault({ ...toolArgs(e as unknown as Record<string, unknown>), questions: [ready.own] }, [], spareRows(ready.own))
    if (unread !== undefined) {
      await event($, 'picker-refused', { offer: id, why: 'unreadable' })
      return { deny: `${unread.what} would not reach Dan as written: ${unread.fault}. Nothing was asked and nothing is recorded. Make the offer again with ${OFFER_TOOL}, with that put right.` }
    }
    const r = await next(sent)
    if (r.deny !== undefined || r.isError) return r
    return recorded($, r, ready)
  }).catch(($, e, next) => cutCall(GUARD, e, next, { mine: () => offerOf(e) !== undefined, after: () => unfinished($, e, next) }))
}
