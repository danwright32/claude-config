import type { EngineInterface, On } from 'claude-code'
import type { BiggerIsBetterResults } from '../types/index.d.ts'
import { READER_ROWS, asked, readAbout, readTyped, rowsFact, typedSaid, type About, type Answer as Choice, type Parts, type Step, type Typed } from './asked.ts'
import type { Claimed, ClaimedJob } from './claimed.ts'
import { CARD_GUARD, GUARD, GUARD_SAID, MOD, type OffersTool } from './feature.ts'
import { among, isCount, isTime, isWords as words, writtenLater } from './kept-values.ts'
import { biggerOwed } from './mod-kit/biggerisbetter.ts'
import { askAnyAccount, type GhRunner } from './mod-kit/ghaccounts.ts'
import { cutCall, cutOwn, watchesOnly } from './mod-kit/hold.ts'
import { shownFault } from './mod-kit/shown.ts'
import { apiMergeRepos, namesApiMerge } from './mod-kit/apimerge.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
import { DIRECTIONS, OFFER_ID, isFields, type Fields, type Promises, type StoredPick } from './offer-format-4.ts'
import { KINDS_OF_WORK, OFFER_PREFIX, OFFER_TOOL, OfferUnread, WHAT_IT_IS_FOR, storedOffer, type Stored } from './offer.ts'
import { handedOf } from './handed.ts'
import { SEEK_AT_START, mergedLooked, mergedSaid, picksMerged } from './merged.ts'
import { PARTS_SCHEMA, partsFaults, readParts, verdictFrom, type PromisePart } from './promise-parts.ts'
import { OFFER_FIRST, RECOMMEND_TOOL, QuestionUnread, QuestionUnworded, absence, askSaid, converted, dayOf, oweAsked, questionAt, releasedFrom, withdrawn, type Owed, type Waiting } from './owed.ts'
import {
  CLAIM_TOOL,
  COVER_TOOL,
  NEWER_GUARD,
  PASS_LATEST,
  PASS_PREFIX,
  SUBAGENT,
  ago,
  bare,
  base,
  claimedKept,
  clip,
  iso,
  issueSubject,
  live,
  offerFault,
  oneOf,
  passKey,
  placedIn,
  readPass,
  refusal,
  refused,
  storeRead,
  storeRemove,
  storeWrite,
  strangers,
  subjectAt,
  subjectsRead,
  unkept,
  type Answer,
  type Broken,
  type Pass,
} from './passes.ts'
import { FolderGone } from './programs.ts'
import { DECISIONS, TooOld, errorKept, event, headlessOf, logged } from './records.ts'
import { fault, ran, step } from './step.ts'
import { namedBy, offeredAgain, pickListed, pickNamed, picksBy, unclaimedPicks, type Unclaimed } from './unclaimed.ts'
import { reads } from './settled.ts'
import { TRIES } from './versions.ts'
import { judgedBy, whosePick, standingKept, standingSince, whoChose, type ByStanding, type Since } from './standing-answers.ts'
import { MERGE_ASK_AGAIN_MS, MERGE_WAIT_MS, behind, expands, mergeOf, originOf, readable, type MergeCommand } from './watcher.ts'

// ---- The bars and the limits ----

// Logs only, and holds nothing, until merges have been sized for two weeks and the count is taken again: https://github.com/danwright32/claude-config/issues/5847
export const GREW_TEST_BAR = { ratio: 3 } as const

const DAY_MS = 24 * 60 * 60 * 1000
// All of one lookup ahead of a merge, every account gh is asked as included.
const LOOKUP_MS = 7_000
const LOOKUP_LEAST_MS = 500
// A lookup off the call's path, after a merge returned.
const AFTER_MS = 15_000
const TEXT_MAX = 500
const QUOTED_MAX = 300
const QUOTED_TIGHT = 120
const LISTED_MAX = 5
const FILES_SAID = 5
const FILES_KEPT = 50
const ALLOWED_MAX = 200
const SIZED_MAX = 200
export const MERGE_SIZE_WAIT = { firstMs: MERGE_ASK_AGAIN_MS, mostMs: 30 * 60_000, forMs: MERGE_WAIT_MS, pulls: 20 } as const

// ---- A result ----

/** The format a result is stored under now. A stored one names the format that wrote it (`v`) and is read by that format's reader and no other. */
export const RESULT_FORMAT = 1

/** What the tool takes as a result's label. */
const TOOL_LABELS = ['measured', 'estimated', 'after-ship'] as const
/** The label of the record a session start writes for a bigger pick that merged with no result. */
const UNRECORDED = 'unrecorded'
const RESULT_LABELS = [...TOOL_LABELS, UNRECORDED] as const
const VERDICTS = ['met', 'short', 'unjudged', 'pending'] as const

type Chosen = { at: string; chose: string } & Partial<ByStanding>

/**
 * A result as the store holds it, one an offer. `promised` is the picked version's promise as the
 * offer held it when the result was written, so the result reads after the stored offer is gone.
 * `verdict` is the guard's own: `pending` for one not measured yet. `shipped` says the job had
 * merged when it was written. `question` is the question it owes Dan and `answer` what he chose.
 * `removal` is the question about files a pull request deletes that the picked version did not
 * name, and `allowed` the deletions he allowed. `parts` is there where the verdict was worked out
 * from the parts of a promise in words, as the session marked them.
 */
export type Result = {
  v: 1
  offer: string
  subject: string
  main: string
  shown: string
  at: string
  session: string
  headless: boolean | null
  kindOfWork: (typeof KINDS_OF_WORK)[number]
  whatItIsFor: (typeof WHAT_IT_IS_FOR)[number]
  promised: Promises
  label: (typeof RESULT_LABELS)[number]
  verdict: (typeof VERDICTS)[number]
  shipped: boolean
  basis?: string
  measured?: { text: string; number?: number }
  date?: string
  pr?: number
  question?: string
  answer?: Chosen
  removal?: { question: string; pr: number; files: string[]; answer?: Chosen }
  allowed?: string[]
  parts?: PromisePart[]
}

const CHOSE = /^[a-z][a-z-]{0,30}$/

// A day is Dan's own: the calendar day where this Mac is.
const dayParts = (day: unknown): [number, number, number] | undefined => {
  const m = typeof day === 'string' ? /^(\d{4})-(\d\d)-(\d\d)$/.exec(day) : null
  if (m === null) return undefined
  const [y, mo, d] = [Number(m[1]), Number(m[2]), Number(m[3])]
  const at = new Date(y, mo - 1, d)
  return at.getFullYear() === y && at.getMonth() === mo - 1 && at.getDate() === d ? [y, mo, d] : undefined
}
const isDay = (v: unknown): v is string => dayParts(v) !== undefined
/** When a result due after `day` comes due: the start of the day after it. */
const dueFrom = (day: string): number => {
  const [y, mo, d] = dayParts(day) ?? [0, 1, 1]
  return new Date(y, mo - 1, d + 1).getTime()
}

const promisedIn = (v: unknown): Promises | undefined => {
  if (!isFields(v) || !words(v.text)) return undefined
  if (v.number === undefined && v.unit === undefined && v.direction === undefined) return { text: v.text }
  if (typeof v.number !== 'number' || !Number.isFinite(v.number) || !words(v.unit) || !among(DIRECTIONS, v.direction)) return undefined
  return { text: v.text, number: v.number, unit: v.unit, direction: v.direction }
}
const chosenIn = (v: unknown): Chosen | undefined => (isFields(v) && isTime(v.at) && typeof v.chose === 'string' && CHOSE.test(v.chose) ? { at: v.at, chose: v.chose, ...standingKept(v) } : undefined)
const isId = (v: unknown): v is string => typeof v === 'string' && OFFER_ID.test(v)
const texts = (v: unknown): string[] | undefined => (Array.isArray(v) && v.every(words) ? v.filter(words) : undefined)

type ResultReader = (offer: string, kept: Fields) => { result: Result } | { unread: string }

const readResult1: ResultReader = (offer, x) => {
  if (x.offer !== offer) return { unread: 'it is the result of another offer' }
  if (!words(x.subject) || typeof x.main !== 'string' || !x.main.startsWith('/') || !words(x.shown)) return { unread: 'it does not say what job it is the result of' }
  if (!isTime(x.at)) return { unread: 'it does not say when it was written' }
  if (!words(x.session) || (x.headless !== null && typeof x.headless !== 'boolean')) return { unread: 'it does not say what session wrote it' }
  if (!among(KINDS_OF_WORK, x.kindOfWork)) return { unread: 'its kind of work is outside the list' }
  if (!among(WHAT_IT_IS_FOR, x.whatItIsFor)) return { unread: 'what it is for is outside the list' }
  const promised = promisedIn(x.promised)
  if (promised === undefined) return { unread: 'it does not say what was promised' }
  if (!among(RESULT_LABELS, x.label)) return { unread: 'its label is none a result has' }
  if (!among(VERDICTS, x.verdict)) return { unread: 'its verdict is none a result has' }
  const waits = x.label === 'after-ship' || x.label === UNRECORDED
  if (waits !== (x.verdict === 'pending')) return { unread: 'its verdict does not go with its label' }
  const r: Result = {
    v: 1,
    offer,
    subject: x.subject,
    main: x.main,
    shown: x.shown,
    at: x.at,
    session: x.session,
    headless: x.headless,
    kindOfWork: x.kindOfWork,
    whatItIsFor: x.whatItIsFor,
    promised,
    label: x.label,
    verdict: x.verdict,
    shipped: false,
  }
  if (x.label === UNRECORDED) {
    if (x.basis !== undefined || x.measured !== undefined || x.date !== undefined) return { unread: 'it is marked as having no result and holds one' }
  } else {
    if (!words(x.basis)) return { unread: 'it does not say what was measured, or on what basis' }
    r.basis = x.basis
    if (x.label === 'after-ship') {
      if (!isDay(x.date)) return { unread: 'it is due after shipping and does not say which day' }
      if (x.measured !== undefined) return { unread: 'it is due after shipping and holds a measurement' }
      r.date = x.date
    } else {
      const m = isFields(x.measured) ? x.measured : {}
      if (!words(m.text) || (m.number !== undefined && (typeof m.number !== 'number' || !Number.isFinite(m.number)))) return { unread: 'it does not say what was measured, or on what basis' }
      if (x.date !== undefined) return { unread: 'it holds a day, which only a result due after shipping has' }
      r.measured = { text: m.text, ...(m.number !== undefined ? { number: m.number } : {}) }
    }
  }
  if (x.question !== undefined) {
    if (x.verdict !== 'short' && x.verdict !== 'unjudged') return { unread: 'it holds a question, which only a result short of its promise or not judged has' }
    if (!isId(x.question)) return { unread: 'it names its question by no id a question has' }
    r.question = x.question
  }
  if (x.answer !== undefined) {
    // A result the guard could not judge is asked about at a judge step whose question is kept
    // beside it, so his answer there is on the result with no question.
    if (r.question === undefined && r.verdict !== 'unjudged') return { unread: 'it holds an answer and no question' }
    const a = chosenIn(x.answer)
    if (a === undefined) return { unread: 'it holds an answer and its record of that does not read' }
    r.answer = a
  }
  if (typeof x.shipped !== 'boolean') return { unread: 'it does not say whether the job had shipped' }
  r.shipped = x.shipped
  if (x.pr !== undefined) {
    if (!isCount(x.pr) || x.pr < 1) return { unread: 'it names a pull request by no number one has' }
    r.pr = x.pr
  }
  if (x.removal !== undefined) {
    const v = isFields(x.removal) ? x.removal : {}
    const files = texts(v.files)
    const a = v.answer === undefined ? undefined : chosenIn(v.answer)
    if (!isId(v.question) || !isCount(v.pr) || files === undefined || !files.length || (v.answer !== undefined && a === undefined)) return { unread: 'its record of the files a pull request deletes does not read' }
    r.removal = { question: v.question, pr: v.pr, files, ...(a !== undefined ? { answer: a } : {}) }
  }
  if (x.allowed !== undefined) {
    const allowed = texts(x.allowed)
    if (allowed === undefined) return { unread: 'its list of the deletions Dan allowed does not read' }
    r.allowed = allowed
  }
  // Parts are read where a result holds them, and one without them reads as it always did, so the
  // format stays 1. A session still running the guard as it was before parts reads such a result
  // too, where it would fail to read a new format and pass that job's merge unheld.
  if (x.parts !== undefined) {
    const parts = readParts(x.parts)
    if (parts === undefined) return { unread: 'its parts of the promise do not read' }
    if (r.verdict !== 'met' && r.verdict !== 'short') return { unread: 'it holds parts, which only a result judged from them has' }
    // A verdict from parts is met only where every part is, so one that says otherwise was not written by the guard.
    if ((r.verdict === 'met') !== parts.every(p => p.mark === 'met')) return { unread: 'its verdict does not go with its parts' }
    r.parts = parts
  }
  return { result: r }
}

// One reader a format. A result is judged by the reader of the format it names, so a rule a later
// format adds cannot unread a result already written.
const RESULT_READERS: ReadonlyMap<number, ResultReader> = new Map([[1, readResult1]])

/**
 * A value the store holds as the result of `offer`, read as a result again, all of it, or the
 * reason it is none. One naming a format with no reader here, or none, is judged by no reader.
 */
export const readResult = (offer: string, kept: unknown): { result: Result } | { unread: string } => {
  const x: Fields = isFields(kept) ? kept : {}
  const format: unknown = x.v
  const reader = typeof format === 'number' ? RESULT_READERS.get(format) : undefined
  if (reader === undefined)
    return { unread: typeof format === 'number' && Number.isInteger(format) ? `it was written under format ${format}, and this version of the guard reads only format ${[...RESULT_READERS.keys()].join(', ')}` : 'it names no format it was written under' }
  return reader(offer, x)
}

// ---- What a result's questions are asked with ----

/**
 * The format of the record kept beside a result, under its own key, so the result's own format and
 * the hold that reads it stay as they are. A stored one names the format that wrote it (`v`) and is
 * read by that format's reader and no other. This version of the guard reads it and writes none
 * (#4375).
 */
export const RESULT_ASKED_FORMAT = 1
/** The answers of the judge step: Dan judged it met, or partly or not met. */
const JUDGED = ['met', 'not-met'] as const
// Each step keeps its newest typed entries, so the record holds at most this many of both.
const TYPED_KEPT = 6

/**
 * Beside a result: what its questions open with (`about`, kept once, so it reads after the offer
 * is swept), the judge step's question and Dan's answer to it, at the wording he was shown and with
 * the answer that was recommended, and the words he typed at either step, copied once each
 * question was answered. Dan's words are kept here, in this Mac's store, and nowhere else.
 */
export type ResultAsked = {
  v: 1
  offer: string
  about: About
  judge?: { question: string; answer?: { at: string; session: string; chose: (typeof JUDGED)[number]; wording: number; recommended?: string } & Partial<ByStanding> }
  typed: (Typed & { step: Step })[]
}

/** The key the record beside the result of `offer` is kept under. */
export const resultAskedKey = (offer: string) => `resultAsked:${offer}`

type ResultAskedReader = (offer: string, kept: Fields) => { asked: ResultAsked } | { unread: string }

const readResultAsked1: ResultAskedReader = (offer, x) => {
  if (x.offer !== offer) return { unread: 'it is kept beside the result of another offer' }
  const about = readAbout(x.about)
  if (about === undefined) return { unread: 'it does not say what the questions are about' }
  const out: ResultAsked = { v: 1, offer, about, typed: [] }
  if (x.judge !== undefined) {
    const j = isFields(x.judge) ? x.judge : {}
    if (!isId(j.question)) return { unread: 'it names its judge step by no id a question has' }
    out.judge = { question: j.question }
    if (j.answer !== undefined) {
      const a = isFields(j.answer) ? j.answer : {}
      if (!isTime(a.at) || !words(a.session) || !isCount(a.wording) || !among(JUDGED, a.chose) || (a.recommended !== undefined && !among(JUDGED, a.recommended)))
        return { unread: "its record of Dan's answer at the judge step does not read" }
      out.judge.answer = { at: a.at, session: a.session, chose: a.chose, wording: a.wording, ...(a.recommended !== undefined ? { recommended: a.recommended } : {}), ...standingKept(a) }
    }
  }
  const typed: unknown[] = Array.isArray(x.typed) ? x.typed : []
  if (!Array.isArray(x.typed) || typed.length > TYPED_KEPT) return { unread: `its typed entries are no list of at most ${TYPED_KEPT}` }
  for (const t of typed) {
    const step = isFields(t) ? t.step : undefined
    const entry = readTyped(t)
    if (entry === undefined || (step !== 'judge' && step !== 'decide')) return { unread: 'one of its typed entries does not read' }
    out.typed.push({ ...entry, step })
  }
  return { asked: out }
}

const RESULT_ASKED_READERS: ReadonlyMap<number, ResultAskedReader> = new Map([[1, readResultAsked1]])

/**
 * A value the store holds beside the result of `offer`, read again, all of it, or the reason it is
 * none. One naming a format with no reader here, or none, is judged by no reader.
 */
export const readResultAsked = (offer: string, kept: unknown): { asked: ResultAsked } | { unread: string } => {
  const x: Fields = isFields(kept) ? kept : {}
  const format: unknown = x.v
  const reader = typeof format === 'number' ? RESULT_ASKED_READERS.get(format) : undefined
  if (reader === undefined)
    return { unread: typeof format === 'number' && Number.isInteger(format) ? `it was written under format ${format}, and this version of the guard reads only format ${[...RESULT_ASKED_READERS.keys()].join(', ')}` : 'it names no format it was written under' }
  return reader(offer, x)
}

// ---- The words ----

const firstLine = (s: string) => s.trim().split('\n')[0] ?? ''
const many = (n: number, one: string, more = `${one}s`) => `${n} ${n === 1 ? one : more}`
const quoted = (text: string, max = QUOTED_MAX) => clip(bare(text), max)
const some = (items: readonly string[]): string => `${items.slice(0, LISTED_MAX).join('; ')}${items.length > LISTED_MAX ? `; and ${items.length - LISTED_MAX} more` : ''}`
// A file's name as a line said or asked can carry it: one the dialog could not show would make its question unaskable.
const showable = (file: string) => (shownFault(file) === undefined ? clip(file, 200) : 'a file whose name cannot be shown here')
const filesSaid = (files: readonly string[]) => `${files.slice(0, FILES_SAID).map(showable).join(', ')}${files.length > FILES_SAID ? ` and ${files.length - FILES_SAID} more` : ''}`

const promisedSaid = (p: Promises, max: number) => `${quoted(p.text, max)}${p.number !== undefined ? ` (target ${p.number} ${p.unit ?? ''}, ${p.direction ?? ''} is better)` : ''}`

export const RESULT_TOOL = `mcp__${MOD}__result`

/**
 * What a result's questions name the job by and open with: the name, which completes "<name> is
 * live", and the first fact with its day, the day Dan picked the bigger version where the offer
 * still says, and the day the result was recorded where it does not.
 */
export type Opening = { name: string; fact: string; day: string }

// The answer that keeps a merge held until a new result is recorded, named by the hold too.
const KEEP_BUILDING = 'Keep building until it meets it'

// The answers of the decide step. Before the job ships they are about the merge the guard holds,
// and after it about what is already live. Each `does` shares one row with its label in a record.
const decideAnswers = (shipped: boolean, askedWhat: string | undefined): Choice[] =>
  shipped
    ? [
        { chose: 'keep-going', label: 'Close the gap, two versions first', does: 'a new job, offered to you first', tells: `it is a new job. Work out what closes the gap, ${OFFER_FIRST}.` },
        { chose: 'keep', label: 'Keep it as shipped', does: 'nothing more is built for it', tells: 'what shipped stays, and nothing more is built for it.' },
        {
          chose: 'roll-back',
          label: 'Roll it back, two versions first',
          does: 'a new job, nothing rolled back yet',
          tells: `it is a new job, and nothing is rolled back on this answer. Work out what rolling it back takes, ${OFFER_FIRST}.`,
        },
      ]
    : [
        {
          chose: 'keep-going',
          label: KEEP_BUILDING,
          does: 'its merge stays held for a new result',
          tells: `keep building toward what was promised, then record the new result with ${RESULT_TOOL}. The guard holds the merge until then.`,
        },
        { chose: 'ship', label: 'Ship it as it is', does: 'it ships short, its merge no longer held', tells: 'it ships as it is. The guard no longer holds the merge for this result.' },
        {
          chose: 'fall-back',
          label: 'Ship what I asked for instead',
          does: 'the bigger version is taken out first',
          tells: `take the bigger version out and ship the version he asked for${askedWhat !== undefined ? ` (${quoted(askedWhat, QUOTED_TIGHT)})` : ''}. The guard no longer holds the merge for this result.`,
        },
      ]

// What was promised beside what was measured, each a fact drawn under its label.
const figures = (r: Result): string[] => {
  const unit = r.promised.unit !== undefined ? ` ${r.promised.unit}` : ''
  const measured = `${quoted(r.measured?.text ?? '')}${r.measured?.number !== undefined ? ` (${r.measured.number}${unit})` : ''}`
  return [`Promised: ${promisedSaid(r.promised, QUOTED_MAX)}`, `${r.label === 'estimated' ? 'Estimated' : 'Measured'}: ${measured}; ${quoted(r.basis ?? '')}`]
}

// What was promised beside the parts that came in short, a row each, for a result judged from its
// parts. The marks are the session's, and the fact says so.
const shortFigures = (r: Result, parts: readonly PromisePart[]): string[] => {
  const rows = parts.filter(p => p.mark === 'short').map(p => `"${quoted(p.quote, QUOTED_TIGHT)}": ${quoted(p.evidence)}`)
  return [`Promised: ${promisedSaid(r.promised, QUOTED_MAX)}`, rowsFact([`Short on ${rows.length} of ${many(parts.length, 'part')}, as the session marked them`, ...rows])]
}

/**
 * The parts of a result's question. `judge` asks only whether it met what it promised, where the
 * guard cannot tell. `decide` asks what happens to one that fell short: with the figures where the
 * guard judged it short by its number, with the parts marked short where it was judged from its
 * parts, and with the day Dan judged it (`judgedDay`) where he did.
 */
export const resultParts = (r: Result, step: Step, opening: Opening, askedWhat: string | undefined, judgedDay?: string, judgedSince?: string): Parts => {
  const state = r.shipped ? 'is live' : 'is not live yet'
  if (step === 'judge')
    return {
      header: 'Result',
      about: { kind: 'happened', what: `${opening.name} ${state}`, day: opening.day },
      facts: [opening.fact, ...figures(r)],
      question: 'Did it meet what it promised?',
      step,
      answers: [
        r.shipped
          ? { chose: 'met', label: 'Yes, it met it', does: 'recorded as met, and nothing more is asked', tells: 'it is recorded as met.' }
          : { chose: 'met', label: 'Yes, it met it, let it ship', does: 'recorded as met, and its merge is not held', tells: 'it is recorded as met. The guard no longer holds the merge for this result.' },
        { chose: 'not-met', label: 'Partly or no, ask me what next', does: 'recorded as not met, then you are asked', tells: 'he judged it partly or not met, and the guard asks him what happens next.' },
      ],
    }
  const what = `${opening.name} ${state} and short of its promise`
  const answers = decideAnswers(r.shipped, askedWhat)
  if (judgedDay !== undefined) return { header: 'Result', about: { kind: 'happened', what, day: judgedDay }, facts: [`${judgedBy(judgedSince)} it partly or not met on ${judgedDay}.`], question: 'What now?', step, answers }
  return { header: 'Result', about: { kind: 'happened', what, day: opening.day }, facts: [opening.fact, ...(r.parts !== undefined ? shortFigures(r, r.parts) : figures(r))], question: 'What now?', step, answers }
}

// What a list calls a result's question.
const calledOf = (r: Result, step: Step): string =>
  step === 'judge' ? `the result for ${r.shown} the guard cannot judge` : r.verdict === 'short' ? `the short result for ${r.shown}` : `what happens to the result for ${r.shown}, judged partly or not met`

// The words for the deleted files of one question, which differ for one file and for several.
const fileWords = (count: number) => (count === 1 ? { noun: 'file', them: 'it', these: 'this file' } : { noun: 'files', them: 'them', these: 'these files' })

/**
 * What the picked version lists for a deleted file to be matched against: the paths of the files
 * it deletes, or no list at all (`paths` undefined) where its offer is of a format that holds
 * none, beside the sentences of what it removes and the format its offer was stored under.
 */
type Listed = { format: number; paths: readonly string[] | undefined; said: readonly string[] }

// Why every deleted file is asked about under an offer whose format holds no list of paths, said
// of the version Dan picked.
const NO_PATHS = 'was offered before an offer listed the files it deletes by path'

// What a list calls the question about the files a pull request deletes.
const removalCalled = (shown: string, pr: number): string => `what pull request #${pr} deletes for ${shown}`

// The label of the answer that has the deleted files restored, which a hold then names.
const putBack = (count: number): string => `Put ${fileWords(count).them} back`

/**
 * The question about files a pull request deletes that the picked version never listed. It opens
 * as a result's question does, and one fact holds the files, a row each. Under an offer whose
 * format holds no list of paths, a fact says so beside what the offer said it removes.
 */
