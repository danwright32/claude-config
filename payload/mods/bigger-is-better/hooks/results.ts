// The results feature: what a job built under Dan's pick of a bigger version came to, beside what
// that version promised, and the hold of a merge the session runs for such a job.
//
// The result tool records one result an offer. The guard reads the promise from the stored offer,
// never from the call: where the promise and the result both carry a number it works out whether
// the promise was met, and otherwise it is not judged. A result short of its promise, and one not
// judged, is a question the guard owes Dan, kept and asked through owed.ts. A result that can only
// be measured after shipping is kept with its day, and listed at each session start in its
// repository from the day after, until a result is recorded.
//
// A merge is held before it runs, by a hook on Bash: only a command mod-kit reads as merging a
// pull request, and only where the guard's own store holds a live pass for a job under a bigger
// pick in the repository the command runs in. Any other merge is passed on with no lookup ahead
// of it. For a held job GitHub is asked once, with its own time limit: no result, a short or
// unjudged result Dan has not answered, his choice to keep going, and a file the pull request
// deletes whose exact path the picked version did not list each hold the merge. A lookup that
// fails, a command that cannot be read and the guard's own failure pass the merge and say so to
// Dan.
//
// Once a merge has returned unrefused, the size of its pull request is written to the events file
// beside the size the picked version stated, for every job with an offer on record, a released one
// included; one past GREW_TEST_BAR is written to the decisions file as grown. Nothing is held for
// size.
//
// A caller can rely on: readResult giving a stored result whole or the reason it is none, by the
// reader of the format that wrote it; resultsWaiting never throwing, and costing one read of the
// store's keys where the store holds no pass and no result.

import type { EngineInterface, On } from 'claude-code'
import type { BiggerIsBetterResults } from '../types/index.d.ts'
import { readAbout, readTyped, type About, type Step, type Typed } from './asked.ts'
import { GUARD, GUARD_SAID, MOD, type OffersTool } from './feature.ts'
import { askAnyAccount, type GhRunner } from './mod-kit/ghaccounts.ts'
import { cutCall, cutOwn } from './mod-kit/hold.ts'
import { shownFault } from './mod-kit/shown.ts'
import { errorText } from './mod-kit/skew.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
import { DIRECTIONS, OFFER_ID, isFields, type Fields, type Promises, type StoredPick } from './offer-format-2.ts'
import { KINDS_OF_WORK, WHAT_IT_IS_FOR, storedOffer, type Stored } from './offer.ts'
import { handedOf } from './handed.ts'
import { OFFER_FIRST, callFor, owe, questionAt, releasedFrom, withdrawn, type Owed, type Waiting, type Worded } from './owed.ts'
import { KEEP_DAYS, PASS_PREFIX, SUBAGENT, among, bare, base, clip, isCount, isTime, iso, issueSubject, live, offerFault, oneOf, readPass, refusal, refused, storeRead, storeRemove, storeWrite, strangers, subjectAt, subjectsRead, unkept, type Answer, type Pass } from './passes.ts'
import { FolderGone } from './programs.ts'
import { DECISIONS, event, headlessOf, logged } from './records.ts'
import { fault, ran, step } from './step.ts'
import { behind, mergeOf, originOf, type MergeCommand } from './watcher.ts'

// ---- The bars and the limits ----

/**
 * How far past the size the picked version stated a merged pull request goes before the job is
 * written down as grown: more than this many times its lines, or its files. A bar for the tests
 * and the log, and nothing is held for it until the measured bar is set (#4186).
 */
export const GREW_TEST_BAR = { ratio: 3 } as const

const DAY_MS = 24 * 60 * 60 * 1000
// All of one lookup ahead of a merge, every account gh is asked as included.
const LOOKUP_MS = 7_000
const LOOKUP_LEAST_MS = 500
// A lookup off the call's path: after a merge returned, and at a session start.
const AFTER_MS = 15_000
const SEEK_AT_ONCE = 3
const TEXT_MAX = 500
const QUOTED_MAX = 300
const QUOTED_TIGHT = 120
const LISTED_MAX = 5
const FILES_SAID = 5
const FILES_KEPT = 50
const ALLOWED_MAX = 200
const SIZED_MAX = 200
const TRIES = 3

// ---- A result ----

/** The format a result is stored under now. A stored one names the format that wrote it (`v`) and is read by that format's reader and no other. */
export const RESULT_FORMAT = 1

/** What the tool takes as a result's label. */
const TOOL_LABELS = ['measured', 'estimated', 'after-ship'] as const
/** The label of the record a session start writes for a bigger pick that merged with no result. */
const UNRECORDED = 'unrecorded'
const RESULT_LABELS = [...TOOL_LABELS, UNRECORDED] as const
const VERDICTS = ['met', 'short', 'unjudged', 'pending'] as const

type Chosen = { at: string; chose: string }

