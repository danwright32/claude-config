// The offer feature: an offer of two versions of a job, the one Dan asked for and a bigger one,
// and the picker he chooses between them in. The first half is pure: what the offer tool takes, why
// it refuses one, and the picker worded from it. The second half is the tool and the dialog: it
// stores what readOffer gives back and asks Dan with what pickerOf words, so the text he reads and
// the fields on record are the same thing by construction.
//
// It holds and refuses no edit. What it refuses is its own tool's input and a picker under its own
// source. When the mod itself fails, the call goes ahead and a line says so to Dan, every time.
//
// What an offer's fields may hold, and how one lies in the store, is a format, and each format is
// a module of its own (offer-format-<n>.ts). A new offer is checked by the current format's module,
// and a stored one is read by the module of the format that wrote it, so what a new offer must
// satisfy can change without changing how an offer Dan already answered is read.
//
// A caller can rely on: offerProblem naming the faults of an input at once; readOffer giving the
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
import {
  ASKED,
  BIGGER,
  CEILING_LABELS,
  DIRECTIONS,
  KINDS_OF_WORK,
  OFFER_ID,
  RECOMMENDED,
  WHAT_IT_IS_FOR,
  isFields,
  readOffer2,
  readStored2,
  type Fields,
  type Offer,
  type Promises,
  type Recommended,
  type Stored2,
  type StoredPick,
} from './offer-format-2.ts'
import { readStored1, type Stored1 } from './offer-format-1.ts'
import { DECISIONS, event, headlessOf, logged, readRecords } from './records.ts'
import { fault, step } from './step.ts'

// The lists of the format a new offer is taken under, for the tool's schema and for whoever reads
// the tool from outside.
export { CEILING_LABELS, DIRECTIONS, KINDS_OF_WORK, RECOMMENDED, WHAT_IT_IS_FOR }
export type { Offer }
/** The offer of any format the store can hold: what a function handed a stored offer takes. */
export type AnyOffer = Stored['offer']
type AnyVersion = AnyOffer['asked']

export type Picker = { question: string; header: string; options: { label: string; description: string }[]; multiSelect: false }
/** What Dan's choice of an answer means. `look-again` is his refusal of "no bigger version", and is no pick. */
export type Picked = StoredPick | 'look-again'

// ---- What the tool takes ----

const words = (description: string) => ({ type: 'string', description })
const count = (description: string) => ({ type: 'integer', minimum: 0, description })
const versionProperties = (v: string) => ({
  what: words(`What ${v} does, in one sentence.`),
  size: { type: 'object', description: `The size of ${v}, as two whole numbers.`, properties: { files: count('How many files it changes.'), lines: count('About how many lines it changes.') } },
  risk: words(`What could go wrong with ${v}.`),
  removes: { type: 'array', items: { type: 'string' }, description: `What ${v} takes away that people use, one entry each; an empty list when it takes nothing away.` },
  removesPaths: {
    type: 'array',
    items: { type: 'string' },
    description: `The path of each file ${v} deletes, written from the root of the repository exactly as git names it, one file to an entry; an empty list when it deletes no file. At the merge, a deleted file whose exact path is not in this list is asked about: a folder, a pattern, a file's name alone or a sentence under removes covers no file.`,
  },
  recurringCost: words(`Any new cost of ${v} that recurs (a scheduled job, a paid service, upkeep somebody must do); "none" when there is none.`),
  safetyControls: words(`The security, permission, compliance or data safety controls ${v} touches; "none touched" when it touches none.`),
})

