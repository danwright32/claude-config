import type { EngineInterface, On, ToolCallResult } from 'claude-code'
import { LEFT_OPEN, dialogClosed, dialogOpened, elsewhereSaid, type Dialog, type Process } from './asking.ts'
import { ASKED_NAME, BIGGER_NAME, GUARD, GUARD_SAID, MOD, loadFirst, type OffersTool } from './feature.ts'
import { cutCall, cutRefusal, cutWhy, type Caught } from './mod-kit/hold.ts'
import { answerLabels, comparedFact, joinedLines, questionText, recommendLine, shownLabel, type Value } from './mod-kit/questionlayout.ts'
import { MAX_QUESTION_ROWS, askFault, rowsAt, shownFault } from './mod-kit/shown.ts'
import { AT_CEILING_LINE, BIGGER_IS_BETTER_SOURCE, biggerOffer, biggerSpareRows } from './mod-kit/biggerisbetter.ts'
import { writtenLater } from './kept-values.ts'
import { errorText } from './mod-kit/skew.ts'
import { COST_KIND, COST_KINDS, SENT_TO, byStanding, machineTimeOf, settledPick, standingFor, standingSince, whoChose, type ByStanding, type CostKinds, type SentTo } from './standing-answers.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
import { readStored1, type Stored1 } from './offer-format-1.ts'
import { readStored2, type Stored2 } from './offer-format-2.ts'
import { readStored3, type Stored3 } from './offer-format-3.ts'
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
  readOffer4,
  readStored4,
  type Asking,
  type Fields,
  type Offer,
  type Recommended,
  type Stored4,
  type StoredPick,
  type TwoVersions,
} from './offer-format-4.ts'
import { documentOf, pageOf, pageTitle } from './page.ts'
import { NOT_SHOWN_LINES, keepPageState, notShown, pageState, type NotShownWhy, type PageState } from './page-state.ts'
import { ARTIFACT, PUBLISH_FILES, PUBLISH_VERSION, formFor, ofFamilies, routeOf, unlisted, type PageForm } from './publishing.ts'
import { DECISIONS, TooOld, event, headlessOf, logged, readRecords, replacedSaid, writePage, type Replaced } from './records.ts'
import { keepReplaced } from './replaced.ts'
import { fault, step, unkept } from './step.ts'
import { reads } from './settled.ts'
import { TRIES, readAt, setAt, versioned } from './versions.ts'

// The lists of the format a new offer is taken under, for the tool's schema and for whoever reads
// the tool from outside.
export { CEILING_LABELS, DIRECTIONS, KINDS_OF_WORK, RECOMMENDED, WHAT_IT_IS_FOR }
export type { Offer }
/** The offer of any format the store can hold: what a picker is worded from and an answer is read against. */
export type AnyOffer = Stored['offer']
type AnyVersion = AnyOffer['asked']

export type Picker = { question: string; header: string; options: { label: string; description: string }[]; multiSelect: false }
/**
 * What Dan's choice of an answer means. `look-again` is his refusal of "no bigger version", and
 * `explain` his asking for the page that explains the two versions: neither is a pick.
 */
export type Picked = StoredPick | 'look-again' | 'explain'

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
  [COST_KIND]: {
    type: 'string',
    enum: [...COST_KINDS],
    description:
      `What kind of cost that is, needed beside any cost but "none": "machine time" where it is only more time of a machine, a check or a model on something already paid for whatever its use, such as this Mac or a plan with no charge by use; ` +
      `"new spending" where anything adds to a bill, such as a paid service, a higher plan or checks billed by the minute; "upkeep" where a person must keep doing something. ` +
      `A cost of more than one kind is the first of new spending, upkeep and machine time that it is, and a cost of machine time says the amount of time or the count of runs, checks or readings it is and nothing else, such as "About 3 min of check time per gate run", ` +
      `in the fixed words the bigger-is-better skill lists under "Wording a cost of machine time", which hold no name of a thing, a service or a person: ` +
      `an offer whose cost of machine time holds any other word is refused, naming the word it stops at, so word it that way or say its true kind, and never leave a cost out to pass. It is kept beside the offer, never in it.`,
  },
  safetyControls: words(`The security, permission, compliance or data safety controls ${v} touches; "none touched" when it touches none.`),
})
// What each of two versions is explained by. An offer of no bigger version carries none of these.
const explainedProperties = (v: string) => ({
  change: words(`With bigger only, and only where there is a figure both versions start from: the change ${v} makes from it, such as "10% faster".`),
  plan: words(`With bigger only: the plan of ${v} in plain words, for someone who does not write code. At most 600 characters.`),
  breaks: words(`With bigger only: what could break with ${v}, in a few words.`),
  noticedBy: words(`With bigger only: who would notice if ${v} broke that, in words that complete "noticed by".`),
})
const figureProperties = (what: string) => ({
  text: words(`${what}, in words.`),
  number: { type: 'number', description: 'Where it is a number, the number, in the unit of the number the bigger version promises.' },
})

/**
 * The offer tool's input, its fields in the order they are to be written: the evidence (the labels,
 * the job, each version, what the ceiling rests on) before the two verdicts (the reason, then which
 * version is recommended), so the recommendation is written after what it rests on. Only a field
 * every offer carries is marked required here: which of the rest an offer needs depends on its
 * kind, and a missing one is refused in words that name it, on a line of the events file.
 */