const removalParts = (opening: Opening, files: readonly string[], listed: Listed): Parts => {
  const w = fileWords(files.length)
  const count = many(files.length, 'file')
  const rows = rowsFact(files.map(showable))
  return {
    header: 'Removal',
    about: { kind: 'happened', what: opening.name, day: opening.day },
    facts:
      listed.paths === undefined
        ? [opening.fact, `Its offer listed no file by path. It said it removes: ${listed.said.length ? some(listed.said.map(x => quoted(x, QUOTED_TIGHT))) : 'nothing'}.`, rows]
        : [opening.fact, rows],
    question: listed.paths === undefined ? `Let it delete ${count}?` : `Let it delete ${count} it never said it would remove?`,
    answers: [
      { chose: 'delete', label: `Delete ${w.them}`, does: `the merge is no longer held for ${w.them}`, tells: `the guard no longer holds the merge for ${w.these}.` },
      {
        chose: 'keep-files',
        label: putBack(files.length),
        does: `the session restores ${w.them} before the merge`,
        tells: `restore ${filesSaid(files)} on the branch before merging. The guard holds the merge while the pull request still deletes ${w.them}.`,
      },
    ],
  }
}

// The line Dan is shown for a result.
const resultLine = (r: Result): string => {
  const promise = `Promised: ${quoted(r.promised.text)}.`
  if (r.label === 'after-ship') return `Result for ${r.shown} (offer ${r.offer}) can only be measured after it ships: ${quoted(r.basis ?? '')}. Due after ${r.date ?? ''}. ${promise}`
  const head = `Result for ${r.shown} (offer ${r.offer}), ${r.label}: ${quoted(r.measured?.text ?? '')}. ${promise}`
  const asks = `session asks you ${r.shipped ? 'whether to keep it' : 'before it ships'}.`
  if (r.parts !== undefined) {
    // The guard read the marks and did not check them, so the line says whose they are.
    const marked = (mark: PromisePart['mark']) => r.parts?.filter(p => p.mark === mark).map(p => `"${quoted(p.quote, QUOTED_TIGHT)}" ${mark} (${quoted(p.evidence, QUOTED_TIGHT)})`) ?? []
    if (r.verdict === 'met') return `${head} Met, as the session marked each part: ${some(marked('met'))}.`
    return `${head} Short of what was promised, as the session marked ${marked('short').length} of ${many(r.parts.length, 'part')}: ${some(marked('short'))}. The ${asks}`
  }
  if (r.verdict === 'met') return `${head} Met.`
  if (r.verdict === 'short') return `${head} Short of what was promised: the ${asks}`
  return `${head} The guard cannot compare the two, so the session asks you.`
}

// ---- What the tool takes ----

const text = (description: string) => ({ type: 'string', description })

export const RESULT_SCHEMA = {
  type: 'object',
  properties: {
    offer: text('The id of the offer the job was built under, as the offer tool stored it.'),
    path: text('The absolute path of a file or folder in the repository the job is in. It says which repository the result is for.'),
    label: { type: 'string', enum: [...TOOL_LABELS], description: 'Whether the result was measured, is an estimate, or can only be measured after shipping.' },
    measured: text('What was measured or estimated, in a sentence Dan reads beside what was promised. Left out with after-ship.'),
    number: { type: 'number', description: 'The measured or estimated number, in the unit the promise names. Needed where the promise has a number: a result without it is refused. Left out with after-ship.' },
    parts: PARTS_SCHEMA,
    basis: text('What the result rests on: how it was measured or estimated, or with after-ship what will be measured and where.'),
    date: text('With after-ship only: the day it can be measured, as YYYY-MM-DD.'),
  },
  required: ['offer', 'path', 'label', 'basis'],
}
export const RESULT_DESCRIPTION =
  "Record what a job built under Dan's pick of a bigger version came to, before its pull request merges. " +
  'The guard reads what was promised from the offer and shows Dan a line with the two side by side. A promise with a number is judged by the number you send, and a result that leaves it out is refused. ' +
  'A promise in words alone is judged from parts: split the promise into parts, each quoting words of it, mark each met or short, and give its evidence, what was measured or read and where. ' +
  'Every part met is recorded as met and nothing is asked. Parts that leave words of the promise out are refused, and the refusal names the words. ' +
  'Where the number or a part is short of the promise, it hands you the question to ask Dan. ' +
  'A number that can only be measured after shipping is recorded with the label after-ship and the day it can be measured, and measured and recorded again once that day has passed. ' +
  'The guard holds a merge this session runs for such a job while no result is recorded, or a short one waits on his answer.'

const saidFault = (name: string, v: unknown, must: string): string[] => {
  if (!words(v)) return [`"${name}" ${must}`]
  if (v.length > TEXT_MAX) return [`"${name}" is longer than ${TEXT_MAX} characters`]
  const fault = shownFault(v)
  return fault === undefined ? [] : [`"${name}" would not reach Dan as written: ${fault}`]
}

/** Why an input is no result, or undefined when it is one. `today` is the calendar day the call was made on. */
export const resultProblem = (input: Record<string, unknown>, today: string): string | undefined => {
  const faults = [
    ...strangers(input, RESULT_SCHEMA, 'result'),
    ...offerFault(input.offer),
    ...(typeof input.path === 'string' && input.path.startsWith('/') ? [] : ['"path" must be the absolute path of a file or folder in the repository the job is in']),
    ...oneOf('label', TOOL_LABELS, input.label),
    ...saidFault('basis', input.basis, 'must say what the result rests on'),
  ]
  if (input.label === 'after-ship') {
    if (input.measured !== undefined || input.number !== undefined) faults.push('with after-ship nothing is measured yet, so "measured" and "number" are left out')
    if (input.parts !== undefined) faults.push('with after-ship nothing is measured yet, so "parts" is left out')
    if (!isDay(input.date)) faults.push('"date" must be the day it can be measured, as YYYY-MM-DD')
    else if (input.date < today) faults.push('"date" is a day already past')
  } else if (input.label === 'measured' || input.label === 'estimated') {
    faults.push(...saidFault('measured', input.measured, 'must say what was measured, in a sentence'))
    if (input.number !== undefined && (typeof input.number !== 'number' || !Number.isFinite(input.number))) faults.push('"number" must be the measured number, written as a number')
    if (input.date !== undefined) faults.push('"date" is given only with the label after-ship')
    if (input.parts !== undefined) faults.push(...partsFaults(input.parts))
  }
  return faults.length ? refusal('result', faults) : undefined
}

// ---- The store ----

const PREFIX = 'result:'
const keyOf = (offer: string) => `${PREFIX}${offer}`

type Held = { version: number; result?: Result }
/** What the store holds under a result's key that does not read as one: why, the value, and whether a newer guard wrote it. */
type UnreadResult = { version: number; unread: string; value: unknown; newer: boolean }

// What the store holds as the result of `offer`: the result, nothing, or what does not read as
// one, for a caller that holds a merge for it or writes a new result over it. Throws only where
// the store fails the read.
async function resultHeld($: EngineInterface, offer: string): Promise<Held | UnreadResult> {
  const r = await storeRead($, keyOf(offer))
  if (r.value === undefined || r.value === null) return { version: r.version }
  const read = readResult(offer, r.value)
  if ('unread' in read) return { version: r.version, unread: read.unread, value: r.value, newer: writtenLater(r.value, RESULT_FORMAT) }
  return { version: r.version, result: read.result }
}

async function resultAt($: EngineInterface, offer: string): Promise<Held> {
  const held = await resultHeld($, offer)
  if ('unread' in held) throw new Error(`what the store holds as the result of offer ${offer} no longer reads as one: ${held.unread}`)
  return held
}

// Every result the store holds. The offers come from the store's keys, never from a stored value.
// One that cannot be read is named, with why the first could not, and the others are still read.
async function allResults($: EngineInterface, keys: readonly string[]): Promise<{ results: Result[]; unread: string[]; why: string }> {
  const results: Result[] = []
  const unread: string[] = []
  let why = ''
  for (const offer of keys.filter(k => k.startsWith(PREFIX)).map(k => k.slice(PREFIX.length))) {
    const read = OFFER_ID.test(offer) ? readResult(offer, (await storeRead($, keyOf(offer))).value) : { unread: 'it is kept under a key no result has' }
    if ('unread' in read) {
      unread.push(offer)
      why ||= read.unread
    } else results.push(read.result)
  }
  return { results, unread, why }
}

// One change to a stored result, written over the version it was read at.
async function changedResult($: EngineInterface, offer: string, change: (r: Result) => Result | undefined): Promise<Result | undefined> {
  for (let i = 0; i < TRIES; i++) {
    const held = await resultAt($, offer)
    if (held.result === undefined) return undefined
    const next = change(held.result)
    if (next === undefined) return undefined
    if (await storeWrite($, keyOf(offer), next, held.version)) return next
  }
  throw new Error('the result was changed by another write each time it was tried')
}

// Every pass the store holds that reads as one, how many do not, and each of those in `broken`.
async function passesKept($: EngineInterface, keys: readonly string[]): Promise<{ passes: Pass[]; unread: number; broken: Broken[] }> {
  const passes: Pass[] = []
  const broken: Broken[] = []
  for (const key of keys.filter(k => k.startsWith(PASS_PREFIX))) {
    const v: unknown = await $.store.get(key)
    if (v === undefined || v === null) continue
    const subject = isFields(v) && typeof v.subject === 'string' ? v.subject : undefined
    const read = subject !== undefined ? readPass(subject, v) : { unread: 'it names no subject' }
    if ('unread' in read) broken.push({ key, subjects: subject !== undefined ? [subject] : [], why: read.unread, newer: writtenLater(v, PASS_LATEST) })
    else passes.push(read.pass)
  }
  return { passes, unread: broken.length, broken }
}

type TwoOf<F> = F extends Stored ? F & { offer: Extract<F['offer'], { bigger: unknown }> } : never
/** A stored offer of two versions, of whichever format wrote it, each format's fields kept apart. */
type StoredTwo = TwoOf<Stored>
// The offer a job was built under, where the store still holds it as one of two versions.
async function twoVersions($: EngineInterface, offer: string): Promise<StoredTwo | undefined> {
  const s = await storedOffer($, offer)
  return s !== undefined && 'bigger' in s.offer ? (s as StoredTwo) : undefined
}

async function chosenSince($: EngineInterface, offer: string | undefined): Promise<Since> {
  if (offer === undefined) return undefined
  try {
    const kept = await storedOffer($, offer)
    return kept === undefined ? null : standingSince(kept.picked)
  } catch {
    return null
  }
}

async function noBiggerPick($: EngineInterface, offer: string): Promise<boolean> {
  try {
    const pick = (await storedOffer($, offer))?.picked?.picked
    return pick !== undefined && pick !== 'bigger'
  } catch {
    return false
  }
}

/** What stands as the promise on a result of an offer the guard can no longer read, for Dan to judge it by. */
const unreadPromise = (offer: string): string => `what offer ${offer} promised, which the guard can no longer read`

// A sentence of what a version removes names no file, so the one format whose offers hold only
// those sentences lists none.
const listedBy = (s: StoredTwo): Listed => {
  const said = s.offer.bigger.removes
  return s.v === 1 ? { format: s.v, paths: undefined, said } : { format: s.v, paths: s.offer.bigger.removesPaths, said }
}

// What Dan chose on the questions a result holds, read from the questions and kept on the result:
// an answered question is removed from the store in time, and the result outlasts it. A deletion
// he allowed moves its files to the allowed list.
const withAnswers = (r: Result, answers: ReadonlyMap<string, Chosen>): Result | undefined => {
  let next = r
  const mine = r.question !== undefined && r.answer === undefined ? answers.get(r.question) : undefined
  if (mine !== undefined) next = { ...next, answer: mine }
  const removal = r.removal
  const theirs = removal !== undefined && removal.answer === undefined ? answers.get(removal.question) : undefined
  if (removal !== undefined && theirs !== undefined) {
    if (theirs.chose === 'delete') {
      const { removal: _settled, ...rest } = next
      next = { ...rest, allowed: [...new Set([...(r.allowed ?? []), ...removal.files])].slice(-ALLOWED_MAX) }
    } else next = { ...next, removal: { ...removal, answer: theirs } }
  }
  return next === r ? undefined : next
}

// ---- The two steps of a result's question ----

type Beside = { version: number; asked?: ResultAsked }

// The record beside a result. Throws where what is kept there does not read: the judge step it
// names cannot then be told from one never asked.
async function besideAt($: EngineInterface, offer: string): Promise<Beside> {
  const kept = await storeRead($, resultAskedKey(offer))
  if (kept.value === undefined || kept.value === null) return { version: kept.version }
  const read = readResultAsked(offer, kept.value)
  if ('unread' in read) throw new QuestionUnread(`the record beside the result of offer ${offer} does not read: ${read.unread}`)
  return { version: kept.version, asked: read.asked }
}

// Whether a judgment was given, or the question of a judge step written, before result `r` was
// recorded. It is then of the result `r` replaced, whose record the store kept beside the offer:
// the question of a result is owed only once that result is recorded, so neither the question nor
// an answer to it is older than the result.
const judgedBefore = (at: string, r: Result): boolean => Date.parse(at) < Date.parse(r.at)

// The judge step the record beside a result names, where it is that result's own.
const judgeOf = (beside: Beside, r: Result): NonNullable<ResultAsked['judge']> | undefined => {
  const judge = beside.asked?.judge
  return judge?.answer !== undefined && judgedBefore(judge.answer.at, r) ? undefined : judge
}

// What a result's questions open with, read from its offer where the store still holds it.
const openingOf =(r: Result, stored: StoredTwo | undefined): Opening => {
  const subject = stored !== undefined && 'subject' in stored.offer && words(stored.offer.subject) ? bare(stored.offer.subject) : undefined
  const picked = (stored as { picked?: { at?: unknown } } | undefined)?.picked?.at
  const name = subject !== undefined ? `The bigger version of ${subject}` : `The bigger version for ${r.shown}`
  if (isTime(picked)) {
    const day = dayOf(Date.parse(picked))
    const took = standingSince((stored as { picked?: unknown } | undefined)?.picked) === undefined ? 'You picked' : 'Your standing answer took'
    return { name, fact: `${took} its bigger version on ${day}.`, day }
  }
  const day = dayOf(Date.parse(r.at))
  return { name, fact: `Its result was recorded on ${day}.`, day }
}

// The offer a result was built under, or undefined where it is gone or no longer reads: a question
// is then worded from what the result itself holds. Throws where the store fails the read, which
// says nothing of the offer: a question worded without it then would keep the branch's name after
// the offer reads again.
async function offerFor($: EngineInterface, offer: string): Promise<StoredTwo | undefined> {
  try {
    return await twoVersions($, offer)
  } catch (err) {
    if (err instanceof OfferUnread) return undefined
    throw err
  }
}

type Place = { subject: string; main: string; branch: string | null; lasting: boolean; shown: string }

const placeOf = (r: Result, from?: Owed): Place => {
  if (from !== undefined) return { subject: from.subject, main: from.main, branch: from.branch, lasting: from.lasting, shown: from.shown }
  return { subject: r.subject, main: r.main, branch: placedIn(r.subject, r.main)?.branch ?? null, lasting: true, shown: r.shown }
}

/**
 * Owes the question a result with no answer waits on, and records where it stands: a judge step in
 * the record beside the result, a decide step on the result itself. Throws where the question
 * cannot be worded or kept, with nothing left half written.
 */
async function oweStep($: EngineInterface, callId: unknown, r: Result, place: Place, stored: StoredTwo | undefined, judgedDay?: string, judgedSince?: string): Promise<{ result: Result; owed: Owed }> {
  const which: Step = r.verdict === 'unjudged' && judgedDay === undefined ? 'judge' : 'decide'
  const opening = openingOf(r, stored)
  const owed = await oweAsked($, { id: idOf(callId), ...place, offer: r.offer, called: calledOf(r, which), parts: resultParts(r, which, opening, stored?.offer.asked.what, judgedDay, judgedSince) })
  try {
    if (which === 'judge') {
      // Written over whatever stands there: a record beside a result this one replaced names a question about that result.
      const was = await storeRead($, resultAskedKey(r.offer))
      const next: ResultAsked = { v: RESULT_ASKED_FORMAT, offer: r.offer, about: { kind: 'happened', what: opening.name, day: opening.day }, judge: { question: owed.id }, typed: [] }
      if (!(await storeWrite($, resultAskedKey(r.offer), next, was.version))) throw new Error('another write got there first')
      return { result: r, owed }
    }
    const next = await changedResult($, r.offer, was => (was.answer !== undefined || was.question !== undefined || was.at !== r.at ? undefined : { ...was, question: owed.id }))
    if (next === undefined) throw new Error('the result was answered, asked about or replaced by another write')
    return { result: next, owed }
  } catch (err) {
    await takenBack($, owed.id)
    throw err
  }
}

// Never throws: a question that cannot be taken back is said, and the failure it follows is still thrown by the caller.
async function takenBack($: EngineInterface, id: string): Promise<void> {
  await step($, `take back question ${id}, kept for a step that was not`, 'that question still stands, and its answer changes nothing', () => withdrawn($, id))
}

/**
 * A result the guard could not judge, carried on from Dan's answer at the judge step: his judgment
 * is kept in the record beside the result, `met` settles the result, and partly or not met owes the
 * decide step, which is handed back where this call owed it. A result with no answered judge step
 * comes back as it was. Throws where a record does not read or a write is refused.
 */
async function judgeSettled($: EngineInterface, callId: unknown, r: Result): Promise<{ result: Result; decide?: Owed }> {
  if (r.verdict !== 'unjudged' || r.answer !== undefined || r.question !== undefined) return { result: r }
  const beside = await besideAt($, r.offer)
  const judge = judgeOf(beside, r)
  if (beside.asked === undefined || judge === undefined) return { result: r }
  const q = await questionAt($, judge.question)
  let answer = judge.answer
  if (answer === undefined) {
    const a = q?.answer
    if (q === undefined || a === undefined || judgedBefore(q.at, r)) return { result: r }
    // An answer of a question asked whole, before the judge step was its own, settles the result as it did then.
    if (a.chose !== 'met' && a.chose !== 'not-met') return { result: (await changedResult($, r.offer, was => (was.answer !== undefined ? undefined : { ...was, answer: { at: a.at, chose: a.chose, ...standingKept(a) } }))) ?? r }
    answer = { at: a.at, session: a.session, chose: a.chose, wording: a.wording ?? 0, ...(a.recommended === 'met' || a.recommended === 'not-met' ? { recommended: a.recommended } : {}), ...standingKept(a) }
    const typed = [...beside.asked.typed, ...(q?.parts?.typed ?? []).map(t => ({ ...t, step: 'judge' as const }))].slice(-TYPED_KEPT)
    if (!(await storeWrite($, resultAskedKey(r.offer), { ...beside.asked, judge: { question: judge.question, answer }, typed }, beside.version))) throw new Error('another write got there first')
  }
  const at = answer.at
  if (answer.chose === 'met') return { result: (await changedResult($, r.offer, was => (was.answer !== undefined ? undefined : { ...was, answer: { at, chose: 'met', ...standingKept(answer) } }))) ?? r }
  const made = await oweStep($, callId, r, placeOf(r, q), await offerFor($, r.offer), dayOf(Date.parse(at)), standingSince(answer))
  return { result: made.result, decide: made.owed }
}

/**
 * The question a short or unjudged result with no answer waits on, as the store holds it, owed
 * again where it is gone. `offer` reads the result's offer and is asked only where a question is
 * owed again, so a question that still stands is handed back whether or not its offer can be read.
 * Throws where the question cannot be read, worded or kept, and whatever `offer` throws.
 */
async function openQuestion($: EngineInterface, callId: unknown, r: Result, place: Place, offer: () => Promise<StoredTwo | undefined>): Promise<{ result: Result; owed: Owed }> {
  const judge = r.verdict === 'unjudged' ? judgeOf(await besideAt($, r.offer), r) : undefined
  if (r.question !== undefined) {
    const gone = r.question
    const q = await questionAt($, gone)
    if (q !== undefined) return { result: r, owed: q }
    const cleared = await changedResult($, r.offer, was => {
      if (was.question !== gone || was.answer !== undefined) return undefined
      const { question: _gone, ...rest } = was
      return rest
    })
    if (cleared === undefined) throw new Error('the result was changed by another write while its question was read')
    r = cleared
  } else if (judge !== undefined && judge.answer === undefined) {
    const q = await questionAt($, judge.question)
    if (q !== undefined && !judgedBefore(q.at, r)) return { result: r, owed: q }
    // A question written before this result asks about the one it replaced. It is never asked of
    // this one: the record beside the result is written over below, so its answer changes nothing.
    if (q !== undefined && q.answer === undefined) await step($, `take back question ${q.id}, asked of the result this one replaced`, 'that question still stands, and its answer changes nothing', () => withdrawn($, q.id))
  }
  return oweStep($, callId, r, place, await offer(), judge?.answer?.chose === 'not-met' ? dayOf(Date.parse(judge.answer.at)) : undefined, standingSince(judge?.answer))
}

/**
 * A result's question kept under an older format, rewritten in place as one built from parts, under
 * the same id. One the guard could not judge becomes its judge step: the record beside the result
 * names it first, then the result lets go of it, then the question is rewritten, so a write that
 * stops between two of them is finished by the next call. Does nothing for any other question.
 */
async function resultConverted($: EngineInterface, id: string): Promise<void> {
  const q = await questionAt($, id)
  if (q === undefined || q.parts !== undefined || q.answer !== undefined || q.offer === undefined || q.kind !== 'worded') return
  const r = (await resultAt($, q.offer)).result
  if (r === undefined) return
  // Parts that make no question leave it as it is stored, where it can still be asked and answered.
  const unworded = async (err: unknown): Promise<undefined> => {
    if (!(err instanceof QuestionUnworded)) throw err
    await fault($, `word the question on ${id} from its parts`, 'it is asked as it is stored', err)
    return undefined
  }
  const removal = r.removal
  if (removal?.question === id) {
    // What the picked version lists is read from its offer, so with no offer it stays as it is stored.
    const listing = removal.answer === undefined ? await offerFor($, r.offer) : undefined
    if (listing !== undefined) await converted($, id, removalCalled(q.shown, removal.pr), removalParts(openingOf(r, listing), removal.files, listedBy(listing))).catch(unworded)
    return
  }
  if (r.answer !== undefined || (r.verdict !== 'short' && r.verdict !== 'unjudged')) return
  const stored = await offerFor($, r.offer)
  const opening = openingOf(r, stored)
  if (r.verdict === 'short') {
    if (r.question === id) await converted($, id, calledOf(r, 'decide'), resultParts(r, 'decide', opening, stored?.offer.asked.what)).catch(unworded)
    return
  }
  const made = asked(resultParts(r, 'judge', opening, stored?.offer.asked.what))
  if ('fault' in made) {
    await unworded(new QuestionUnworded(made.fault))
    return
  }
  const beside = await besideAt($, r.offer)
  const named = beside.asked?.judge?.question === id && beside.asked.judge.answer === undefined
  if (r.question !== id && !named) return
  if (!named) {
    const next: ResultAsked = { v: RESULT_ASKED_FORMAT, offer: r.offer, about: { kind: 'happened', what: opening.name, day: opening.day }, judge: { question: id }, typed: beside.asked?.typed ?? [] }
    if (!(await storeWrite($, resultAskedKey(r.offer), next, beside.version))) throw new Error('another write got there first')
  }
  await changedResult($, r.offer, was => {
    if (was.question !== id || was.answer !== undefined) return undefined
    const { question: _judge, ...rest } = was
    return rest
  })
  await converted($, id, calledOf(r, 'judge'), made.asked)
}

// A result as it stands once what Dan chose on its questions is read: an older question worded
// from parts, the judge step carried on, and each answer kept on the result. Where `removalUnread`
// is given, a deleted file question that does not read is handed to it and the rest is still read,
// so the question of the result itself is asked whether or not that one reads.
async function synced($: EngineInterface, r: Result, callId?: unknown, removalUnread?: (err: unknown) => void): Promise<Result> {
  if (r.question !== undefined && r.answer === undefined) {
    await resultConverted($, r.question)
    r = (await resultAt($, r.offer)).result ?? r
  }
  r = (await judgeSettled($, callId, r)).result
  const mine = r.question !== undefined && r.answer === undefined ? r.question : undefined
  const open = [mine, r.removal !== undefined && r.removal.answer === undefined ? r.removal.question : undefined]
  const answers = new Map<string, Chosen>()
  for (const id of open) {
    if (id === undefined) continue
    let q: Owed | undefined
    try {
      q = await questionAt($, id)
    } catch (err) {
      if (id === mine || removalUnread === undefined) throw err
      removalUnread(err)
      continue
    }
    if (q?.answer === undefined) continue
    // Before his answer is kept on the result, after which this question is read no more.
    if (id === mine) await typedBeside($, r, q)
    answers.set(id, { at: q.answer.at, chose: q.answer.chose, ...standingKept(q.answer) })
  }
  if (!answers.size) return r
  return (await changedResult($, r.offer, was => withAnswers(was, answers))) ?? r
}

// What Dan typed at a result's question before he answered it, copied beside the result, which
// outlasts the question. An entry already there is not copied again, so a call that stopped after
// this write is finished by the next. Throws where the record does not read or the write is refused.
async function typedBeside($: EngineInterface, r: Result, q: Owed): Promise<void> {
  const typed = q.parts?.typed ?? []
  if (!typed.length) return
  const which: Step = q.parts?.step ?? 'decide'
  const beside = await besideAt($, r.offer)
  const was = beside.asked?.typed ?? []
  const fresh = typed.filter(t => !was.some(x => x.step === which && x.at === t.at)).map(t => ({ ...t, step: which }))
  if (!fresh.length) return
  // The offer names a record made here. One already kept holds its name, and is added to whether or not the offer can be read.
  const named = async (): Promise<Omit<ResultAsked, 'typed'>> => {
    const opening = openingOf(r, await offerFor($, r.offer))
    return { v: RESULT_ASKED_FORMAT, offer: r.offer, about: { kind: 'happened', what: opening.name, day: opening.day } }
  }
  const next: ResultAsked = { ...(beside.asked ?? (await named())), typed: [...was, ...fresh].slice(-TYPED_KEPT) }
  if (!(await storeWrite($, resultAskedKey(r.offer), next, beside.version))) throw new Error('another write got there first')
}