/**
 * A result as the store holds it, one an offer. `promised` is the picked version's promise as the
 * offer held it when the result was written, so the result reads after the stored offer is gone.
 * `verdict` is the guard's own: `pending` for one not measured yet. `shipped` says the job had
 * merged when it was written. `question` is the question it owes Dan and `answer` what he chose.
 * `removal` is the question about files a pull request deletes that the picked version did not
 * name, and `allowed` the deletions he allowed.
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
}

const words = (v: unknown): v is string => typeof v === 'string' && v.trim() !== ''
const CHOSE = /^[a-z][a-z-]{0,30}$/
const two = (n: number) => String(n).padStart(2, '0')

// A day is Dan's own: the calendar day where this Mac is.
const dayParts = (day: unknown): [number, number, number] | undefined => {
  const m = typeof day === 'string' ? /^(\d{4})-(\d\d)-(\d\d)$/.exec(day) : null
  if (m === null) return undefined
  const [y, mo, d] = [Number(m[1]), Number(m[2]), Number(m[3])]
  const at = new Date(y, mo - 1, d)
  return at.getFullYear() === y && at.getMonth() === mo - 1 && at.getDate() === d ? [y, mo, d] : undefined
}
const isDay = (v: unknown): v is string => dayParts(v) !== undefined
const dayOf = (ms: number): string => {
  const d = new Date(ms)
  return `${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())}`
}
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
const chosenIn = (v: unknown): Chosen | undefined => (isFields(v) && isTime(v.at) && typeof v.chose === 'string' && CHOSE.test(v.chose) ? { at: v.at, chose: v.chose } : undefined)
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
    if (r.question === undefined) return { unread: 'it holds an answer and no question' }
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
  judge?: { question: string; answer?: { at: string; session: string; chose: (typeof JUDGED)[number]; wording: number; recommended?: string } }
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
      out.judge.answer = { at: a.at, session: a.session, chose: a.chose, wording: a.wording, ...(a.recommended !== undefined ? { recommended: a.recommended } : {}) }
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

const msg = (err: unknown) => errorText(err, MOD)
// A failure's words for a line, where the failure itself may not read.
const readable = (err: unknown): string => {
  try {
    return msg(err)
  } catch {
    return 'a failure that could not be read'
  }
}
const firstLine = (s: string) => s.trim().split('\n')[0] ?? ''
const many = (n: number, one: string, more = `${one}s`) => `${n} ${n === 1 ? one : more}`
const quoted = (text: string, max = QUOTED_MAX) => clip(bare(text), max)
const some = (items: readonly string[]): string => `${items.slice(0, LISTED_MAX).join('; ')}${items.length > LISTED_MAX ? `; and ${items.length - LISTED_MAX} more` : ''}`
// A file's name as a line said or asked can carry it: one the dialog could not show would make its question unaskable.
const showable = (file: string) => (shownFault(file) === undefined ? clip(file, 200) : 'a file whose name cannot be shown here')
const filesSaid = (files: readonly string[]) => `${files.slice(0, FILES_SAID).map(showable).join(', ')}${files.length > FILES_SAID ? ` and ${files.length - FILES_SAID} more` : ''}`

/** Where a pass's subject stands in the repository `main`: its branch (null for an issue's) and how Dan reads it, or undefined for a subject of another repository. */
const placedIn = (subject: string, main: string): { branch: string | null; shown: string } | undefined => {
  if (subject.startsWith(`${main}@`)) {
    const branch = subject.slice(main.length + 1)
    return { branch, shown: `${branch} in ${base(main)}` }
  }
  const lead = `issue:${main}#`
  const issue = subject.startsWith(lead) ? subject.slice(lead.length) : ''
  const numbered = /^\d+$/.test(issue)
  return numbered ? { branch: null, shown: `issue ${issue} in ${base(main)}` } : undefined
}

const promisedSaid = (p: Promises, max: number) => `${quoted(p.text, max)}${p.number !== undefined ? ` (target ${p.number} ${p.unit ?? ''}, ${p.direction ?? ''} is better)` : ''}`

/** Whether a result met its promise, where both carry a number; `unjudged` where either does not. */
export const verdictOf = (promised: Promises, measured: number | undefined): 'met' | 'short' | 'unjudged' => {
  if (promised.number === undefined || promised.direction === undefined || measured === undefined) return 'unjudged'
  return (promised.direction === 'higher' ? measured >= promised.number : measured <= promised.number) ? 'met' : 'short'
}

export const RESULT_TOOL = `mcp__${MOD}__result`

// The question a short or unjudged result asks. Before the job ships the answers are about the
// merge the guard holds, and after it they are about what is already live.
const resultWorded = (r: Result, askedWhat: string | undefined, max: number): Worded => {
  const short = r.verdict === 'short'
  const unit = r.promised.unit !== undefined ? ` ${r.promised.unit}` : ''
  const facts = [
    `Promised: ${promisedSaid(r.promised, max)}.`,
    `Measured: ${quoted(r.measured?.text ?? '', max)}${r.measured?.number !== undefined ? ` (${r.measured.number}${unit})` : ''}.`,
    `Basis, ${r.label}: ${quoted(r.basis ?? '', max)}.`,
  ]
  const about = short ? `the short result for ${r.shown}` : `the result for ${r.shown} the guard cannot judge`
  if (r.shipped) {
    const options = [
      { chose: 'keep', label: 'Keep it', description: 'What shipped stays. Nothing more is built for it.', tells: 'what shipped stays, and nothing more is built for it.' },
      {
        chose: 'keep-going',
        label: 'Keep going',
        description: 'A new job: the session offers you the work that closes the gap before its first change.',
        tells: `it is a new job. Work out what closes the gap, ${OFFER_FIRST}.`,
      },
      {
        chose: 'roll-back',
        label: 'Roll it back',
        description: 'A new job: the session offers you two versions of the rollback before its first change.',
        tells: `it is a new job, and nothing is rolled back on this answer. Work out what rolling it back takes, ${OFFER_FIRST}.`,
      },
    ]
    return short
      ? { about, lines: [`The bigger version for ${r.shown} has shipped and came in short of what it promised.`, ...facts, 'Keep it, keep going, or roll it back?'], header: 'Result', options }
      : {
          about,
          lines: [`The bigger version for ${r.shown} has shipped, and the guard cannot tell whether it met what it promised.`, ...facts, 'Did it meet the promise? If not: keep it, keep going, or roll it back?'],
          header: 'Result',
          options: [{ chose: 'met', label: 'It met the promise', description: 'Recorded as met. Nothing more is asked.', tells: 'it is recorded as met.' }, ...options],
        }
  }
  const options = [
    { chose: 'ship', label: 'Ship as is', description: 'The result ships short of the promise. The merge is no longer held for it.', tells: 'it ships as it is. The guard no longer holds the merge for this result.' },
    {
      chose: 'keep-going',
      label: 'Keep going',
      description: 'The session keeps building toward the promise and records a new result. The merge stays held until then.',
      tells: `keep building toward what was promised, then record the new result with ${RESULT_TOOL}. The guard holds the merge until then.`,
    },
    {
      chose: 'fall-back',
      label: 'Fall back',
      description: 'The bigger version is taken out and the version you asked for ships instead.',
      tells: `take the bigger version out and ship the version he asked for${askedWhat !== undefined ? ` (${quoted(askedWhat, max)})` : ''}. The guard no longer holds the merge for this result.`,
    },
  ]
  return short
    ? { about, lines: [`The bigger version for ${r.shown} came in short of what it promised.`, ...facts, 'Ship it as it is, keep going, or fall back to the version you asked for?'], header: 'Result', options }
    : {
        about,
        lines: [`The guard cannot tell whether the bigger version for ${r.shown} met what it promised.`, ...facts, 'Did it meet the promise? If not: ship it as it is, keep going, or fall back to the version you asked for?'],
        header: 'Result',
        options: [{ chose: 'met', label: 'It met the promise', description: 'Recorded as met. The merge is no longer held for it.', tells: 'it is recorded as met. The guard no longer holds the merge for this result.' }, ...options],
      }
}

// A question the dialog can show whole: the facts quoted at full length where they fit, and cut shorter where they do not.
const resultQuestion = (r: Result, askedWhat: string | undefined): Worded => {
  const full = resultWorded(r, askedWhat, QUOTED_MAX)
  return shownFault(full.lines.join('\n')) === undefined ? full : resultWorded(r, askedWhat, QUOTED_TIGHT)
}