/**
 * The offer tool's input, its fields in the order they are to be written: the evidence (the labels,
 * each version, what the ceiling rests on) before the two verdicts (the reason, then which version
 * is recommended), so the recommendation is written after what it rests on. Only a field every
 * offer carries is marked required here: which of the rest an offer needs depends on its kind, and
 * a missing one is refused in words that name it, on a line of the events file.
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
  'Each version states its size, its risk, what it removes, the path of each file it deletes, any new recurring cost and the safety controls it touches; the bigger one also states what its ceiling rests on, whether that was measured or estimated, and what it promises. ' +
  'Write the fields in the order given, the recommendation last. Where the version asked for is already at its ceiling, send noBigger with why, in place of bigger. ' +
  'An offer with a field missing, a label outside its list, a size that is not numbers, or a reason that says nothing is refused and nothing is stored. ' +
  'An accepted offer is stored, and the answer hands you the exact AskUserQuestion call to make: the guard words that picker itself and refuses any other text under its source. ' +
  'Only Dan choosing an answer in that dialog records a pick.'

// ---- Why an offer is refused ----

// What a new offer must satisfy: the checks of the format it will be stored under, and that each
// of its texts would reach Dan as written on the screen of the day. A phase that tightens a rule
// adds a format, as docs/mods-design.md ("How a later part is added") lists, and leaves the module
// of a format already stored as it is.
const read = (input: unknown) => readOffer2(input, text => shownFault(text))

const refusal = (problems: readonly string[]): string =>
  `The bigger is better guard refused this offer: ${problems.join('; ')}. Nothing was stored. Put ${problems.length === 1 ? 'that' : 'each of those'} right and send the whole offer again.`

/** Why an input is no offer, naming its fields at fault, or undefined when it is one. */
export const offerProblem = (input: unknown): string | undefined => {
  const { offer, problems } = read(input)
  return offer !== undefined ? undefined : refusal(problems)
}

/** The offer an input holds, its texts trimmed. Throws, in offerProblem's words, where the input is none. */
export const readOffer = (input: unknown): Offer => {
  const { offer, problems } = read(input)
  if (offer === undefined) throw new Error(refusal(problems))
  return offer
}

// ---- The picker ----

const many = (n: number, one: string) => `${n} ${one}${n === 1 ? '' : 's'}`

type Line = { path?: string; text: string }
const DELETES_LINE = '  Deletes files: '
// A version that lists no path has no line for them: an offer of a format without the list is
// worded as its own format worded it, to the character, and an offer that deletes no file keeps
// the row for a fact that says something.
const deletesLines = (key: 'asked' | 'bigger', v: AnyVersion): Line[] =>
  'removesPaths' in v && v.removesPaths.length ? [{ path: `${key}.removesPaths`, text: `${DELETES_LINE}${v.removesPaths.join('; ')}` }] : []
const versionLines = (key: 'asked' | 'bigger', name: string, v: AnyVersion): Line[] => [
  { path: `${key}.what`, text: `${name}: ${v.what}` },
  { path: `${key}.size`, text: `  Size: ${many(v.size.files, 'file')}, about ${many(v.size.lines, 'line')}` },
  { path: `${key}.risk`, text: `  Risk: ${v.risk}` },
  { path: `${key}.removes`, text: `  Removes: ${v.removes.length ? v.removes.join('; ') : 'nothing'}` },
  ...deletesLines(key, v),
  { path: `${key}.recurringCost`, text: `  New recurring cost: ${v.recurringCost}` },
  { path: `${key}.safetyControls`, text: `  Safety controls: ${v.safetyControls}` },
]
const promiseLine = (p: Promises): string => `  Promises: ${p.text}${p.number !== undefined ? ` (target ${p.number} ${p.unit ?? ''}, ${p.direction ?? ''} is better)` : ''}`

const ASKED_NAME = 'As asked'
const BIGGER_NAME = 'Bigger'