export const OFFER_SCHEMA = {
  type: 'object',
  properties: {
    kindOfWork: { type: 'string', enum: [...KINDS_OF_WORK], description: 'The kind of work this job is.' },
    whatItIsFor: { type: 'string', enum: [...WHAT_IT_IS_FOR], description: 'What the work is for.' },
    sentTo: {
      type: 'string',
      enum: [...SENT_TO],
      description: 'Where messages the job sends go, needed with whatItIsFor alert or automated message and left out where the job sends none: "our own Slack" where every message either version sends is posted in our own Slack and nowhere else, and "anywhere else" where any of it goes to a customer or by email, text, letter, push, page, phone call or another app. It is kept beside the offer, never in it.',
    },
    replaces: words(
      'Only where this is a job offered again: the id of the earlier offer of this session whose bigger version Dan picked and under which nothing was claimed or dispatched. It is kept beside the offer, never in it, and an id that names no such pick is refused.',
    ),
    subject: words('With bigger only: what the job is, in words that complete "Two versions of", such as "making the report page faster".'),
    now: {
      type: 'object',
      description: 'With bigger only, and only where there is one: the figure both versions start from, such as "4.1 s".',
      properties: figureProperties('The figure both versions start from'),
    },
    asked: {
      type: 'object',
      description: 'The version Dan asked for, as he asked for it and not made weaker. Every field is needed, but for change.',
      properties: {
        ...versionProperties(ASKED),
        gets: { type: 'object', description: `With bigger only: what ${ASKED} gets once built, such as "Loads in 3.7 s".`, properties: figureProperties(`What ${ASKED} gets`) },
        ...explainedProperties(ASKED),
      },
    },
    bigger: {
      type: 'object',
      description: 'The bigger version: the best this job could realistically be. Every field is needed, but for change. Leave it out only when sending noBigger.',
      properties: {
        ...versionProperties(BIGGER),
        ...explainedProperties(BIGGER),
        ceilingBasis: words('What the ceiling rests on: what was measured, read or counted to know this is the best the job could realistically be. Write it before the label below.'),
        ceilingLabel: { type: 'string', enum: [...CEILING_LABELS], description: 'Whether that basis was measured or is an estimate.' },
        promises: {
          type: 'object',
          description: 'What the bigger version promises once built. Dan reads its text as what the bigger version gets, beside what the version he asked for gets.',
          properties: {
            text: words('The promise in words, such as "Loads in 0.6 s".'),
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
  'Each version states its size, its risk, what it removes, the path of each file it deletes, any new recurring cost with what kind of cost it is, and the safety controls it touches; the bigger one also states what its ceiling rests on, whether that was measured or estimated, and what it promises. ' +
  'An offer of two versions also says what the job is, what the version asked for gets, the figure both start from and each change from it where there is one, and for each version its plan in plain words, what could break and who would notice. ' +
  'Dan reads the risk, the recurring cost, what each version takes away, the files it deletes and what each gets as a line for each version under the name of the fact, so keep each of those to a few words: an offer whose lines are too tall for his window is refused. ' +
  'Write the fields in the order given, the recommendation last. Where the version asked for is already at its ceiling, send noBigger with why, in place of bigger. ' +
  'An offer with a field missing, a label outside its list, a size that is not numbers, or a reason that says nothing is refused and nothing is stored. ' +
  'An accepted offer is stored, and the answer hands you the exact AskUserQuestion call to make: the guard words that picker itself and refuses any other text under its source. ' +
  'Where his standing answer covers the offer (the recommended version can be undone, costs nothing new but machine time on something already paid for, deletes no file, takes away nothing the other version keeps, touches no safety control and is neither a visual design nor a job that sends a message anywhere but our own Slack), the recommended version is taken for him, he is not asked, and the answer says so; an offer sent with replaces is always asked. ' +
  'Everywhere else only Dan choosing a version in that dialog records a pick. Where he chooses Explain in a page, the guard writes the page and says what to do with it, and the same call is asked again. ' +
  'Where the job was offered before in this session, Dan picked its bigger version and nothing was built under that pick, say so with replaces: once he answers this offer, that earlier pick no longer counts as one still to be built. Where he wants the version his standing answer did not take, send the offer again with replaces naming it, whichever version was taken.'

// ---- Why an offer is refused ----

// What a new offer must satisfy: the checks of the format it will be stored under, and that each
// of its texts would reach Dan as written on the screen of the day. A phase that tightens a rule
// adds a format, as docs/mods-design.md ("How a later part is added") lists, and leaves the module
// of a format already stored as it is.
const read = (input: unknown): ReturnType<typeof readOffer4> => {
  const r = readOffer4(input, text => shownFault(text))
  if (r.offer === undefined || !('bigger' in r.offer) || r.offer.now !== undefined) return r
  // A version's change is its change from the figure both start from, so a new offer gives one only
  // beside that figure. The format's own reader takes one alone, and an offer stored that way is
  // still read by it.
  const { asked, bigger } = r.offer
  const alone = [...(asked.change !== undefined ? ['asked'] : []), ...(bigger.change !== undefined ? ['bigger'] : [])]
  if (!alone.length) return r
  return { problems: alone.map(v => `"${v}.change" is given and "now" is not: a version's change is its change from the figure both versions start from, so give "now" or leave the change out`) }
}

const refusal = (problems: readonly string[]): string =>
  `The bigger is better guard refused this offer: ${problems.join('; ')}. Nothing was stored. Put ${problems.length === 1 ? 'that' : 'each of those'} right and send the whole offer again.`

/** Why an input is no offer, naming its fields at fault, or undefined when it is one. */
export const offerProblem = (input: unknown): string | undefined => {
  const { offer, problems } = read(input)
  return offer !== undefined ? undefined : refusal(problems)
}

export const refusalWith = (beside: readonly string[], input: unknown): string => {
  const { offer, problems } = read(input)
  return refusal(offer === undefined ? [...beside, ...problems] : beside)
}

/** The offer an input holds, its texts trimmed. Throws, in offerProblem's words, where the input is none. */
export const readOffer = (input: unknown): Offer => {
  const { offer, problems } = read(input)
  if (offer === undefined) throw new Error(refusal(problems))
  return offer
}

// ---- The picker ----

const many = (n: number, one: string) => `${n} ${one}${n === 1 ? '' : 's'}`

type OneVersion = Extract<AnyOffer, { noBigger: unknown }>
type Two = Exclude<AnyOffer, OneVersion>
// The paths a version lists among the files it deletes: none where its format holds no such list.
const pathsOf = (v: AnyVersion): readonly string[] => ('removesPaths' in v ? v.removesPaths : [])

/**
 * Whether every version of an offer says it takes nothing away and deletes no file, by its own two
 * lists. A version stored before offers listed the files they delete does not say it deletes none,
 * so its offer is not one that removes nothing.
 */
export const removesNothing = (offer: AnyOffer): boolean => {
  const versions: AnyVersion[] = 'bigger' in offer ? [offer.asked, offer.bigger] : [offer.asked]
  return versions.every(v => v.removes.length === 0 && 'removesPaths' in v && v.removesPaths.length === 0)
}

// ---- The picker of an offer of no bigger version ----

type Line = { path?: string; text: string }
const DELETES_LINE = '  Deletes files: '
// A version that lists no path has no line for them: an offer of a format without the list is
// worded as its own format worded it, to the character, and an offer that deletes no file keeps
// the row for a fact that says something.
const deletesLines = (v: AnyVersion): Line[] => (pathsOf(v).length ? [{ path: 'asked.removesPaths', text: `${DELETES_LINE}${pathsOf(v).join('; ')}` }] : [])
// Every line of the question, each beside the field it words, so a refusal can name the field
// that runs long. The files the version deletes have a line where it lists any. A field is worded
// here and nowhere else, so the picker and a refusal that names the field cannot come to word it
// differently. The line for what the ceiling rests on begins as mod-kit's hooks/biggerisbetter.ts
// says, which is how its second row is found (biggerSpareRows).
const oneVersionLines = (offer: OneVersion): Line[] => {
  const v: AnyVersion = offer.asked
  return [
    { text: `No bigger version (${offer.kindOfWork}, ${offer.whatItIsFor}). Go ahead?` },
    { path: 'asked.what', text: `${ASKED_NAME}: ${v.what}` },
    { path: 'asked.size', text: `  Size: ${many(v.size.files, 'file')}, about ${many(v.size.lines, 'line')}` },
    { path: 'asked.risk', text: `  Risk: ${v.risk}` },
    { path: 'asked.removes', text: `  Removes: ${v.removes.length ? v.removes.join('; ') : 'nothing'}` },
    ...deletesLines(v),
    { path: 'asked.recurringCost', text: `  New recurring cost: ${v.recurringCost}` },
    { path: 'asked.safetyControls', text: `  Safety controls: ${v.safetyControls}` },
    { path: 'noBigger.basis', text: `${AT_CEILING_LINE}${offer.noBigger.basis}` },
  ]
}
const ONE_VERSION_ANSWERS = [
  { chose: 'none-bigger-confirmed', label: 'Go ahead as asked' },
  { chose: 'look-again', label: 'Look for a bigger version' },
] as const

// ---- The picker of an offer of two versions ----

const EXPLAIN_NAME = 'Explain in a page'
const NAMES = { asked: ASKED_NAME, bigger: BIGGER_NAME } as const
// What a version's Takes away line says when only the other version takes something away.
const TAKES_NOTHING = 'nothing'

// An offer the page can be drawn from: one of two versions that holds each plan. An offer of two
// versions stored before a plan was asked for holds none, and is offered no page.
const explainable = (offer: Two): offer is TwoVersions => 'subject' in offer

// The answers of an offer of two versions, each with what choosing it means.
const twoAnswers = (offer: Two): { chose: 'asked' | 'bigger' | 'explain'; label: string }[] => [
  { chose: 'asked', label: ASKED_NAME },
  { chose: 'bigger', label: BIGGER_NAME },
  ...(explainable(offer) ? [{ chose: 'explain' as const, label: EXPLAIN_NAME }] : []),
]

// What one version says of a fact, beside the field it words.
type Told = { path: string; value: Value }
type VersionFact = { label: string; labelPath?: string; only?: string; asked: Told; bigger: Told }
// The one field a fact is there for, where only one version has anything to say of it.
const onlyFor = (asked: boolean, bigger: boolean, field: string): { only?: string } => (asked === bigger ? {} : { only: `${asked ? 'asked' : 'bigger'}.${field}` })

// What a version's Deletes line says when only the other version deletes a file.
const DELETES_NOTHING = 'no file'
// How many of a version's deleted files the picker names by path where a page lists every one.
const DELETES_NAMED = 2

// Every fact of an offer of two versions, what each version says of it beside the field it words,
// so a refusal can name the field that runs long. What a version takes away is a fact, the first,
// only where either version takes something away, and the files a version deletes are the fact
// under it only where either version lists one. That fact counts a version's files and names the
// first of them, so a long list makes the picker no taller; an offer with no page to list the rest
// names every one. What the bigger version gets is its promise, with the change from the figure
// both start from after it, and that figure stands in the fact's label. A field is worded here and
// nowhere else.
const versionFacts = (offer: Two): VersionFact[] => {
  const { asked, bigger } = offer
  const takes = (key: 'asked' | 'bigger', v: AnyVersion): Told => ({ path: `${key}.removes`, value: v.removes.length ? v.removes : TAKES_NOTHING })
  const deletes = (key: 'asked' | 'bigger', v: AnyVersion): Told => {
    const paths = pathsOf(v)
    const named = explainable(offer) ? paths.slice(0, DELETES_NAMED) : paths
    const more = paths.length - named.length
    return { path: `${key}.removesPaths`, value: paths.length ? `${many(paths.length, 'file')}: ${named.join(', ')}${more ? ` and ${more} more` : ''}` : DELETES_NOTHING }
  }
  const now = explainable(offer) ? offer.now : undefined
  const result = (text: string, change: string | undefined): string => (change === undefined ? text : `${text} (${change})`)
  return [
    ...(asked.removes.length || bigger.removes.length
      ? [{ label: 'Takes away', ...onlyFor(asked.removes.length > 0, bigger.removes.length > 0, 'removes'), asked: takes('asked', asked), bigger: takes('bigger', bigger) }]
      : []),
    ...(pathsOf(asked).length || pathsOf(bigger).length
      ? [{ label: 'Deletes', ...onlyFor(pathsOf(asked).length > 0, pathsOf(bigger).length > 0, 'removesPaths'), asked: deletes('asked', asked), bigger: deletes('bigger', bigger) }]
      : []),
    { label: 'Risk', asked: { path: 'asked.risk', value: asked.risk }, bigger: { path: 'bigger.risk', value: bigger.risk } },
    { label: 'Recurring cost', asked: { path: 'asked.recurringCost', value: asked.recurringCost }, bigger: { path: 'bigger.recurringCost', value: bigger.recurringCost } },
    {
      label: now === undefined ? 'You get' : `You get (now ${now.text})`,
      labelPath: 'now.text',
      asked: { path: 'asked.gets', value: 'gets' in asked ? result(asked.gets.text, asked.change) : '' },
      bigger: { path: 'bigger.promises', value: result(bigger.promises.text, 'change' in bigger ? bigger.change : undefined) },
    },
  ]
}

const SAID_ELSEWHERE = { 'asked.risk': 'risk', 'asked.recurringCost': 'recurringCost', 'asked.gets': 'gets' } as const

/**
 * What an offer of two versions says of Risk, Recurring cost and You get, each by its field, under
 * the label and in the words the picker gives it. For a question outside the offer that names the
 * same facts.
 */
export const versionsSaid = (offer: Two): { field: 'risk' | 'recurringCost' | 'gets'; label: string; asked: string; bigger: string }[] =>
  versionFacts(offer).flatMap(f => {
    const field = (SAID_ELSEWHERE as Record<string, 'risk' | 'recurringCost' | 'gets' | undefined>)[f.asked.path]
    const { value: asked } = f.asked
    const { value: bigger } = f.bigger
    return field === undefined || typeof asked !== 'string' || typeof bigger !== 'string' ? [] : [{ field, label: f.label, asked, bigger }]
  })

// The two versions of a fact as the shared layout takes them, each under its name.
const sidesOf = (f: VersionFact) => [{ name: ASKED_NAME, value: f.asked.value }, { name: BIGGER_NAME, value: f.bigger.value }] as const

const twoVersionsQuestion = (offer: Two): string =>
  questionText({ facts: versionFacts(offer).map(f => comparedFact(f.label, ...sidesOf(f))), recommend: { label: NAMES[offer.recommended], why: offer.reason }, fit: TWO_VERSION_ROWS })

/**
 * The picker for an offer, worded from its fields and, where a page Dan asked for was not shown,
 * from why it was not (`unshown`, below). Each fact of two versions is
 * its label, then a line for each version that starts with the version's name, laid out by
 * mod-kit's hooks/questionlayout.ts so it reads the same in the terminal and on the phone, with
 * the recommendation under the facts, and the recommended answer stands first. Where the question
 * would then take more than TWO_VERSION_ROWS, the layout joins each label to its lines, and then
 * closes the facts up, so a label's own row and a blank line never cost the window a fact. An
 * offer of no bigger version has its facts one to a line. No answer carries a description: Claude Code's
 * dialog draws a line break inside a description as a replacement mark and runs the lines together
 * (seen drawn in 2.1.334), so a fact could not have a line of its own there.
 *
 * `unshown` is why the page Dan asked for was not shown, where it was not. The picker then holds
 * every fact as before, ends on the line that says so and why, directly under the recommendation,
 * and has no answer that asks for the page: that answer's row is the row the line takes, so the
 * question's first line stays where it was in the window. An offer with no page to ask for is
 * worded the same with or without it.
 */
export const pickerOf = (offer: AnyOffer, unshown?: NotShownWhy): Picker => {
  if ('noBigger' in offer)
    return { question: oneVersionLines(offer).map(l => l.text).join('\n'), header: 'One version', options: ONE_VERSION_ANSWERS.map(a => ({ label: a.label, description: '' })), multiSelect: false }
  if (unshown !== undefined && explainable(offer)) {
    // The same picker, to the character, with the line under it and the page's answer taken out.
    const plain = pickerOf(offer)
    return { ...plain, question: `${plain.question}\n${NOT_SHOWN_LINES[unshown]}`, options: plain.options.filter(o => o.label !== EXPLAIN_NAME) }
  }
  return { question: twoVersionsQuestion(offer), header: 'Two versions', options: answerLabels(twoAnswers(offer), offer.recommended).map(label => ({ label, description: '' })), multiSelect: false }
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
/** The dialog's own rows that stand above the question: a blank row, a rule, the chip, a blank row. */
export const ROWS_ABOVE_QUESTION = 4
// The answers under the facts of two versions: each version and the page that explains them.
const TWO_VERSION_ANSWERS = 3
/**
 * The rows the facts of two versions and the recommendation may take over those answers: the most
 * that leave the question's first line in the window. pickerFault refuses by pickerRows, which
 * tests/offer-picker.test.ts holds to this number.
 */
export const TWO_VERSION_ROWS = WINDOW_ROWS - DIALOG_OWN_ROWS - TWO_VERSION_ANSWERS + ROWS_ABOVE_QUESTION

/**
 * The rows a picker takes as the dialog draws it, and how many of them a window of WINDOW_ROWS
 * leaves above its top edge. The dialog cuts from the top: its own rows above the question go
 * first, then the question's first rows, with a count of them above the row of keys, and the
 * answers stay in view. So the question's first row is in view while no more than
 * ROWS_ABOVE_QUESTION are hidden.
 */
export const pickerRows = (picker: Picker): { question: number; options: number; dialog: number; total: number; hidden: number } => {
  const question = rowsAt(picker.question)
  const options = picker.options.reduce((n, o) => n + 1 + (o.description === '' ? 0 : rowsAt(o.description, DESCRIPTION_COLUMNS)), 0)
  const total = question + options + DIALOG_OWN_ROWS
  return { question, options, dialog: DIALOG_OWN_ROWS, total, hidden: Math.max(0, total - WINDOW_ROWS) }
}

// The field of an offer of no bigger version whose line may run to a second row past the rows
// every picker is held to.
const TWO_ROW_PATH = 'noBigger.basis'

/**
 * The rows past the limit every picker is held to that the guard's own picker may take: one where
 * the line for what the ceiling rests on runs to a second row, one where the recommendation's
 * does, and none for any other line. Read from the question by mod-kit's biggerSpareRows, the
 * shared reader, so the rows allowed here cannot differ from the rows another guard allows this
 * picker. The picker of two versions is held to fewer rows than that limit by pickerFault.
 */
export const spareRows = (picker: Picker): number => biggerSpareRows(`${BIGGER_IS_BETTER_SOURCE}:`, picker.question)

const NOT_AS_WRITTEN = 'The bigger is better guard refused this offer: its picker would not reach Dan as written.'
const NOT_STORED = 'Nothing was stored. Send the whole offer again.'

// Why the picker of two versions is too tall, or undefined when it is not. Its first line opens
// its first fact, which is what a version takes away where either takes anything: that fact's
// label where the facts stand apart, and the label joined to the fact's first value where the
// layout draws them joined, as it does any question that is too tall apart. A question whose top
// is above the window's edge is answered without that fact read. Every field whose line takes
// more than a row is named with its rows, each line counted as the layout draws it in a question
// this tall: with its label joined to it. A field its fact is there only for is named with all
// that fact adds to the question, its own line and the line the other version is given beside
// it, which is what the other fields must give back for the question to fit.
const twoVersionsTooTall = (offer: Two, picker: Picker): string | undefined => {
  const rows = pickerRows(picker)
  if (rows.hidden <= ROWS_ABOVE_QUESTION) return undefined
  const most = rows.question - (rows.hidden - ROWS_ABOVE_QUESTION)
  const long = versionFacts(offer).flatMap(f => {
    const lines = joinedLines(f.label, ...sidesOf(f))
    const [first, second] = [lines.first === undefined ? 0 : rowsAt(lines.first), lines.second === undefined ? 0 : rowsAt(lines.second)]
    const fields: { path: string; rows: number; both?: boolean }[] = [
      { path: f.asked.path, rows: first },
      { path: f.bigger.path, rows: second },
      ...(f.labelPath === undefined ? [] : [{ path: f.labelPath, rows: rowsAt(f.label) }]),
    ]
    return fields.filter(c => c.rows > 1).map(c => (c.path === f.only ? { path: c.path, rows: first + second, both: true } : c))
  })
  const reason = rowsAt(recommendLine(NAMES[offer.recommended], offer.reason))
  const named = [...long, ...(reason > 1 ? [{ path: 'reason', rows: reason }] : [])].map(c => `"${c.path}" (${c.rows} rows${c.both ? ", with the other version's line of that fact" : ''})`)
  const shorten = named.length ? ` These take more than one row: ${named.join(', ')}. Shorten some of them.` : ''
  return `${NOT_AS_WRITTEN} Its facts and recommendation take ${rows.question} rows, and its first line stays in a window of ${WINDOW_ROWS} rows only up to ${most}.${shorten} ${NOT_STORED}`
}

/**
 * Why the picker for an offer would not reach Dan as written, or undefined when it would, asked
 * before the offer is stored, so an offer that could never be asked about is refused while the
 * session can still shorten it. A picker of two versions is refused when its first line would be
 * above the window's top edge. Every picker is then judged by mod-kit's askFault, the shared check
 * of a picker, with the picker's spare rows.
 */
export const pickerFault = (offer: Offer): string | undefined => {
  const picker = pickerOf(offer)
  if ('bigger' in offer) {
    const tall = twoVersionsTooTall(offer, picker)
    if (tall !== undefined) return tall
  }
  const fault = askFault({ questions: [picker] }, [], spareRows(picker))
  if (fault === undefined) return undefined
  if ('bigger' in offer) return `${NOT_AS_WRITTEN} ${fault.what}: ${fault.fault}. ${NOT_STORED}`
  const lines = oneVersionLines(offer)
  const long = lines.filter(l => l.path !== undefined && rowsAt(l.text) > (l.path === TWO_ROW_PATH ? 2 : 1)).map(l => `"${l.path}" (${rowsAt(l.text)} rows)`)
  const shorten = long.length
    ? ` Past the first row of each fact the picker has ${MAX_QUESTION_ROWS - lines.length} more rows, and one for a second row of what its ceiling rests on. These run past ${long.some(l => l.startsWith(`"${TWO_ROW_PATH}"`)) ? 'their rows' : 'one row'}: ${long.join(', ')}. Shorten some of them.`
    : ''
  return `${NOT_AS_WRITTEN} ${fault.what}: ${fault.fault}.${shorten} ${NOT_STORED}`
}

/** What choosing an answer means, by its exact label; undefined for anything else, which is words Dan typed. */
export const pickedBy = (offer: AnyOffer, label: string): Picked | undefined =>
  'noBigger' in offer ? ONE_VERSION_ANSWERS.find(a => a.label === label)?.chose : twoAnswers(offer).find(a => shownLabel(a, offer.recommended) === label)?.chose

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
 * modules among them. tests/stored-format-<n>.ts holds offers as format n wrote them for formats 1
 * to 3, and tests/stored-offer-format-4.ts as format 4 does, read back under test.
 */
export const STORED_FORMAT = 4
/** An offer as the store holds it, under `offer:<id>`, written by any format this version reads. A new one is stored as a Stored4. */
export type Stored = Stored1 | Stored2 | Stored3 | Stored4
/** What the key of every stored offer begins with. */
export const OFFER_PREFIX = 'offer:'
const keyOf = (id: string) => `${OFFER_PREFIX}${id}`
const recommendedOf = (offer: AnyOffer): Recommended => ('bigger' in offer ? offer.recommended : 'none-bigger')

type StoredReader = (id: string, kept: unknown) => { stored: Stored } | { unread: string }

// One reader a format, each its format module's own function with nothing put around it, so a
// stored offer is judged by nothing a new offer is checked with.
const STORED_READERS: ReadonlyMap<number, StoredReader> = new Map<number, StoredReader>([
  [1, readStored1],
  [2, readStored2],
  [3, readStored3],
  [4, readStored4],
])

/**
 * What the store holds as an offer does not read as one, or there is none where one was. The store
 * answered, so reading again gives the same: a read the store failed throws another error. `newer`
 * is true where the value names a format later than any read here, so a newer guard reads it.
 */
export class OfferUnread extends Error {
  readonly newer: boolean
  constructor(message: string, newer = false) {
    super(message)
    this.newer = newer
  }
}

/**
 * An offer as the store holds it, or undefined where nothing is stored under the id. Anything else
 * there throws an OfferUnread: a stored value is read as an offer again, its id and its answer with
 * it, before any of it is compared or worded. So what comes back under an id carries that id, a
 * picked offer carries a pick its own picker has, and a declined one is an offer of no bigger
 * version with its record: a record that lost its answer is never read as one that has an answer.
 *
 * It is read by the reader of the format it names. One that names a format with no reader here, or
 * none, throws in words of its own and is judged by no reader: its fields may mean something else
 * under the rules that wrote it.
 *
 * A read the store itself fails throws what the store threw, which is no OfferUnread.
 */
export async function storedOffer($: EngineInterface, id: string): Promise<Stored | undefined> {
  return readAs(id, await $.store.get(keyOf(id)))
}

/** One offer the store holds: read as `storedOffer` reads it, or why it does not read, with the value and the version it is held at. */
export type KeptOffer = { id: string; key: string; version: number; value: unknown } & ({ stored: Stored } | { unread: string; newer: boolean })

/**
 * Every offer the store holds among `keys`, each read as `storedOffer` reads it. One that does not
 * read is handed back with why, never passed over, and a key that holds nothing any more is left
 * out. Throws when the store fails.
 */
export async function offersKept($: EngineInterface, keys: readonly string[]): Promise<KeptOffer[]> {
  const kept: KeptOffer[] = []
  for (const key of keys) {
    if (!key.startsWith(OFFER_PREFIX)) continue
    const id = key.slice(OFFER_PREFIX.length)
    const held = await readAt($, key)
    if (held.value === undefined || held.value === null) continue
    const at = { id, key, version: held.version, value: held.value }
    try {
      const stored = readAs(id, held.value)
      if (stored !== undefined) kept.push({ ...at, stored })
    } catch (err) {
      if (!(err instanceof OfferUnread)) throw err
      kept.push({ ...at, unread: err.message, newer: err.newer })
    }
  }
  return kept
}

// An offer as storedOffer reads it, with the version the store holds it at: the read a write of
// Dan's answer is made over, so the write lands only on the offer as this read found it.
async function offerAt($: EngineInterface, id: string): Promise<{ stored: Stored | undefined; version: number }> {
  const held = await readAt($, keyOf(id))
  return { stored: readAs(id, held.value), version: held.version }
}

// What the store holds under an offer's key, read as storedOffer says.
function readAs(id: string, v: unknown): Stored | undefined {
  if (v === undefined || v === null) return undefined
  const x = (typeof v === 'object' ? v : {}) as Partial<Stored>
  const format: unknown = x.v
  const reader = typeof format === 'number' ? STORED_READERS.get(format) : undefined
  if (reader === undefined) {
    const named = typeof format === 'number' && Number.isInteger(format) ? `was written under format ${format}` : 'names no format it was written under'
    throw new OfferUnread(
      `what the store holds under ${keyOf(id)} ${named}, and this version of the guard reads only format ${[...STORED_READERS.keys()].join(', ')}: nothing of it is read under another format's rules`,
      writtenLater(v, Math.max(...STORED_READERS.keys())),
    )
  }
  const read = reader(id, x)
  if ('unread' in read) throw new OfferUnread(`what the store holds under ${keyOf(id)} no longer reads as an offer: ${read.unread}`)
  return read.stored
}

reads('offer', (id, kept) => {
  let s: Stored | undefined
  try {
    s = readAs(id, kept)
  } catch {
    return undefined
  }
  if (s === undefined) return undefined
  const answers = [s.picked, s.declined].filter(a => a !== undefined)
  return {
    state: s.state,
    bigger: s.picked?.picked === 'bigger',
    touchedAt: Math.max(Date.parse(s.at), ...answers.map(a => Date.parse(a.at))),
    ...(s.picked !== undefined ? { pickedAt: Date.parse(s.picked.at) } : {}),
    sessions: [...new Set([s.session, ...answers.map(a => a.session)])],
  }
})

const chose = (s: Stored): string => {
  const meant: Picked | undefined = s.state === 'declined' ? 'look-again' : s.state === 'picked' ? s.picked?.picked : undefined
  const label = labelOf(s.offer, meant)
  if (label === undefined) throw new Error(`offer ${s.id} holds no answer`)
  return label
}
// The label an offer's own picker shows for an answer, or undefined where its picker has none for it.
const labelOf = (offer: AnyOffer, meant: Picked | undefined): string | undefined =>
  'noBigger' in offer ? ONE_VERSION_ANSWERS.find(a => a.chose === meant)?.label : twoAnswers(offer).filter(a => a.chose === meant).map(a => shownLabel(a, offer.recommended))[0]
// What an error says of an answer that was not written because the store already held one: the
// label Dan chose, so the same answer given twice can be told from two different answers.
const refusedSaid = (label: string): string => `The answer refused here is ${bare(label)}.`
/**
 * The same of an answer read from a dialog's own result, which is a label only where `own` says
 * its picker has it. Any other answer is words Dan typed, and no file of the mod's keeps those, so
 * an error bound for the errors file says that he typed and nothing of what.
 */
export const refusedOf = (gave: string, own: boolean): string => (own ? refusedSaid(gave) : "The answer refused here is words Dan typed, which no file of the guard's keeps.")
export const answeredSaid = (s: Stored): string => `Offer ${s.id} was already answered: ${whoChose(s.picked)} ${chose(s)}.`
// What his refusal that there is no bigger version leaves: no pick, so nothing to build on, and a
// bigger version still to be offered. Every sentence about a declined offer ends in this one, so
// none of them reads as leave to build.
const declinedMeans = (id: string): string =>
  `he does not accept that there is no bigger version, so offer ${id} is closed with no pick and nothing is built on it. Work out a bigger version and what its ceiling rests on, then make a new offer with ${OFFER_TOOL}.`
// What the offer tool answers for an offer sent under an id whose offer Dan has answered: his
// answer, what became of the offer sent (`sent`), and what his answer leaves.
const answeredRefusal = (s: Stored, sent: string): string => `${answeredSaid(s)} ${sent}${s.state === 'declined' ? `: ${declinedMeans(s.id)}` : '. A new job gets a new offer.'}`
// Whether an offer read from the store is the one a send wrote: who sent it, when, and its fields.
// A dialog recorded as open on it since, and Dan's answer to it, change none of these.
const sameSend = (a: Stored, b: Stored): boolean => a.session === b.session && a.at === b.at && a.agent === b.agent && JSON.stringify(a.offer) === JSON.stringify(b.offer)

/** Where Dan gave a pick outside the offer's own picker: the question the guard owed him (`owed`), the label he chose there and the words he read. */
export type AnsweredAt = { owed: string; label: string; question: string }

// The decisions line for an answered offer, worded from what the store holds and nothing else, so
// the line and the store cannot say two things. A pick he gave at another question of the guard's
// holds that question's id, and the label and words he read there. One he gave in the offer's own
// picker says which of the two he was shown the offer in, the page or the picker alone, and where a
// page he asked for was not shown, why, with the question as that picker worded it. Answers
// whether it was written; never throws.
async function decisionLine($: EngineInterface, s: Stored, at?: AnsweredAt, read?: { stood: PageState | undefined }): Promise<boolean> {
  const rest: Record<string, unknown> = { offer: s.id, kindOfWork: s.offer.kindOfWork, whatItIsFor: s.offer.whatItIsFor }
  const worded = await step($, `word the decisions line for Dan's choice on offer ${s.id}`, `his choice stands in the guard's store and is missing from ${DECISIONS}`, async () => {
    if (s.state === 'picked' && s.picked !== undefined) Object.assign(rest, { picked: s.picked.picked, recommended: s.picked.recommended })
    if (at !== undefined) {
      Object.assign(rest, { label: at.label, question: at.question, owed: at.owed })
      return
    }
    const since = standingSince(s.picked)
    if (since !== undefined) {
      Object.assign(rest, { label: chose(s), by: 'standing', standingSince: since })
      return
    }
    const page = read === undefined ? await pageStood($, s.id) : read.stood
    const unshown = notShown(page)
    Object.assign(rest, { label: chose(s), question: pickerOf(s.offer, unshown).question, shown: page?.state === 'shown' ? SHOWN_PAGE : SHOWN_PICKER, ...(unshown === undefined ? {} : { pageNotShown: unshown }) })
  })
  if ('said' in worded) return false
  return logged($, DECISIONS, s.state === 'declined' ? 'declined' : 'picked', rest, `write the decisions line for Dan's choice on offer ${s.id}`, `his choice stands in the guard's store and is missing from ${DECISIONS}`)
}

/** The version a picked offer has the session build, from what the store holds: a sentence that starts "build". */
export const versionBuilt = (s: Stored): string => {
  const offer = s.offer
  if (s.picked?.picked === 'bigger' && 'bigger' in offer) return `build the bigger version (${bare(offer.bigger.what)}). It promises: ${bare(offer.bigger.promises.text)}.`
  return `build the version he asked for (${bare(offer.asked.what)}).${s.picked?.picked === 'none-bigger-confirmed' && standingSince(s.picked) === undefined ? ' He agrees there is no bigger version.' : ''}`
}

// What the session is told to build once an offer is answered, from what the store holds.
const builds = (s: Stored): string => {
  const said = `${whoChose(s.picked)} ${chose(s)}`
  if (s.state === 'declined') return `${said}: ${declinedMeans(s.id)}`
  return `${said}: ${versionBuilt(s)} Recorded on offer ${s.id}.`
}

/**
 * The page that explains a stored offer, in the form a publishing tool takes it, drawn by page.ts
 * and by nothing else, so the page written and the page a publish is held to are one. Undefined
 * for an offer with no plan to explain: one of no bigger version, or one stored before offers
 * carried a plan.
 */
export const pageFor = (s: Stored, form: PageForm = 'artifact'): string | undefined => {
  const offer: AnyOffer = s.offer
  if ('noBigger' in offer || !explainable(offer)) return undefined
  return form === 'document' ? documentOf(offer, s.at, s.id) : pageOf(offer, s.at, s.id)
}

/** The name the page of a stored offer is published under, or undefined for an offer with no page. */
export const pageNameFor = (s: Stored): string | undefined => {
  const offer: AnyOffer = s.offer
  return 'noBigger' in offer || !explainable(offer) ? undefined : pageTitle(offer)
}

const HANDED = 'exactly this input:'
/** What Dan was shown an offer in, on its decisions lines: the picker alone, or the page too. */
export const SHOWN_PICKER = 'picker'
export const SHOWN_PAGE = 'page'

// Where the page of an offer stands, for wording its picker. A record that cannot be read is said
// as the guard's own failure and read as no page asked for, so he is still asked.
const pageStood = async ($: EngineInterface, id: string): Promise<PageState | undefined> => {
  const read = await step($, `read where the page that explains offer ${id} stands`, 'the picker he is asked in says nothing of the page', () => pageState($, id))
  return 'said' in read ? undefined : read.value
}

/**
 * The call that asks Dan about a stored offer as its page stands now: the offer's own picker, or
 * where a page he asked for was not shown, the picker that says so and why.
 */
export async function askCallFor($: EngineInterface, s: Stored): Promise<string> {
  return JSON.stringify(askInput(s.id, pickerOf(s.offer, notShown(await pageStood($, s.id)))))
}

/** The kind of the decisions line written each time a page Dan asked for was not shown to him. */
export const PAGE_NOT_SHOWN = 'page-not-shown'

/**
 * A page Dan asked for and was not shown, kept and said: where it stands is written to the store,
 * so the picker he is asked in next says so, and a decisions line says the picker is what he was
 * shown, and why. Answers the call to ask him with, which is that picker's. Never throws: a record
 * that could not be kept is said as the guard's own failure.
 */
export async function pageUnshown($: EngineInterface, s: Stored, why: NotShownWhy, tool?: string): Promise<string> {
  const id = s.id
  await step($, `record that the page that explains offer ${id} was not shown`, 'the picker he is asked in next may not say so', () => keepPageState($, id, { state: 'unshown', why }))
  await logged($, DECISIONS, PAGE_NOT_SHOWN, { offer: id, shown: SHOWN_PICKER, why, ...(tool === undefined ? {} : { tool }) }, `write the decisions line for the page of offer ${id} that was not shown`, `that the page was not shown is missing from ${DECISIONS}`)
  return askCallFor($, s)
}

// Throws where `shown`, the question the dialog says it drew, is not the one the guard sent: other
// words there mean he read something the mod did not word, and that answer is not one of this offer.
const drewOwn = (ready: Ready, shown: unknown): void => {
  if (typeof shown === 'string' && shown !== ready.own.question) throw new Error('the dialog answered for other words than the guard sent')
}

/**
 * What an answer of the dialog is held to before anything is written for it: `shown`, the question
 * the dialog says it drew, is the one the guard sent, and the offer still waits in the store as it
 * was asked. Answers the offer as the store holds it now, and throws naming what did not hold.
 */
const stillAsked = async ($: EngineInterface, ready: Ready, shown: unknown, gave: string): Promise<Stored> => {
  drewOwn(ready, shown)
  return stillWaits(await storedOffer($, ready.id), ready.stored.offer, 'while this dialog was open', gave)
}

// `now`, the offer as the store holds it, where it still waits and is the offer `read` that Dan's
// answer was given on. Throws naming what did not hold, and `when` says since when. `gave` is the
// label of the answer that is not written where the offer already holds one, and the error names
// both.
function stillWaits(now: Stored | undefined, read: AnyOffer, when: string, gave: string): Stored {
  if (now === undefined) throw new Error('the offer is no longer in the store')
  if (now.state !== 'pending') throw new Error(`the offer was answered ${when} (${answeredSaid(now)} ${refusedSaid(gave)})`)
  if (JSON.stringify(now.offer) !== JSON.stringify(read)) throw new Error(`the stored offer changed ${when}`)
  return now
}

// The record of a dialog open on an offer, which only an offer of the format that holds one has.
const askingOf = (s: Stored): Asking | undefined => (s.v === 4 ? s.asking : undefined)
// An offer as it lies in the store with no dialog open on it.
const atRest = (s: Stored): Stored => {
  if (s.v !== 4 || s.asking === undefined) return s
  const { asking: _closed, ...rest } = s
  return rest
}

/** Whether a stored offer is answered, and with this answer of Dan's: the pick it holds, or his refusal that there is no bigger version. */
export const holdsAnswer = (s: Stored, answer: StoredPick | 'look-again' | undefined): boolean =>
  answer !== undefined && (s.state === 'declined' ? answer === 'look-again' : s.state === 'picked' && s.picked?.picked === answer)

/**
 * Dan's answer `picked`, given on the offer `read`, as the store holds it once this returns. Where
 * that offer still waits and `fits` passes it, his answer is written by choiceKept, over the offer
 * as this read found it. Where the store already holds that same answer on that same offer it is
 * recorded already: nothing is written, the first write stands as it was made, and `stood` says
 * so. Any other answer there is never written over: that, a changed offer and a missing one throw
 * as stillWaits words them. A write that lost to another is judged again on a fresh read, so an
 * answer that landed meanwhile is met by those same rules.
 */
async function answerHeld($: EngineInterface, id: string, read: AnyOffer, picked: StoredPick | 'look-again', when: string, fits?: (waits: Stored) => void, by?: ByStanding): Promise<{ kept: Stored; stood: boolean }> {
  for (let i = 0; i < TRIES; i++) {
    const held = await offerAt($, id)
    const now = held.stored
    if (now !== undefined && holdsAnswer(now, picked) && JSON.stringify(now.offer) === JSON.stringify(read)) return { kept: now, stood: true }
    const waits = stillWaits(now, read, when, labelOf(read, picked) ?? picked)
    fits?.(waits)
    const kept = await choiceKept($, id, waits, held.version, picked, by)
    if (kept !== undefined) return { kept, stood: false }
  }
  throw new Error('the offer was changed by another write each time it was tried')
}

// Dan's choice written to an offer that waits, and read back: the one write that answers an offer,
// whichever question of the guard's he answered. `now` is the offer as stillWaits just read it at
// `version`, and the write lands only over that version: undefined says another write got there
// first and nothing was written. Throws where the store took the write and did not keep it. An
// answered offer has no dialog open on it, so the same write takes the record of one away.
async function choiceKept($: EngineInterface, id: string, now: Stored, version: number, picked: StoredPick | 'look-again', by?: ByStanding): Promise<Stored | undefined> {
  const at = iso(await $.clock.now())
  const session = await $.session.id()
  const rest = atRest(now)
  const next: Stored = picked === 'look-again' ? { ...rest, state: 'declined', declined: { at, session } } : { ...rest, state: 'picked', picked: { picked, recommended: recommendedOf(rest.offer), at, session, ...by } }
  if (!(await setAt($, keyOf(id), next, version))) return undefined
  const back = await storedOffer($, id)
  if (back?.state !== next.state) throw new Error(`the store did not keep it: read back, the offer is ${back === undefined ? 'gone' : `still ${back.state}`}`)
  if (back.picked?.picked !== next.picked?.picked) throw new Error(`the store did not keep it: read back, the offer holds ${chose(back)}`)
  return back
}

/**
 * Dan's pick of a version, given at another question of the guard's than the offer's own picker,
 * written to the offer as his pick by the write the picker's answer takes, with its decisions
 * line. The caller hands over only what the dialog's own result gave: the pick his label stands
 * for, the offer that question was worded from (`read`), and where he answered (`at`). Nothing is
 * written unless the offer still waits in the store, is that offer to the character, removes
 * nothing, and has the version picked: such a question shows him neither what a version takes away
 * nor the files it deletes, which only the offer's own picker does. Throws naming what did not
 * hold; a line that could not be written is said and the pick stands. Where that offer already
 * holds this same pick, nothing is written, no line included, and `stood` says so.
 */
export async function pickedAt($: EngineInterface, id: string, picked: StoredPick, read: AnyOffer, at: AnsweredAt): Promise<{ kept: Stored; stood: boolean }> {
  const held = await answerHeld($, id, read, picked, 'while his answer was being recorded', waits => {
    if (!removesNothing(waits.offer)) throw new Error('a version of the offer takes something away or deletes a file, or does not say, and only its own picker shows him that')
    if (('bigger' in waits.offer) === (picked === 'none-bigger-confirmed')) throw new Error('the offer has no such version to pick')
  })
  if (!held.stood) await decisionLine($, held.kept, at)
  return held
}

// The tool that finds a tool a session has and has not loaded. A session with it may have a
// publishing tool the list of its tools does not name.
const TOOL_SEARCH = 'ToolSearch'

// How a session publishes the page with the tool it has: `route` is that tool, or null where the
// guard does not know which the session has and names each for the session that has it. `file` is
// where the page was written and `whole` the page as one whole document, which a tool that takes
// text is handed, since a session may not be let read the guard's folder.
const publishSaid = (route: string | null, id: string, file: string, name: string, whole: string): string => {
  const byArtifact = `with the Artifact tool (file_path "${file}") and no url of another artifact`
  const asText = (tool: string) =>
    `with ${tool}: title exactly "${name}", no slug and no base_version, and as content exactly the text between the two lines of dashes below, to the character, which is the page as one whole document.\n----------\n${whole}----------\n`
  if (route === ARTIFACT) return `Publish that file as it is, as a new private artifact, ${byArtifact}.`
  if (route === PUBLISH_VERSION) return `Publish that page as it is, as a new private artifact, ${asText(PUBLISH_VERSION)}`
  if (route === PUBLISH_FILES)
    return (
      `Copy that file unchanged into a folder this session may attach files from, such as its scratchpad (cp "${file}" "<that folder>/offer-${id}.html"), ` +
      `then publish the copy as it is, as a new private artifact, with ${PUBLISH_FILES}: files holding that one file as "index.html" and no other, title exactly "${name}", no slug and no base_version.`
    )
  return `Publish that page as it is, as a new private artifact: where this session has the Artifact tool, ${byArtifact}; where it has ${loadFirst(PUBLISH_VERSION)} in its place, ${asText(PUBLISH_VERSION)}`
}

/**
 * What the session is told when Dan chose the page: no pick is recorded and the offer still waits.
 * The page is written from the stored offer, by page.ts and nothing else, in the form the tool the
 * session publishes with takes, so what he reads there is what is on record. The session is told
 * the tool it has, and to open nothing: a publish shows him the page or hands over its link. Where
 * the session has no tool that publishes a page, or the page could not be written, no page is
 * named as one that was: that is recorded, and the session is handed the picker that says the page
 * was not shown and why. An answer that does not hold as stillAsked reads it gets no page and no
 * line.
 */
const explained = async ($: EngineInterface, ready: Ready, shown: unknown, gave: string): Promise<string> => {
  const { id, call } = ready
  const chose = `Dan chose ${EXPLAIN_NAME}, which is no pick`
  const doing = `write the page that explains offer ${id}`
  const asked = await step($, doing, 'no page was written', () => stillAsked($, ready, shown, gave))
  if ('said' in asked) return `${asked.said} ${chose}, and nothing is recorded from it. Tell him so in one line; then, where the offer still waits, ask him again with the same call: AskUserQuestion with ${call}`
  const stored: Stored = asked.value
  const noPick = `${chose}: nothing is recorded and offer ${id} is still waiting on his choice.`
  const backup = async (why: NotShownWhy, tool?: string) => `ask him with the picker that says the page was not shown: AskUserQuestion with ${await pageUnshown($, stored, why, tool)}`

  const listed = await step($, 'read which tools this session has', 'the session is told each way to publish the page, for the tool it has', async () => (await $.tool.list()).map(t => t.name))
  const names: string[] | undefined = 'said' in listed ? undefined : listed.value
  const unchecked = unlisted(names ?? [])
  if (unchecked.length > 0)
    await fault($, 'check every tool that can publish a page', `a publish or a change made with ${unchecked.join(', ')} is not held to the offer on record`, new Error(`this session has ${unchecked.join(', ')}, which the guard has on neither of its lists of artifact tools`))
  // A session that can load tools it has not loaded may have a publishing tool its list leaves out,
  // so only a list with no such tool and no way to load one says the session can publish no page.
  const route: string | null | undefined = names === undefined ? null : (routeOf(names) ?? (names.includes(TOOL_SEARCH) ? null : undefined))
  if (route === undefined)
    return `${noPick} No page was written: this session has no tool that publishes a page. Tell him so in one line and open nothing, then ${await backup('no-tool')}`

  const form: PageForm = route === null ? 'artifact' : formFor(route)
  const wrote = await step($, doing, 'no page was written', async () => {
    const page = pageFor(stored, form)
    const whole = pageFor(stored, 'document')
    const name = pageNameFor(stored)
    if (page === undefined || whole === undefined || name === undefined) throw new Error('the stored offer holds no plan to explain')
    return { file: await writePage($, id, page), whole, name }
  })
  if ('said' in wrote) return `${wrote.said} ${noPick} Tell him in one line that the page could not be made, then ${await backup('unwritten')}`
  const { file, whole, name } = wrote.value
  await step($, `record that the page that explains offer ${id} was asked for`, 'the picker he is asked in next may not say whether it was shown', () => keepPageState($, id, { state: 'asked' }))
  await logged($, DECISIONS, 'explained', { offer: id, page: file, route, listed: names === undefined ? null : [...ofFamilies(names), ...names.filter(n => n === TOOL_SEARCH)] }, `write the decisions line for the page that explains offer ${id}`, `the page is written and its line is missing from ${DECISIONS}`)
  return (
    `${noPick} The guard wrote the page that explains the two versions to ${file}. ${publishSaid(route, id, file, name, whole)} ` +
    `Change nothing in it and publish nothing else for this offer: the page is worded from the offer on record, and the guard refuses a publish of that file once it is changed, by whichever tool. ` +
    `Open nothing and run no command on its link: where the publish does not show him the page by itself, its link in your reply is how he opens it. ` +
    `Once the publish has come back, ask him again with the same call: AskUserQuestion with ${call} ` +
    `Until a publish of the page has come back, and where none can be made, the only picker the guard takes for this offer is the one that says the page was not shown: AskUserQuestion with ${JSON.stringify(askInput(id, pickerOf(stored.offer, 'no-publish')))}`
  )
}

/** The id an offer made by the call `callId` is stored under: the call's own where it can be one, and one made from the clock where it cannot. */
export async function offerId($: EngineInterface, callId: unknown): Promise<string> {
  return typeof callId === 'string' && ID.test(callId) ? callId : `o${(await $.clock.now()).toString(36)}`
}

/**
 * What taking an offer came to: its refusal, or the offer stored, said in two parts for a caller
 * with more to say between them. `stored` says it waits on Dan and `ask` hands the call to ask him
 * with, which ends the answer. `unkept` is the line said where the record of the pick this offer
 * was made in place of could not be kept.
 */
export type Taken = { deny: string } | { stored: string; ask: string; unkept?: string }

const goneEitherWay = (s: Stored): string[] => ('bigger' in s.offer ? s.offer[s.picked?.picked === 'bigger' ? 'bigger' : 'asked'].removes : [])

const machineTimeTaken = (s: Stored, costKinds?: CostKinds): string | undefined => machineTimeOf(s.offer, s.picked?.picked === 'bigger' ? 'bigger' : 'asked', costKinds)

const settledLine = (s: Stored, costKinds?: CostKinds): string => {
  const offer = s.offer
  const end = `Offer ${s.id}.`
  const of = 'subject' in offer ? ` of ${bare(offer.subject)}` : ''
  const machineTime = machineTimeTaken(s, costKinds)
  const cost = machineTime === undefined ? '' : ` Its recurring cost is machine time already paid for: ${bare(machineTime)}.`
  if (!('bigger' in offer)) return `Decided for you under your standing answer: no bigger version is worth offering, so the version you asked for is built. ${bare(offer.asked.what)}.${cost} Say so to have a bigger version looked for. ${end}`
  const [name, what, other] = s.picked?.picked === 'bigger' ? ['the bigger version', offer.bigger.what, 'the version you asked for'] : ['the version you asked for', offer.asked.what, 'the bigger version']
  const gone = goneEitherWay(s)
  const lost = gone.length === 0 ? '' : ` Both versions take away: ${gone.map(bare).join('; ')}.`
  return `Decided for you under your standing answer: ${name}${of}. ${bare(what)}.${lost}${cost} Say so to have ${other} instead. ${end}`
}

const listedWith = (s: Stored, costKinds?: CostKinds): string => {
  const parts = ['the version not taken', ...(goneEitherWay(s).length === 0 ? [] : ['what both versions take away']), ...(machineTimeTaken(s, costKinds) === undefined ? [] : ['the machine time it costs'])]
  return parts.length < 3 ? parts.join(' and ') : `${parts.slice(0, -1).join(', ')} and ${parts.at(-1)}`
}

async function settledFor($: EngineInterface, id: string, offer: Offer, agent: string | null, sentTo?: SentTo, costKinds?: CostKinds): Promise<Taken | undefined> {
  const picked = settledPick(offer, sentTo, costKinds)
  const standing = picked === undefined ? undefined : await standingFor($, 'versions')
  if (picked === undefined || standing === undefined) return undefined
  const held = await step($, `record what Dan's standing answer chose on offer ${id}`, 'he is asked instead', () => answerHeld($, id, offer, picked, 'while his standing answer was being recorded', undefined, byStanding(standing)))
  if ('said' in held) return undefined
  const { kept, stood } = held.value
  if (!stood) await decisionLine($, kept)
  await step($, `show Dan what was decided for him on offer ${id}`, 'the pick stands, and he was not shown the line', async () => $.ui.log(settledLine(kept, costKinds)))
  const listed = `List it under "Decided for you" in your reply, with ${listedWith(kept, costKinds)}. Where he wants the other one, send the whole offer again with replaces set to ${id}: he is then asked, and his answer is the one built.`
  return {
    stored: `Offer ${id} is stored, and Dan is not asked.`,
    ask:
      agent === null
        ? `${builds(kept)} Claim it with mcp__${MOD}__claim before the first change. ${listed}`
        : `${builds(kept)} Only the main session builds on it: hand the id ${id} back in your report with both versions, and start no work on either. The main session claims it, and is told: ${listed}`,
  }
}

export async function takeOffer($: EngineInterface, input: Record<string, unknown>, id: string, agent: string | null, replaces?: string, sentTo?: SentTo, costKinds?: CostKinds): Promise<Taken> {
  // Refused at the first step that can answer, before anything is stored.
  const problem = offerProblem(input)
  const unreadable = problem === undefined ? pickerFault(readOffer(input)) : undefined
  const refusal = problem ?? unreadable
  if (refusal !== undefined) {
    await event($, 'refused', { offer: id, agent, problem: refusal })
    return { deny: refusal }
  }
  const offer = readOffer(input)
  // The offer is written only over what this read found under its id, so an answer of Dan's that
  // lands there between the read and the write is met on a fresh read and never written over.
  let lost = 'nothing was stored'
  let openElsewhere = false
  const storing = await step($, 'store the offer', () => lost, async (): Promise<{ deny: string } | undefined> => {
    for (let i = 0; i < TRIES; i++) {
      const held = await offerAt($, id)
      const before = held.stored
      if (before !== undefined && before.state !== 'pending') return { deny: answeredRefusal(before, 'Nothing was changed') }
      // A dialog open on the offer is still open once the offer is sent again under its id, so its record is carried over.
      const asking = before === undefined ? undefined : askingOf(before)
      openElsewhere = asking !== undefined
      const kept: Stored = { v: STORED_FORMAT, id, state: 'pending', at: iso(await $.clock.now()), session: await $.session.id(), headless: await headlessOf($), agent, offer, ...(asking === undefined ? {} : { asking }) }
      if (!(await setAt($, keyOf(id), kept, held.version))) continue
      const back = await storedOffer($, id)
      if (back === undefined) throw new Error('the store did not keep it')
      const sent = sameSend(back, kept)
      // An answer of his can land under the id before the read back, and it is said as his answer,
      // never as a write that failed. Only an answer on the offer just written is said as an answer
      // to it: one on another offer there says nothing of this send was answered or kept.
      if (back.state !== 'pending')
        return {
          deny: sent
            ? answeredRefusal(back, 'The store took the offer sent, and read back it holds his answer, so he is not asked again')
            : `${answeredSaid(back)} That answer is on another offer sent under the same id, not on the one this call sent, and the store holds nothing of this send. Send this offer again unless his answer there is to the same job.`,
        }
      if (!sent) {
        // Another session's offer dated no earlier than this one was written after it. Any other
        // offer waited there before this write, so the store took the write and did not keep it.
        if (back.session !== kept.session && back.at >= kept.at) {
          lost = 'nothing of this send was kept'
          throw new Error("it was replaced by another session's offer sent under the same id in that moment")
        }
        throw new Error(`the store did not keep it: read back, ${back.session === kept.session ? 'another offer of this session waits' : 'an earlier offer of another session still waits'} under the id`)
      }
      return undefined
    }
    throw new Error('the offer was changed by another write each time it was tried')
  })
  if ('said' in storing) {
    // Sending it again mends nothing on a Claude Code too old to keep his answer to it: the one
    // line said for that stands alone, and he is never asked for a choice nothing could keep.
    if (storing.err instanceof TooOld) await event($, 'refused', { offer: id, agent, problem: 'too-old' })
    return unkept(storing, 'Send the offer again, and if it fails again tell Dan.')
  }
  if (storing.value !== undefined) return storing.value
  const replaced: Replaced[] = []
  let notKept: string | undefined
  if (replaces !== undefined) {
    const kept = await step($, `record that offer ${id} takes the place of the pick under offer ${replaces}`, 'that pick still counts as one nothing was built under', async () =>
      keepReplaced($, { offer: replaces, by: id, at: iso(await $.clock.now()), session: await $.session.id() }),
    )
    if ('said' in kept) notKept = kept.said
    else replaced.push({ what: 'pick', offer: replaces })
  }
  const picker = pickerOf(offer)
  await logged(
    $,
    DECISIONS,
    'offered',
    { offer: id, agent, kindOfWork: offer.kindOfWork, whatItIsFor: offer.whatItIsFor, ...(sentTo === undefined ? {} : { sentTo }), ...(costKinds === undefined ? {} : { costKinds }), ...(replaces === undefined ? {} : { replaces }), recommended: recommendedOf(offer), shown: SHOWN_PICKER, fields: offer, rows: pickerRows(picker), ...replacedSaid(replaced) },
    `write the decisions line for offer ${id}`,
    `the offer stands in the guard's store and is missing from ${DECISIONS}`,
  )
  if (replaces === undefined && !openElsewhere) {
    const settled = await settledFor($, id, offer, agent, sentTo, costKinds)
    if (settled !== undefined) return settled
  }
  const call = JSON.stringify(askInput(id, picker))
  const worded = 'The guard worded this picker from the offer and refuses any other text under its source, so send it as it is, with nothing added, and choose nothing for him.'
  return {
    stored: `Offer ${id} is stored and waits on Dan's choice.`,
    ask:
      agent === null
        ? `${worded} Ask him now: call AskUserQuestion with ${HANDED} ${call}`
        : `Only the main session asks Dan: hand the id ${id} back in your report with both versions, and start no work on either. ${worded} The main session asks him by calling AskUserQuestion with ${HANDED} ${call}`,
    ...(notKept !== undefined ? { unkept: notKept } : {}),
  }
}

// ---- The picker ----

type AskInput = { questions?: unknown; answers?: unknown; metadata?: { source?: unknown } }
type AskResult = { answers?: Record<string, unknown>; questions?: { question?: unknown }[]; afkTimeoutMs?: unknown }
// `page` is where the page of the offer stood when its picker was worded, which is what `own` says of it.
type Ready = { id: string; stored: Stored; own: Picker; call: string; page: PageState | undefined }
type Unready = { deny: string; why: string }

// What the mod must know before Dan is asked: the offer, still waiting, and that the call holds
// the mod's own picker and nothing beside it.
const readied = async ($: EngineInterface, e: Record<string, unknown>, id: string): Promise<Ready | Unready> => {
  // His answer is written over a version of the offer, so a Claude Code whose store has none is
  // turned away here, before he is asked for a choice nothing could keep.
  await versioned($)
  const stored = await storedOffer($, id)
  if (stored === undefined) return { why: 'unknown-offer', deny: `No offer is stored under ${id}. Make the offer with ${OFFER_TOOL} first; its answer hands you the call to ask with.` }
  if (stored.state !== 'pending')
    return { why: 'already-answered', deny: `${answeredSaid(stored)} It is not asked again: ${stored.state === 'declined' ? declinedMeans(id) : 'build what he chose, and make a new offer for a new job.'}` }
  const page = await pageStood($, id)
  const own = pickerOf(stored.offer, notShown(page))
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
  return { id, stored, own, call, page }
}

// ---- One dialog on an offer at a time ----

// How the record of an open dialog is kept on an offer. An offer stored under a format that holds
// no such record gets none, and is asked as it was before there was one.
const dialogOn = ($: EngineInterface, id: string): Dialog<Stored> => ({
  read: async () => {
    const held = await offerAt($, id)
    return { now: held.stored, version: held.version }
  },
  asking: now => (now.v === 4 ? now.asking : null),
  write: (now, asking, version) => setAt($, keyOf(id), asking === undefined || now.v !== 4 ? atRest(now) : { ...now, asking }, version),
})

/**
 * The record that this session's dialog on an offer is open, written before Dan is asked. Answers
 * a refusal where another session has its dialog open on the offer, naming that session, or where
 * the offer no longer waits as the picker was checked: he is not asked. Otherwise it answers the
 * process the record names, for closedOn. The guard's own failure never holds the dialog: it is
 * said, and the dialog goes ahead with no record.
 */
const openedOn = async ($: EngineInterface, ready: Ready): Promise<{ deny: string } | { own: Process | undefined }> => {
  const { id } = ready
  const opening = await step($, `record that the dialog on offer ${id} is open`, 'the dialog went ahead with no record of it, and another session can open one on the same offer', () =>
    dialogOpened($, dialogOn($, id), now => now.state === 'pending' && JSON.stringify(now.offer) === JSON.stringify(ready.stored.offer)),
  )
  if ('said' in opening) return { own: undefined }
  const opened = opening.value
  const again = 'an offer still waiting is asked then, and one already answered is refused naming his answer.'
  if ('elsewhere' in opened) {
    await event($, 'picker-refused', { offer: id, why: 'asked-elsewhere', asking: opened.elsewhere })
    return { deny: elsewhereSaid(`to choose on offer ${id}`, opened.elsewhere, opened.nowMs, again) }
  }
  if ('gone' in opened) {
    await event($, 'picker-refused', { offer: id, why: 'changed' })
    return { deny: `Offer ${id} no longer waits as it did when this picker was checked: it was answered, changed or removed since. Nothing was asked and nothing is recorded. Send the same call again: ${again}` }
  }
  if (opened.lapsed !== undefined) await event($, 'asking-lapsed', { offer: id, ...opened.lapsed })
  return { own: opened.own }
}

// This session's record of an open dialog taken off an offer, once the dialog is over with no
// answer written or its hook was cut. Never throws: a record it could not take off is said.
const closedOn = async ($: EngineInterface, id: string, own?: Process): Promise<void> => {
  await step($, `clear the record that the dialog on offer ${id} is open`, LEFT_OPEN, () => dialogClosed($, dialogOn($, id), own))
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
  if (picked === 'explain') return say(await explained($, ready, shown, chosen))
  const recorded = await step($, `record Dan's choice on offer ${id}`, `his choice of ${chosen} is not recorded`, async () => {
    drewOwn(ready, shown)
    const held = await answerHeld($, id, stored.offer, picked, 'while this dialog was open')
    if (chose(held.kept) !== chosen) throw new Error(`the store did not keep it: read back, the offer holds ${chose(held.kept)}`)
    return held
  })
  if ('said' in recorded) {
    const unrecorded = `${recorded.said} Dan chose ${chosen}, and it is not recorded as his pick. Tell him so in one line`
    // Asking again mends nothing on a Claude Code too old to keep his answer.
    if (recorded.err instanceof TooOld) return say(`${unrecorded}.`)
    return say(`${unrecorded}; then, where the offer still waits, ask him again with the same call: AskUserQuestion with ${call}`)
  }
  const { kept, stood } = recorded.value
  if (!stood) {
    await decisionLine($, kept, undefined, { stood: ready.page })
    return say(builds(kept))
  }
  // The write that stored this choice wrote its decisions line, so this dialog adds none.
  await event($, 'answer-stood', { offer: id, picked })
  return say(`${builds(kept)} Offer ${id} already held this choice of his when this dialog was answered, so nothing was written and it is not asked again.`)
}

type Answered = { readonly result?: unknown; readonly context?: readonly string[]; readonly deny?: unknown; readonly isError?: unknown }

/**
 * What the picker's catch answers when the hook was cut after Dan had answered: the dialog's own
 * result, with a line for the session, said to Dan too, on where his answer stands. The cut can
 * land before his choice reached the store, or after it and before its decisions line, so the
 * store is read to find which, and a line the store's pick lacks is written here. Nothing is
 * recorded from the dialog's result at this point: a hook that could not finish once is not
 * trusted to on a second try, and asking again costs him one more key. The dialog is over once its
 * result is replayed, however that went, so this session's record that it is open is taken off
 * then and no sooner: a hook can be cut while he still reads the dialog.
 */
const unfinished = async <E, R extends Answered>($: EngineInterface, e: E, next: ((e: E) => R | Promise<R>) & Caught): Promise<R> => {
  const id = offerOf(e)
  const mine = id !== undefined && ID.test(id)
  let r: R
  try {
    r = await next(e)
  } finally {
    if (mine) await closedOn($, id)
  }
  if (r.deny !== undefined || r.isError || !mine) return r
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
    const again = s === undefined ? `make the offer again with ${OFFER_TOOL}` : `ask him again with the same call: AskUserQuestion with ${await askCallFor($, s)}`
    return say(`${said} So ${neither}, then ${again}`)
  }
  const out = (r.result ?? {}) as AskResult
  const own = pickerOf(s.offer, notShown(await pageStood($, id))).question
  const shown = out.questions?.[0]?.question
  const gave = out.answers?.[typeof shown === 'string' ? shown : own] ?? out.answers?.[own]
  if (gave !== chose(s)) {
    // The errors file names both answers, so the same answer given twice can be told from two.
    // Only the session is told words he typed, in the line below.
    const refused = typeof gave === 'string' && gave.trim() ? new Error(`${cut.message}, and the store already held ${chose(s)}. ${refusedOf(gave, pickedBy(s.offer, gave) !== undefined)}`) : cut
    const said = await fault($, `record Dan's answer on offer ${id}`, 'his answer in this dialog is not recorded', refused)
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

// What the picker's catch answers when the hook was cut before it passed the call on: the refusal
// every cut call gets. No dialog of this call's is open, so this session's record of one is taken
// off the offer first.
const unopened = async ($: EngineInterface, e: unknown, cut: Caught): Promise<ToolCallResult> => {
  const id = offerOf(e)
  if (id !== undefined && ID.test(id)) await closedOn($, id)
  return { deny: cutRefusal(GUARD, cut.error) }
}

// The offer a picker asks about, by its source; undefined for a picker that is not the guard's.
const offerOf = (e: unknown): string | undefined => biggerOffer((e as AskInput | undefined)?.metadata?.source)

/** The offer feature: the offer tool, and the hook that asks Dan about an offer. The hook that takes one is again.ts's. */
export const offer = (on: On, tool: OffersTool) => {
  // A headless session has it too: a subagent makes an offer with it.
  tool({ name: 'offer', description: OFFER_DESCRIPTION, inputSchema: OFFER_SCHEMA })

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
      // A Claude Code too old to keep his answer is no failure of the mod's that a dialog could
      // outlast: he is not asked, and the one line said for it stands alone.
      if (checked.err instanceof TooOld) {
        await event($, 'picker-refused', { offer: id, why: 'too-old' })
        return { deny: checked.said }
      }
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
    // One dialog on an offer is open at a time: this session's is recorded on the offer before he
    // is asked, and a session that finds another's there is told where he is being asked.
    const opened = await openedOn($, ready)
    if ('deny' in opened) return { deny: opened.deny }
    const r = await next(sent)
    // The write of his answer takes the record off with it; any other end of the dialog leaves it to this.
    const answered = r.deny !== undefined || r.isError ? r : await recorded($, r, ready)
    if (opened.own !== undefined) await closedOn($, id, opened.own)
    return answered
  }).catch(($, e, next) => cutCall(GUARD, e, next, { mine: () => offerOf(e) !== undefined, held: () => unopened($, e, next), after: () => unfinished($, e, next) }))
}