// ---- The result tool ----

// What follows the guard's own failure line in a refusal. `unkept` leaves it off on a Claude Code
// too old, which no second send can mend.
const AGAIN = 'Send it again, and if it fails again tell Dan.'
const idOf = (callId: unknown): string => (typeof callId === 'string' ? callId : '')

// `unheld` is there for a job no merge is held for, since a merge is held for a subject with a live
// pass that names the offer or that the offer's kept jobs name: `no-pass` where the subject holds
// no live pass, `other-pass` where it holds one and neither names this offer.
type Job = { subject: string; branch: string | null; shown: string; lasting: boolean; ended: boolean; kindOfWork?: Pass['kindOfWork']; whatItIsFor?: Pass['whatItIsFor']; unheld?: 'no-pass' | 'other-pass' }

// The job a result of `offer` is for in the repository `main`: a pass claimed under a bigger pick
// of that offer, the one of the branch the call's path is on first and a live one before an ended
// one; then a job kept as claimed under that pick whose subject's pass another was written over,
// the call's branch first and one that has not merged before one that has; or the job an earlier
// result was written for once neither a pass nor a kept job names it. Where no pass names it and
// the record of the jobs claimed under the offer was written by a newer guard, `newer` says why
// that record is not read here, since which job this is can only be read there.
async function jobFor($: EngineInterface, offer: string, main: string, placedKey: string, prior: Result | undefined): Promise<Job | { newer: string } | undefined> {
  const keys = await $.store.keys()
  const kept = await passesKept($, keys)
  const mine = kept.passes.flatMap(p => {
    const at = p.kind === 'claimed' && p.offer === offer && p.picked === 'bigger' ? placedIn(p.subject, main) : undefined
    return at === undefined ? [] : [{ p, at }]
  })
  const best = mine.find(x => x.p.subject === placedKey && live(x.p)) ?? mine.find(x => live(x.p)) ?? mine[0]
  if (best !== undefined) return { subject: best.p.subject, branch: best.at.branch, shown: best.at.shown, lasting: best.p.lasting, ended: best.p.ended !== undefined, kindOfWork: best.p.kindOfWork, whatItIsFor: best.p.whatItIsFor }
  const passing = (subject: string): boolean => kept.passes.some(p => p.subject === subject && live(p))
  const all = await claimedKept($, keys)
  const lost = all.broken.find(b => b.offer === offer)
  if (lost?.newer) return { newer: lost.why }
  const under = (all.records.find(c => c.offer === offer)?.jobs ?? []).flatMap(j => {
    const at = j.picked === 'bigger' ? placedIn(j.subject, main) : undefined
    return at === undefined ? [] : [{ j, at }]
  })
  if (under.length) {
    const records = all.records
    const claimed = under.map(x => ({ ...x, merged: endedSince(x.j, records, kept.passes) !== undefined }))
    const job = claimed.find(x => x.j.subject === placedKey && !x.merged) ?? claimed.find(x => !x.merged) ?? claimed[0]
    if (job !== undefined) {
      const { j, at, merged } = job
      return { subject: j.subject, branch: at.branch, shown: at.shown, lasting: j.lasting, ended: merged, kindOfWork: j.kindOfWork, whatItIsFor: j.whatItIsFor, ...(passing(j.subject) ? {} : { unheld: 'no-pass' as const }) }
    }
  }
  // A record of this guard's own format that does not read: each subject its value still names
  // stands as a job, as the merge hold judges it, so the result that hold asks for can be recorded.
  if (lost !== undefined) {
    const named = lost.subjects.flatMap(subject => {
      const at = placedIn(subject, main)
      return at === undefined ? [] : [{ subject, at }]
    })
    const job = named.find(x => x.subject === placedKey) ?? named[0]
    if (job !== undefined) {
      // What kind of work it is comes from the record's own entry for the subject where that
      // still says it, then from the live pass the subject holds, so a result can be kept for it
      // where the offer cannot be read either.
      const said = lost.named?.find(n => n.subject === job.subject)
      const pass = kept.passes.find(p => p.subject === job.subject && live(p))
      const kindOfWork = said?.kindOfWork ?? pass?.kindOfWork
      const whatItIsFor = said?.whatItIsFor ?? pass?.whatItIsFor
      return {
        subject: job.subject,
        branch: job.at.branch,
        shown: job.at.shown,
        lasting: true,
        ended: false,
        ...(kindOfWork !== undefined ? { kindOfWork } : {}),
        ...(whatItIsFor !== undefined ? { whatItIsFor } : {}),
        ...(pass !== undefined ? {} : { unheld: 'no-pass' as const }),
      }
    }
  }
  if (prior !== undefined)
    return {
      subject: prior.subject,
      branch: placedIn(prior.subject, main)?.branch ?? null,
      shown: prior.shown,
      lasting: true,
      ended: false,
      kindOfWork: prior.kindOfWork,
      whatItIsFor: prior.whatItIsFor,
      unheld: passing(prior.subject) ? 'other-pass' : 'no-pass',
    }
  if (kept.unread) await fault($, `read ${kept.unread} of the passes it keeps`, 'a job built under one of them cannot be given a result', new Error('a stored pass no longer reads as one'))
  return undefined
}

// A claim kept for a checkout on no branch, which the guard kept before it refused one. No result
// is placed for it: it names no branch and no issue, and which repository its folder is of is not
// in its subject.
const TREE = 'tree:'

// How Dan reads a subject of any repository, as placedIn words one of the repository it is asked about.
const shownAnywhere = (subject: string): string => {
  const issue = /^issue:(.+)#(\d+)$/.exec(subject)
  if (issue !== null) return `issue ${issue[2] ?? ''} in ${base(issue[1] ?? '')}`
  if (subject.startsWith(TREE)) return `the checkout ${clip(base(subject.slice(TREE.length)))}`
  const cut = subject.lastIndexOf('@')
  return cut > 0 ? `${subject.slice(cut + 1)} in ${base(subject.slice(0, cut))}` : clip(subject)
}

// Why a claim found under an offer is no job of the repository `main` a result can be recorded for, in the words that follow its name, or nothing where it is one.
const unplacedSaid = (subject: string, main: string, offer: string): string => {
  if (subject.startsWith(TREE)) return `, which was on no branch when it was claimed, so no result can be recorded under that claim: claim offer ${offer} again from the job's branch, then send the result again`
  return placedIn(subject, main) === undefined ? ', which is not in the repository of the path given' : ''
}

type Found = { said: string; facts: Record<string, unknown> }

// What the store holds of an offer no job in `main` was found for, for the refusal to say and the
// events file to keep: the offer and Dan's pick, each dispatch still kept that names it, and each
// claim under it with what was written over its pass. Throws when the store fails or what it holds
// of the offer does not read.
async function foundFor($: EngineInterface, offer: string, main: string): Promise<Found> {
  const s = await storedOffer($, offer)
  const pick = s?.picked?.picked
  const replacedBy = pick === 'bigger' ? await offeredAgain($, offer, await $.session.id()) : undefined
  const offerSaid =
    s === undefined
      ? `no offer is stored under ${offer}`
      : s.state === 'pending'
        ? `offer ${offer} is stored and still waits on Dan's choice`
        : s.state === 'declined' || pick === undefined
          ? `offer ${offer} is stored and was closed with no pick`
          : pick === 'bigger'
            ? `offer ${offer} is stored and Dan picked the bigger version${replacedBy !== undefined ? `, and offer ${replacedBy}, which was offered in place of that pick and which he has answered, replaced it` : ''}`
            : pick === 'asked'
              ? `offer ${offer} is stored and Dan picked the version he asked for, not the bigger one`
              : `offer ${offer} is stored and had no bigger version to pick`
  const named = await namedBy($, offer, await passesKept($, await $.store.keys()))
  const dispatches = named.dispatches
  const dispatchSaid = dispatches.length ? `a dispatch names it for ${dispatches.map(d => shownAnywhere(d.subject).replace(/^issue /, 'issue #')).join(' and ')}` : 'no dispatch it keeps names that offer'
  const claims = new Map<string, ClaimedJob['over']>()
  for (const j of named.jobs) claims.set(j.subject, j.over)
  // A pass that names the offer stands, whatever was once about to be written over it.
  for (const p of named.passes) claims.set(p.subject, undefined)
  const here = [...claims.keys()].filter(subject => placedIn(subject, main) !== undefined).length
  const claimSaid = claims.size
    ? `a claim under it is recorded for ${[...claims]
        .map(([subject, over]) => {
          const by = over === undefined ? '' : `, written over by ${over.offer !== undefined ? `a claim under offer ${over.offer}` : `a pass of the kind ${over.kind}`}`
          return `${shownAnywhere(subject)}${by}${unplacedSaid(subject, main, offer)}`
        })
        .join(', and for ')}`
    : 'no claim under it is recorded'
  return {
    said: `${offerSaid}; ${dispatchSaid}; ${claimSaid}.`,
    facts: { stored: s?.state ?? 'none', ...(pick !== undefined ? { picked: pick } : {}), ...(replacedBy !== undefined ? { replacedBy } : {}), dispatched: dispatches.length, claimed: claims.size, here },
  }
}

async function takeResult($: EngineInterface, input: Record<string, unknown>, callId: unknown, agent: string | null): Promise<Answer> {
  if (agent !== null) return refused($, 'result', 'subagent', `Only the main session records a result. ${SUBAGENT}`, { agent })
  const now = await $.clock.now()
  const problem = resultProblem(input, dayOf(now))
  if (problem !== undefined) return refused($, 'result', 'input', problem)
  const offer = input.offer as string
  const path = input.path as string
  const placing = await step($, 'read which repository this result is for', 'nothing was recorded', () => subjectAt($, path))
  if ('said' in placing) return unkept(placing, AGAIN)
  if (placing.value === null) return refused($, 'result', 'no-checkout', `${clip(path)} is in no git checkout, so it does not say which repository the job is in. Nothing was recorded.`)
  const { main, key: placedKey } = placing.value
  const reading = await step($, `read what it keeps for offer ${offer}`, 'nothing was recorded', async () => {
    const held = await resultHeld($, offer)
    // What does not read as a result is no result to carry anything over from: this one is written over it.
    const lost = 'unread' in held ? held : undefined
    const was: Held = 'unread' in held ? { version: held.version } : held
    const found = await jobFor($, offer, main, placedKey, was.result?.main === main ? was.result : undefined)
    if (found !== undefined && 'newer' in found) return { was, lost, job: undefined, recordNewer: found.newer, stored: undefined, offerLost: undefined, found: undefined }
    const job = found
    if (job === undefined) return { was, lost, job, recordNewer: undefined, stored: undefined, offerLost: undefined, found: await foundFor($, offer, main) }
    // An offer that is gone or does not read leaves the job standing with no promise to judge by.
    try {
      const stored = await twoVersions($, offer)
      return { was, lost, job, recordNewer: undefined, stored, offerLost: stored === undefined ? { why: 'it is no longer stored as one of two versions', newer: false } : undefined, found: undefined }
    } catch (err) {
      if (!(err instanceof OfferUnread)) throw err
      return { was, lost, job, recordNewer: undefined, stored: undefined, offerLost: { why: err.message, newer: err.newer }, found: undefined }
    }
  })
  if ('said' in reading) return unkept(reading, AGAIN)
  const { was, lost, job, recordNewer, stored, offerLost, found: nothing } = reading.value
  // Sending the result again reads the same record, so this is refused with the one way out.
  if (recordNewer !== undefined)
    return refused(
      $,
      'result',
      'newer-format',
      `What the store holds as the jobs claimed under offer ${offer} is not read by this session's guard: ${recordNewer}. Nothing was recorded. ${NEWER_GUARD} Record the result there.`,
      { offer },
    )
  if (job === undefined)
    return refused(
      $,
      'result',
      'no-bigger-job',
      `No job in ${base(main)} is built under Dan's pick of the bigger version of offer ${offer}. What the guard found: ${nothing?.said ?? ''} A result is recorded for a job claimed under his pick of a bigger version, with the path of a file in that job's repository. Nothing was recorded.`,
      { offer, ...nothing?.facts },
    )
  // A result a newer guard wrote holds what this one cannot read, so it is never written over here.
  if (lost?.newer) return refused($, 'result', 'newer-format', `What the store holds as the result of offer ${offer} is not written over: ${lost.unread}. Nothing was recorded. ${NEWER_GUARD} Record the result there.`, { offer })
  const prior = was.result?.main === main ? was.result : undefined
  // With no offer to read and no promise carried on an earlier result, the result is kept as one
  // the guard cannot judge, under words that say so, and Dan is asked whether it met the promise
  // once it is measured.
  const carried = prior?.promised !== undefined && prior.promised.text !== unreadPromise(offer) ? prior.promised : undefined
  const unjudged = stored === undefined && carried === undefined && offerLost !== undefined
  if (unjudged && offerLost.newer)
    return refused($, 'result', 'newer-format', `Offer ${offer} is not read by this session's guard: ${offerLost.why}. Nothing was recorded. ${NEWER_GUARD} Record the result there.`, { offer })
  const promised = stored?.offer.bigger.promises ?? carried ?? (unjudged ? { text: unreadPromise(offer) } : undefined)
  const kindOfWork = job.kindOfWork ?? stored?.offer.kindOfWork
  const whatItIsFor = job.whatItIsFor ?? stored?.offer.whatItIsFor
  // Left for a job known only by a record of claimed jobs that does not read, whose offer cannot
  // be read either, where neither that record nor a live pass says what kind of work it is.
  if (promised === undefined || kindOfWork === undefined || whatItIsFor === undefined)
    return refused(
      $,
      'result',
      'offer-gone',
      `The guard can read neither offer ${offer}${offerLost !== undefined ? ` (${offerLost.why})` : ''} nor what kind of work this job is, so it has nothing to keep a result under. Nothing was recorded. Tell Dan the result yourself, beside what was promised: no session can run this merge, so it is his to run.`,
      { offer },
    )

  const label = input.label as (typeof TOOL_LABELS)[number]
  const number = typeof input.number === 'number' ? input.number : undefined
  // Refused before anything is written: a call the guard cannot judge from is sent again whole, and is never kept as a question for Dan.
  const judging = label === 'after-ship' ? { verdict: 'pending' as const } : unjudged ? { verdict: 'unjudged' as const } : verdictFrom(promised, number, input.parts)
  if ('faults' in judging) return refused($, 'result', judging.why, refusal('result', judging.faults), { offer })
  const parts = 'parts' in judging ? judging.parts : undefined
  const shipped = prior?.shipped === true || prior?.label === UNRECORDED || (prior?.label === 'after-ship' && prior.date !== undefined && now >= dueFrom(prior.date)) || job.ended
  const r: Result = {
    v: RESULT_FORMAT,
    offer,
    subject: job.subject,
    main,
    shown: job.shown,
    at: iso(now),
    session: await $.session.id(),
    headless: await headlessOf($),
    kindOfWork,
    whatItIsFor,
    promised,
    label,
    verdict: judging.verdict,
    shipped,
    basis: (input.basis as string).trim(),
    ...(label === 'after-ship' ? { date: input.date as string } : { measured: { text: (input.measured as string).trim(), ...(number !== undefined ? { number } : {}) } }),
    ...(prior?.pr !== undefined ? { pr: prior.pr } : {}),
    ...(prior?.removal !== undefined ? { removal: prior.removal } : {}),
    ...(prior?.allowed !== undefined ? { allowed: prior.allowed } : {}),
    ...(parts !== undefined ? { parts } : {}),
  }
  const asks = r.verdict === 'short' || r.verdict === 'unjudged'
  let asked: Owed | undefined
  let kept: Result = r
  // What the store held and could not be read goes to the errors file before this result is
  // written over it, and where it cannot be kept there nothing is written.
  let over = ''
  if (lost !== undefined) {
    const aside = await step($, `keep what the store held as the result of offer ${offer} before a new result is written over it`, 'nothing was recorded', () =>
      errorKept($, `read what the store held as the result of offer ${offer}, kept here before a new result is written over it`, lost.unread, lost.value),
    )
    if ('said' in aside) return unkept(aside, AGAIN)
    over = ` What the store held as its result before did not read as one (${lost.unread}) and was written over: ${aside.value}.`
  }
  // The judge step of the result this one replaces, read before its record is written over.
  let oldJudge: string | undefined
  const keeping = await step($, 'keep this result', 'nothing was recorded', async () => {
    const beside = await storeRead($, resultAskedKey(offer))
    const read = beside.value === undefined || beside.value === null ? undefined : readResultAsked(offer, beside.value)
    if (read !== undefined && 'asked' in read && read.asked.judge?.answer === undefined) oldJudge = read.asked.judge?.question
    if (!(await storeWrite($, keyOf(offer), r, was.version))) throw new Error('another write got there first')
    const back = await resultAt($, offer)
    if (back.result === undefined || back.result.at !== r.at || back.result.label !== r.label) throw new Error('the store did not keep it')
    return { beside: read === undefined ? undefined : beside.version }
  })
  if ('said' in keeping) return unkept(keeping, AGAIN)
  // The record beside the result this one replaces goes in a step of its own, once this one is
  // stored, so its failure is never said as the result's. It goes whatever this result's verdict:
  // a judgment Dan gave there was of the result replaced, and a judge step of this one writes a
  // record of its own once its question is kept. Where the removal fails nothing more is written
  // here: a judge step of this result writes over the record, and otherwise it goes with the next
  // result of this offer, or with this one when the store lets go of it.
  let left: string | undefined
  const besideVersion = keeping.value.beside
  if (besideVersion !== undefined) {
    const clearing = await step($, 'remove the record kept beside the result this one replaces', 'this result is recorded and that record is still in the store', async () => {
      if (!(await storeRemove($, resultAskedKey(offer), besideVersion))) throw new Error('another write got there first')
    })
    if ('said' in clearing) left = `${clearing.said} Do not send this result again for that.`
  }
  // The questions of the result this one replaces ask about a result that no longer stands.
  const old = was.result
  for (const gone of [old?.answer === undefined ? old?.question : undefined, oldJudge]) {
    if (gone !== undefined) await step($, `take back question ${gone} of the result this one replaces`, 'that question still stands, and its answer changes nothing', () => withdrawn($, gone))
  }
  // The result stands whether or not its question could be worded: a merge is held for one with none, and asks again.
  let unasked: string | undefined
  if (asks) {
    const owing = await step($, 'owe Dan the question this result asks', 'the result is recorded and its question is not asked yet', () =>
      oweStep($, callId, r, { subject: job.subject, main, branch: job.branch, lasting: job.lasting, shown: job.shown }, stored),
    )
    if ('said' in owing) unasked = owing.said
    else {
      asked = owing.value.owed
      kept = owing.value.result
    }
  }
  await $.ui.log(resultLine(kept))
  await logged(
    $,
    DECISIONS,
    'result',
    {
      offer,
      label,
      verdict: kept.verdict,
      shipped,
      kindOfWork,
      whatItIsFor,
      subject: job.subject,
      promised,
      basis: kept.basis,
      ...(kept.measured !== undefined ? { measured: kept.measured } : {}),
      ...(kept.parts !== undefined ? { parts: kept.parts } : {}),
      ...(kept.date !== undefined ? { date: kept.date } : {}),
      ...(old !== undefined ? { replaced: [{ what: 'result', label: old.label }] } : {}),
    },
    'write the decisions line for this result',
    `the result stands in the guard's store and is missing from ${DECISIONS}`,
  )
  const where = `Recorded for ${job.shown} (offer ${offer})`
  // One not measured yet asks nothing: its question waits on the result recorded once it is measured.
  const unread = !unjudged
    ? ''
    : label === 'after-ship'
      ? ` The guard can no longer read offer ${offer} (${offerLost.why}), so it cannot judge a result against what the offer promised: nothing is asked now. Once it is measured and recorded again with ${RESULT_TOOL}, Dan is asked whether it met it if the guard still cannot read the offer.`
      : ` The guard can no longer read offer ${offer} (${offerLost.why}), so it cannot judge this result against what the offer promised: Dan is asked whether it met it.`
  const also = `${left === undefined ? '' : ` ${left}`}${over}${unread}`
  const unheldSaid = `${job.shown} ${job.unheld === 'other-pass' ? 'is no longer built under this offer' : 'holds no pass the guard keeps any more'}, so the guard holds no merge`
  if (asked !== undefined) {
    await logged(
      $,
      DECISIONS,
      kept.verdict === 'short' ? 'shortfall' : 'side-by-side',
      { offer, owed: asked.id, verdict: kept.verdict, shipped, subject: job.subject },
      'write the decisions line for the question this result owes Dan',
      `the question stands in the guard's store and is missing from ${DECISIONS}`,
    )
    const found = kept.verdict === 'short' ? 'it came in short of what was promised' : 'the guard cannot compare what was measured with what was promised'
    const then = shipped ? 'It has shipped, so he decides what happens to it.' : job.unheld ? `${unheldSaid} for his answer.` : 'The guard holds its merge until he answers.'
    return { result: `${where}: ${found}, and Dan was shown a line. ${then}${also} ${askSaid(asked)}` }
  }
  if (unasked !== undefined) {
    const then = shipped ? 'It is asked at a later session start.' : job.unheld ? `${unheldSaid} for his answer. It is asked at a later session start.` : 'The guard holds its merge until he has answered, and words the question again at that merge.'
    return { result: `${where}, and Dan was shown a line. ${unasked} ${then} Tell Dan so in one line.${also}` }
  }
  if (label === 'after-ship')
    return {
      result: `${where}: it can only be measured after it ships, and Dan was shown a line. The guard does not hold its merge for a result. It is listed at each session start in ${base(main)} from ${dayOf(dueFrom(kept.date ?? ''))} until a result is recorded with ${RESULT_TOOL}.${also}`,
    }
  const met = kept.parts !== undefined ? 'it met what was promised, by the parts you marked, and Dan was shown a line with each part and its evidence' : 'it met what was promised, and Dan was shown a line'
  return { result: `${where}: ${met}. Nothing is asked${shipped ? '' : ', and the guard does not hold its merge for a result'}.${also}` }
}

// ---- A merge, before it runs ----

/**
 * A bigger pick a subject was claimed under before the pass it holds now, which names another offer
 * or none: the job as its offer's record keeps it. `passing` says the subject still has a pass, and
 * `live` a live one. `ended` is there once the job's own pass had ended, or its subject's pass has
 * since the claim: the job shipped with that merge.
 */
type Earlier = { offer: string; job: ClaimedJob; passing: boolean; live: boolean; used?: string; ended?: { at: string; pr?: number } }

// When a claimed job's subject merged, where it has since the claim: the end its own pass had, or
// the end of a pass the subject holds, or the end a later claim of the subject was kept with once
// its ended pass was written over. A subject merging is the job shipping, whichever offer its pass
// named by then.
const endedSince = (job: ClaimedJob, records: readonly Claimed[], passes: readonly Pass[]): { at: string; pr?: number } | undefined => {
  const since = (e: { at: string } | undefined): boolean => e !== undefined && Date.parse(e.at) >= Date.parse(job.at)
  return job.ended ?? passes.find(p => p.subject === job.subject && since(p.ended))?.ended ?? records.flatMap(r => r.jobs).find(j => j.subject === job.subject && since(j.ended))?.ended
}

// A branch holds one pass, so the pass says only which offer claimed it last. A result is owed for
// every bigger pick it was claimed under, and the picks before the last are read here, for the merge
// hold and for a session start's list alike. A job whose subject's pass names its offer is left to
// that pass.
const earlierPicks = (records: readonly Claimed[], passes: readonly Pass[]): Earlier[] =>
  records.flatMap(record =>
    record.jobs.flatMap((job): Earlier[] => {
      const held = passes.filter(p => p.subject === job.subject)
      if (job.picked !== 'bigger' || held.some(p => p.kind === 'claimed' && p.offer === record.offer)) return []
      const current = held.find(live)
      const ended = endedSince(job, records, passes)
      return [
        {
          offer: record.offer,
          job,
          passing: held.length > 0,
          live: current !== undefined,
          ...(current !== undefined ? { used: current.used } : {}),
          ...(ended !== undefined ? { ended: { at: ended.at, ...(ended.pr !== undefined ? { pr: ended.pr } : {}) } } : {}),
        },
      ]
    }),
  )

/**
 * A job the store holds a live pass for, with the offer it is built under. `earlier` marks a bigger
 * pick the subject was claimed under before its pass named another offer, `by` that offer where the
 * record says which: its merge waits for that pick's result too, and it is neither sized nor asked
 * about a deleted file, which belong to the pick the branch is built under now.
 */
type Standing = { offer: string; picked: StoredPick | 'released'; subject: string; lasting: boolean; earlier?: true; by?: string }
type Unread = { count: number; why: string }