// Every line of the question, each beside the field it words, so a refusal can name the field
// that runs long. What a version removes and what it newly costs each have a line of their own in
// both versions, and the files it deletes have one where it lists any. A field is worded here and
// nowhere else, so the picker and a refusal that names the field cannot come to word it
// differently. The lines for what the ceiling rests on and for the reason begin as mod-kit's
// hooks/biggerisbetter.ts says, which is how their second rows are found (biggerSpareRows).
const linesOf = (offer: AnyOffer): Line[] => {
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
export const pickerOf = (offer: AnyOffer): Picker => {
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
 * rows go, with a count of them above the row of keys, and the answers stay in view. The picker
 * of an offer of two versions never fits whole: its question's rows, its answers' rows and
 * DIALOG_OWN_ROWS come to more than WINDOW_ROWS even where no line of the question wraps. What is
 * hidden first is the line of labels and the start of the version Dan asked for.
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
 * none for any other line. Read from the question by mod-kit's biggerSpareRows, the shared
 * reader, so the rows allowed here cannot differ from the rows another guard allows this picker.
 */
export const spareRows = (picker: Picker): number => biggerSpareRows(`${BIGGER_IS_BETTER_SOURCE}:`, picker.question)

/**
 * Why the picker for an offer would not reach Dan as written, or undefined when it would: mod-kit's
 * askFault, the shared check of a picker, with the picker's spare rows, asked before the offer is
 * stored, so an offer that could never be asked about is refused while the session can still
 * shorten it.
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
export const pickedBy = (offer: AnyOffer, label: string): Picked | undefined => {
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
// An offer's id is its own call's id.
const ID = OFFER_ID

const msg = (err: unknown) => errorText(err, MOD)
const iso = (ms: number) => new Date(ms).toISOString()
// A field as a sentence quotes it inside its own punctuation.
const bare = (text: string) => text.replace(/[.\s]+$/, '')
// Words Dan typed into the dialog, said back in a line the guard words: enough to tell which
// answer is meant, since the dialog's own result carries them whole to the session.
const CLIPPED_MAX = 80
const clipped = (text: string) => (text.length > CLIPPED_MAX ? `${text.slice(0, CLIPPED_MAX - 3)}...` : text)

/**
 * The format an offer is stored under now. A stored offer names the format that wrote it (`v`)
 * and is read by that format's module and no other, so a rule a later format adds cannot unread an
 * offer Dan already answered. A format's module is never edited once offers are stored under it:
 * a rule that changes is a new format, and docs/mods-design.md ("How a later part is added") lists
 * every change adding one takes in this file, the Stored alias and the imports from the format
 * modules among them. tests/stored-format-<n>.ts holds offers as format n wrote them, read back
 * under test.
 */
export const STORED_FORMAT = 2
/** An offer as the store holds it, under `offer:<id>`, written by any format this version reads. */
export type Stored = Stored1 | Stored2
const keyOf = (id: string) => `offer:${id}`
const recommendedOf = (offer: AnyOffer): Recommended => ('bigger' in offer ? offer.recommended : 'none-bigger')

type StoredReader = (id: string, kept: unknown) => { stored: Stored } | { unread: string }

// One reader a format, each its format module's own function with nothing put around it, so a
// stored offer is judged by nothing a new offer is checked with.
const STORED_READERS: ReadonlyMap<number, StoredReader> = new Map<number, StoredReader>([[1, readStored1], [2, readStored2]])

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
  const read = reader(id, x)
  if ('unread' in read) throw new Error(`what the store holds under ${keyOf(id)} no longer reads as an offer: ${read.unread}`)
  return read.stored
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
  const worded = await step($, `word the decisions line for Dan's choice on offer ${s.id}`, `his choice stands in the guard's store and is missing from ${DECISIONS}`, async () => {
    if (s.state === 'picked' && s.picked !== undefined) Object.assign(rest, { picked: s.picked.picked, recommended: s.picked.recommended })
    Object.assign(rest, { label: chose(s), question: pickerOf(s.offer).question })
  })
  if ('said' in worded) return false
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
  const storing = await step($, 'store the offer', 'nothing was stored', async (): Promise<{ deny: string } | undefined> => {
    const before = await storedOffer($, id)
    if (before !== undefined && before.state !== 'pending') return { deny: `${answered(before)} Nothing was changed${before.state === 'declined' ? `: ${declinedMeans(id)}` : '. A new job gets a new offer.'}` }
    const kept: Stored = { v: STORED_FORMAT, id, state: 'pending', at: iso(await $.clock.now()), session: await $.session.id(), headless: await headlessOf($), agent, offer }
    await $.store.set(keyOf(id), kept)
    const back = await storedOffer($, id)
    if (back === undefined || back.state !== 'pending') throw new Error('the store did not keep it')
    return undefined
  })
  if ('said' in storing) return { deny: `${storing.said} Send the offer again, and if it fails again tell Dan.` }
  if (storing.value !== undefined) return storing.value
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
      return say(`Dan typed "${clipped(chosen)}" instead of choosing, so nothing is recorded, and ${parts.still}; mod-kit could not tell him so (${msg(err)}). Tell him that in one line, answer what he said, then ${parts.again}.`)
    }
  }
  const recorded = await step($, `record Dan's choice on offer ${id}`, `his choice of ${chosen} is not recorded`, async () => {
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
    return back
  })
  if ('said' in recorded)
    return say(`${recorded.said} Dan chose ${chosen}, and it is not recorded as his pick. Tell him so in one line; then, where the offer still waits, ask him again with the same call: AskUserQuestion with ${call}`)
  const kept: Stored = recorded.value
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
  // A read that fails is said as the cut it follows, which is what left his answer unrecorded.
  const read = await step($, `record Dan's answer on offer ${id}`, 'whether his answer is recorded is not known', () => storedOffer($, id).catch(() => Promise.reject(cut)))
  if ('said' in read) return say(`${read.said} So ${neither}, then send the same call again: an offer still waiting is asked again, and one already answered is refused naming his answer.`)
  const s: Stored | undefined = read.value
  if (s === undefined || s.state === 'pending') {
    await event($, 'unanswered', { offer: id, why: 'hook-cut' })
    const said = await fault($, `record Dan's answer on offer ${id}`, 'his answer is not recorded', cut)
    const again = s === undefined ? `make the offer again with ${OFFER_TOOL}` : `ask him again with the same call: AskUserQuestion with ${JSON.stringify(askInput(id, pickerOf(s.offer)))}`
    return say(`${said} So ${neither}, then ${again}`)
  }
  const out = (r.result ?? {}) as AskResult
  const own = pickerOf(s.offer).question
  const shown = out.questions?.[0]?.question
  const gave = out.answers?.[typeof shown === 'string' ? shown : own] ?? out.answers?.[own]
  if (gave !== chose(s)) {
    const said = await fault($, `record Dan's answer on offer ${id}`, 'his answer in this dialog is not recorded', cut)
    return say(`${said} For the store holds ${chose(s)} for offer ${id}, and this dialog answered ${typeof gave === 'string' && gave.trim() ? clipped(gave) : 'nothing the guard can read'}. So ${neither}, with both answers, and build what he then says.`)
  }
  let line: string
  try {
    const there = (await readRecords($, DECISIONS)).lines.some(l => l.offer === id && (l.kind === 'picked' || l.kind === 'declined'))
    line = there ? 'his choice was recorded before that' : (await decisionLine($, s)) ? `his choice stands in the guard's store and its ${DECISIONS} line, which was missing, is now written` : `his choice stands in the guard's store and its ${DECISIONS} line is still missing`
  } catch {
    line = `his choice stands in the guard's store, and whether ${DECISIONS} holds its line could not be read`
  }
  const said = await fault($, `finish answering after Dan's choice on offer ${id}`, line, cut)
  return say(`${said} ${builds(s)}`)
}