// The words for the deleted files of one question, which differ for one file and for several.
const fileWords = (count: number) => (count === 1 ? { noun: 'file', go: 'The file goes', them: 'it', these: 'this file' } : { noun: 'files', go: 'The files go', them: 'them', these: 'these files' })

/**
 * What the picked version lists for a deleted file to be matched against: the paths of the files
 * it deletes, or no list at all (`paths` undefined) where its offer is of a format that holds
 * none, beside the sentences of what it removes and the format its offer was stored under.
 */
type Listed = { format: number; paths: readonly string[] | undefined; said: readonly string[] }

// Why every deleted file is asked about under an offer whose format holds no list of paths, said
// of the version Dan picked.
const NO_PATHS = 'was offered before an offer listed the files it deletes by path'

const removalQuestion = (shown: string, pr: number, files: readonly string[], listed: Listed): Worded => {
  const w = fileWords(files.length)
  const count = many(files.length, 'file')
  const [first, lists] =
    listed.paths === undefined
      ? [`Pull request #${pr} for ${shown} deletes ${count}. The bigger version ${NO_PATHS}, so each is asked about:`,`It said it removes: ${listed.said.length ? some(listed.said.map(x => quoted(x, QUOTED_TIGHT))) : 'nothing'}.`]
      : [`Pull request #${pr} for ${shown} deletes ${count} the bigger version did not list among the files it deletes:`, listed.paths.length ? `It lists: ${some(listed.paths.map(showable))}.` : 'It lists no file.']
  return {
    about: `what pull request #${pr} deletes for ${shown}`,
    lines: [first, ...files.slice(0, FILES_SAID).map(showable), ...(files.length > FILES_SAID ? [`and ${files.length - FILES_SAID} more`] : []), lists, `Allow the deletion, or keep the ${w.noun}?`],
    header: 'Removal',
    options: [
      { chose: 'delete', label: 'Allow the deletion', description: `${w.go} as the pull request has it. The merge is no longer held for ${w.them}.`, tells: `the guard no longer holds the merge for ${w.these}.` },
      {
        chose: 'keep-files',
        label: `Keep the ${w.noun}`,
        description: `The session restores ${w.them} on the branch before the merge.`,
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
  if (r.verdict === 'met') return `${head} Met.`
  if (r.verdict === 'short') return `${head} Short of what was promised: the session asks you ${r.shipped ? 'whether to keep it' : 'before it ships'}.`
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
    number: { type: 'number', description: 'The measured or estimated number, in the unit the promise names, where the promise has a number. Left out with after-ship.' },
    basis: text('What the result rests on: how it was measured or estimated, or with after-ship what will be measured and where.'),
    date: text('With after-ship only: the day it can be measured, as YYYY-MM-DD.'),
  },
  required: ['offer', 'path', 'label', 'basis'],
}
export const RESULT_DESCRIPTION =
  "Record what a job built under Dan's pick of a bigger version came to, before its pull request merges. " +
  'The guard reads what was promised from the offer and shows Dan a line with the two side by side. Where both carry a number it works out whether the promise was met. ' +
  'Where the result is short of the promise, or the two cannot be compared, it hands you the question to ask Dan. ' +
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
    if (!isDay(input.date)) faults.push('"date" must be the day it can be measured, as YYYY-MM-DD')
    else if (input.date < today) faults.push('"date" is a day already past')
  } else if (input.label === 'measured' || input.label === 'estimated') {
    faults.push(...saidFault('measured', input.measured, 'must say what was measured, in a sentence'))
    if (input.number !== undefined && (typeof input.number !== 'number' || !Number.isFinite(input.number))) faults.push('"number" must be the measured number, written as a number')
    if (input.date !== undefined) faults.push('"date" is given only with the label after-ship')
  }
  return faults.length ? refusal('result', faults) : undefined
}

// ---- The store ----

const PREFIX = 'result:'
const keyOf = (offer: string) => `${PREFIX}${offer}`

type Held = { version: number; result?: Result }