// A released job's pass names no offer, so its offer is read from the question its release left,
// or, for an agent's branch, from the record its claim kept beside the pass (handed.ts). A record
// that does not read leaves out only its own job, which is released and so never held, and is
// counted in `handedUnread` with the first reason. A pass that does not read leaves out its job,
// and a record of an offer's claimed jobs that does not read leaves out the picks it holds: each
// is in `broken`, for the merge of a branch it is kept for to be held, and `passes` holds every
// pass that reads. `keys` are the store's keys as all of it was read from.
async function standing($: EngineInterface): Promise<{ jobs: Standing[]; passes: Pass[]; broken: Broken[]; handedUnread: Unread; keys: string[] }> {
  const keys = await $.store.keys()
  const kept = await passesKept($, keys)
  const claimed = await claimedKept($, keys)
  const jobs: Standing[] = []
  const handedUnread = { count: 0, why: '' }
  let released: Map<string, string> | undefined
  for (const p of kept.passes) {
    if (!live(p)) continue
    if (p.kind === 'claimed' && p.offer !== undefined && p.picked !== undefined) jobs.push({ offer: p.offer, picked: p.picked, subject: p.subject, lasting: p.lasting })
    else if (p.kind === 'released') {
      released ??= await releasedFrom($)
      let offer = released.get(p.subject)
      if (offer === undefined && p.agent !== null) {
        try {
          const h = await handedOf($, p.subject)
          if (h?.at === p.at) offer = h.released
        } catch (err) {
          handedUnread.count += 1
          if (!handedUnread.why) handedUnread.why = readable(err)
          continue
        }
      }
      if (offer !== undefined) jobs.push({ offer, picked: 'released', subject: p.subject, lasting: p.lasting })
    }
  }
  for (const e of earlierPicks(claimed.records, kept.passes)) {
    if (!e.live || e.ended !== undefined) continue
    const by = e.job.over?.offer
    jobs.push({ offer: e.offer, picked: 'bigger', subject: e.job.subject, lasting: e.job.lasting, earlier: true, ...(by !== undefined ? { by } : {}) })
  }
  return { jobs, passes: kept.passes, broken: [...kept.broken, ...claimed.broken], handedUnread, keys }
}

type Pull = { number: number; state: string; head: string; closes: number[]; additions: number; deletions: number; changedFiles: number; files: { path: string; deleted: boolean }[] }
const PULL_FIELDS = 'number,state,headRefName,closingIssuesReferences,additions,deletions,changedFiles,files'

// The issues gh says a pull request closes.
const closesIn = (listed: unknown): number[] => (Array.isArray(listed) ? listed : []).flatMap((i: unknown) => (isFields(i) && isCount(i.number) && i.number > 0 ? [i.number] : []))

// What gh says of the pull request a merge command names, within `ms` for every account it is
// asked as together, or why it could not be read. Throws when gh answers what does not read as one.
// The pull request is named by the command's own word for it, or, where the command names none,
// by the number `before` holds from the reading taken before the merge ran.
// gh runs in `root`, the checkout the merge ran in (a caller reading a pull request of a repository
// the command names may give any folder that is on disk). Once that folder is gone it runs in
// `main`, the main working tree, which names the same repository, but only where the pull request
// is named: gh naming none answers for the branch of the folder it runs in, and the main working
// tree is on another branch, so that reading would be of another pull request and is not taken.
async function pullRead($: EngineInterface, root: string, main: string, gh: MergeCommand, ms: number, before?: Pick<Pull, 'number'>): Promise<{ pull: Pull } | { unread: string }> {
  const names = gh.positionals[0] ?? (before === undefined ? undefined : String(before.number))
  const args = ['pr', 'view', ...(names !== undefined ? [names] : []), ...(typeof gh.named === 'string' ? ['--repo', gh.named] : []), '--json', PULL_FIELDS]
  const until = (await $.clock.now()) + ms
  const run: GhRunner = async (argv, env) => {
    const left = until - (await $.clock.now())
    if (left < LOOKUP_LEAST_MS) return { exitCode: 1, stdout: '', stderr: 'the time the guard gives this lookup ran out' }
    return ran($, argv, { cwd: root, ...(names !== undefined ? { instead: main } : {}), timeoutMs: left, ...(env ? { env } : {}) })
  }
  let r: Awaited<ReturnType<typeof askAnyAccount>>
  try {
    r = await askAnyAccount(run, args)
  } catch (err) {
    if (err instanceof FolderGone && names === undefined) return { unread: clip(`the merge command named no pull request, and ${err.folder}, the folder whose branch said which one it was for, is gone`) }
    return { unread: clip(readable(err)) }
  }
  if ('failures' in r) return { unread: clip(firstLine(r.failures[0]?.stderr ?? '') || 'gh gave no reason') }
  const x: unknown = JSON.parse(r.stdout)
  if (!isFields(x) || !isCount(x.number) || typeof x.state !== 'string' || typeof x.headRefName !== 'string' || !isCount(x.additions) || !isCount(x.deletions) || !isCount(x.changedFiles) || !Array.isArray(x.files))
    throw new Error("gh's answer for the pull request does not read as one")
  const closes = closesIn(x.closingIssuesReferences)
  const files = x.files.flatMap((f: unknown) => (isFields(f) && typeof f.path === 'string' && f.path ? [{ path: f.path, deleted: f.changeType === 'DELETED' }] : []))
  // Asked by a branch's name, gh may answer with a pull request of another branch (one whose
  // number the name is). That one is not this merge's.
  const branch = branchOf(gh)
  if (branch !== undefined && x.headRefName !== branch) return { unread: `no pull requests found for branch "${clip(branch, 120)}"` }
  return { pull: { number: x.number, state: x.state, head: x.headRefName, closes, additions: x.additions, deletions: x.deletions, changedFiles: x.changedFiles, files } }
}

const LIST_UNREAD = "gh's list of pull requests does not read as one"

// What gh lists of the pull requests of the repository `root` is a checkout of, within `ms` for
// every account it is asked as together: its rows, or why they could not be read. Never throws.
async function pullsListed($: EngineInterface, root: string, main: string, args: readonly string[], ms: number): Promise<{ rows: Fields[] } | { unread: string }> {
  try {
    const until = (await $.clock.now()) + ms
    const run: GhRunner = async (argv, env) => {
      const left = until - (await $.clock.now())
      if (left < LOOKUP_LEAST_MS) return { exitCode: 1, stdout: '', stderr: 'the time the guard gives this lookup ran out' }
      return ran($, argv, { cwd: root, instead: main, timeoutMs: left, ...(env ? { env } : {}) })
    }
    const r = await askAnyAccount(run, ['pr', 'list', ...args])
    if ('failures' in r) return { unread: clip(firstLine(r.failures[0]?.stderr ?? '') || 'gh gave no reason') }
    const x: unknown = JSON.parse(r.stdout)
    return Array.isArray(x) && x.every(isFields) ? { rows: x } : { unread: LIST_UNREAD }
  } catch (err) {
    return { unread: err instanceof SyntaxError ? LIST_UNREAD : clip(readable(err)) }
  }
}

// The one open pull request gh lists for a branch: the other way to the pull request of a merge
// that names none, where gh's own reading of the folder's branch found none. A branch of the same
// name in a fork is listed too, so more than one is no answer.
async function branchPull($: EngineInterface, root: string, main: string, gh: MergeCommand, branch: string, ms: number): Promise<{ number: number } | { unread: string }> {
  const listed = await pullsListed($, root, main, ['--head', branch, '--state', 'open', '--json', 'number,headRefName', '--limit', '5', ...(typeof gh.named === 'string' ? ['--repo', gh.named] : [])], ms)
  if ('unread' in listed) return listed
  const numbers = listed.rows.flatMap(r => (isCount(r.number) && r.headRefName === branch ? [r.number] : []))
  const one = numbers[0]
  if (one !== undefined && numbers.length === 1) return { number: one }
  return { unread: numbers.length ? `gh lists ${numbers.length} open pull requests for the branch` : 'gh lists no open pull request for the branch' }
}

// The jobs a pull request is the work of: its branch's, and each issue's it closes or its branch
// names where this session read that branch.
async function jobsOf($: EngineInterface, mine: readonly Standing[], main: string, pull: Pull): Promise<Standing[]> {
  return jobsAmong(mine, await subjectsOf($, main, pull))
}
// The subjects a pull request is the work of, its branch's first.
async function subjectsOf($: EngineInterface, main: string, pull: Pick<Pull, 'head' | 'closes'>): Promise<Set<string>> {
  const read = await subjectsRead($)
  const named = 'unread' in read ? [] : read.subjects.filter(s => s.main === main && s.branch === pull.head).flatMap(s => s.issues)
  return new Set([`${main}@${pull.head}`, ...[...pull.closes, ...named].map(n => issueSubject(main, n))])
}
// A branch's own pass first, so a job with a pass on its branch and on an issue is named by its branch.
const jobsAmong = (mine: readonly Standing[], subjects: ReadonlySet<string>): Standing[] =>
  mine.filter(j => subjects.has(j.subject)).sort((a, b) => Number(a.subject.startsWith('issue:')) - Number(b.subject.startsWith('issue:')))

/**
 * One reason a merge is held: what the session is told, and what Dan reads on the card. `earlier`
 * is there for a pick the branch was claimed under before the one it is built under now: the offer
 * that claimed it next, or null where the record does not say. `offer` is empty for a hold that is
 * for no job the guard could read: a pass or a record of claimed jobs that does not read. `pr` is
 * null for a merge whose pull request the guard could not tell or could not read: `said` and `card` are then whole
 * sentences that name what could not be read and the step that gets it read. `note` is said once,
 * after every hold. `unclaimed` is there for a hold of a pull request under no pass, which is for no
 * job either: the offers of this session's bigger picks that nothing names, the newest first.
 * `handedBack` marks one said to an agent, whose way out is the main session's: it ends by handing
 * back, and is never told to send the merge again. `maybe` is there for a hold of a command that
 * only may be a merge: what is said of that, once, after everything else. `unmended` marks one no
 * second send can clear, a Claude Code too old for the guard: it is never told to send the merge
 * again either, and its `safe` is empty, so its card shows no safe way.
 */
export type Hold = { offer: string; pr: number | null; shown: string; why: string; said: string; card: string; safe: string; earlier?: string | null; note?: string; unclaimed?: readonly string[]; handedBack?: true; unmended?: true; maybe?: string; since?: Since }

const SAFE_ASK ='The session asks you the question, then sends the same merge again.'
const SAFE_TOLD = 'The session tells you what failed, then sends the same merge again.'
// The safe way on the card of a hold for a record a newer version of the guard wrote. A held merge
// is told to send the same merge again after NEWER_GUARD, which is then from that session.
const NEWER_SAFE = 'A new session, started once the config is pulled, sends the same merge.'
const HELD_AGAIN = 'If the same merge is held for this again, tell Dan so in one line.'

// Whether the picked version lists a deleted file: its path, whole and to the character, is one
// of the paths listed. A file of the same name elsewhere is another file, and no list is no file.
const listedUnder = (file: string, listed: Listed): boolean => listed.paths !== undefined && listed.paths.includes(file)
const sameFiles = (a: readonly string[], b: readonly string[]) => a.length === b.length && [...a].sort().join('\n') === [...b].sort().join('\n')

// The files a pull request deletes that the picked version did not list, and Dan did not allow.
const unlistedIn = (pull: Pull, r: Result, listed: Listed): string[] =>
  pull.files
    .filter(f => f.deleted && !listedUnder(f.path, listed) && !(r.allowed ?? []).includes(f.path))
    .map(f => f.path)
    .slice(0, FILES_KEPT)

/**
 * The hold for the files in `unlisted`, with the question about them kept, converted in place where
 * it waits in an older format, or owed. Throws where the question cannot be kept, read or worded,
 * with no question left that the result does not name.
 */
async function removalJudged(
  $: EngineInterface,
  callId: unknown,
  job: Standing,
  at: { branch: string | null; shown: string },
  main: string,
  pull: Pull,
  r: Result,
  unlisted: readonly string[],
  listed: Listed,
  opening: Opening,
): Promise<Hold[]> {
  const was = r.removal
  const same = was !== undefined && was.pr === pull.number && sameFiles(was.files, unlisted)
  if (was !== undefined && !same) {
    // What it asked about is no longer what the pull request deletes. A question the store will not
    // remove is said and left: the result lets go of it either way, so its answer changes nothing.
    if (was.answer === undefined) await step($, `take back question ${was.question}, about files the pull request no longer deletes`, 'that question still stands, and its answer changes nothing', () => withdrawn($, was.question))
    await changedResult($, r.offer, x => {
      if (x.removal?.question !== was.question) return undefined
      const { removal: _gone, ...rest } = x
      return rest
    })
  }
  if (!unlisted.length) return []
  const since = await chosenSince($, job.offer)
  const hold = (why: string, said: string, card: string, safe: string): Hold => ({ offer: job.offer, pr: pull.number, shown: at.shown, why, said, card, safe, ...(since !== undefined ? { since } : {}) })
  const count = many(unlisted.length, 'file')
  const words = fileWords(unlisted.length)
  if (was !== undefined && same && was.answer?.chose === 'keep-files')
    return [
      hold(
        'removal-kept',
        `Dan chose ${putBack(unlisted.length)}, and the pull request still deletes ${filesSaid(unlisted)}. Restore ${words.them} on the branch.`,
        `it still deletes ${count} you chose to put back, for ${at.shown}.`,
        `The session restores the ${words.noun} on the branch, then sends the same merge again.`,
      ),
    ]
  const parts = removalParts(opening, unlisted, listed)
  const called = removalCalled(at.shown, pull.number)
  let q = was !== undefined && same ? await questionAt($, was.question) : undefined
  if (q !== undefined && q.parts === undefined && q.answer === undefined) q = (await converted($, q.id, called, parts)) ?? (await questionAt($, q.id))
  if (q === undefined || q.answer !== undefined) {
    const made = await oweAsked($, { id: idOf(callId), subject: job.subject, main, branch: at.branch, lasting: job.lasting, shown: at.shown, offer: job.offer, called, parts })
    q = made
    try {
      const named = await changedResult($, r.offer, x => ({ ...x, removal: { question: made.id, pr: pull.number, files: [...unlisted] } }))
      if (named === undefined) throw new Error('the result is no longer stored')
    } catch (err) {
      await takenBack($, made.id)
      throw err
    }
    await logged(
      $,
      DECISIONS,
      'removed',
      { offer: job.offer, pr: pull.number, count: unlisted.length, files: unlisted.slice(0, FILES_SAID), listed: listed.paths ?? [], offerFormat: listed.format, subject: job.subject, owed: made.id },
      'write the decisions line for a deletion the picked version did not list',
      `the question stands in the guard's store and is missing from ${DECISIONS}`,
    )
  }
  const [said, card] =
    listed.paths === undefined
      ? [
          `It deletes ${count} (${filesSaid(unlisted)}). The picked version ${NO_PATHS}, so each is asked about, and Dan has not answered.`,
          `it deletes ${count} for ${at.shown}. The bigger version ${NO_PATHS}, so each is asked about, and you have not answered.`,
        ]
      : [
          `It deletes ${count} the picked version did not list among the files it deletes (${filesSaid(unlisted)}), and Dan has not answered.`,
          `it deletes ${count} the bigger version for ${at.shown} did not list among the files it deletes, and you have not answered.`,
        ]
  return [hold('removal-unanswered', `${said} ${askSaid(q)}\n`, card, SAFE_ASK)]
}

// A job's result as the merge hold reads it: the result or none, or the failure to read it with
// what the session is told clears it. One a newer guard wrote is read by a session on that guard,
// one that reads under no format is recorded again over it, and a read the store failed is sent again.
async function resultForMerge($: EngineInterface, offer: string): Promise<{ held: Held } | { err: unknown; route: string; safe: string }> {
  let read: Held | UnreadResult
  try {
    read = await resultHeld($, offer)
  } catch (err) {
    return { err, route: HELD_AGAIN, safe: 'The session sends the same merge again.' }
  }
  if (!('unread' in read)) return { held: read }
  const err = new Error(read.unread)
  if (read.newer) return { err, route: NEWER_GUARD, safe: NEWER_SAFE }
  return { err, route: `Record the result again with ${RESULT_TOOL}: it is written over what the store holds, which is kept in the errors file first.`, safe: 'The session records the result again, then sends the same merge again.' }
}