// The offer a picker asks about, by its source; undefined for a picker that is not the guard's.
const offerOf = (e: unknown): string | undefined => biggerOffer((e as AskInput | undefined)?.metadata?.source)

/** The offer feature: the offer tool, the hook that takes an offer, and the hook that asks Dan about one. */
export const offer = (on: On, tool: OffersTool) => {
  // A headless session has it too: a subagent makes an offer with it.
  tool({ name: 'offer', description: OFFER_DESCRIPTION, inputSchema: OFFER_SCHEMA })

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
    const checked = await step($, `check the picker for offer ${id}`, 'the picker went ahead unchecked and its answer is not recorded', () => readied($, e as unknown as Record<string, unknown>, id))
    if ('said' in checked) {
      // The mod's own failure never holds the dialog: it goes ahead as it was sent, and says so.
      const r = await next(e)
      if (r.deny !== undefined || r.isError) return r
      return { ...r, context: [...(r.context ?? []), `${checked.said} Whatever Dan answered here is not recorded as his pick. Tell him so in one line, and make the offer again with ${OFFER_TOOL}.`] }
    }
    const ready: Ready | Unready = checked.value
    if ('deny' in ready) {
      await event($, 'picker-refused', { offer: id, why: ready.why })
      return { deny: ready.deny }
    }
    // He decides on the words he reads, so the call is judged as the dialog will get it, by
    // mod-kit's askFault, before he is asked. What is judged is the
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