async function resultAt($: EngineInterface, offer: string): Promise<Held> {
  const r = await storeRead($, keyOf(offer))
  if (r.value === undefined || r.value === null) return { version: r.version }
  const read = readResult(offer, r.value)
  if ('unread' in read) throw new Error(`what the store holds as the result of offer ${offer} no longer reads as one: ${read.unread}`)
  return { version: r.version, result: read.result }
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

// Every pass the store holds that reads as one, and how many do not.
async function passesKept($: EngineInterface, keys: readonly string[]): Promise<{ passes: Pass[]; unread: number }> {
  const passes: Pass[] = []
  let unread = 0
  for (const key of keys.filter(k => k.startsWith(PASS_PREFIX))) {
    const v: unknown = await $.store.get(key)
    if (v === undefined || v === null) continue
    const read = isFields(v) && typeof v.subject === 'string' ? readPass(v.subject, v) : { unread: 'it names no subject' }
    if ('unread' in read) unread += 1
    else passes.push(read.pass)
  }
  return { passes, unread }
}

type TwoOf<F> = F extends Stored ? F & { offer: Extract<F['offer'], { bigger: unknown }> } : never
/** A stored offer of two versions, of whichever format wrote it, each format's fields kept apart. */
type StoredTwo = TwoOf<Stored>
// The offer a job was built under, where the store still holds it as one of two versions.
async function twoVersions($: EngineInterface, offer: string): Promise<StoredTwo | undefined> {
  const s = await storedOffer($, offer)
  return s !== undefined && 'bigger' in s.offer ? (s as StoredTwo) : undefined
}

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

async function synced($: EngineInterface, r: Result): Promise<Result> {
  const open = [r.question !== undefined && r.answer === undefined ? r.question : undefined, r.removal !== undefined && r.removal.answer === undefined ? r.removal.question : undefined]
  const answers = new Map<string, Chosen>()
  for (const id of open) {
    if (id === undefined) continue
    const q = await questionAt($, id)
    if (q?.answer !== undefined) answers.set(id, { at: q.answer.at, chose: q.answer.chose })
  }
  if (!answers.size) return r
  return (await changedResult($, r.offer, was => withAnswers(was, answers))) ?? r
}

// ---- The result tool ----

// What follows the guard's own failure line in a refusal. `unkept` leaves it off on a Claude Code
// too old, which no second send can mend.
const AGAIN = 'Send it again, and if it fails again tell Dan.'
const idOf = (callId: unknown): string => (typeof callId === 'string' ? callId : '')

type Job = { subject: string; branch: string | null; shown: string; lasting: boolean; ended: boolean; kindOfWork?: Pass['kindOfWork']; whatItIsFor?: Pass['whatItIsFor'] }

// The job a result of `offer` is for in the repository `main`: a pass claimed under a bigger pick
// of that offer, the one of the branch the call's path is on first and a live one before an ended
// one, or the job an earlier result was written for once its pass is gone.
async function jobFor($: EngineInterface, offer: string, main: string, placedKey: string, prior: Result | undefined): Promise<Job | undefined> {
  const kept = await passesKept($, await $.store.keys())
  const mine = kept.passes.flatMap(p => {
    const at = p.kind === 'claimed' && p.offer === offer && p.picked === 'bigger' ? placedIn(p.subject, main) : undefined
    return at === undefined ? [] : [{ p, at }]
  })
  const best = mine.find(x => x.p.subject === placedKey && live(x.p)) ?? mine.find(x => live(x.p)) ?? mine[0]
  if (best !== undefined) return { subject: best.p.subject, branch: best.at.branch, shown: best.at.shown, lasting: best.p.lasting, ended: best.p.ended !== undefined, kindOfWork: best.p.kindOfWork, whatItIsFor: best.p.whatItIsFor }
  if (prior !== undefined) return { subject: prior.subject, branch: placedIn(prior.subject, main)?.branch ?? null, shown: prior.shown, lasting: true, ended: false, kindOfWork: prior.kindOfWork, whatItIsFor: prior.whatItIsFor }
  if (kept.unread) await fault($, `read ${kept.unread} of the passes it keeps`, 'a job built under one of them cannot be given a result', new Error('a stored pass no longer reads as one'))
  return undefined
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
    const was = await resultAt($, offer)
    const job = await jobFor($, offer, main, placedKey, was.result?.main === main ? was.result : undefined)
    const stored = job === undefined ? undefined : await twoVersions($, offer)
    return { was, job, stored }
  })
  if ('said' in reading) return unkept(reading, AGAIN)
  const { was, job, stored } = reading.value
  if (job === undefined)
    return refused(
      $,
      'result',
      'no-bigger-job',
      `No job in ${base(main)} is built under Dan's pick of the bigger version of offer ${offer}. A result is recorded for a job claimed under his pick of a bigger version, with the path of a file in that job's repository. Nothing was recorded.`,
      { offer },
    )
  const prior = was.result?.main === main ? was.result : undefined
  const promised = stored?.offer.bigger.promises ?? prior?.promised
  const kindOfWork = job.kindOfWork ?? stored?.offer.kindOfWork
  const whatItIsFor = job.whatItIsFor ?? stored?.offer.whatItIsFor
  if (promised === undefined || kindOfWork === undefined || whatItIsFor === undefined)
    return refused($, 'result', 'offer-gone', `Offer ${offer} is no longer stored, so the guard cannot read what it promised. Nothing was recorded. Tell Dan the result yourself, beside what was promised.`, { offer })

  const label = input.label as (typeof TOOL_LABELS)[number]
  const number = typeof input.number === 'number' ? input.number : undefined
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
    verdict: label === 'after-ship' ? 'pending' : verdictOf(promised, number),
    shipped,
    basis: (input.basis as string).trim(),
    ...(label === 'after-ship' ? { date: input.date as string } : { measured: { text: (input.measured as string).trim(), ...(number !== undefined ? { number } : {}) } }),
    ...(prior?.pr !== undefined ? { pr: prior.pr } : {}),
    ...(prior?.removal !== undefined ? { removal: prior.removal } : {}),
    ...(prior?.allowed !== undefined ? { allowed: prior.allowed } : {}),
  }
  const asks = r.verdict === 'short' || r.verdict === 'unjudged'
  let asked: Owed | undefined
  let kept: Result = r
  // A write that fails takes back the question it kept first, and only then is the failure said.
  const keeping = await step($, 'keep this result', 'nothing was recorded', async () => {
    try {
      if (asks) asked = await owe($, { id: idOf(callId), subject: job.subject, main, branch: job.branch, lasting: job.lasting, shown: job.shown, offer, worded: resultQuestion(r, stored?.offer.asked.what) })
      if (asked !== undefined) kept = { ...r, question: asked.id }
      if (!(await storeWrite($, keyOf(offer), kept, was.version))) throw new Error('another write got there first')
      const back = await resultAt($, offer)
      if (back.result === undefined || back.result.at !== kept.at || back.result.label !== kept.label) throw new Error('the store did not keep it')
    } catch (err) {
      const taken = asked
      if (taken !== undefined) await step($, `take back question ${taken.id}, kept for a result that was not`, 'that question still stands, and its answer changes nothing', () => withdrawn($, taken.id))
      throw err
    }
  })
  if ('said' in keeping) return unkept(keeping, AGAIN)
  // The question of the result this one replaces asks about a result that no longer stands.
  const old = was.result
  const oldQuestion = old?.question
  if (oldQuestion !== undefined && old?.answer === undefined) {
    await step($, `take back question ${oldQuestion} of the result this one replaces`, 'that question still stands, and its answer changes nothing', () => withdrawn($, oldQuestion))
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
      ...(kept.date !== undefined ? { date: kept.date } : {}),
      ...(old !== undefined ? { replaced: old.label } : {}),
    },
    'write the decisions line for this result',
    `the result stands in the guard's store and is missing from ${DECISIONS}`,
  )
  const where = `Recorded for ${job.shown} (offer ${offer})`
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
    const then = shipped ? 'It has shipped, so he decides what happens to it.' : 'The guard holds its merge until he answers.'
    return { result: `${where}: ${found}, and Dan was shown a line. ${then} Ask him now with AskUserQuestion and exactly this input: ${callFor(asked)}` }
  }
  if (label === 'after-ship')
    return {
      result: `${where}: it can only be measured after it ships, and Dan was shown a line. The guard does not hold its merge for a result. It is listed at each session start in ${base(main)} from ${dayOf(dueFrom(kept.date ?? ''))} until a result is recorded with ${RESULT_TOOL}.`,
    }
  return { result: `${where}: it met what was promised, and Dan was shown a line. Nothing is asked${shipped ? '' : ', and the guard does not hold its merge for a result'}.` }
}

// ---- A merge, before it runs ----

/** A job the store holds a live pass for, with the offer it is built under. */
type Standing = { offer: string; picked: StoredPick | 'released'; subject: string; lasting: boolean }

// A released job's pass names no offer, so its offer is read from the question its release left,
// or, for an agent's branch, from the record its claim kept beside the pass (handed.ts). A record
// that does not read leaves out only its own job, which is released and so never held, and is
// counted in `handedUnread` with the first reason.
async function standing($: EngineInterface): Promise<{ jobs: Standing[]; unread: number; handedUnread: { count: number; why: string } }> {
  const kept = await passesKept($, await $.store.keys())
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
  return { jobs, unread: kept.unread, handedUnread }
}