// One job under a bigger pick, judged for the merge of its pull request: every reason to hold it.
async function jobJudged($: EngineInterface, callId: unknown, job: Standing, main: string, pull: Pull): Promise<Hold[]> {
  const at = placedIn(job.subject, main) ?? { branch: null, shown: clip(job.subject) }
  const since = await chosenSince($, job.offer)
  const hold = (why: string, said: string, card: string, safe: string): Hold => ({ offer: job.offer, pr: pull.number, shown: at.shown, why, said, card, safe, ...(since !== undefined ? { since } : {}), ...(job.earlier ? { earlier: job.by ?? null } : {}) })
  // The result holds its own copy of the promise, so only the files the offer lists as deleted are lost with it.
  let stored: Awaited<ReturnType<typeof twoVersions>>
  let offerUnread: unknown
  try {
    stored = await twoVersions($, job.offer)
    if (stored === undefined) offerUnread = new OfferUnread('the offer is no longer stored as one of two versions')
  } catch (err) {
    offerUnread = err
  }
  // A question owed again is worded from the offer, so a read the store failed is thrown there:
  // worded without it, the question would keep the branch's name once the offer reads again.
  const offerRead = async () => {
    if (offerUnread !== undefined && !(offerUnread instanceof OfferUnread)) throw offerUnread
    return stored
  }
  // A result that cannot be read is a hold of its own: what the job came to is not known, so its
  // merge is never let through for it.
  const read = await resultForMerge($, job.offer)
  if ('err' in read) {
    const said = await fault($, `read the result of offer ${job.offer}, kept in its store as ${keyOf(job.offer)}`, 'its merge is held', read.err)
    const { deny } = unkept({ said, err: read.err }, read.route)
    const card = `the guard cannot read the result it keeps for ${at.shown}.`
    return [read.err instanceof TooOld ? { ...hold('result-unread', deny, card, ''), unmended: true } : hold('result-unread', deny, card, read.safe)]
  }
  const held = read.held
  if (held.result === undefined || held.result.label === UNRECORDED) {
    const promise = stored !== undefined ? ` (${quoted(stored.offer.bigger.promises.text)})` : ''
    return [
      hold(
        'no-result',
        `No result is recorded for it. Record what was measured beside what was promised${promise} with ${RESULT_TOOL}, or, where it can only be measured after it ships, with the label after-ship and its date.`,
        `no result is recorded for ${at.shown}, built under ${whosePick(since).yours} of the bigger version.`,
        'The session records the result, then sends the same merge again.',
      ),
    ]
  }
  // A result that waits on Dan holds the merge whether or not its question can be read or worded:
  // what fails there is a hold of its own, never a merge let through.
  let r = held.result
  let open: Owed | undefined
  let unasked: unknown
  // The deleted file question waits on Dan the same way: where his answer to it could not be read,
  // the files it asks about are still held for.
  let removalUnread: unknown
  let answersRead = false
  const waits = (x: Result) => (x.verdict === 'short' || x.verdict === 'unjudged') && x.answer === undefined
  try {
    r = await synced($, held.result, callId, err => {
      removalUnread = err
    })
    answersRead = true
    if (waits(r)) {
      const found = await openQuestion($, callId, r, { subject: job.subject, main, branch: at.branch, lasting: job.lasting, shown: at.shown }, offerRead)
      r = found.result
      open = found.owed
    }
  } catch (err) {
    const removalOpen = !answersRead && r.removal !== undefined && r.removal.answer === undefined
    if (!waits(r) && !removalOpen) throw err
    if (waits(r)) unasked = err
    if (removalOpen) removalUnread = err
  }
  const holds: Hold[] = []
  if (r.verdict === 'short' || r.verdict === 'unjudged') {
    const short = r.verdict === 'short'
    if (unasked !== undefined) {
      const said = await fault($, `read or word the question the result of offer ${job.offer} owes Dan`, 'its merge is held, and the question is worded again at the next merge', unasked)
      await event($, 'merge-hold-unasked', { offer: job.offer, error: clip(readable(unasked)) })
      holds.push(
        hold(
          'question-unread',
          `Its result waits on an answer from Dan. ${said} Tell Dan so in one line, and send the same merge again once the guard can ask him.`,
          `the result for ${at.shown} waits on your answer, and the guard could not read or word its question.`,
          SAFE_TOLD,
        ),
      )
    } else if (r.answer === undefined && open !== undefined) {
      const q = open
      const judged = q.parts?.step === 'decide' ? await step($, `read who judged the result for ${at.shown}`, 'the hold names Dan as the one who judged it', async () => standingSince((await besideAt($, r.offer)).asked?.judge?.answer)) : undefined
      const since = judged !== undefined && 'value' in judged ? judged.value : undefined
      holds.push(
        short
          ? hold('short-unanswered', `Its result came in short of what was promised and Dan has not answered. ${askSaid(q)}\n`, `the result for ${at.shown} came in short of what was promised and you have not answered.`, SAFE_ASK)
          : q.parts?.step === 'decide'
            ? hold('decide-unanswered', `${since === undefined ? 'Dan' : `Dan's standing answer of ${since}`} judged its result partly or not met, and what happens next is not settled. ${askSaid(q)}\n`, `${since === undefined ? 'you' : 'your standing answer'} judged the result for ${at.shown} partly or not met, and what happens next is not settled.`, SAFE_ASK)
            : hold('unjudged-unanswered', `The guard could not judge its result against what was promised, and Dan has not answered. ${askSaid(q)}\n`, `the guard could not judge the result for ${at.shown} against what was promised, and you have not answered.`, SAFE_ASK),
      )
    } else if (r.answer?.chose === 'keep-going' && !r.shipped) {
      holds.push(
        hold(
          'keep-going',
          `${whoChose(r.answer)} ${KEEP_BUILDING} on its ${short ? 'short ' : ''}result, so it is held until a new result is recorded with ${RESULT_TOOL}.`,
          `${standingSince(r.answer) === undefined ? 'you chose' : 'your standing answer chose'} ${KEEP_BUILDING} on the ${short ? 'short ' : ''}result for ${at.shown}, and no new result is recorded.`,
          'The session records a new result, then sends the same merge again.',
        ),
      )
    }
  }
  // A deleted file is asked about under the pick the branch is built under now.
  if (job.earlier) return holds
  if (stored === undefined) {
    // With no list to read, no deleted file can be said to be on it, so each one Dan has not
    // allowed holds the merge: nothing is asked, since the question is worded from the list.
    const unchecked = unlistedIn(pull, r, { format: 0, paths: undefined, said: [] })
    if (!unchecked.length) return holds
    const count = many(unchecked.length, 'file')
    const said = await fault($, `read the files offer ${job.offer} lists among those it deletes`, `its merge is held for the ${count} pull request ${pull.number} deletes (${filesSaid(unchecked)})`, offerUnread)
    const newer = offerUnread instanceof OfferUnread && offerUnread.newer
    const route = newer
      ? NEWER_GUARD
      : offerUnread instanceof OfferUnread
        ? `Tell Dan so in one line. To go on without that offer, put ${fileWords(unchecked.length).them} back on the branch, or make a new offer for this work with ${OFFER_TOOL} and, once Dan has picked a version, claim the branch under it: the files it deletes are then checked against that pick.`
        : HELD_AGAIN
    holds.push(hold('offer-unread', `${said} ${route}`, `it deletes ${count} for ${at.shown}, and the guard cannot read the offer that says which files the bigger version deletes.`, newer ? NEWER_SAFE : SAFE_TOLD))
    return holds
  }
  // A deletion Dan has not allowed holds the merge whether or not its question can be kept, read
  // or worded: what fails there is a hold of its own, never a merge let through.
  const listed = listedBy(stored)
  const unlisted = unlistedIn(pull, r, listed)
  let removalFailed = removalUnread
  if (removalFailed === undefined) {
    try {
      holds.push(...(await removalJudged($, callId, job, at, main, pull, r, unlisted, listed, openingOf(r, stored))))
    } catch (err) {
      removalFailed = err
    }
  }
  if (removalFailed === undefined) return holds
  const words = fileWords(unlisted.length)
  if (!unlisted.length) {
    await fault($, `read the question about files the pull request for offer ${job.offer} no longer deletes`, 'that question may still stand, and its answer changes nothing', removalFailed)
    return holds
  }
  const said = await fault($, `keep, read or word the question about ${words.them} for offer ${job.offer}`, 'its merge is held, and the question is worded again at the next merge', removalFailed)
  await event($, 'merge-hold-unasked', { offer: job.offer, error: clip(readable(removalFailed)) })
  const count = many(unlisted.length, 'file')
  holds.push(
    hold(
      'question-unread',
      `It deletes ${count}${listed.paths === undefined ? '' : ' the picked version did not list among the files it deletes'} (${filesSaid(unlisted)}). ${said} Tell Dan so in one line, and send the same merge again once the guard can ask him.`,
      `it deletes ${count} you have not allowed, for ${at.shown}, and the guard could not keep, read or word the question about ${words.them}.`,
      SAFE_TOLD,
    ),
  )
  return holds
}

type After = { root: string; main: string; gh: MergeCommand; pr: string; jobs: Standing[]; pull?: Pull }

/**
 * The offers a merge that was not held is recorded as passed for: each whose job was judged.
 * Undefined where no job was judged, since the merge then passed for none: the judging of every
 * job failed, or the merge was looked up only for records that do not read and hold nothing.
 */
export const passedFor = (offers: readonly string[], failed: readonly string[]): string[] | undefined => {
  const judged = offers.filter(o => !failed.includes(o))
  return judged.length ? judged : undefined
}

/**
 * Each job of a merge judged on its own. What judging one throws is said as the guard's own failure
 * for that job alone, which is then not held for, and every other job is still judged: one failure
 * never takes another job's hold with it. The offer of each job whose judging failed is added to
 * `failed`, so a merge that then passes is not recorded as passed for it. Never throws.
 */
export async function judgedApart<J extends { offer: string }>($: EngineInterface, pr: number, jobs: readonly J[], judge: (job: J) => Promise<Hold[]>, failed: string[] = []): Promise<Hold[]> {
  const holds: Hold[] = []
  for (const job of jobs) {
    const one = await step($, `judge the job under offer ${job.offer} before the merge of pull request ${pr}`, 'the merge was not held for that job, and every other job of the merge was still judged', () => judge(job))
    if ('said' in one) {
      failed.push(job.offer)
      await event($, 'merge-hold-unread', { why: 'job-failed', pr: String(pr), offer: job.offer, error: clip(readable(one.err)) })
    } else holds.push(...one.value)
  }
  return holds
}

// The records in `lost` kept for a subject the pull request is the work of, each with that subject.
// A pass is found by the key a pass of one of those subjects is kept under, whatever its value
// says, or by the branch its value still names: a branch's pass can be kept under the key of
// another session, and an issue's is kept under one key only. A record of claimed jobs counts only for a
// subject whose live pass names another offer: where the pass names the record's own offer the
// record says nothing the pass does not, and a subject with no live pass is held for nothing.
async function unreadFor($: EngineInterface, lost: readonly Broken[], subjects: ReadonlySet<string>, passes: readonly Pass[]): Promise<{ record: Broken; subject: string }[]> {
  if (!lost.length) return []
  const session = await $.session.id()
  const keys = new Map<string, string>()
  for (const s of subjects) for (const lasting of [true, false]) keys.set(await passKey(s, lasting, session), s)
  return lost.flatMap(record => {
    const offer = record.offer
    const subject =
      offer === undefined
        ? (keys.get(record.key) ?? record.subjects.find(s => subjects.has(s) && !s.startsWith('issue:')))
        : record.subjects.find(s => subjects.has(s) && passes.some(p => p.subject === s && live(p)) && !passes.some(p => p.subject === s && p.kind === 'claimed' && p.offer === offer))
    return subject === undefined ? [] : [{ record, subject }]
  })
}

// The hold for a pass or a record of claimed jobs that cannot be read and is kept for `subject`, a
// subject of the pull request. What it would have said of the job is not known, so the merge is
// held for the record itself, under no offer.
async function unreadHold($: EngineInterface, record: Broken, subject: string, main: string, pull: Pull): Promise<Hold> {
  const shown = placedIn(subject, main)?.shown ?? clip(subject)
  const pass = record.offer === undefined
  const doing = pass ? `read the pass it keeps for ${shown}, in its store as ${record.key}` : `read the jobs claimed under offer ${record.offer}, in its store as ${record.key}`
  const said = await fault($, doing, 'this merge is held', new Error(record.why))
  const means = pass
    ? 'With no pass to read, the guard cannot tell which version the job is built under or whether a result is owed for it.'
    : `That record names ${shown}, so a result may be owed for a bigger pick it was claimed under before.`
  // A claim under Dan's pick sets aside each pass kept for its subject that does not read (keepPass).
  const again = subject.startsWith('issue:') ? `Name the issue again with ${COVER_TOOL}` : `Claim it again with ${CLAIM_TOOL}`
  const route = record.newer ? NEWER_GUARD : `${again} under an offer Dan picked: the new pass is written over this one, which is kept in the errors file first.`
  return {
    offer: '',
    pr: pull.number,
    shown: placedIn(`${main}@${pull.head}`, main)?.shown ?? clip(pull.head),
    why: 'record-unread',
    said: `${said} ${means} ${route}`,
    card: pass ? `the guard cannot read the pass it keeps for ${shown}.` : `the guard cannot read the jobs it keeps as claimed under offer ${record.offer}, which name ${shown}.`,
    safe: record.newer ? NEWER_SAFE : 'The session claims the work again under your pick, then sends the same merge again.',
  }
}

/**
 * This session's bigger picks that nothing names, as a merge is judged (unclaimed.ts): the picks,
 * the newest first, the session they are read for, the time they are aged from, and whether the
 * held call is an agent's, which can claim none of them. An offer records no repository, so the
 * picks are at stake in every repository a merge may be in.
 */
type Unnamed = { picks: readonly Unclaimed[]; session: string; now: number; agent: boolean }

/** What the store holds as a merge is judged: the jobs it reads, every pass that reads, each pass or record of claimed jobs that does not, and this session's bigger picks nothing names. */
type Kept = { jobs: readonly Standing[]; passes: readonly Pass[]; broken: readonly Broken[]; unnamed: Unnamed }

const bigger = (list: readonly Standing[]): Standing[] => list.filter(j => j.picked === 'bigger')
const shownIn = (subject: string, main: string): string => placedIn(subject, main)?.shown ?? clip(subject)
const once = <T>(items: readonly T[]): T[] => [...new Set(items)]

/** A repository a merge is in, or may be in: a checkout of it, with the jobs and the records that do not read kept for it, and the picks nothing names. */
type Repo = { root: string; main: string; mine: Standing[]; lost: Broken[]; unnamed: Unnamed }

const repoOf = (root: string, main: string, kept: Kept): Repo => ({
  root,
  main,
  mine: kept.jobs.filter(j => placedIn(j.subject, main) !== undefined),
  // A record whose value names no subject may be of any repository, so it is looked for in each.
  lost: kept.broken.filter(b => !b.subjects.length || b.subjects.some(s => placedIn(s, main) !== undefined)),
  unnamed: kept.unnamed,
})

// ---- A bigger pick of this session that nothing names ----
//
// A pull request is held for such a pick only where it is under no pass: none of its subjects holds
// a live pass that lasts or is this session's. An offer records no repository, so which pull
// request a pick's job is cannot be read from it, and a pick whose job was offered again by an
// offer that did not say so can never honestly be claimed. A pull request with a pass of its own
// says what it is built under, and is left to that pass (tests/measured-4700.txt).

// Whether none of `subjects` holds a live pass that lasts or is the session's own.
const unpassed = (subjects: ReadonlySet<string>, passes: readonly Pass[], session: string): boolean => !passes.some(p => live(p) && subjects.has(p.subject) && (p.lasting || p.session === session))

// The picks as a hold of a pull request under no pass names them: each by its job, its offer and how long ago Dan picked.
const picksListed = (u: Unnamed): string => {
  const said = u.picks.slice(0, LISTED_MAX).map(p => pickListed(p, u.now))
  if (u.picks.length === 1) return `${whosePick(u.picks[0]?.since).his} of ${said[0] ?? ''}`
  const more = u.picks.length > LISTED_MAX ? [`${u.picks.length - LISTED_MAX} more`] : []
  return `${u.picks.every(p => p.since === undefined) ? "Dan's picks" : 'the picks Dan or his standing answer made'} of ${[...said.map((s, i) => (i ? `of ${s}` : s)), ...more].join(', and ')},`
}

// The picks as what is at stake where the guard cannot place a merge: one named, or their count and the newest.
const pickStaked = (u: Unnamed): string => {
  const newest = u.picks[0]
  if (newest === undefined) return ''
  return u.picks.length === 1
    ? `this session holds ${whosePick(newest.since).his} of ${pickNamed(newest)} (offer ${newest.offer}) with no claim and no dispatch under it`
    : `this session holds ${picksBy(u.picks).his} of a bigger version with no claim and no dispatch under them, the newest ${newest.subject !== undefined ? `of ${bare(clip(newest.subject, QUOTED_TIGHT))} ` : ''}(offer ${newest.offer})`
}

// The same on the card Dan reads.
const pickCard = (u: Unnamed): string => {
  const newest = u.picks[0]
  if (newest === undefined) return ''
  return u.picks.length === 1
    ? `${whosePick(newest.since).yours} of ${pickNamed(newest)} (offer ${newest.offer}) has no job claimed under it`
    : `${picksBy(u.picks).yours} of a bigger version have no job claimed under them, the newest ${newest.subject !== undefined ? `of ${bare(clip(newest.subject, QUOTED_TIGHT))} ` : ''}(offer ${newest.offer})`
}

/**
 * This session's bigger picks that nothing names, the newest first, read from the store as a merge
 * is judged against it, for the offer tool to name them. Throws when the store fails.
 */
export async function picksUnnamed($: EngineInterface): Promise<{ picks: Unclaimed[]; session: string }> {
  const { passes, broken, keys } = await standing($)
  const read = await unclaimedPicks($, keys, { passes, broken })
  return { picks: read.picks, session: read.session }
}

const safeClaimed = (pick: string): string => `The session claims the job under ${pick}, or records what this pull request is built under, then sends the same merge again.`
const safeElsewhere = (pick: string): string => `The session claims the job ${pick} is for, from a checkout of the repository where this pull request is that job, then sends the same merge again.`

// The hold of an open pull request under no pass while the session holds a bigger pick nothing
// names. Its ways out are the guard's own records: a claim or a cover under the pick, after which
// the merge waits for the pick's result, or a pass of the pull request's own. `elsewhere` is the
// repository of a pull request read by the name the command gives it, which the guard keeps
// nothing for: a claim and a cover each take a path in a checkout, so the ways out are a claim
// from a checkout of that repository, or a claim under the pick wherever its job is built, after
// which no pick is left that nothing names.
const unclaimedHold = (u: Unnamed, shown: string, pull: Pull, elsewhere?: string): Hold => {
  const one = u.picks.length === 1
  const it = one ? 'it' : 'any of them'
  const offer = one ? `offer ${u.picks[0]?.offer ?? ''}` : 'its offer'
  const held = `no pass is on record for its branch or for an issue it closes, and this session holds ${picksListed(u)} with no claim and no dispatch under ${it}, so a result for ${it} would be refused.`
  const way = u.agent
    ? `Only the main session claims an offer for a job. ${SUBAGENT}`
    : elsewhere !== undefined
      ? `The guard keeps nothing for ${elsewhere}, so it knows no checkout of it to read this pull request's branch in. If this pull request is ${one ? 'that job' : 'one of those jobs'}, claim it from a checkout of ${elsewhere}, cloning it first where this Mac has none: ${CLAIM_TOOL} with ${offer} and the path of a file in that branch's checkout. The merge is then held for its result. If ${one ? 'that job is' : 'those jobs are'} other work, claim ${one ? 'it' : 'each'} where it is built, under ${offer}: this merge is not held once ${one ? 'the pick has' : 'each pick has'} a claim under it.`
      : `If this pull request is ${one ? 'that job' : 'one of those jobs'}, claim it: ${CLAIM_TOOL} with ${offer} and the path of a file in that branch's checkout, or, where the checkout is gone, ${COVER_TOOL} with ${offer} and the issue it closes. The merge is then held for its result. If it is another job, put that job's own pass on record the same way, under the offer Dan picked for it or as an exemption.`
  return {
    offer: '',
    pr: pull.number,
    shown,
    why: 'unclaimed-pick',
    said: `${held} ${way}`,
    card: `nothing on record says which version ${shown} builds, and ${pickCard(u)}.`,
    safe: (elsewhere !== undefined ? safeElsewhere : safeClaimed)(u.picks.every(p => p.since === undefined) ? 'your pick' : 'that pick'),
    unclaimed: u.picks.map(p => p.offer),
    ...(u.agent ? { handedBack: true as const } : {}),
  }
}

/** What is left of the one limit every lookup ahead of a merge shares. */
type Left = () => Promise<number>

// A pull request a merge is of, judged in its repository: every reason to hold the merge. Each way
// the guard finds a merge's pull request (the command's own word for it, its branch, a repository
// its folder may be in) ends here, so one found another way is held for what a named one is, and a
// reason to hold added here holds on every route. The key of each record that does not read and
// the merge is held for is added to `heldFor`.
async function pullJudged($: EngineInterface, callId: unknown, at: Repo, gh: MergeCommand, pull: Pull, passes: readonly Pass[], after: After[], heldFor: Set<string>): Promise<Hold[]> {
  const { root, main, mine, lost, unnamed } = at
  if (pull.state !== 'OPEN' && pull.state !== 'MERGED') return []
  const subjects = await subjectsOf($, main, pull)
  const matched = jobsAmong(mine, subjects)
  const unread = pull.state === 'OPEN' ? await unreadFor($, lost, subjects, passes) : []
  // Where a pass kept for the pull request does not read, that record's hold stands alone: the
  // claim that writes over it is also what names a pick.
  const unclaimed = pull.state === 'OPEN' && unnamed.picks.length > 0 && !unread.some(u => u.record.offer === undefined) && unpassed(subjects, passes, unnamed.session)
  if (!matched.length && !unread.length && !unclaimed) return []
  const built = matched.filter(j => !j.earlier)
  if (built.length) after.push({ root, main, gh, pr: gh.positionals[0] ?? 'of this branch', jobs: built, pull })
  // Each offer once, as the job a pass names it for where there is one.
  const judged = [...bigger(built), ...bigger(matched).filter(j => j.earlier)].filter((j, i, all) => all.findIndex(x => x.offer === j.offer) === i)
  if (pull.state !== 'OPEN' || (!judged.length && !unread.length && !unclaimed)) return []
  if (judged.length && pull.files.length < pull.changedFiles)
    await fault(
      $,
      `read every file of pull request ${pull.number} before its merge`,
      'a deletion among the rest was not checked against the files the picked version lists as deleted',
      new Error(`gh listed ${pull.files.length} of its ${pull.changedFiles} files`),
    )
  // A record of claimed jobs of this guard's own format that does not read is taken at its most:
  // the subject it names is judged as a job that still owes the result of the record's offer,
  // unless the stored offer says Dan picked no bigger version of it. Its way out is that result.
  const owing = new Map<Standing, string>()
  const records: typeof unread = []
  for (const u of unread) {
    const offer = u.record.offer
    if (offer === undefined || u.record.newer) {
      records.push(u)
      continue
    }
    if ([...judged, ...owing.keys()].some(j => j.offer === offer) || (await noBiggerPick($, offer))) continue
    const by = passes.find(p => p.subject === u.subject && live(p) && p.kind === 'claimed')?.offer
    const shown = placedIn(u.subject, main)?.shown ?? clip(u.subject)
    const said = await fault($, `read the jobs claimed under offer ${offer}, in its store as ${u.record.key}`, `${shown}, which it names, is judged as a job that still owes the result of that offer`, new Error(u.record.why))
    owing.set({ offer, picked: 'bigger', subject: u.subject, lasting: true, earlier: true, ...(by !== undefined ? { by } : {}) }, said)
    heldFor.add(u.record.key)
  }
  const failed: string[] = []
  const holds = await judgedApart(
    $,
    pull.number,
    [...judged, ...owing.keys()],
    async job => {
      const found = await jobJudged($, callId, job, main, pull)
      const said = owing.get(job)
      return said === undefined ? found : found.map(h => ({ ...h, said: `${said} ${h.said}` }))
    },
    failed,
  )
  for (const u of records) {
    holds.push(await unreadHold($, u.record, u.subject, main, pull))
    heldFor.add(u.record.key)
  }
  // A pick nothing names is no job judged here, so it is in the held line and never in a passed one.
  if (unclaimed) holds.push(unclaimedHold(unnamed, shownIn(`${main}@${pull.head}`, main), pull))
  // A job whose judging failed was not judged, so the merge is not recorded as passed for it: its
  // own `merge-hold-unread` line says what happened. Where no job was judged at all, nothing is
  // recorded as passed.
  const offers = passedFor([...judged, ...owing.keys()].map(j => j.offer), failed)
  if (holds.length)
    await event($, 'merge-held', {
      pr: pull.number,
      offers: once(holds.flatMap(h => [h.offer, ...(h.unclaimed ?? [])]).filter(o => o !== '')),
      ...(records.length ? { records: records.map(u => u.record.key) } : {}),
      why: holds.map(h => h.why),
    })
  else if (offers !== undefined) await event($, 'merge-passed', { pr: pull.number, offers })
  return holds
}

// ---- A merge the guard cannot place ----
//
// Four things can keep the guard from reading which pull request a merge is of: the command
// (what it runs, or the pull request it names, is filled in by the shell, or it merges through
// GitHub's API with no pull request's number), the pull request (the command names none and gh
// reads none from the folder's branch), the folder (a cd the reader cannot follow, or a folder in
// no checkout) and the repository (the command names another than its folder's). Each is looked
// for another way first. Where that finds the pull request it is
// judged by `pullJudged`, as a named one is; where it shows no pull request the merge could be of
// is a job's, the merge runs; and where it is still not known, the merge is held, the hold naming
// what could not be read and the step that gets it read.

/**
 * Which of them kept the guard from placing a merge, as its events and holds name it. A
 * `merge-placed` event ends as judged, cleared, unplaced or unnamed. Unplaced is a held merge, and
 * is not written as the review's own word for a hold line, a kind of line the review reports as
 * written by no module. Unnamed is a command that cannot be read and names no merge, which is
 * not held.
 */
type Unplaced = 'unreadable-command' | 'pull-unfound' | 'unfollowed-folder' | 'no-checkout' | 'another-repository' | 'api-document'
/** How a hold for a merge that may be of any pull request is worded: what could not be read, and the step that gets it read. */
type UnreadWords = { lead: string; cardLead: string; what: string; way: string; safe: string }

// gh's words for a pull request that is not in the repository it was asked of.
const NOT_THERE = /could not resolve to a pullrequest|no pull requests found/i
const OPEN_LISTED = 100
const PULLS_SAID = 3
const JUDGES_IT = 'the guard then judges that pull request'
const MAY_MERGE = { lead: 'is holding this command. It may run a merge, and the guard cannot read which pull request it would merge', cardLead: 'This command is held: the guard cannot read which pull request it may merge' }
const MERGES = { lead: 'is holding this merge. The guard cannot read which pull request it is of', cardLead: 'This merge is held: the guard cannot read which pull request it is of' }
const NOT_IN_WORDS = 'what it runs is not in its words (a program or a script named by a variable or a substitution, a shell fed its script, xargs, eval, ssh or an alias)'
const NOT_FOLLOWED = 'the folder it runs in cannot be followed (a cd to a place only the shell knows)'
const PLAIN_WORDS = `with what it runs written out in plain words, and with the pull request's number where it merges one (gh pr merge <number>, or the merge helper with the number): ${JUDGES_IT}, and a command that merges nothing is not held.`
const PLAIN_FOLDER = `Send it again from a folder written out in plain words, or naming the repository and the pull request (gh pr merge <number> --repo <owner>/<name>): ${JUDGES_IT}.`
const SAFE_PLAIN = "The session sends it again with what it runs and the pull request's number written out."
const SAFE_FOLDER = 'The session sends it again from a folder written out, or naming the repository and the pull request.'
// The step where all that is at stake is a pick nothing names: a repository the command names gives
// the guard no checkout to read the pull request's subjects in, so only a folder written out does.
const FOLDER_ONLY = `Send it again from a folder written out in plain words, naming the pull request by its number: ${JUDGES_IT}.`
const SAFE_FOLDER_ONLY = 'The session sends it again from a folder written out, naming the pull request.'
const filledIn = (word: string): string => `the pull request it names, ${clip(word, 80)}, is filled in by the shell`
const NAME_IT = `Send it again naming the pull request by its number: ${JUDGES_IT}.`
const SAFE_NAMED = "The session sends it again naming the pull request by its number."
const BY_BRANCHES = {
  ...MERGES,
  what: "it merges one branch into another through GitHub's API, and the branch it merges in is not in its words (its head field is filled in by the shell, or sent from a file or as a body)",
  way: 'Send it again with that branch written out (-f head=<branch>): the guard then judges the pull request open from that branch, and a merge of a branch with no open pull request is not held.',
  safe: 'The session sends it again with the branch it merges in written out.',
}
// A merge of one branch into another through GitHub's API merges no pull request, so it is the
// guard's to hold only where the branch it merges in is the head of a pull request whose own merge
// would be held. With that branch in its words it is judged as the merge of the pull request open
// from it, which gh reads by the branch's name, and each of its holds says so.
const branchOf = (gh: MergeCommand): string | undefined => (gh.api === 'branches' ? gh.head : undefined)
const headUnread = (gh: MergeCommand): boolean => gh.api === 'branches' && gh.head === undefined
const branchNote = (branch: string, pr: number | null): string =>
  pr === null
    ? `This command merges the branch ${clip(branch, 120)} into another through GitHub's API, so it is judged as the merge of the pull request open from that branch is.`
    : `This command merges the branch ${clip(branch, 120)} into another through GitHub's API, and pull request #${pr} is open from that branch, so it is held as the merge of that pull request is. Merge the pull request itself (gh pr merge ${pr}): once it has merged, or nothing holds its merge, this command runs.`

/**
 * Why the repository a merge is in cannot be told from where it runs, in the words its holds use:
 * `what` after "cannot read which pull request it is of:", `cannot` and `card` ahead of ", so it
 * cannot tell which repository", `could` opening the note on a pull request read another way,
 * with `again` closing it. `way` is the step for a merge held for a job or a record, `pickWay` the
 * step for one held only for a pick nothing names, and `plainWay` the step where the command
 * itself cannot be read. `document`, for a merge sent as a GraphQL document, is the whole of what
 * such a merge's hold says in place of those.
 */
type Lost = {
  why: Unplaced
  what: string
  cannot: string
  card: string
  could: string
  again: string
  way: string
  safe: string
  pickWay: string
  pickSafe: string
  plainWay: string
  document?: UnreadWords
}
const UNFOLLOWED: Lost = {
  why: 'unfollowed-folder',
  what: NOT_FOLLOWED,
  cannot: 'The guard cannot follow the folder it runs in (a cd to a place only the shell knows)',
  card: 'the guard cannot follow the folder it runs in',
  could: 'The guard could not follow the folder this merge runs in',
  again: 'Where the merge is for another repository, send it again from a folder written out in plain words.',
  way: PLAIN_FOLDER,
  safe: SAFE_FOLDER,
  pickWay: FOLDER_ONLY,
  pickSafe: SAFE_FOLDER_ONLY,
  plainWay: `Send it again from a folder written out in plain words, ${PLAIN_WORDS}`,
}
// A folder in no checkout gives gh no repository, so the merge is of one only the shell's own
// settings name. Naming the repository is a step here: a merge that names one is judged there.
const IN_CHECKOUT = `Send it again from a folder in its repository's checkout, or naming the repository and the pull request (gh pr merge <number> --repo <owner>/<name>): ${JUDGES_IT}.`
const NO_CHECKOUT: Lost = {
  why: 'no-checkout',
  what: 'the folder it runs in is in no checkout, and the command names no repository the guard can read',
  cannot: 'The guard finds no checkout around the folder it runs in, and the command names no repository the guard can read',
  card: 'the guard finds no checkout around the folder it runs in',
  could: 'The guard found no checkout around the folder this merge runs in, and the command names no repository the guard can read',
  again: "Where the merge is for another repository, send it again from a folder in that repository's checkout, or naming the repository (--repo <owner>/<name>).",
  way: IN_CHECKOUT,
  safe: 'The session sends it again from a folder in the checkout, or naming the repository and the pull request.',
  pickWay: IN_CHECKOUT,
  pickSafe: 'The session sends it again from a folder in the checkout, or naming the repository and the pull request.',
  plainWay: `Send it again from a folder in its repository's checkout, ${PLAIN_WORDS}`,
}
// A GraphQL document names a pull request by an id, which says neither its number nor its
// repository, so the merge may be in any repository whatever folder it is sent from.
const AS_PR_MERGE = `as gh pr merge <number>, from a folder in its repository's checkout or with --repo <owner>/<name>: ${JUDGES_IT}`
const BY_DOCUMENT = (isRead: boolean): Lost => ({
  ...NO_CHECKOUT,
  why: 'api-document',
  pickWay: isRead ? `Send it again ${AS_PR_MERGE}.` : `Send it again with the document written out (-f query='...'), or, where it merges a pull request, ${AS_PR_MERGE}, and a command that merges nothing is not held.`,
  pickSafe: isRead ? "The session sends it again as gh pr merge with the pull request's number." : 'The session sends it again with the document written out, or as gh pr merge with the number.',
  document: isRead
    ? {
        ...MERGES,
        what: "it merges through GitHub's API with a GraphQL document, which names its pull request by an id that gives the guard no number and no repository",
        way: `Send it again ${AS_PR_MERGE}.`,
        safe: "The session sends it again as gh pr merge with the pull request's number.",
      }
    : {
        ...MAY_MERGE,
        what: "it calls GitHub's API with a GraphQL document the guard cannot read (one sent from a file or as a body, or filled in by the shell)",
        way: `Send it again with the document written out (-f query='...'), or, where it merges a pull request, ${AS_PR_MERGE}, and a command that merges nothing is not held.`,
        safe: 'The session sends it again with the document written out, or as gh pr merge with the number.',
      },
})
// A gh command with a word the shell fills in where pr or merge would stand: what is said after
// its holds, and on the card.
const mayMerge = (word: string): string =>
  `The guard cannot tell whether this command is a merge: ${clip(word, 80)}, a word that says what gh does, is filled in by the shell, so it is held as the merge it may be. If it merges nothing, send it again with that word written out, and it is not held.`
const MAY_MERGE_CARD = 'The guard cannot tell whether this command is a merge: one of its words is filled in by the shell.'

// mod-kit gives one reading to every command whose program or script the shell fills in, so a
// command reaches the hook as one that may merge for the word merge anywhere in the line, a file's
// name included. It could merge a pull request only where it names a merge: the merge helper's
// file, or merge as a word of its own beside gh or pr as one. What names it is the command's own
// words, the settings it is run with and the values the line itself sets, which are what the shell
// may fill it in from, and never another command of the line. A word is what lies between spaces,
// quotes, = and the shell's marks, without a flag's dashes or a backslash. It names a merge too
// where its words could send one through GitHub's API, which is mod-kit's to say, and where gh has
// a word the shell fills in where pr or merge would stand, as `mergeOf` reads gh written out.
const wordsOf = (texts: readonly string[]): string[] =>
  once(
    texts
      .join(' ')
      .replace(/\\/g, '')
      .toLowerCase()
      .split(/[\s;|&()<>'"`=${},]+/)
      .map(w => w.replace(/^-+/, ''))
      .filter(w => w !== ''),
  )
// gh, past the repository it may name first, then pr and a word the shell fills in where merge
// would stand, or such a word where pr would and then merge or another such word: the text of what
// `mergeOf` reads as a command that may be a merge.
const FILLED = '[^\\s;&|]*[$`][^\\s;&|]*'
const REPO_FLAGS = '(?:(?:-R\\s*|--repo(?:=|\\s+))\\S+\\s+)*'
const GH_FILLED = new RegExp(`(?:^|[\\s;&|(\`'"=/])gh\\s+${REPO_FLAGS}(?:pr\\s+${REPO_FLAGS}${FILLED}|${FILLED}\\s+(?:merge(?![\\w-])|${FILLED}))`)
// gh takes its repository from GH_REPO ([HOST/]OWNER/REPO) where the command names none itself, so
// a merge run with it set is that repository's, whatever folder it is sent from. The last setting
// wins. Which repository a value spells is mod-kit's to say. Null for a value that spells none
// the guard can read, undefined for none set.
async function envRepo($: EngineInterface, settings: readonly string[]): Promise<string | null | undefined> {
  const value = settings.flatMap(s => (s.startsWith('GH_REPO=') ? [s.slice('GH_REPO='.length)] : [])).pop()
  if (value === undefined || value === '') return undefined
  return expands(value) ? null : $.modkit.ghRepo({ spelling: value })
}
// Which file is the helper's is mod-kit's to say: a word it reads, alone, as a run of the helper.
async function namesMerge($: EngineInterface, texts: readonly string[]): Promise<boolean> {
  if (texts.some(namesApiMerge) || GH_FILLED.test(texts.join(' '))) return true
  const words = wordsOf(texts)
  if (words.includes('merge') && (words.includes('pr') || words.some(w => w === 'gh' || w.endsWith('/gh')))) return true
  for (const word of words) if ((await $.modkit.mergeHelper({ words: [word] }))?.unreadable === false) return true
  return false
}
// A command made only of settings, as mod-kit gives one that sets values and runs nothing, and the
// commands that hand a value to a variable in their own words.
const SETTING = /^[A-Za-z_][A-Za-z0-9_]*\+?=/
const setsOnly = (c: { words: readonly string[] }): boolean => c.words.length > 0 && c.words.every(w => SETTING.test(w))
const HANDS_VALUES = new Set(['export', 'declare', 'typeset', 'local', 'readonly', 'for'])
const setsValues = (c: { words: readonly string[] }): boolean => setsOnly(c) || HANDS_VALUES.has(c.words[0] ?? '')
// A copy of mod-kit loaded before a caller could ask for the commands that only set a value leaves
// them out and says nothing, so the reader is asked about a line whose reading is known before its
// silence is taken as nothing set.
const KNOWN_SETS = 'A=1; B=2 env true'
async function givesSets($: EngineInterface): Promise<boolean> {
  const [alone, ran, ...more] = await $.modkit.pipeline({ command: KNOWN_SETS, assignments: true })
  return more.length === 0 && alone?.words.join(' ') === 'A=1' && ran?.words.join(' ') === 'true'
}

/**
 * An open pull request a merge the guard cannot place may be of: with the offer of the job it is
 * the work of where it is a job's, with the keys of the records it is kept under where it is only
 * a record's that does not read, and marked `unpassed` where it is neither and is under no pass
 * while the session holds a bigger pick nothing names.
 */
type Could = { number: number; shown: string; offer?: string; records?: string[]; unpassed?: true; since?: Since }

// The open pull requests of a repository that are the work of a job under a bigger pick, kept
// under a record that does not read, or under no pass while the session holds a bigger pick
// nothing names: every one a merge the guard cannot place there would be held for. A list gh may
// have cut short is not read as all of them.
async function couldBe($: EngineInterface, at: Repo, passes: readonly Pass[], ms: number): Promise<{ pulls: Could[] } | { unread: string }> {
  const listed = await pullsListed($, at.root, at.main, ['--state', 'open', '--json', 'number,headRefName,closingIssuesReferences', '--limit', String(OPEN_LISTED)], ms)
  if ('unread' in listed) return listed
  if (listed.rows.length >= OPEN_LISTED) return { unread: `gh listed ${OPEN_LISTED} open pull requests, which may not be all of them` }
  const jobs = bigger(at.mine)
  const pulls: Could[] = []
  for (const row of listed.rows) {
    if (!isCount(row.number) || typeof row.headRefName !== 'string') return { unread: LIST_UNREAD }
    const subjects = await subjectsOf($, at.main, { head: row.headRefName, closes: closesIn(row.closingIssuesReferences) })
    const job = jobsAmong(jobs, subjects)[0]
    const records = job !== undefined ? [] : (await unreadFor($, at.lost, subjects, passes)).map(u => u.record.key)
    const noPass = job === undefined && !records.length && at.unnamed.picks.length > 0 && unpassed(subjects, passes, at.unnamed.session)
    if (job === undefined && !records.length && !noPass) continue
    pulls.push({
      number: row.number,
      shown: shownIn(job?.subject ?? `${at.main}@${row.headRefName}`, at.main),
      ...(job !== undefined ? { offer: job.offer, since: await chosenSince($, job.offer) } : {}),
      ...(records.length ? { records } : {}),
      ...(noPass ? { unpassed: true as const } : {}),
    })
  }
  return { pulls }
}

// A merge that may be of any pull request of a repository: held where an open one is the work of a
// job under a bigger pick or of a record that does not read, where one is under no pass while the
// session holds a bigger pick nothing names, and where the open ones cannot be listed. Where none
// is, nothing it could merge is the guard's to hold, and it runs. The key of each record that does
// not read and the merge is held for is added to `heldFor`.
async function anyHeld($: EngineInterface, at: Repo, passes: readonly Pass[], why: Unplaced, words: UnreadWords, left: Left, heldFor: Set<string>): Promise<Hold[]> {
  const jobs = bigger(at.mine)
  const picks = at.unnamed.picks
  if (!jobs.length && !at.lost.length && !picks.length) return []
  const where = base(at.main)
  const held = async (offers: string[], found: string, card: string, logged: Record<string, unknown>): Promise<Hold[]> => {
    await event($, 'merge-placed', { why, outcome: 'unplaced', ...logged })
    await event($, 'merge-held', { pr: null, offers, why: [why], ...logged })
    return [{ offer: offers[0] ?? '', pr: null, shown: '', why, said: `${GUARD_SAID} ${words.lead}: ${words.what}. ${found} ${words.way}`, card: `${words.cardLead}, and ${card}.`, safe: words.safe }]
  }
  const could = await couldBe($, at, passes, await left())
  if ('unread' in could) {
    const job = jobs[0]
    const staked =
      job !== undefined ? `${shownIn(job.subject, at.main)} is a job built under ${whosePick(await chosenSince($, job.offer)).his} of the bigger version there` : at.lost.length ? 'it keeps a record there that it cannot read' : pickStaked(at.unnamed)
    // Which record an open pull request is kept under cannot be told, so the hold is for each kept for the repository.
    for (const record of at.lost) heldFor.add(record.key)
    return held(
      jobs.length || at.lost.length ? once(jobs.map(j => j.offer)) : picks.map(p => p.offer),
      `It could not list the open pull requests of ${where} to see whether one is a job's (${could.unread}), and ${staked}.`,
      `it could not list the open pull requests of ${where}`,
      { error: could.unread },
    )
  }
  const first = could.pulls[0]
  if (first === undefined) {
    await event($, 'merge-placed', { why, outcome: 'cleared' })
    return []
  }
  for (const p of could.pulls) for (const key of p.records ?? []) heldFor.add(key)
  const one = could.pulls.length === 1
  const noPass = could.pulls.some(p => p.unpassed)
  const under = (p: Could, said: 'his' | 'yours') => (p.offer !== undefined ? `built under ${whosePick(p.since)[said]} of the bigger version` : p.unpassed ? 'under no pass' : 'kept under a record the guard cannot read')
  const listed = could.pulls.slice(0, PULLS_SAID).map(p => `#${p.number} (${p.shown}, ${under(p, 'his')})`)
  const more = could.pulls.length > PULLS_SAID ? ` and ${could.pulls.length - PULLS_SAID} more` : ''
  const offers = once(could.pulls.flatMap(p => (p.offer !== undefined ? [p.offer] : [])))
  return held(
    offers.length || !noPass ? offers : picks.map(p => p.offer),
    `${one ? 'Pull request' : 'Pull requests'} ${listed.join(', ')}${more} ${one ? 'is' : 'are'} open, and ${one ? 'its merge is' : 'the merge of each is'} judged before it runs.${noPass ? ` A merge of one under no pass is held while ${pickStaked(at.unnamed)}.` : ''}`,
    `pull request #${first.number} is open for ${first.shown}, ${under(first, 'yours')}${first.unpassed ? `, while ${pickCard(at.unnamed)}` : ''}`,
    { pulls: could.pulls.map(p => p.number) },
  )
}

// A merge that names no pull request, where gh read none from the folder's branch (`first` is why).
// The other way is the one open pull request gh lists for that branch, which is judged as a named
// one is once it is read and proved to be the branch's. Where that finds none either, what the
// merge would merge cannot be read, so it is held where the branch may be a job's: the branch's
// own job, one kept for an issue (the issues a pull request closes are read from it, and there is
// none to read) and, on no branch, any. `cleared` runs where it is not held.
async function unnamedHeld(
  $: EngineInterface,
  callId: unknown,
  at: Repo,
  on: { branch: string | null; issues: readonly number[] },
  gh: MergeCommand,
  first: string,
  passes: readonly Pass[],
  after: After[],
  heldFor: Set<string>,
  left: Left,
  cleared: () => void,
): Promise<Hold[]> {
  const { root, main, mine, lost } = at
  const branch = on.branch
  let why = first
  if (branch !== null) {
    const listed = await branchPull($, root, main, gh, branch, await left())
    if ('number' in listed) {
      const read = await pullRead($, root, main, { ...gh, positionals: [String(listed.number)] }, await left())
      if ('pull' in read && read.pull.head === branch) {
        await event($, 'merge-placed', { why: 'pull-unfound', outcome: 'judged', by: 'branch', pr: read.pull.number })
        return pullJudged($, callId, at, gh, read.pull, passes, after, heldFor)
      }
      why = `${first}; reading pull request ${listed.number}, which gh lists for the branch: ${'unread' in read ? read.unread : `it is from the branch ${clip(read.pull.head, 80)}`}`
    } else why = `${first}; listing the branch's open pull requests: ${listed.unread}`
  }
  const known = new Set([...(branch !== null ? [`${main}@${branch}`] : []), ...on.issues.map(n => issueSubject(main, n))])
  const stakes = bigger(mine).filter(j => branch === null || known.has(j.subject) || j.subject.startsWith('issue:'))
  const records = await unreadFor($, lost, known, passes)
  const stake = stakes.find(j => known.has(j.subject)) ?? stakes[0]
  const record = records[0]?.record
  // With no job and no record at stake, what the branch and its issues hold says whether a pull
  // request of theirs would be under no pass, which holds for a bigger pick nothing names.
  const picked = stake === undefined && record === undefined && at.unnamed.picks.length > 0 && unpassed(known, passes, at.unnamed.session)
  if (stake === undefined && record === undefined && !picked) {
    await event($, 'merge-placed', { why: 'pull-unfound', outcome: 'cleared', error: why })
    cleared()
    return []
  }
  const where = branch === null ? 'the folder it runs in, which is on no branch' : `the branch ${clip(branch, 120)}`
  const shown = stake !== undefined ? shownIn(stake.subject, main) : ''
  const by = whosePick(await chosenSince($, stake?.offer))
  const staked =
    stake !== undefined
      ? `${shown} is a job built under ${by.his} of the bigger version (offer ${stake.offer})${branch === null || known.has(stake.subject) ? '' : ', which its pull request may close'}`
      : record !== undefined
        ? `The guard keeps a record it cannot read that may be for it (in its store as ${record.key})`
        : `No pass is on record for that ${branch === null ? 'folder' : 'branch'} while ${pickStaked(at.unnamed)}`
  for (const r of records) heldFor.add(r.record.key)
  await event($, 'merge-placed', { why: 'pull-unfound', outcome: 'unplaced', error: why })
  await event($, 'merge-held', {
    pr: null,
    offers: picked ? at.unnamed.picks.map(p => p.offer) : once(stakes.map(j => j.offer)),
    ...(records.length ? { records: records.map(r => r.record.key) } : {}),
    why: ['pull-unfound'],
  })
  return [
    {
      offer: stake?.offer ?? '',
      pr: null,
      shown,
      why: 'pull-unfound',
      said: `${GUARD_SAID} is holding this merge. It names no pull request, and gh finds none for ${where} (${why}). ${staked}, and its merge is judged before it runs. Send the merge again naming the pull request by its number, once it is open: ${JUDGES_IT}.`,
      card: `This merge is held: it names no pull request, and gh finds none for ${where}, while ${stake !== undefined ? `${shown} is built under ${by.yours} of the bigger version` : record !== undefined ? 'the guard keeps a record it cannot read that may be for it' : pickCard(at.unnamed)}.`,
      safe: 'The session sends the merge again naming the pull request by its number.',
    },
  ]
}

// The main working tree each subject names, once each. A branch's subject is its main working
// tree, an @ and the branch, and either may hold an @, so each place one stands is tried and the
// first that git reads as a main working tree is taken.
async function mainsOf($: EngineInterface, subjects: readonly string[]): Promise<string[]> {
  const mains = new Set<string>()
  for (const subject of subjects) {
    const issue = /^issue:(.+)#\d+$/.exec(subject)?.[1]
    for (const tried of issue !== undefined ? [issue] : [...subject.matchAll(/@/g)].map(m => subject.slice(0, m.index))) {
      if (mains.has(tried)) break
      if ((await subjectAt($, tried))?.main !== tried) continue
      mains.add(tried)
      break
    }
  }
  return [...mains]
}

// A merge whose repository cannot be told from where it runs (`lost` says why: a folder the reader
// could not follow, a folder in no checkout with no repository named, or a GraphQL document, which
// names a pull request by an id) may be in any repository a job under a bigger
// pick, or a record that does not read, is kept for. Each of those the command does not rule out
// by the repository it names is looked in: for the pull request the command names, which is judged
// there as a named one is, or, where it names none the guard can read, for any open one that is a
// job's. A pull request gh says is not in a repository is not that repository's merge.
//
// A bigger pick nothing names is kept for no repository, so there is none to look in for it. Where
// the session holds one and looking in those repositories did not hold the merge, it is held for
// the pick, whether or not one of them has a pull request of the number named: that says nothing of
// the repository the merge is in, whose pull request may be one under no pass. The one merge left
// to run is of a pull request read in the repository the command names, which `pullJudged` judged
// for the pick too. The hold's step is `lost`'s own: for a folder that could not be followed it is
// a folder written out alone.
async function unfollowedHeld($: EngineInterface, callId: unknown, gh: MergeCommand, kept: Kept, after: After[], heldFor: Set<string>, left: Left, lost: Lost): Promise<Hold[]> {
  const named = gh.positionals[0]
  const unnamed = kept.unnamed
  const subjects = [...bigger(kept.jobs).map(j => j.subject), ...kept.broken.flatMap(b => b.subjects)]
  if (!subjects.length && !unnamed.picks.length) return []
  const forPick = async (said: string, card: string): Promise<Hold> => {
    const offers = unnamed.picks.map(p => p.offer)
    await event($, 'merge-held', { pr: null, offers, why: [lost.why] })
    return { offer: '', pr: null, shown: '', why: lost.why, said: `${GUARD_SAID} ${said}, and ${pickStaked(unnamed)}. ${lost.pickWay}`, card: `${card}, while ${pickCard(unnamed)}.`, safe: lost.pickSafe, unclaimed: offers }
  }
  const places: Repo[] = []
  for (const main of await mainsOf($, subjects)) {
    if (typeof gh.named === 'string' && gh.named.toLowerCase() !== (await originOf($, main))) continue
    const at = repoOf(main, main, kept)
    if (bigger(at.mine).length || at.lost.length) places.push(at)
  }
  const holds: Hold[] = []
  if (gh.unreadable || named === undefined || expands(named)) {
    const words: UnreadWords =
      lost.document ??
      (gh.unreadable
        ? { ...MAY_MERGE, what: `${NOT_IN_WORDS}, and ${lost.what}`, way: lost.plainWay, safe: SAFE_PLAIN }
        : { ...MERGES, what: `${lost.what}, and ${named === undefined ? 'it names no pull request' : filledIn(named)}`, way: lost.way, safe: lost.safe })
    for (const at of places) holds.push(...(await anyHeld($, at, kept.passes, lost.why, words, left, heldFor)))
    if (!holds.length && unnamed.picks.length) {
      await event($, 'merge-placed', { why: lost.why, outcome: 'unplaced' })
      holds.push(await forPick(`${words.lead}: ${words.what}. It may be of a pull request under no pass in any repository`, words.cardLead))
    }
    return holds
  }
  let read: number | undefined
  let unread = false
  for (const at of places) {
    const found = await pullRead($, at.root, at.main, gh, await left())
    const where = base(at.main)
    const job = bigger(at.mine)[0]
    const by = whosePick(await chosenSince($, job?.offer))
    if ('pull' in found) {
      read = found.pull.number
      const note = `${lost.could}, so it read pull request ${clip(named, 80)} in ${where}, where it keeps ${job !== undefined ? `a job built under ${by.his} of the bigger version` : 'a record it cannot read'}. ${lost.again}`
      holds.push(...(await pullJudged($, callId, at, gh, found.pull, kept.passes, after, heldFor)).map(h => ({ ...h, note })))
      continue
    }
    if (NOT_THERE.test(found.unread)) continue
    unread = true
    const offers = once(bigger(at.mine).map(j => j.offer))
    await event($, 'merge-held', { pr: null, offers, why: [lost.why], error: found.unread })
    holds.push({
      offer: offers[0] ?? '',
      pr: null,
      shown: '',
      why: lost.why,
      said: `${GUARD_SAID} is holding this merge. ${lost.cannot}, so it cannot tell which repository pull request ${clip(named, 80)} is in, and it could not read that pull request in ${where} (${found.unread}), where ${job !== undefined ? `${shownIn(job.subject, at.main)} is a job built under ${by.his} of the bigger version` : 'it keeps a record it cannot read'}. ${lost.way}`,
      card: `This merge is held: ${lost.card}, and it could not read pull request ${clip(named, 80)} in ${where}.`,
      safe: lost.safe,
    })
  }
  // A pull request of this number read in one of them is the one this merge is of only where the
  // command names that repository, and it was then judged there for the pick as well.
  const placed = read !== undefined && typeof gh.named === 'string'
  const forThePick = !holds.length && !placed && unnamed.picks.length > 0
  if (forThePick)
    holds.push(
      await forPick(
        `is holding this merge. ${lost.cannot}, so it cannot tell which repository pull request ${clip(named, 80)} is in or whether it is built under a pass`,
        `This merge is held: ${lost.card}, so it cannot tell which repository pull request ${clip(named, 80)} is in`,
      ),
    )
  await event($, 'merge-placed', { why: lost.why, outcome: unread || forThePick ? 'unplaced' : read !== undefined ? 'judged' : 'cleared', ...(read !== undefined ? { pr: read } : {}) })
  return holds
}

// One merge a command runs, in the folder it runs in: the reasons to hold it. The guard's own
// records are read first, and GitHub is asked only where they hold a job under a bigger pick in
// that folder's repository, a pass or a record of claimed jobs that does not read and may be kept
// for a branch of it, or a bigger pick of this session that nothing names. The key of each such
// record the merge is held for is added to `heldFor`.
//
// `addressed` is the repositories a command that cannot be read names beside its folder's, by a
// merge address of GitHub's API among its words or by GH_REPO: the merge it may run may be in any
// of them, so it is judged in each as well as where its folder is. A folder that could not be
// followed, or in no checkout, already has every repository the guard keeps anything for looked in.
async function mergeHeld($: EngineInterface, callId: unknown, read: MergeCommand, folder: string | null, kept: Kept, after: After[], heldFor: Set<string>, addressed: readonly string[] = []): Promise<Hold[]> {
  const until = (await $.clock.now()) + LOOKUP_MS
  const left: Left = async () => Math.max(0, until - (await $.clock.now()))
  const branch = branchOf(read)
  const gh: MergeCommand = branch === undefined ? read : { ...read, positionals: [branch] }
  const holds = await placedHeld($, callId, gh, folder, kept, after, heldFor, left)
  const on = gh.unreadable && folder !== null && addressed.length ? await subjectAt($, folder) : null
  if (on !== null && folder !== null) {
    const own = await originOf($, on.root)
    for (const repo of addressed) if (repo !== own) holds.push(...(await elsewhereHeld($, callId, gh, repo, folder, kept, after, heldFor, left)))
  }
  const noted = branch === undefined ? holds : holds.map(h => ({ ...h, note: [...(h.note === undefined ? [] : [h.note]), branchNote(branch, h.pr)].join(' ') }))
  // A command that only may be a merge is held wherever the merge it may be is, and says so.
  return gh.filled === undefined ? noted : noted.map(h => ({ ...h, maybe: mayMerge(gh.filled ?? '') }))
}

// The merge placed in the repository it is of, then judged there. Where it runs and what it names
// each say which repository that is: a GraphQL document says neither, a repository the command
// names (one the guard can read) is the merge's whatever folder it is sent from, and with none
// named it is the one its folder is a checkout of.
async function placedHeld($: EngineInterface, callId: unknown, gh: MergeCommand, folder: string | null, kept: Kept, after: After[], heldFor: Set<string>, left: Left): Promise<Hold[]> {
  if (folder === null) return unfollowedHeld($, callId, gh, kept, after, heldFor, left, UNFOLLOWED)
  if (gh.api === 'graphql' || gh.api === 'graphql-unread') return unfollowedHeld($, callId, gh, kept, after, heldFor, left, BY_DOCUMENT(gh.api === 'graphql'))
  const on = await subjectAt($, folder)
  // A repository it names that the guard cannot read (null) is taken as its folder's.
  if (typeof gh.named === 'string') {
    const repo = gh.named.toLowerCase()
    if (on === null || repo !== (await originOf($, on.root))) return elsewhereHeld($, callId, gh, repo, folder, kept, after, heldFor, left)
  }
  if (on === null) return unfollowedHeld($, callId, gh, kept, after, heldFor, left, NO_CHECKOUT)
  return judgedIn($, callId, repoOf(on.root, on.main, kept), on, gh, kept, after, heldFor, left)
}

// A merge of a repository the command names, which is not its folder's: judged in a checkout of
// that repository the guard keeps a job, a pass or a record for, as the same merge sent from
// there is. Where it keeps none, no job and no record that names a branch is of that repository,
// so the merge runs, but for two things kept for no repository. One is a bigger pick nothing
// names: the pull request is read by the name the command gives it, and an open one is under no
// pass, since a pass would have named a checkout. The other is a record that does not read and
// names no branch, which only a checkout of the repository can say is not for this merge.
async function elsewhereHeld($: EngineInterface, callId: unknown, gh: MergeCommand, repo: string, folder: string, kept: Kept, after: After[], heldFor: Set<string>, left: Left): Promise<Hold[]> {
  const why: Unplaced = 'another-repository'
  const subjects = [...kept.jobs.map(j => j.subject), ...kept.passes.map(p => p.subject), ...kept.broken.flatMap(b => b.subjects)]
  // Every checkout of the repository the guard keeps something for is judged in: a job is kept by
  // its checkout's path, so a second clone's job is not among the first's.
  const each: Hold[][] = []
  for (const main of await mainsOf($, subjects)) {
    if ((await originOf($, main)) !== repo) continue
    await event($, 'merge-placed', { why, outcome: 'judged', named: repo })
    each.push(await judgedIn($, callId, repoOf(main, main, kept), null, gh, kept, after, heldFor, left))
  }
  if (each.length) {
    // A pull request under no pass in one checkout may be a job's in another, so a hold for a pick
    // nothing names stands only where every checkout gave it, and then once.
    const forPick = (h: Hold) => h.unclaimed !== undefined
    const everywhere = each.every(holds => holds.some(forPick))
    return each.flatMap((holds, i) => holds.filter(h => !forPick(h) || (everywhere && i === 0)))
  }
  const unnamed = kept.unnamed
  const loose = kept.broken.filter(b => !b.subjects.length)
  if (!unnamed.picks.length && !loose.length) {
    await event($, 'merge-placed', { why, outcome: 'cleared', named: repo })
    return []
  }
  const named = gh.positionals[0]
  const offers = unnamed.picks.map(p => p.offer)
  const forRecord = async (): Promise<Hold[]> => {
    const record = loose[0]
    if (record === undefined) return []
    for (const b of loose) heldFor.add(b.key)
    await event($, 'merge-held', { pr: null, offers: [], records: loose.map(b => b.key), why: [why] })
    return [
      {
        offer: '',
        pr: null,
        shown: '',
        why,
        said: `${GUARD_SAID} is holding this merge. It names the repository ${clip(repo, 120)}, which the guard knows no checkout of, and the guard keeps a record it cannot read that names no branch (in its store as ${record.key}), which may be for a branch of that repository. Send the merge again from a folder in a checkout of ${clip(repo, 120)}: the guard then reads which branch its pull request is from and judges it.`,
        card: `This merge is held: it names ${clip(repo, 120)}, which the guard knows no checkout of, while the guard keeps a record it cannot read that may be for it.`,
        safe: "The session sends the merge again from a folder in that repository's checkout.",
      },
    ]
  }
  if (!unnamed.picks.length) {
    await event($, 'merge-placed', { why, outcome: 'unplaced', named: repo })
    return forRecord()
  }
  if (gh.unreadable || headUnread(gh) || named === undefined || expands(named)) {
    const words: UnreadWords = gh.unreadable
      ? { ...MAY_MERGE, what: NOT_IN_WORDS, way: `Send it again ${PLAIN_WORDS}`, safe: SAFE_PLAIN }
      : headUnread(gh)
        ? BY_BRANCHES
        : { ...MERGES, what: named === undefined ? 'it names no pull request' : filledIn(named), way: NAME_IT, safe: SAFE_NAMED }
    await event($, 'merge-placed', { why, outcome: 'unplaced', named: repo })
    await event($, 'merge-held', { pr: null, offers, why: [why] })
    return [
      {
        offer: '',
        pr: null,
        shown: '',
        why,
        said: `${GUARD_SAID} ${words.lead}: ${words.what}. It may be of a pull request under no pass in ${clip(repo, 120)}, and ${pickStaked(unnamed)}. ${words.way}`,
        card: `${words.cardLead}, while ${pickCard(unnamed)}.`,
        safe: words.safe,
        unclaimed: offers,
      },
      ...(await forRecord()),
    ]
  }
  // gh needs no checkout to read a pull request of a repository it is given by name, so it runs in
  // the session's own folder, or the home folder once that is gone, and never in the folder the
  // merge was sent from: that one may not be on disk, and the reading would then fail on every
  // send, leaving a hold no step clears.
  const read = await pullRead($, await $.session.cwd(), (await $.env.get('HOME')) ?? '', gh, await left())
  if ('unread' in read) {
    if (NOT_THERE.test(read.unread)) {
      await event($, 'merge-placed', { why, outcome: 'cleared', named: repo })
      // A branch with no pull request open from it is the common merge of one branch into another, and no fault.
      if (branchOf(gh) !== undefined) return []
      await event($, 'merge-hold-unread', { why: 'gh-failed', pr: named, error: read.unread })
      await fault($, `read pull request ${named} before its merge`, 'the merge was not held for a result or a deleted file', new Error(read.unread))
      return []
    }
    await event($, 'merge-placed', { why, outcome: 'unplaced', named: repo })
    return namedUnread($, { root: folder, main: folder, mine: [], lost: [], unnamed }, named, read.unread, heldFor, branchOf(gh))
  }
  const pull = read.pull
  if (pull.state !== 'OPEN') {
    await event($, 'merge-placed', { why, outcome: 'cleared', named: repo, pr: pull.number })
    return []
  }
  await event($, 'merge-placed', { why, outcome: 'unplaced', named: repo, pr: pull.number })
  await event($, 'merge-held', { pr: pull.number, offers, why: ['unclaimed-pick'] })
  return [unclaimedHold(unnamed, `${clip(pull.head, 120)} in ${clip(repo, 120)}`, pull, repo), ...(await forRecord())]
}

// A merge judged in one repository, `at`: a checkout of it, with what the guard keeps for it. `on`
// is where the folder the merge runs in stands, and is null for a merge judged in a checkout it
// was not sent from, whose branch says nothing of the pull request.
async function judgedIn($: EngineInterface, callId: unknown, at: Repo, on: { branch: string | null; issues: readonly number[] } | null, gh: MergeCommand, kept: Kept, after: After[], heldFor: Set<string>, left: Left): Promise<Hold[]> {
  const { root, main, mine, lost } = at
  const picked = kept.unnamed.picks.length > 0
  if (!mine.length && !lost.length && !picked) return []
  const named = gh.positionals[0]
  if (gh.unreadable) return anyHeld($, at, kept.passes, 'unreadable-command', { ...MAY_MERGE, what: NOT_IN_WORDS, way: `Send it again ${PLAIN_WORDS}`, safe: SAFE_PLAIN }, left, heldFor)
  if (headUnread(gh)) return anyHeld($, at, kept.passes, 'unreadable-command', BY_BRANCHES, left, heldFor)
  if (named !== undefined && expands(named))
    return anyHeld($, at, kept.passes, 'unreadable-command', { ...MERGES, what: filledIn(named), way: `Send it again ${PLAIN_WORDS}`, safe: SAFE_PLAIN }, left, heldFor)
  // Naming no pull request, it is gh that reads one from the branch of the folder it runs in.
  const asked: { named: string } | { on: NonNullable<typeof on> } | null = named !== undefined ? { named } : on !== null ? { on } : null
  if (asked === null) return anyHeld($, at, kept.passes, 'another-repository', { ...MERGES, what: 'it names no pull request', way: NAME_IT, safe: SAFE_NAMED }, left, heldFor)
  const pr = named ?? 'of this branch'
  const branch = branchOf(gh)
  const sizedAfter = () => {
    if (branch === undefined && mine.length && !bigger(mine).length) after.push({ root, main, gh, pr, jobs: mine })
  }
  if (!bigger(mine).length && !lost.length && !picked) {
    sizedAfter()
    return []
  }
  const read = await pullRead($, root, main, gh, await left())
  if ('pull' in read) return pullJudged($, callId, at, gh, read.pull, kept.passes, after, heldFor)
  if ('on' in asked) return unnamedHeld($, callId, at, asked.on, gh, read.unread, kept.passes, after, heldFor, left, sizedAfter)
  // gh saying the word it names is no pull request of this repository is an answer: the merge is of
  // nothing here, so it runs, and the line says none was read.
  if (NOT_THERE.test(read.unread)) {
    // A branch with no pull request open from it is the common merge of one branch into another, and no fault.
    if (branch !== undefined) return []
    await event($, 'merge-hold-unread', { why: 'gh-failed', pr, error: read.unread })
    await fault($, `read pull request ${pr} before its merge`, 'the merge was not held for a result or a deleted file', new Error(read.unread))
    sizedAfter()
    return []
  }
  return namedUnread($, at, asked.named, read.unread, heldFor, branch)
}

// A merge whose pull request the command names and gh did not read for any other reason (an HTTP
// error, the lookup's time running out). Whether it is the work of a job under a bigger pick, or
// under no pass while the session holds a bigger pick nothing names, is then not known, so it is
// held, and the same merge sent again is read and judged.
async function namedUnread($: EngineInterface, at: Repo, named: string, error: string, heldFor: Set<string>, branch?: string): Promise<Hold[]> {
  const jobs = bigger(at.mine)
  const job = jobs[0]
  const kept = job !== undefined || at.lost.length > 0
  const offers = kept ? once(jobs.map(j => j.offer)) : at.unnamed.picks.map(p => p.offer)
  const shown = job !== undefined ? shownIn(job.subject, at.main) : ''
  const pull = branch !== undefined ? `the pull request open from the branch ${clip(branch, 80)}` : `pull request ${clip(named, 80)}`
  for (const record of at.lost) heldFor.add(record.key)
  await event($, 'merge-held', { pr: null, named, offers, why: ['pull-unread'], error })
  const by = whosePick(await chosenSince($, job?.offer))
  const staked =
    job !== undefined
      ? `${shown} is a job built under ${by.his} of the bigger version (offer ${job.offer}) in the same repository`
      : kept
        ? 'The guard keeps a record it cannot read in the same repository'
        : `It may be built under no pass, and ${pickStaked(at.unnamed)}`
  const card = job !== undefined ? `${shown} is built under ${by.yours} of the bigger version in the same repository` : kept ? 'the guard keeps a record it cannot read in the same repository' : pickCard(at.unnamed)
  return [
    {
      offer: job?.offer ?? '',
      pr: null,
      shown,
      why: 'pull-unread',
      said: `${GUARD_SAID} is holding this merge. ${branch !== undefined ? 'It is judged as the merge of' : 'It names'} ${pull}, and GitHub did not give the guard that pull request (${error}), so the guard cannot judge the merge before it runs. ${staked}. Send the same merge again: the guard reads the pull request again and judges it. Where the same reason comes back, tell Dan what GitHub said.`,
      card: `This merge is held: GitHub did not give the guard ${pull} (${error}), while ${card}.`,
      safe: 'The session sends the same merge again.',
    },
  ]
}

// What the session is told for a held merge: each job once, with every reason it is held for.
const heldSaid = (holds: readonly Hold[]): string => {
  const blocks: string[] = []
  // A hold with no pull request read is not cleared by the step the others share, so it says its own.
  const unplaced = holds.flatMap(h => (h.pr === null ? [h.said] : []))
  for (const h of holds) {
    if (h.pr === null) continue
    if (holds.findIndex(x => x.offer === h.offer && x.pr === h.pr) !== holds.indexOf(h)) continue
    const reasons = holds.filter(x => x.offer === h.offer && x.pr === h.pr).map(x => x.said)
    const job =
      h.offer === ''
        ? ':'
        : h.earlier === undefined
          ? `, a job built under ${whosePick(h.since).his} of the bigger version (offer ${h.offer}).`
          : `, a job claimed under ${whosePick(h.since).his} of the bigger version (offer ${h.offer}) before its branch was claimed ${h.earlier === null ? 'again' : `under offer ${h.earlier}`}. A result is owed for every bigger pick a branch was claimed under.`
    blocks.push(`${GUARD_SAID} is holding this merge of pull request #${h.pr} (${h.shown})${job} ${reasons.join(' ')}`)
  }
  const notes = once(holds.flatMap(h => (h.note !== undefined ? [h.note] : [])))
  // Neither a caller told to hand back, which has no step of its own that ends the hold, nor a hold
  // on a Claude Code too old for the guard, which a second send cannot clear, is told to send again.
  const again = holds.some(h => h.pr !== null && !h.handedBack && !h.unmended)
  const maybes = once(holds.flatMap(h => (h.maybe !== undefined ? [h.maybe] : [])))
  return [...(blocks.length ? [`${blocks.join(' ')}${again ? ' Then send the same merge again.' : ''}`] : []), ...notes, ...unplaced, ...maybes].join(' ').replace(/\n /g, '\n')
}

type LineCommand = Awaited<ReturnType<EngineInterface['modkit']['pipeline']>>[number]
type LineRead = { cwd: string; line: LineCommand[]; merges: Map<LineCommand, MergeCommand> } | { err: unknown }

async function mergesRead($: EngineInterface, command: string): Promise<LineRead> {
  try {
    const cwd = await $.session.cwd()
    const home = (await $.env.get('HOME')) ?? ''
    const line = await $.modkit.pipeline({ command, cwd, home, assignments: true })
    const merges = new Map<LineCommand, MergeCommand>()
    for (const c of line) {
      const seen = setsOnly(c) ? undefined : await mergeOf($, c)
      if (seen !== undefined) merges.set(c, seen)
    }
    return { cwd, line, merges }
  } catch (err) {
    return { err }
  }
}

async function mergeJudged($: EngineInterface, callId: unknown, command: string, agent: boolean): Promise<{ deny?: string; after: After[] }> {
  const after: After[] = []
  const judged = await step($, 'judge a merge before it ran', 'the merge was not held', async (): Promise<{ deny?: string; after: After[] }> => {
    const said = await mergesRead($, command)
    if ('merges' in said && said.merges.size === 0) return { after }
    const { jobs, passes, broken, handedUnread, keys } = await standing($)
    if (!jobs.length && !broken.length && !handedUnread.count && !keys.some(k => k.startsWith(OFFER_PREFIX))) return { after }
    if ('err' in said) throw said.err
    const { cwd, line, merges: found } = said
    const holds: Hold[] = []
    const heldFor = new Set<string>()
    let merges = 0
    let unnamed: Unnamed | undefined
    let offersUnread: Unread = { count: 0, why: '' }
    const set = line.filter(setsValues).flatMap(c => c.words)
    // The shell hands a command only what was set before it, so the repository GH_REPO names is
    // read from the settings before the command only, for one that cannot be read too. Only the
    // scan of such a command for a merge's words, and for the merge addresses among them, reads
    // every setting of the line, the stricter reading.
    const setBefore: string[] = []
    let sets: boolean | undefined
    for (const c of line) {
      if (setsValues(c)) setBefore.push(...c.words)
      const seen = found.get(c)
      if (seen === undefined) continue
      // The command's own setting comes after the line's, so it is the one that wins.
      const stated = await envRepo($, [...setBefore, ...(c.env ?? [])])
      // gh takes GH_REPO for a pull request named by number and for an address's placeholders. A
      // GraphQL document names its pull request by an id, which GH_REPO does not move, so it stays
      // a merge that may be in any repository.
      const takesStated = seen.api === undefined || seen.api === 'branches'
      const gh: MergeCommand = seen.named === undefined && !seen.unreadable && takesStated && stated !== undefined ? { ...seen, named: stated } : seen
      let addressed: string[] = []
      if (unnamed === undefined) {
        // Timed at every merge, since a read past Claude Code's limit for a guard refuses every merge.
        const from = await $.clock.now()
        const read = await unclaimedPicks($, keys, { passes, broken })
        const now = await $.clock.now()
        unnamed = { picks: read.picks, session: read.session, now, agent }
        offersUnread = read.unread
        await event($, 'offers-read', { ms: now - from, offers: read.offers, looked: read.looked })
      }
      const staked = jobs.length > 0 || broken.length > 0 || unnamed.picks.length > 0
      if (gh.unreadable) {
        sets ??= await givesSets($)
        // One that cannot be read and names no merge is no merge of this command: nothing is looked
        // up or said for it. With a reader that gives no value the line sets, the whole line is read.
        const texts = sets ? [...c.words, ...(c.env ?? []), ...set] : [command]
        if (!(await namesMerge($, texts))) {
          if (staked) await event($, 'merge-placed', { why: 'unreadable-command', outcome: 'unnamed' })
          continue
        }
        addressed = once([...texts.flatMap(apiMergeRepos), ...(typeof stated === 'string' ? [stated] : [])])
      }
      merges += 1
      if (staked) holds.push(...(await mergeHeld($, callId, gh, c.folder === undefined ? cwd : c.folder, { jobs, passes, broken, unnamed }, after, heldFor, addressed)))
    }
    // A record no merge of this command was held for is not known to be of any of them, and is said as the guard's own failure.
    const unheld = broken.filter(b => !heldFor.has(b.key))
    const unread = unheld.filter(b => b.offer === undefined).length
    const claimedUnread = unheld.filter(b => b.offer !== undefined)
    if (merges && unread) await fault($, `read ${unread} of the passes it keeps before a merge`, 'a merge for a job built under one of them was not held', new Error('a stored pass no longer reads as one'))
    if (merges && claimedUnread.length)
      await fault($, `read ${claimedUnread.length} of the records it keeps of the jobs claimed under an offer before a merge`, 'a merge for a job claimed under one of them was not held', new Error(claimedUnread[0]?.why ?? ''))
    if (merges && handedUnread.count)
      await fault(
        $,
        `read what ${many(handedUnread.count, 'agent branch', 'agent branches')} ${handedUnread.count === 1 ? 'is' : 'are'} built under before a merge`,
        `a released job built on ${handedUnread.count === 1 ? 'it' : 'one of them'} is not sized at its merge, and this is said at each merge command until ${handedUnread.count === 1 ? 'the record reads' : 'the records read'}`,
        new Error(handedUnread.why),
      )
    if (merges && offersUnread.count)
      await fault($, `read ${offersUnread.count} of the offers it keeps before a merge`, 'a merge was not held for a bigger pick one of them may hold with no claim under it', new Error(offersUnread.why))
    const first = holds[0]
    if (first === undefined) return { after }
    if (typeof callId === 'string') {
      const notes = [...(first.maybe !== undefined ? [MAY_MERGE_CARD] : []), ...(holds.length > 1 ? [`${many(holds.length - 1, 'more reason')} in what the session was told.`] : [])]
      await step($, 'draw the card for a merge it held', 'the merge is held and shows as a plain refusal', () =>
        $.modkit.blocked({
          toolUseId: callId,
          guard: CARD_GUARD,
          reason: first.pr === null ? first.card : `This merge of pull request #${first.pr} is held: ${first.card}`,
          ...(first.safe ? { safeWay: first.safe } : {}),
          ...(notes.length ? { note: notes.join(' ') } : {}),
        }),
      )
    }
    return { deny: heldSaid(holds), after: [] }
  })
  if ('said' in judged) {
    await event($, 'merge-hold-unread', { why: 'failed', error: clip(readable(judged.err)) })
    return { after: [] }
  }
  return judged.value
}

// ---- A merge, once it has returned ----

// The engine lists what a module keeps from the words of its reference, so the plugin is spelled out here.
const resultsRef = { plugin: 'bigger-is-better', key: 'results' } as const
type SizeWaiting = NonNullable<BiggerIsBetterResults['waiting']>[number]
type SizedJob = SizeWaiting['jobs'][number]
const isMoment = (n: unknown): n is number => typeof n === 'number' && Number.isFinite(n)
const isSizeWaiting = (w: unknown): w is SizeWaiting =>
  isFields(w) &&
  typeof w.root === 'string' &&
  typeof w.main === 'string' &&
  typeof w.pr === 'string' &&
  isFields(w.gh) &&
  Array.isArray(w.gh.positionals) &&
  isCount(w.pull) &&
  Array.isArray(w.jobs) &&
  w.jobs.every((j: unknown) => isFields(j) && typeof j.offer === 'string' && typeof j.picked === 'string' && typeof j.subject === 'string') &&
  isMoment(w.began) &&
  isMoment(w.next) &&
  isMoment(w.until) &&
  isCount(w.reads) &&
  (w.failed === undefined || typeof w.failed === 'string')
const keptIn = (kept: unknown): Required<BiggerIsBetterResults> => ({
  sized: isFields(kept) && Array.isArray(kept.sized) ? kept.sized.filter((s): s is string => typeof s === 'string') : [],
  waiting: isFields(kept) && Array.isArray(kept.waiting) ? kept.waiting.filter(isSizeWaiting) : [],
})
const sameWaiting = (a: Pick<SizeWaiting, 'main' | 'pull'>, b: Pick<SizeWaiting, 'main' | 'pull'>): boolean => a.main === b.main && a.pull === b.pull

async function sizedJob($: EngineInterface, job: SizedJob, pull: Pull, waitedMs?: number): Promise<void> {
  const key = `${job.offer}#${pull.number}`
  const kept = keptIn((await $.state.get(resultsRef)).value)
  if (kept.sized.includes(key)) return
  const stored = await storedOffer($, job.offer)
  if (stored === undefined) throw new Error(`offer ${job.offer} is no longer stored`)
  const version = job.picked === 'bigger' && 'bigger' in stored.offer ? stored.offer.bigger : stored.offer.asked
  const stated = { files: version.size.files, lines: version.size.lines }
  const counted = { files: pull.changedFiles, lines: pull.additions + pull.deletions }
  await $.state.set(resultsRef, { ...kept, sized: [...kept.sized, key].slice(-SIZED_MAX) })
  await event($, 'merge-size', { offer: job.offer, picked: job.picked, pr: pull.number, stated, counted, subject: job.subject, ...(waitedMs !== undefined ? { waitedMs } : {}) })
  if (counted.lines <= GREW_TEST_BAR.ratio * stated.lines && counted.files <= GREW_TEST_BAR.ratio * stated.files) return
  await logged(
    $,
    DECISIONS,
    'grew',
    { offer: job.offer, picked: job.picked, pr: pull.number, stated, counted, bar: 'GREW_TEST_BAR', ratio: GREW_TEST_BAR.ratio, subject: job.subject, kindOfWork: stored.offer.kindOfWork, whatItIsFor: stored.offer.whatItIsFor },
    'write the decisions line for a job that grew past the version picked',
    `the line is missing from ${DECISIONS} and nothing else changed`,
  )
}

const SIZE_UNLOGGED = 'whether that job grew past the version picked is not logged'
type Sizing = { root: string; main: string; gh: MergeCommand; pr: string; pull?: number }

async function waitingChanged($: EngineInterface, change: (all: SizeWaiting[]) => SizeWaiting[]): Promise<void> {
  const kept = keptIn((await $.state.get(resultsRef)).value)
  const waiting = change(kept.waiting)
  if (waiting.length === kept.waiting.length && waiting.every((w, i) => w === kept.waiting[i])) return
  await $.state.set(resultsRef, { ...kept, waiting })
}

type SizeUnwritten = { failed: string; pull: Pull; jobs?: readonly SizedJob[] }

async function sizeRead($: EngineInterface, a: Sizing, jobsFor: (pull: Pull) => Promise<readonly SizedJob[]>, waitedMs?: number): Promise<{ open: Pull } | { unread: string } | SizeUnwritten | 'settled'> {
  const reading = pullRead($, a.root, a.main, a.gh, AFTER_MS, a.pull === undefined ? undefined : { number: a.pull })
  const read = await (waitedMs === undefined ? reading : reading.catch((err: unknown) => ({ unread: clip(readable(err)) })))
  if ('unread' in read) return read
  const pull = read.pull
  if (a.pull !== undefined && pull.number !== a.pull) {
    const other = `GitHub answered for pull request ${pull.number}, and the one read before the merge was ${a.pull}`
    if (waitedMs !== undefined) return { unread: other }
    await fault($, `read the size of pull request ${a.pr} after its merge`, SIZE_UNLOGGED, new Error(other))
    return 'settled'
  }
  if (pull.state === 'OPEN') return { open: pull }
  const waitsNoMore = () => waitingChanged($, all => all.filter(w => !sameWaiting(w, { main: a.main, pull: pull.number })))
  if (pull.state !== 'MERGED') {
    await waitsNoMore()
    await event($, 'merge-unsized', { pr: pull.number, state: pull.state, ...(waitedMs !== undefined ? { waitedMs } : {}) })
    return 'settled'
  }
  let jobs: readonly SizedJob[]
  try {
    jobs = await jobsFor(pull)
  } catch (err) {
    return { failed: clip(readable(err)), pull }
  }
  const offers = new Set<string>()
  const failures: string[] = []
  for (const job of jobs) {
    if (offers.has(job.offer)) continue
    offers.add(job.offer)
    try {
      await sizedJob($, job, pull, waitedMs)
    } catch (err) {
      failures.push(clip(readable(err)))
    }
  }
  if (failures[0] !== undefined) return { failed: failures[0], pull, jobs }
  await waitsNoMore()
  return 'settled'
}

type SizeKept = { open: Pull } | { number: number; unread: string } | { number: number; failed: string }

async function waitingKept($: EngineInterface, a: After, read: SizeKept, jobs: readonly SizedJob[]): Promise<void> {
  const now = await $.clock.now()
  const kept = keptIn((await $.state.get(resultsRef)).value)
  const pull = 'open' in read ? read.open.number : read.number
  const was = kept.waiting.find(w => sameWaiting(w, { main: a.main, pull }))
  const failed = 'failed' in read ? read.failed : was?.failed
  const entry: SizeWaiting = {
    root: a.root,
    main: a.main,
    gh: a.gh,
    pr: a.pr,
    pull,
    jobs: jobs.map(j => ({ offer: j.offer, picked: j.picked, subject: j.subject })),
    began: was?.began ?? now,
    next: now + MERGE_SIZE_WAIT.firstMs,
    until: now + MERGE_SIZE_WAIT.forMs,
    reads: was?.reads ?? 0,
    ...(failed !== undefined ? { failed } : {}),
  }
  const waiting = [...kept.waiting.filter(w => w !== was), entry]
  const crowded = waiting.slice(0, Math.max(0, waiting.length - MERGE_SIZE_WAIT.pulls))
  await $.state.set(resultsRef, { ...kept, waiting: waiting.slice(crowded.length) })
  for (const w of crowded) await event($, 'merge-unsized', { pr: w.pull, state: 'WAITING', waitedMs: now - w.began, reads: w.reads, why: 'too-many-waiting' })
  if (was !== undefined) return
  const seen = 'open' in read ? { state: read.open.state } : 'failed' in read ? { state: 'MERGED', failed: read.failed } : { state: 'UNREAD', unread: read.unread }
  await event($, 'merge-size-waiting', { pr: pull, ...seen, offers: [...new Set(jobs.map(j => j.offer))], until: iso(entry.until) })
}

const sizeTimers = new Map<string, { cancel: () => void }>()

async function sizeTimerSet($: EngineInterface): Promise<void> {
  await step($, 'set the next reading of a pull request whose size waits on its merge', 'it is read after the next command that returns', async () => {
    const session = await $.session.id()
    sizeTimers.get(session)?.cancel()
    sizeTimers.delete(session)
    const now = await $.clock.now()
    const waiting = keptIn((await $.state.get(resultsRef)).value).waiting
    if (!waiting.length) return
    const wait = Math.min(...waiting.map(w => (w.next > now ? w.next - now : MERGE_SIZE_WAIT.firstMs)))
    sizeTimers.set(
      session,
      $.clock.after(wait, () => {
        sizing = behind(sizing, () => waitingSized($))
      }),
    )
  })
}

async function sized($: EngineInterface, after: readonly After[]): Promise<void> {
  let waits = false
  for (const a of after) {
    await step($, `log the size of pull request ${a.pr} after its merge`, SIZE_UNLOGGED, async () => {
      const jobsFor = async (pull: Pull): Promise<readonly SizedJob[]> => (a.pull === undefined ? jobsOf($, a.jobs, a.main, pull) : a.jobs)
      const read = await sizeRead($, { root: a.root, main: a.main, gh: a.gh, pr: a.pr, ...(a.pull !== undefined ? { pull: a.pull.number } : {}) }, jobsFor)
      if (read === 'settled') return
      if ('failed' in read) {
        const jobs = read.jobs ?? (a.pull === undefined ? undefined : a.jobs)
        await fault($, `log the size of pull request ${a.pr} after its merge`, SIZE_UNLOGGED, new Error(read.failed))
        if (jobs === undefined) {
          await event($, 'merge-unsized', { pr: read.pull.number, state: read.pull.state, failed: read.failed })
          return
        }
        await waitingKept($, a, { number: read.pull.number, failed: read.failed }, jobs)
        waits = true
        return
      }
      if ('unread' in read) {
        if (a.pull === undefined) {
          await fault($, `read the size of pull request ${a.pr} after its merge`, SIZE_UNLOGGED, new Error(read.unread))
          return
        }
        await waitingKept($, a, { number: a.pull.number, unread: read.unread }, a.jobs)
        waits = true
        return
      }
      const jobs = await jobsFor(read.open)
      if (!jobs.length) return
      await waitingKept($, a, read, jobs)
      waits = true
    })
  }
  if (waits) await sizeTimerSet($)
}

async function waitingSized($: EngineInterface): Promise<void> {
  const kept = await step($, 'read the pull requests whose size waits on their merge', SIZE_UNLOGGED, async () => keptIn((await $.state.get(resultsRef)).value).waiting)
  if ('said' in kept || !kept.value.length) return
  for (const w of kept.value) {
    await step($, `log the size of pull request ${w.pull} once it has merged`, SIZE_UNLOGGED, async () => {
      const now = await $.clock.now()
      if (w.next > now) return
      const reads = w.reads + 1
      const last = now >= w.until
      const again = now + Math.min(MERGE_SIZE_WAIT.firstMs * 2 ** reads, MERGE_SIZE_WAIT.mostMs)
      await waitingChanged($, all => all.map(x => (sameWaiting(x, w) ? { ...x, reads, next: again } : x)))
      const read = await sizeRead($, { ...w, gh: { ...w.gh, positionals: [String(w.pull)] } }, async () => w.jobs, now - w.began)
      if (read === 'settled') return
      const failed = 'failed' in read ? read.failed : undefined
      if (failed !== undefined && failed !== w.failed) {
        await waitingChanged($, all => all.map(x => (sameWaiting(x, w) ? { ...x, failed } : x)))
        await fault($, `log the size of pull request ${w.pull} once it has merged`, SIZE_UNLOGGED, new Error(failed))
      }
      if (!last) return
      await waitingChanged($, all => all.filter(x => !sameWaiting(x, w)))
      const seen = 'failed' in read ? { state: read.pull.state, failed: read.failed } : 'unread' in read ? { state: 'UNREAD', unread: read.unread } : { state: read.open.state }
      await event($, 'merge-unsized', { pr: w.pull, ...seen, waitedMs: now - w.began, reads })
    })
  }
  await sizeTimerSet($)
}

let sizing: Promise<void> = Promise.resolve()

// ---- What Dan typed, shown to him ----

/** The days between two showings of what Dan typed at the questions of results. */
export const TYPED_SHOWN_DAYS = 7
/**
 * The format of the record of those showings: when the last one was, and each typed entry Dan has
 * been shown, named by its offer, its step and its moment. It holds none of his words. A stored
 * one names the format that wrote it (`v`) and is read by that format's reader and no other.
 */
export const TYPED_SHOWN_FORMAT = 1
/** The key the record of the showings is kept under. */
export const TYPED_SHOWN_KEY = 'typedShown'
// The most questions one showing lists. The rest stay unshown and are listed at the next.
const TYPED_SHOWN_MAX = 6
const ASKED_PREFIX = resultAskedKey('')

type TypedShown = { v: 1; at: string; shown: string[] }
type TypedShownReader = (kept: Fields) => { showings: TypedShown } | { unread: string }

const readTypedShown1: TypedShownReader = x => {
  if (!isTime(x.at)) return { unread: 'it does not say when the last showing was' }
  if (!Array.isArray(x.shown) || !x.shown.every((s): s is string => typeof s === 'string')) return { unread: 'its list of the entries shown does not read' }
  return { showings: { v: 1, at: x.at, shown: x.shown } }
}

const TYPED_SHOWN_READERS: ReadonlyMap<number, TypedShownReader> = new Map([[1, readTypedShown1]])

// The record of the showings, or none yet. Throws where what is kept does not read: his words
// would then be shown again as if never shown.
async function showingsAt($: EngineInterface): Promise<{ version: number; showings?: TypedShown }> {
  const kept = await storeRead($, TYPED_SHOWN_KEY)
  if (kept.value === undefined || kept.value === null) return { version: kept.version }
  const x: Fields = isFields(kept.value) ? kept.value : {}
  const reader = typeof x.v === 'number' ? TYPED_SHOWN_READERS.get(x.v) : undefined
  const read = reader === undefined ? { unread: `it names no format this version of the guard reads (${[...TYPED_SHOWN_READERS.keys()].join(', ')})` } : reader(x)
  if ('unread' in read) throw new Error(`the record of what Dan was shown of his typed words does not read: ${read.unread}`)
  return { version: kept.version, showings: read.showings }
}

const entryId = (offer: string, t: { step: Step; at: string }) => `${offer}:${t.step}:${t.at}`

const STEP_ASKS: Record<Step, string> = { judge: 'did it meet what it promised?', decide: 'what now?' }

// What a record beside a result names its job by. Every one written here says what happened.
const jobNamed = (a: About): string => bare(a.kind === 'happened' ? a.what : a.kind === 'picked' ? a.sentence : a.subject)

// How Dan answered one step, in a line. The judge step is said by what it recorded, since its
// first label differs before and after the job ships; a decide answer is quoted by its label.
const answeredLine = (step: Step, asked: ResultAsked, r: Result | undefined): string => {
  const unread = 'How you answered it could not be read.'
  if (step === 'judge') {
    const a = asked.judge?.answer
    return a === undefined ? unread : `${judgedBy(standingSince(a))} it ${a.chose === 'met' ? 'met' : 'partly or not met'} on ${dayOf(Date.parse(a.at))}.`
  }
  const a = r?.answer
  if (r === undefined || a === undefined) return unread
  const label = [...decideAnswers(r.shipped, undefined), ...decideAnswers(!r.shipped, undefined)].find(c => c.chose === a.chose)?.label
  return label === undefined ? unread : `${standingSince(a) === undefined ? 'You chose' : 'Your standing answer chose'} "${label}" on ${dayOf(Date.parse(a.at))}.`
}

type TypedQuestion = { ids: string[]; first: number; lines: string[] }

/**
 * The guard's reader of what Dan typed at the questions of results. At a session start with him at
 * the prompt, and no more than once in TYPED_SHOWN_DAYS, each question holding words he has not
 * been shown is listed with those words, the reply to each and how he answered. His words go from
 * the store to the session's screen and to no file: the line in the events file holds counts
 * only. The showing is recorded before it is said, over the version read, so of two sessions
 * starting together one shows them. Never throws.
 */
export async function typedShown($: EngineInterface): Promise<void> {
  await step($, 'read what Dan typed at result questions', 'his words are not shown at this start', async () => {
    const offers = (await $.store.keys()).filter(k => k.startsWith(ASKED_PREFIX)).map(k => k.slice(ASKED_PREFIX.length))
    if (!offers.length) return
    const who = await absence($)
    if (who.absent !== null || who.headless !== false) return
    const now = await $.clock.now()
    const was = await showingsAt($)
    if (was.showings !== undefined && now - Date.parse(was.showings.at) < TYPED_SHOWN_DAYS * DAY_MS) return
    const shown = new Set(was.showings?.shown ?? [])
    const present = new Set<string>()
    const unread: string[] = []
    let why = ''
    const questions: TypedQuestion[] = []
    for (const offer of offers) {
      const read = OFFER_ID.test(offer) ? readResultAsked(offer, (await storeRead($, resultAskedKey(offer))).value) : { unread: 'it is kept under a key no result has' }
      if ('unread' in read) {
        unread.push(offer)
        why ||= read.unread
        continue
      }
      for (const t of read.asked.typed) present.add(entryId(offer, t))
      let result: Result | undefined
      for (const which of ['judge', 'decide'] as const) {
        const fresh = read.asked.typed.filter(t => t.step === which && !shown.has(entryId(offer, t)))
        if (!fresh.length) continue
        if (which === 'decide' && result === undefined) {
          const held = readResult(offer, (await storeRead($, keyOf(offer))).value)
          result = 'result' in held ? held.result : undefined
        }
        questions.push({
          ids: fresh.map(t => entryId(offer, t)),
          first: Math.min(...fresh.map(t => Date.parse(t.at))),
          lines: [`${jobNamed(read.asked.about)}: ${STEP_ASKS[which]}`, ...[...fresh.flatMap(t => typedSaid(t, READER_ROWS)), answeredLine(which, read.asked, result)].map(l => `  ${l}`)],
        })
      }
    }
    if (unread.length) await fault($, `read what Dan typed at the questions of ${many(unread.length, 'result')}`, 'those words are not shown at this start', new Error(why))
    if (!questions.length) return
    // The words that have waited longest first, so newer ones never keep them waiting past the next showing.
    const listed = [...questions].sort((a, b) => a.first - b.first).slice(0, TYPED_SHOWN_MAX)
    const later = questions.length - listed.length
    const next: TypedShown = {
      v: TYPED_SHOWN_FORMAT,
      at: iso(now),
      // An entry no longer kept beside a result is dropped from the list, and one of a record that does not read stays.
      shown: [...[...shown].filter(id => present.has(id) || unread.some(offer => id.startsWith(`${offer}:`))), ...listed.flatMap(q => q.ids)],
    }
    const claimed = await step($, 'keep that it is showing Dan what he typed at result questions', 'his words are not shown at this start', () => storeWrite($, TYPED_SHOWN_KEY, next, was.version))
    // A write another session got in first is that session's showing.
    if ('said' in claimed || !claimed.value) return
    await $.ui.log(
      `${GUARD_SAID} shows what you typed at ${many(listed.length, 'result question')}, once a week. Your words stay on this Mac.${later > 0 ? ` ${many(later, 'more question')} ${later === 1 ? 'is' : 'are'} shown next time.` : ''}`,
    )
    for (const q of listed) for (const line of q.lines) await $.ui.log(line)
    await event($, 'typed-shown', { questions: listed.length, entries: listed.reduce((n, q) => n + q.ids.length, 0), later })
  })
}

// ---- A session start ----

const settled =(r: Result): boolean => (r.verdict === 'met' || ((r.verdict === 'short' || r.verdict === 'unjudged') && r.answer !== undefined)) && (r.removal === undefined || r.removal.answer !== undefined)
const lastAt = (r: Result): number => Math.max(Date.parse(r.at), Date.parse(r.answer?.at ?? r.at), Date.parse(r.removal?.answer?.at ?? r.at))

reads('result', (offer, kept) => {
  const read = readResult(offer, kept)
  if ('unread' in read) return undefined
  const r = read.result
  return {
    settled: settled(r),
    touchedAt: lastAt(r),
    questions: [...(r.question !== undefined ? [{ owed: r.question, answered: r.answer !== undefined }] : []), ...(r.removal !== undefined ? [{ owed: r.removal.question, answered: r.removal.answer !== undefined }] : [])],
  }
})
reads('asked', (offer, kept) => {
  const read = readResultAsked(offer, kept)
  if ('unread' in read) return undefined
  const judge = read.asked.judge
  return { typed: read.asked.typed.map(t => entryId(offer, t)), questions: judge !== undefined ? [{ owed: judge.question, answered: judge.answer !== undefined }] : [] }
})
reads('shown', (_key, kept) => {
  const x: Fields = isFields(kept) ? kept : {}
  const read = typeof x.v === 'number' ? TYPED_SHOWN_READERS.get(x.v)?.(x) : undefined
  return read !== undefined && 'showings' in read ? { shown: read.showings.shown } : undefined
})

type Picked = { offer: string; subject: string; at: string; used: string; kindOfWork: Pass['kindOfWork']; whatItIsFor: Pass['whatItIsFor']; ended?: { at: string; pr?: number } }

// The record that a bigger pick merged with no result, written where the store holds none for its
// offer. It answers the record, or undefined where none was written.
async function unrecorded($: EngineInterface, p: Picked, main: string, pr: number | undefined, by: 'pass-ended' | 'github'): Promise<Result | undefined> {
  const offer = p.offer
  const at = placedIn(p.subject, main)
  if (at === undefined || !OFFER_ID.test(offer)) return undefined
  const s = await step($, `keep that the bigger pick of offer ${offer} merged with no result`, 'it is not listed at this start', async (): Promise<Result | undefined> => {
    const stored = await twoVersions($, offer)
    if (stored === undefined) throw new Error('the offer is no longer stored as one of two versions')
    const held = await storeRead($, keyOf(offer))
    if (held.value !== undefined && held.value !== null) return undefined
    const r: Result = {
      v: RESULT_FORMAT,
      offer,
      subject: p.subject,
      main,
      shown: at.shown,
      at: iso(await $.clock.now()),
      session: await $.session.id(),
      headless: await headlessOf($),
      kindOfWork: p.kindOfWork ?? stored.offer.kindOfWork,
      whatItIsFor: p.whatItIsFor ?? stored.offer.whatItIsFor,
      promised: stored.offer.bigger.promises,
      label: UNRECORDED,
      verdict: 'pending',
      shipped: true,
      ...(pr !== undefined ? { pr } : {}),
    }
    if (!(await storeWrite($, keyOf(offer), r, held.version))) return undefined
    await event($, 'result-missing', { offer, by, subject: p.subject, ...(pr !== undefined ? { pr } : {}) })
    return r
  })
  return 'said' in s ? undefined : s.value
}

// Every bigger pick claimed: the one a pass names, and each its subject was claimed under before.
const picksOf = (passes: readonly Pass[], earlier: readonly Earlier[]): Picked[] => [
  ...passes.flatMap(p => (p.kind === 'claimed' && p.picked === 'bigger' && p.offer !== undefined ? [{ offer: p.offer, subject: p.subject, at: p.at, used: p.used, kindOfWork: p.kindOfWork, whatItIsFor: p.whatItIsFor, ...(p.ended !== undefined ? { ended: p.ended } : {}) }] : [])),
  ...earlier.flatMap(e =>
    e.ended !== undefined || e.live ? [{ offer: e.offer, subject: e.job.subject, at: e.job.at, used: e.used ?? e.job.at, kindOfWork: e.job.kindOfWork, whatItIsFor: e.job.whatItIsFor, ...(e.ended !== undefined ? { ended: e.ended } : {}) }] : [],
  ),
]

const TELL = 'Tell the session to measure each and record it with the result tool.'
// The line that says the bigger picks of one repository merged with no result, at a session start and after a look alike.
const missingSaid = (missing: readonly Result[], repo: string): string =>
  `${GUARD_SAID} found ${many(missing.length, 'bigger pick')} in ${repo} whose pull request merged with no result recorded: ${some(
    missing.map(r => `${r.shown} (offer ${r.offer}, ${r.pr !== undefined ? `pull request #${r.pr}, ` : ''}promised ${quoted(r.promised.text, QUOTED_TIGHT)})`),
  )}. ${TELL}`

// What a look after a command is handed (merged.ts): every bigger pick with no result on record,
// in whichever repository it was claimed, with the main working trees they are kept for. A result
// or a record that cannot be read is said at a session start, and its pick is left out here.
async function picksWaiting($: EngineInterface): Promise<{ picks: Picked[]; mains: string[] }> {
  const keys = await $.store.keys()
  const kept = await passesKept($, keys)
  const claimed = await claimedKept($, keys)
  const bigger = picksOf(kept.passes, earlierPicks(claimed.records, kept.passes))
  if (!bigger.length) return { picks: [], mains: [] }
  const all = await allResults($, keys)
  const have = new Set([...all.results.map(r => r.offer), ...all.unread])
  const picks = bigger.filter(p => !have.has(p.offer))
  return { picks, mains: await mainsOf($, picks.map(p => p.subject)) }
}

// The lines for the picks of `offers` that still have no result recorded, one a repository.
async function missingLines($: EngineInterface, offers: readonly string[]): Promise<string[]> {
  const byMain = new Map<string, Result[]>()
  for (const offer of offers) {
    const held = await resultHeld($, offer)
    if ('unread' in held || held.result === undefined || held.result.label !== UNRECORDED) continue
    byMain.set(held.result.main, [...(byMain.get(held.result.main) ?? []), held.result])
  }
  return [...byMain].map(([main, missing]) => missingSaid(missing, base(main)))
}

// Looks are run one after another, so two commands returning together read and write what the looks keep in turn.
let looking: Promise<void> = Promise.resolve()

// A look for bigger picks merged with no result, once a command has returned. Never throws.
async function mergedAfter($: EngineInterface): Promise<void> {
  await mergedLooked($, { picks: () => picksWaiting($), write: (p, main, pr, by) => unrecorded($, p, main, pr, by), lines: offers => missingLines($, offers) })
}

export async function resultsWaiting($: EngineInterface, cwd: string): Promise<Waiting> {
  const none: Waiting = { lines: [], counts: {} }
  const s = await step($, 'read the results waiting at this start', 'they are not listed here', async (): Promise<Waiting> => {
    const keys = await $.store.keys()
    if (!keys.some(k => k.startsWith(PREFIX) || k.startsWith(PASS_PREFIX))) return none
    const now = await $.clock.now()
    const all = await allResults($, keys)
    if (all.unread.length) await fault($, `read ${all.unread.length} of the results it keeps`, 'what could not be read is not listed', new Error(all.why))
    const kept = await passesKept($, keys)
    const claimed = await claimedKept($, keys)
    if (claimed.unread)
      await fault($, `read ${claimed.unread} of the records it keeps of the jobs claimed under an offer`, 'a pick claimed under one of them is not listed here', new Error(claimed.why))
    const earlier = earlierPicks(claimed.records, kept.passes)
    const here = (await subjectAt($, cwd))?.main ?? null
    const results: Result[] = []
    for (const held of all.results) {
      const read = await step($, `read what Dan chose on the result of offer ${held.offer}`, 'that result is listed as it was', async () => {
        const s = await synced($, held)
        if (s.main !== here || (s.verdict !== 'short' && s.verdict !== 'unjudged') || s.answer !== undefined) return s
        return (await openQuestion($, undefined, s, placeOf(s), () => offerFor($, s.offer))).result
      })
      const r = 'said' in read ? held : read.value
      results.push(r)
    }
    if (here === null) return none
    const have = new Set([...results.map(r => r.offer), ...all.unread])
    const open = picksOf(kept.passes, earlier).filter(p => !have.has(p.offer) && placedIn(p.subject, here) !== undefined)
    const seek = await picksMerged($, open, [here], (p, main, pr, by) => unrecorded($, p, main, pr, by), { asks: SEEK_AT_START, mid: false })
    results.push(...seek.written.map(w => w.result))
    const mine = results.filter(r => r.main === here)
    const due = mine.filter(r => r.label === 'after-ship' && r.date !== undefined && now >= dueFrom(r.date))
    const missing = mine.filter(r => r.label === UNRECORDED)
    const repo = base(here)
    const lines: string[] = []
    if (due.length) lines.push(`${GUARD_SAID} has ${many(due.length, 'result')} due after shipping in ${repo}: ${some(due.map(r => `${r.shown} (offer ${r.offer}, due after ${r.date ?? ''}, promised ${quoted(r.promised.text, QUOTED_TIGHT)})`))}. ${TELL}`)
    if (missing.length) lines.push(missingSaid(missing, repo))
    return { lines, counts: { resultsDue: due.length, resultsUnrecorded: missing.length }, ...(missing.length ? { said: () => mergedSaid($, missing.map(r => r.offer), seek.outage) } : {}) }
  })
  return 'said' in s ? none : s.value
}

// ---- The hooks ----

const agentOf = (x: Record<string, unknown>): string | null => (typeof x.agentId === 'string' ? x.agentId : null)
// The command of a call that may merge a pull request: one with the word in it, one with gh and a
// word the shell fills in where the word would stand, or one whose text names a merge through
// GitHub's API, which a document that adds a pull request to the merge queue does without the
// word. Any other is not this hook's to judge.
const mergeIn = (e: unknown): string | undefined => {
  const command = toolArgs(e as Record<string, unknown>).command
  if (typeof command !== 'string') return undefined
  // The shell joins a line continued with a backslash, so the words are looked for in the line joined.
  const joined = command.replace(/\\\r?\n/g, '')
  return /merge/i.test(joined) || GH_FILLED.test(joined) || namesApiMerge(joined) ? command : undefined
}

// The question a picker asks, by its source; undefined for a picker that is not one the guard owes.
const owedIn = (e: unknown): string | undefined => biggerOwed((e as { metadata?: { source?: unknown } } | undefined)?.metadata?.source)

/**
 * What follows Dan's answer on question `id` where it is a result's: at the judge step his judgment
 * is kept and, where he judged it partly or not met, the decide step is owed and handed back as the
 * words that send the session to ask it. Undefined for any other question, and for one not answered.
 */
async function carriedOn($: EngineInterface, callId: unknown, id: string): Promise<string | undefined> {
  const q = await questionAt($, id)
  if (q?.offer === undefined || q.answer === undefined) return undefined
  const r = (await resultAt($, q.offer)).result
  if (r === undefined) return undefined
  const judged = await judgeSettled($, callId, r)
  if (judged.decide === undefined) {
    await synced($, judged.result)
    return undefined
  }
  return `${standingSince(q.answer) === undefined ? 'His judgment' : 'The judgment'} is recorded, and the guard now owes him the next step: what happens to it. ${askSaid(judged.decide)}`
}

/** The results feature: the result tool, the two steps of a result's question, and the hook that holds a merge for a job under a bigger pick and sizes its pull request once it has merged. */
export const results = (on: On, tool: OffersTool) => {
  tool({ name: 'result', description: RESULT_DESCRIPTION, inputSchema: RESULT_SCHEMA })

  // Registered ahead of the hook that asks a question the guard owes, so this one is the outer of
  // the two: it words an older result question from parts before that hook reads it, and carries
  // on from Dan's answer once that hook has recorded it. It refuses nothing and asks nothing.
  on('tool.call', { tool: 'AskUserQuestion' }, async ($, e, next) => {
    const id = owedIn(e)
    if (id === undefined || e.agentId !== undefined || !OFFER_ID.test(id)) return next(e)
    // A store that cannot be read asks nothing here, as the hook beneath would say itself.
    const worded = await step($, `read the question on ${clip(id, 80)}`, 'nothing was asked and nothing is recorded', () => resultConverted($, id))
    if ('said' in worded) return unkept(worded, AGAIN)
    const r = await next(e)
    if (r.deny !== undefined || r.isError) return r
    const s = await step($, `carry on from Dan's answer on ${id}`, 'what follows it is asked at the next session start or merge', () =>
      carriedOn($, (e as unknown as Record<string, unknown>).tool_use_id, id),
    )
    return 'value' in s && s.value !== undefined ? { ...r, context: [...(r.context ?? []), s.value] } : r
  }).catch(($, e, next) => cutCall(GUARD, e, next, { mine: () => owedIn(e) !== undefined }))

  on('tool.call', { tool: RECOMMEND_TOOL }, async ($, e, next) => {
    const r = await next(e)
    const x = e as unknown as Record<string, unknown>
    const id = toolArgs(x).question
    if (r.deny !== undefined || r.isError || typeof id !== 'string' || !OFFER_ID.test(id)) return r
    const s = await step($, `carry on from what was settled on ${id}`, 'what follows it is asked at the next session start or merge', () => carriedOn($, x.tool_use_id, id))
    return 'value' in s && s.value !== undefined ? { ...r, context: [...(r.context ?? []), s.value] } : r
  }).catch(($, e, next) => cutOwn(GUARD, next))

  on('tool.call', { tool: RESULT_TOOL }, async ($, e) => {
    const refusedBeneath = await $.modkit.screen(e)
    if (refusedBeneath) return refusedBeneath
    const x = e as unknown as Record<string, unknown>
    return takeResult($, toolArgs(x), x.tool_use_id, agentOf(x))
  }).catch(($, e, next) => cutOwn(GUARD, next))

  // The hook hears every command and judges only one that may merge, so its catch answers nothing for any other.
  on('tool.call', { tool: 'Bash' }, async ($, e, next) => {
    const command = mergeIn(e)
    if (command === undefined) return next(e)
    const call = e as unknown as Record<string, unknown>
    const judged = await mergeJudged($, call.tool_use_id, command, agentOf(call) !== null)
    if (judged.deny !== undefined) return { deny: judged.deny }
    const r = await next(e)
    if (r.deny === undefined && judged.after.length)
      $.clock.after(0, () => {
        sizing = behind(sizing, () => sized($, judged.after))
      })
    return r
  }).catch(($, e, next) => cutCall(GUARD, e, next, { mine: () => mergeIn(e) !== undefined }))

  on('tool.call', { tool: 'Bash' }, async ($, e, next) => {
    const r = await next(e)
    if (r.deny === undefined)
      $.clock.after(0, () => {
        looking = behind(looking, () => mergedAfter($))
        sizing = behind(sizing, () => waitingSized($))
      })
    return r
  }).catch(watchesOnly)
}