type Pull = { number: number; state: string; head: string; closes: number[]; additions: number; deletions: number; changedFiles: number; files: { path: string; deleted: boolean }[] }
const PULL_FIELDS = 'number,state,headRefName,closingIssuesReferences,additions,deletions,changedFiles,files'

// What gh says of the pull request a merge command names, within `ms` for every account it is
// asked as together, or why it could not be read. Throws when gh answers what does not read as one.
// The pull request is named by the command's own word for it, or, where the command names none,
// by the number `before` holds from the reading taken before the merge ran.
// gh runs in the checkout the merge ran in. Once that folder is gone it runs in the main working
// tree, which names the same repository, but only where the pull request is named: gh naming none
// answers for the branch of the folder it runs in, and the main working tree is on another branch,
// so that reading would be of another pull request and is not taken.
async function pullRead($: EngineInterface, root: string, main: string, gh: MergeCommand, ms: number, before?: Pull): Promise<{ pull: Pull } | { unread: string }> {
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
  const closes = (Array.isArray(x.closingIssuesReferences) ? x.closingIssuesReferences : []).flatMap((i: unknown) => (isFields(i) && isCount(i.number) && i.number > 0 ? [i.number] : []))
  const files = x.files.flatMap((f: unknown) => (isFields(f) && typeof f.path === 'string' && f.path ? [{ path: f.path, deleted: f.changeType === 'DELETED' }] : []))
  return { pull: { number: x.number, state: x.state, head: x.headRefName, closes, additions: x.additions, deletions: x.deletions, changedFiles: x.changedFiles, files } }
}

// The jobs a pull request is the work of: its branch's, and each issue's it closes or its branch
// names where this session read that branch.
async function jobsOf($: EngineInterface, mine: readonly Standing[], main: string, pull: Pull): Promise<Standing[]> {
  const read = await subjectsRead($)
  const named = 'unread' in read ? [] : read.subjects.filter(s => s.main === main && s.branch === pull.head).flatMap(s => s.issues)
  const subjects = new Set([`${main}@${pull.head}`, ...[...pull.closes, ...named].map(n => issueSubject(main, n))])
  // A branch's own pass first, so a job with a pass on its branch and on an issue is named by its branch.
  return mine.filter(j => subjects.has(j.subject)).sort((a, b) => Number(a.subject.startsWith('issue:')) - Number(b.subject.startsWith('issue:')))
}

/** One reason a merge is held: what the session is told, and what Dan reads on the card. */
type Hold = { offer: string; pr: number; shown: string; why: string; said: string; card: string; safe: string }

const ASK = 'Ask him now with AskUserQuestion and exactly this input:'
const SAFE_ASK = 'The session asks you the question, then sends the same merge again.'

// Whether the picked version lists a deleted file: its path, whole and to the character, is one
// of the paths listed. A file of the same name elsewhere is another file, and no list is no file.
const listedUnder = (file: string, listed: Listed): boolean => listed.paths !== undefined && listed.paths.includes(file)
const sameFiles = (a: readonly string[], b: readonly string[]) => a.length === b.length && [...a].sort().join('\n') === [...b].sort().join('\n')

// The files a pull request deletes that the picked version did not list, and Dan did not allow.
async function removalJudged($: EngineInterface, callId: unknown, job: Standing, at: { branch: string | null; shown: string }, main: string, pull: Pull, r: Result, listed: Listed): Promise<Hold[]> {
  const unlisted = pull.files
    .filter(f => f.deleted && !listedUnder(f.path, listed) && !(r.allowed ?? []).includes(f.path))
    .map(f => f.path)
    .slice(0, FILES_KEPT)
  const was = r.removal
  const same = was !== undefined && was.pr === pull.number && sameFiles(was.files, unlisted)
  if (was !== undefined && !same) {
    // What it asked about is no longer what the pull request deletes.
    if (was.answer === undefined) await withdrawn($, was.question)
    await changedResult($, r.offer, x => {
      if (x.removal?.question !== was.question) return undefined
      const { removal: _gone, ...rest } = x
      return rest
    })
  }
  if (!unlisted.length) return []
  const hold = (why: string, said: string, card: string, safe: string): Hold => ({ offer: job.offer, pr: pull.number, shown: at.shown, why, said, card, safe })
  const count = many(unlisted.length, 'file')
  const words = fileWords(unlisted.length)
  if (was !== undefined && same && was.answer?.chose === 'keep-files')
    return [
      hold(
        'removal-kept',
        `Dan chose Keep the ${words.noun}, and the pull request still deletes ${filesSaid(unlisted)}. Restore ${words.them} on the branch.`,
        `it still deletes ${count} you chose to keep, for ${at.shown}.`,
        `The session restores the ${words.noun} on the branch, then sends the same merge again.`,
      ),
    ]
  let q = was !== undefined && same ? await questionAt($, was.question) : undefined
  if (q === undefined || q.answer !== undefined) {
    const made = await owe($, { id: idOf(callId), subject: job.subject, main, branch: at.branch, lasting: job.lasting, shown: at.shown, offer: job.offer, worded: removalQuestion(at.shown, pull.number, unlisted, listed) })
    q = made
    await changedResult($, r.offer, x => ({ ...x, removal: { question: made.id, pr: pull.number, files: unlisted } }))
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
  return [hold('removal-unanswered', `${said} ${ASK}\n${callFor(q)}\n`, card, SAFE_ASK)]
}

// One job under a bigger pick, judged for the merge of its pull request: every reason to hold it.
async function jobJudged($: EngineInterface, callId: unknown, job: Standing, main: string, pull: Pull): Promise<Hold[]> {
  const at = placedIn(job.subject, main) ?? { branch: null, shown: clip(job.subject) }
  const hold = (why: string, said: string, card: string, safe: string): Hold => ({ offer: job.offer, pr: pull.number, shown: at.shown, why, said, card, safe })
  // The result holds its own copy of the promise, so only the files the offer lists as deleted are lost with it.
  let stored: Awaited<ReturnType<typeof twoVersions>>
  let offerUnread: unknown
  try {
    stored = await twoVersions($, job.offer)
    if (stored === undefined) offerUnread = new Error('the offer is no longer stored as one of two versions')
  } catch (err) {
    offerUnread = err
  }
  const held = await resultAt($, job.offer)
  if (held.result === undefined || held.result.label === UNRECORDED) {
    const promise = stored !== undefined ? ` (${quoted(stored.offer.bigger.promises.text)})` : ''
    return [
      hold(
        'no-result',
        `No result is recorded for it. Record what was measured beside what was promised${promise} with ${RESULT_TOOL}, or, where it can only be measured after it ships, with the label after-ship and its date.`,
        `no result is recorded for ${at.shown}, built under your pick of the bigger version.`,
        'The session records the result, then sends the same merge again.',
      ),
    ]
  }
  let r = await synced($, held.result)
  const holds: Hold[] = []
  if (r.verdict === 'short' || r.verdict === 'unjudged') {
    const short = r.verdict === 'short'
    if (r.answer === undefined) {
      let q = r.question === undefined ? undefined : await questionAt($, r.question)
      if (q === undefined) {
        // The result waits on an answer and its question is gone, so it is asked again.
        const made = await owe($, { id: idOf(callId), subject: job.subject, main, branch: at.branch, lasting: job.lasting, shown: at.shown, offer: job.offer, worded: resultQuestion(r, stored?.offer.asked.what) })
        q = made
        r = (await changedResult($, r.offer, x => ({ ...x, question: made.id }))) ?? r
      }
      holds.push(
        short
          ? hold('short-unanswered', `Its result came in short of what was promised and Dan has not answered. ${ASK}\n${callFor(q)}\n`, `the result for ${at.shown} came in short of what was promised and you have not answered.`, SAFE_ASK)
          : hold('unjudged-unanswered', `The guard could not judge its result against what was promised, and Dan has not answered. ${ASK}\n${callFor(q)}\n`, `the guard could not judge the result for ${at.shown} against what was promised, and you have not answered.`, SAFE_ASK),
      )
    } else if (r.answer.chose === 'keep-going' && !r.shipped) {
      holds.push(
        hold(
          'keep-going',
          `Dan chose Keep going on its ${short ? 'short ' : ''}result, so it is held until a new result is recorded with ${RESULT_TOOL}.`,
          `you chose Keep going on the ${short ? 'short ' : ''}result for ${at.shown}, and no new result is recorded.`,
          'The session records a new result, then sends the same merge again.',
        ),
      )
    }
  }
  if (stored === undefined) {
    // With no list to read, a deleted file cannot be said to be missing from it.
    if (pull.files.some(f => f.deleted)) await fault($, `read the files offer ${job.offer} lists among those it deletes`, `the files pull request ${pull.number} deletes were not checked against it`, offerUnread)
    return holds
  }
  holds.push(...(await removalJudged($, callId, job, at, main, pull, r, listedBy(stored))))
  return holds
}

/** A merge whose pull request is sized once it has returned: the jobs it may be the work of, and the pull request where it was already read. */
type After = { root: string; main: string; gh: MergeCommand; pr: string; jobs: Standing[]; pull?: Pull }

async function unreadMerge($: EngineInterface, why: string, code: string, pr: string): Promise<void> {
  await event($, 'merge-hold-unread', { why: code, pr })
  await fault($, 'read which pull request a merge command is for', 'the merge was not held', new Error(why))
}

// One merge a command runs, in the folder it runs in: the reasons to hold it. The guard's own
// records are read first, and GitHub is asked only where they hold a job under a bigger pick in
// that folder's repository.
async function mergeHeld($: EngineInterface, callId: unknown, gh: MergeCommand, folder: string | null, jobs: readonly Standing[], after: After[]): Promise<Hold[]> {
  const pr = gh.positionals[0] ?? 'of this branch'
  const bigger = (list: readonly Standing[]) => list.filter(j => j.picked === 'bigger')
  if (folder === null) {
    if (bigger(jobs).length) await unreadMerge($, 'the folder it runs in cannot be followed', 'unfollowed-folder', pr)
    return []
  }
  const at = await subjectAt($, folder)
  if (at === null) return []
  const main = at.main
  const mine = jobs.filter(j => placedIn(j.subject, main) !== undefined)
  if (!mine.length) return []
  if (gh.unreadable || gh.named === null) {
    if (bigger(mine).length) await unreadMerge($, 'its words cannot be read', 'unreadable-command', pr)
    return []
  }
  if (gh.named !== undefined && gh.named.toLowerCase() !== (await originOf($, at.root))) return []
  if (!bigger(mine).length) {
    after.push({ root: at.root, main, gh, pr, jobs: mine })
    return []
  }
  const read = await pullRead($, at.root, main, gh, LOOKUP_MS)
  if ('unread' in read) {
    await event($, 'merge-hold-unread', { why: 'gh-failed', pr, error: read.unread })
    await fault($, `read pull request ${pr} before its merge`, 'the merge was not held for a result or a deleted file', new Error(read.unread))
    return []
  }
  const pull = read.pull
  if (pull.state !== 'OPEN' && pull.state !== 'MERGED') return []
  const matched = await jobsOf($, mine, main, pull)
  if (!matched.length) return []
  after.push({ root: at.root, main, gh, pr, jobs: matched, pull })
  const judged = bigger(matched).filter((j, i, all) => all.findIndex(x => x.offer === j.offer) === i)
  if (pull.state !== 'OPEN' || !judged.length) return []
  if (pull.files.length < pull.changedFiles)
    await fault(
      $,
      `read every file of pull request ${pull.number} before its merge`,
      'a deletion among the rest was not checked against the files the picked version lists as deleted',
      new Error(`gh listed ${pull.files.length} of its ${pull.changedFiles} files`),
    )
  const holds: Hold[] = []
  for (const job of judged) holds.push(...(await jobJudged($, callId, job, main, pull)))
  const offers = judged.map(j => j.offer)
  if (holds.length) await event($, 'merge-held', { pr: pull.number, offers: [...new Set(holds.map(h => h.offer))], why: holds.map(h => h.why) })
  else await event($, 'merge-passed', { pr: pull.number, offers })
  return holds
}

const CARD_GUARD = 'Bigger is better guard'

// What the session is told for a held merge: each job once, with every reason it is held for.
const heldSaid = (holds: readonly Hold[]): string => {
  const blocks: string[] = []
  for (const h of holds) {
    if (holds.findIndex(x => x.offer === h.offer && x.pr === h.pr) !== holds.indexOf(h)) continue
    const reasons = holds.filter(x => x.offer === h.offer && x.pr === h.pr).map(x => x.said)
    blocks.push(`${GUARD_SAID} is holding this merge of pull request #${h.pr} (${h.shown}), a job built under Dan's pick of the bigger version (offer ${h.offer}). ${reasons.join(' ')}`)
  }
  return `${blocks.join(' ')} Then send the same merge again.`.replace(/\n /g, '\n')
}

/**
 * A command judged before it runs: the refusal that holds it, or the merges to size once it has
 * returned. Never throws: where the guard cannot judge, the merge is not held and Dan is told.
 */
async function mergeJudged($: EngineInterface, callId: unknown, command: string): Promise<{ deny?: string; after: After[] }> {
  const after: After[] = []
  const judged = await step($, 'judge a merge before it ran', 'the merge was not held', async (): Promise<{ deny?: string; after: After[] }> => {
    const { jobs, unread, handedUnread } = await standing($)
    if (!jobs.length && !unread && !handedUnread.count) return { after }
    const cwd = await $.session.cwd()
    const home = (await $.env.get('HOME')) ?? ''
    const holds: Hold[] = []
    let merges = 0
    for (const c of await $.modkit.pipeline({ command, cwd, home })) {
      const gh = await mergeOf($, c)
      if (gh === undefined) continue
      merges += 1
      if (jobs.length) holds.push(...(await mergeHeld($, callId, gh, c.folder === undefined ? cwd : c.folder, jobs, after)))
    }
    if (merges && unread) await fault($, `read ${unread} of the passes it keeps before a merge`, 'a merge for a job built under one of them was not held', new Error('a stored pass no longer reads as one'))
    if (merges && handedUnread.count)
      await fault(
        $,
        `read what ${many(handedUnread.count, 'agent branch', 'agent branches')} ${handedUnread.count === 1 ? 'is' : 'are'} built under before a merge`,
        `a released job built on ${handedUnread.count === 1 ? 'it' : 'one of them'} is not sized at its merge, and this is said at each merge command until ${handedUnread.count === 1 ? 'the record reads' : 'the records read'}`,
        new Error(handedUnread.why),
      )
    const first = holds[0]
    if (first === undefined) return { after }
    if (typeof callId === 'string') {
      await step($, 'draw the card for a merge it held', 'the merge is held and shows as a plain refusal', () =>
        $.modkit.blocked({
          toolUseId: callId,
          guard: CARD_GUARD,
          reason: `This merge of pull request #${first.pr} is held: ${first.card}`,
          safeWay: first.safe,
          ...(holds.length > 1 ? { note: `${many(holds.length - 1, 'more reason')} in what the session was told.` } : {}),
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
const keptIn = (kept: unknown): BiggerIsBetterResults => ({ sized: isFields(kept) && Array.isArray(kept.sized) ? kept.sized.filter((s): s is string => typeof s === 'string') : [] })

// One job's pull request beside the size its picked version stated, once a session for the pair.
async function sizedJob($: EngineInterface, job: Standing, pull: Pull): Promise<void> {
  const key = `${job.offer}#${pull.number}`
  const kept = keptIn((await $.state.get(resultsRef)).value)
  if (kept.sized.includes(key)) return
  const stored = await storedOffer($, job.offer)
  if (stored === undefined) throw new Error(`offer ${job.offer} is no longer stored`)
  const version = job.picked === 'bigger' && 'bigger' in stored.offer ? stored.offer.bigger : stored.offer.asked
  const stated = { files: version.size.files, lines: version.size.lines }
  const counted = { files: pull.changedFiles, lines: pull.additions + pull.deletions }
  await $.state.set(resultsRef, { sized: [...kept.sized, key].slice(-SIZED_MAX) })
  await event($, 'merge-size', { offer: job.offer, picked: job.picked, pr: pull.number, stated, counted, subject: job.subject })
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

// Never throws: a size that cannot be read is the guard's own failure, said and not logged. The pull
// request is read again once the command has returned, and sized only where GitHub says it merged: a
// reading taken before the merge ran, or a merge command that failed or only queued it, is no merge.
// The jobs of a merge read before it ran were matched to that pull request, so a second reading
// that answers for another one is no size of theirs.
async function sized($: EngineInterface, after: readonly After[]): Promise<void> {
  for (const a of after) {
    await step($, `log the size of pull request ${a.pr} after its merge`, 'whether that job grew past the version picked is not logged', async () => {
      const read = await pullRead($, a.root, a.main, a.gh, AFTER_MS, a.pull)
      if ('unread' in read) {
        await fault($, `read the size of pull request ${a.pr} after its merge`, 'whether that job grew past the version picked is not logged', new Error(read.unread))
        return
      }
      const pull = read.pull
      if (a.pull !== undefined && pull.number !== a.pull.number) {
        await fault(
          $,
          `read the size of pull request ${a.pr} after its merge`,
          'whether that job grew past the version picked is not logged',
          new Error(`GitHub answered for pull request ${pull.number}, and the one read before the merge was ${a.pull.number}`),
        )
        return
      }
      if (pull.state !== 'MERGED') {
        await event($, 'merge-unsized', { pr: pull.number, state: pull.state })
        return
      }
      const jobs = a.pull === undefined ? await jobsOf($, a.jobs, a.main, pull) : a.jobs
      const offers = new Set<string>()
      for (const job of jobs) {
        if (offers.has(job.offer)) continue
        offers.add(job.offer)
        await sizedJob($, job, pull)
      }
    })
  }
}

// Merges are sized one after another, in the order they returned: what is kept in $.state is read,
// changed and written back across awaits with no version check.
let sizing: Promise<void> = Promise.resolve()

// ---- A session start ----

const settled = (r: Result): boolean => (r.verdict === 'met' || ((r.verdict === 'short' || r.verdict === 'unjudged') && r.answer !== undefined)) && (r.removal === undefined || r.removal.answer !== undefined)
const lastAt = (r: Result): number => Math.max(Date.parse(r.at), Date.parse(r.answer?.at ?? r.at), Date.parse(r.removal?.answer?.at ?? r.at))

// The record that a bigger pick merged with no result, written where the store holds none for its
// offer. It answers the record, or undefined where none was written.
async function unrecorded($: EngineInterface, p: Pass, main: string, pr: number | undefined, by: 'pass-ended' | 'github'): Promise<Result | undefined> {
  const offer = p.offer ?? ''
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

// The pull request of `branch` merged since `sinceMs`, as GitHub lists it, or undefined. Never throws.
async function mergedSince($: EngineInterface, main: string, branch: string, sinceMs: number, shown: string): Promise<number | undefined> {
  // The failure reaches the step as it was thrown, so a gone folder is still said as one.
  const s = await step($, `ask GitHub whether the bigger pick for ${shown} merged with no result`, 'it is not listed at this start', () => mergedAsked($, main, branch, sinceMs))
  return 'said' in s ? undefined : s.value
}

async function mergedAsked($: EngineInterface, main: string, branch: string, sinceMs: number): Promise<number | undefined> {
  const r = await askAnyAccount((argv, env) => ran($, argv, { cwd: main, timeoutMs: AFTER_MS, ...(env ? { env } : {}) }), ['pr', 'list', '--head', branch, '--state', 'merged', '--json', 'number,mergedAt', '--limit', '20'])
  if ('failures' in r) throw new Error(clip(firstLine(r.failures[0]?.stderr ?? '') || 'gh gave no reason'))
  const listed: unknown = JSON.parse(r.stdout)
  if (!Array.isArray(listed)) throw new Error("gh's answer does not read as a list of pull requests")
  return listed
    .flatMap((p: unknown) => (isFields(p) && isCount(p.number) && isTime(p.mergedAt) && Date.parse(p.mergedAt) >= sinceMs ? [{ number: p.number, at: Date.parse(p.mergedAt) }] : []))
    .sort((a, b) => a.at - b.at)[0]?.number
}

/**
 * The results' part of a session start, for the start's one list (owed.ts `listed`): what Dan chose
 * on a result's questions is kept on the result; a settled result is removed once it is KEEP_DAYS
 * old and no pass names its offer; a bigger pick whose pull request merged with no result is
 * written down, from an ended pass or, for a branch still passing, from what GitHub lists; and the
 * results due after shipping and the picks merged with no result in this repository are handed
 * back as lines for Dan. Never throws.
 */
export async function resultsWaiting($: EngineInterface, cwd: string): Promise<Waiting> {
  const none: Waiting = { lines: [], counts: {} }
  const s = await step($, 'read the results waiting at this start', 'they are not listed here', async (): Promise<Waiting> => {
    const keys = await $.store.keys()
    if (!keys.some(k => k.startsWith(PREFIX) || k.startsWith(PASS_PREFIX))) return none
    const now = await $.clock.now()
    const all = await allResults($, keys)
    if (all.unread.length) await fault($, `read ${all.unread.length} of the results it keeps`, 'what could not be read is not listed', new Error(all.why))
    const kept = await passesKept($, keys)
    const named = new Set(kept.passes.flatMap(p => (p.offer !== undefined ? [p.offer] : [])))
    const results: Result[] = []
    for (const held of all.results) {
      const read = await step($, `read what Dan chose on the result of offer ${held.offer}`, 'that result is listed as it was', () => synced($, held))
      const r = 'said' in read ? held : read.value
      // A pass that cannot be read may name the offer, so nothing is removed while one cannot.
      if (kept.unread === 0 && settled(r) && now - lastAt(r) > KEEP_DAYS * DAY_MS && !named.has(r.offer)) {
        const at = await resultAt($, r.offer)
        if (at.result !== undefined && (await storeRemove($, keyOf(r.offer), at.version))) {
          await event($, 'result-removed', { offer: r.offer, verdict: r.verdict, keepDays: KEEP_DAYS })
          continue
        }
      }
      results.push(r)
    }
    const here = (await subjectAt($, cwd))?.main ?? null
    if (here === null) return none
    const have = new Set([...results.map(r => r.offer), ...all.unread])
    const bigger = kept.passes.filter(p => p.kind === 'claimed' && p.picked === 'bigger' && p.offer !== undefined && placedIn(p.subject, here) !== undefined)
    for (const p of bigger) {
      if (p.ended === undefined || have.has(p.offer ?? '')) continue
      const r = await unrecorded($, p, here, p.ended.pr, 'pass-ended')
      have.add(p.offer ?? '')
      if (r !== undefined) results.push(r)
    }
    // The branches worked on last are asked about first: one long idle is the least likely to have merged since.
    const sought = bigger
      .filter(p => live(p) && !have.has(p.offer ?? '') && placedIn(p.subject, here)?.branch !== null)
      .sort((a, b) => Date.parse(b.used) - Date.parse(a.used))
      .slice(0, SEEK_AT_ONCE)
    for (const p of sought) {
      const at = placedIn(p.subject, here)
      if (at === undefined || at.branch === null || have.has(p.offer ?? '')) continue
      const pr = await mergedSince($, here, at.branch, Date.parse(p.at), at.shown)
      if (pr === undefined) continue
      const r = await unrecorded($, p, here, pr, 'github')
      have.add(p.offer ?? '')
      if (r !== undefined) results.push(r)
    }
    const mine = results.filter(r => r.main === here)
    const due = mine.filter(r => r.label === 'after-ship' && r.date !== undefined && now >= dueFrom(r.date))
    const missing = mine.filter(r => r.label === UNRECORDED)
    const repo = base(here)
    const tell = 'Tell the session to measure each and record it with the result tool.'
    const lines: string[] = []
    if (due.length) lines.push(`${GUARD_SAID} has ${many(due.length, 'result')} due after shipping in ${repo}: ${some(due.map(r => `${r.shown} (offer ${r.offer}, due after ${r.date ?? ''}, promised ${quoted(r.promised.text, QUOTED_TIGHT)})`))}. ${tell}`)
    if (missing.length)
      lines.push(
        `${GUARD_SAID} found ${many(missing.length, 'bigger pick')} in ${repo} whose pull request merged with no result recorded: ${some(
          missing.map(r => `${r.shown} (offer ${r.offer}, ${r.pr !== undefined ? `pull request #${r.pr}, ` : ''}promised ${quoted(r.promised.text, QUOTED_TIGHT)})`),
        )}. ${tell}`,
      )
    return { lines, counts: { resultsDue: due.length, resultsUnrecorded: missing.length } }
  })
  return 'said' in s ? none : s.value
}

// ---- The hooks ----

const agentOf = (x: Record<string, unknown>): string | null => (typeof x.agentId === 'string' ? x.agentId : null)
// The command of a call that may merge a pull request: one with the word in it. Any other is not this hook's to judge.
const mergeIn = (e: unknown): string | undefined => {
  const command = toolArgs(e as Record<string, unknown>).command
  return typeof command === 'string' && /merge/i.test(command) ? command : undefined
}

/** The results feature: the result tool, and the hook that holds a merge for a job under a bigger pick and sizes its pull request once it has merged. */
export const results = (on: On, tool: OffersTool) => {
  tool({ name: 'result', description: RESULT_DESCRIPTION, inputSchema: RESULT_SCHEMA })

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
    const judged = await mergeJudged($, (e as unknown as Record<string, unknown>).tool_use_id, command)
    if (judged.deny !== undefined) return { deny: judged.deny }
    const r = await next(e)
    if (r.deny === undefined && judged.after.length)
      $.clock.after(0, () => {
        sizing = behind(sizing, () => sized($, judged.after))
      })
    return r
  }).catch(($, e, next) => cutCall(GUARD, e, next, { mine: () => mergeIn(e) !== undefined }))
}
