import type { EngineInterface, On, ToolCallResult } from 'claude-code'
import type { BiggerIsBetterOwed } from '../types/index.d.ts'
import { ASKED_NAME, BIGGER_NAME, GUARD, GUARD_SAID, MOD, loadFirst, type OffersTool } from './feature.ts'
import { cutPasses } from './mod-kit/cutpass.ts'
import { CUT_MARK, TYPED_MAX, asked, askedPicker, dialogText, labelShown, recordText, rowsFact, sessionCuts, type Asked, type Parts, type Typed } from './asked.ts'
import { BATCH_MAX, LISTED_ROWS, batchChoices, batchOf, namedRows, readBatch, stand, type Batch, type BatchRow } from './batch.ts'
import { branchMerged } from './merged.ts'
import { TICK_ROWS, sameQuestion, ticksIn } from './mod-kit/morningpicker.ts'
import { BIGGER_IS_BETTER_OWED_SOURCE, biggerOwed } from './mod-kit/biggerisbetter.ts'
import { handedReleased, handedUrgent, type Handed } from './handed.ts'
import { askAnyAccount } from './mod-kit/ghaccounts.ts'
import { cutCall, cutOwn, cutRefusal, cutWhy, type Caught } from './mod-kit/hold.ts'
import { comparedFact, labeledFact } from './mod-kit/questionlayout.ts'
import { askFault, shownFault } from './mod-kit/shown.ts'
import { errorText, missingOf } from './mod-kit/skew.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
import { LEFT_OPEN, dialogClosed, dialogOpened, elsewhereSaid, ownProcess, standing as stillOpen, type Dialog, type Process } from './asking.ts'
import { OFFER_ID, isFields, readAsking, type Asking, type Fields, type StoredPick } from './offer-format-4.ts'
import { OFFER_TOOL, OfferUnread, answeredSaid, holdsAnswer, pickedAt, refusedOf, removesNothing, samePicker, storedOffer, versionBuilt, versionsSaid, type Picker, type Stored } from './offer.ts'
import { statusFiles, statusRun } from './unseen.ts'
import { among, isCount, isTime, isWords as words } from './kept-values.ts'
import {
  CLAIM_TOOL,
  GIT_MS,
  PASS_FORMAT,
  PATH_THERE,
  SUBAGENT,
  URGENT_REASON,
  ago,
  bare,
  base,
  clip,
  iso,
  notOnDisk,
  passFor,
  passKept,
  passOf,
  pathFault,
  refusal,
  refused,
  replacedBy,
  replacedSaid,
  storeRead,
  storeRemove,
  storeWrite,
  strangers,
  subjectAt,
  unkept,
  type Answer,
  type Pass,
  type Subject,
} from './passes.ts'
import { DECISIONS, event, headlessOf, logged, offeredLines, readRecords } from './records.ts'
import { fault, ran, step } from './step.ts'
import { reads } from './settled.ts'
import { TRIES } from './versions.ts'
import type { StandingAnswer } from './mod-kit/standing.ts'
import { SENT_TO, byStanding, costKindsKept, machineTimeOf, standingFor, standingSince, standingTakes, whoChose, type ByStanding, type CostKinds, type SentTo, type VersionName } from './standing-answers.ts'

const BROKEN_MAX = 160
const BROKEN_MIN_WORDS = 4
const LISTED_MAX = 5
// How often GitHub is asked about one urgent patch it has not shown merged, and about how many at once.
const SEEK_EVERY_MS = 10 * 60 * 1000
const SEEK_AT_ONCE = 3
const GH_MS = 15_000
const HELD_MAX = 50

// ---- A question the guard owes Dan ----

const OWED_KINDS = ['urgent', 'released'] as const
/** Why nobody could answer the offer of a released job. */
const ABSENT = ['away', 'asleep', 'headless'] as const
type Absent = (typeof ABSENT)[number]
/** What made a question due: a merge, is it live's verdict, or the release itself. */
const DUE_BY = ['merged', 'live', 'released'] as const
type DueBy = (typeof DUE_BY)[number]
const CHOICES = ['patch', 'deeper', 'keep', 'bigger', 'look-again'] as const
type Choice = (typeof CHOICES)[number]
/** Why GitHub cannot be asked about a checkout's pull requests: git lists no remote for it, or gh finds no GitHub host among its remotes. */
const REMOTELESS = ['no-remote', 'no-github-remote'] as const
type Remoteless = (typeof REMOTELESS)[number]

/** The format a question of the urgent and release tools is stored under now. A stored one names the format that wrote it (`v`) and is read by that format's reader and no other. */
export const OWED_FORMAT = 1
/** The format of a question another feature of the guard worded. */
export const WORDED_FORMAT = 2
/** The format of an urgent question once Dan was told its checkout has no GitHub remote. */
export const REMOTELESS_FORMAT = 3
/**
 * The format of a question built from parts by hooks/asked.ts, of any kind: its `parts`, what a
 * list calls it (`called`), and an answer that names the wording it was given at and the answer
 * that was recommended.
 */
export const ASKED_FORMAT = 4
/**
 * The format of an urgent question once a dispatch under it named an issue: format 1's urgent
 * question, with or without format 3's `remoteless`, and `dispatched`, the issue that first
 * dispatch named. A later dispatch under the question for another issue is refused.
 */
export const DISPATCHED_FORMAT = 5
/**
 * The format of an urgent question built from parts that a dispatch tied to an issue: format 4's
 * urgent question and format 5's `dispatched`, so neither its words nor its tie is dropped.
 */
export const TIED_ASKED_FORMAT = 6
/**
 * The format a question lies under while a session has its dialog open on it: the question as the
 * format it rests in holds it, that format's number (`under`), and the record of the open dialog
 * (`asking`). It is read by the reader of the format `under` names, with the record beside it,
 * and is written back under that format once the dialog is over, so no question rests under this
 * one. A question read from it carries the format it rests in as its `v`.
 */
export const ASKING_FORMAT = 7

/**
 * A question in words and answers, as an older version of the guard kept one another feature
 * owed: what a list calls it (`about`), the lines Dan reads, the dialog's header, and each answer
 * with the choice it records (`chose`) and what the session is told once he chose it (`tells`,
 * which completes "Dan chose <label>: "). Nothing writes one now; one still waiting is read, and
 * asked as it is stored where it cannot be built from parts.
 */
export type Worded = { about: string; lines: string[]; header: string; options: { chose: string; label: string; description: string; tells: string }[] }

/**
 * A question as the store holds it. An urgent one says what was `broken`. A released one names the
 * `offer` it was released from and carries that offer's own words, so it can be asked after the
 * stored offer is gone. `due` is there once it may be asked, `noted` once the morning report holds
 * it, and `answer` once Dan chose. One another feature worded carries its `worded`, and may name
 * the `offer` it is about. `remoteless` is there, under its own format, while the guard
 * holds that the patch's checkout has no GitHub remote and has said so to Dan. One built from parts
 * carries its `parts` and what a list calls it (`called`), and its answer names the wording number
 * Dan answered at and the answer the session recommended. An urgent one a dispatch named an issue
 * for carries it in `dispatched`, under its own format, or under the one that holds parts too.
 * `asking` is there while a session has its dialog open on the question, which then lies in the
 * store under ASKING_FORMAT; `v` is the format it rests in either way.
 */
export type Owed = {
  v: 1 | 2 | 3 | 4 | 5 | 6
  id: string
  kind: (typeof OWED_KINDS)[number] | 'worded'
  subject: string
  main: string
  branch: string | null
  lasting: boolean
  shown: string
  at: string
  session: string
  headless: boolean | null
  broken?: string
  offer?: string
  absent?: Absent
  asked?: string
  bigger?: string
  promises?: string
  basis?: string
  worded?: Worded
  parts?: Asked
  called?: string
  due?: { at: string; by: DueBy | 'asked'; pr?: number }
  noted?: string
  answer?: { at: string; session: string; chose: string; wording?: number; recommended?: string } & Partial<ByStanding>
  remoteless?: { at: string; why: Remoteless }
  dispatched?: { issue: number; subject: string; at: string }
  asking?: Asking
  askedInBatch?: AskedInBatch
}
type AskedInBatch = { at: string; session: string; batch: string; typed?: true }

// The answers a question offers: its own where another feature worded it, an urgent one its two, a released one by whether its offer had a bigger version.
const choicesOf = (o: Owed): readonly string[] =>
  o.parts !== undefined
    ? o.parts.answers.map(p => p.chose)
    : o.worded !== undefined ? o.worded.options.map(p => p.chose) : o.kind === 'urgent' ? ['patch', 'deeper'] : o.bigger !== undefined ? ['keep', 'bigger'] : ['keep', 'look-again']

type OwedReader = (id: string, kept: Fields) => { owed: Owed } | { unread: string }

const readOwed1: OwedReader = (id, x) => {
  if (x.id !== id) return { unread: 'it is kept under another id than its own' }
  if (!among(OWED_KINDS, x.kind)) return { unread: 'its kind is none a question has' }
  if (!words(x.subject) || typeof x.main !== 'string' || !x.main.startsWith('/') || (x.branch !== null && typeof x.branch !== 'string') || typeof x.lasting !== 'boolean' || !words(x.shown))
    return { unread: 'it does not say what it is about' }
  if (!isTime(x.at)) return { unread: 'it does not say when it was written' }
  if (!words(x.session) || (x.headless !== null && typeof x.headless !== 'boolean')) return { unread: 'it does not say what session wrote it' }
  const owed: Owed = { v: 1, id, kind: x.kind, subject: x.subject, main: x.main, branch: x.branch, lasting: x.lasting, shown: x.shown, at: x.at, session: x.session, headless: x.headless }
  if (x.kind === 'urgent') {
    if (!words(x.broken)) return { unread: 'it is an urgent patch and does not say what was broken' }
    owed.broken = x.broken
  } else {
    if (typeof x.offer !== 'string' || !OFFER_ID.test(x.offer) || !among(ABSENT, x.absent) || !words(x.asked)) return { unread: 'it is a release and does not say what was released, or why nobody could answer' }
    const two = words(x.bigger) && words(x.promises)
    if (two === words(x.basis)) return { unread: 'it is a release and does not say what bigger version waits' }
    owed.offer = x.offer
    owed.absent = x.absent
    owed.asked = x.asked
    if (words(x.bigger) && words(x.promises)) {
      owed.bigger = x.bigger
      owed.promises = x.promises
    } else if (words(x.basis)) owed.basis = x.basis
  }
  if (x.due !== undefined) {
    const d = isFields(x.due) ? x.due : {}
    if (!isTime(d.at) || !among(DUE_BY, d.by) || (d.pr !== undefined && !isCount(d.pr)) || (d.by === 'released') !== (x.kind === 'released')) return { unread: 'it is marked due and its record of that does not read' }
    owed.due = { at: d.at, by: d.by, ...(d.pr !== undefined ? { pr: d.pr } : {}) }
  }
  if (x.noted !== undefined) {
    if (!isTime(x.noted)) return { unread: 'it is marked noted for the morning report and does not say when' }
    owed.noted = x.noted
  }
  if (x.answer !== undefined) {
    const a = isFields(x.answer) ? x.answer : {}
    if (!isTime(a.at) || !words(a.session)) return { unread: 'it holds an answer and its record of that does not read' }
    if (!among(choicesOf(owed), a.chose)) return { unread: 'it holds an answer its question does not offer' }
    owed.answer = { at: a.at, session: a.session, chose: a.chose }
  }
  return { owed }
}

const CHOSE = /^[a-z][a-z-]{0,30}$/
const OPTIONS_MIN = 2
const OPTIONS_MAX = 4
const LINES_MAX = 12

const readOwed2: OwedReader = (id, x) => {
  if (x.id !== id) return { unread: 'it is kept under another id than its own' }
  if (x.kind !== 'worded') return { unread: 'it is not a question another feature of the guard worded, the one kind this format holds' }
  if (!words(x.subject) || typeof x.main !== 'string' || !x.main.startsWith('/') || (x.branch !== null && typeof x.branch !== 'string') || typeof x.lasting !== 'boolean' || !words(x.shown))
    return { unread: 'it does not say what it is about' }
  if (!isTime(x.at)) return { unread: 'it does not say when it was written' }
  if (!words(x.session) || (x.headless !== null && typeof x.headless !== 'boolean')) return { unread: 'it does not say what session wrote it' }
  if (x.offer !== undefined && (typeof x.offer !== 'string' || !OFFER_ID.test(x.offer))) return { unread: 'it names an offer by no id an offer has' }
  const d = isFields(x.due) ? x.due : {}
  if (!isTime(d.at) || d.by !== 'asked') return { unread: 'it does not say when it came due' }
  const said = isFields(x.worded) ? x.worded : {}
  const lines: unknown[] = Array.isArray(said.lines) ? said.lines : []
  if (!words(said.about) || !words(said.header) || lines.length < 1 || lines.length > LINES_MAX || !lines.every(words)) return { unread: 'it holds no words to ask' }
  const offered: unknown[] = Array.isArray(said.options) ? said.options : []
  if (offered.length < OPTIONS_MIN || offered.length > OPTIONS_MAX) return { unread: 'it offers fewer than two answers, or more than four' }
  const options: Worded['options'] = []
  for (const p of offered) {
    if (!isFields(p) || typeof p.chose !== 'string' || !CHOSE.test(p.chose) || !words(p.label) || !words(p.description) || !words(p.tells)) return { unread: 'one of its answers does not read as an answer' }
    const { chose, label } = p
    if (options.some(q => q.chose === chose || q.label === label)) return { unread: 'two of its answers read alike' }
    options.push({ chose, label, description: p.description, tells: p.tells })
  }
  const owed: Owed = {
    v: 2,
    id,
    kind: 'worded',
    subject: x.subject,
    main: x.main,
    branch: x.branch,
    lasting: x.lasting,
    shown: x.shown,
    at: x.at,
    session: x.session,
    headless: x.headless,
    ...(x.offer !== undefined ? { offer: x.offer } : {}),
    due: { at: d.at, by: 'asked' },
    worded: { about: said.about, lines: lines.filter(words), header: said.header, options },
  }
  if (x.noted !== undefined) {
    if (!isTime(x.noted)) return { unread: 'it is marked noted for the morning report and does not say when' }
    owed.noted = x.noted
  }
  if (x.answer !== undefined) {
    const a = isFields(x.answer) ? x.answer : {}
    if (!isTime(a.at) || !words(a.session)) return { unread: 'it holds an answer and its record of that does not read' }
    if (!among(choicesOf(owed), a.chose)) return { unread: 'it holds an answer its question does not offer' }
    owed.answer = { at: a.at, session: a.session, chose: a.chose }
  }
  return { owed }
}

// An urgent question as format 1 holds it, with when and why Dan was told GitHub cannot be asked about it.
const readOwed3: OwedReader = (id, x) => {
  const read = readOwed1(id, x)
  if ('unread' in read) return read
  if (read.owed.kind !== 'urgent') return { unread: 'it is not an urgent patch, the one kind this format holds' }
  const r = isFields(x.remoteless) ? x.remoteless : {}
  if (!isTime(r.at) || !among(REMOTELESS, r.why)) return { unread: 'it does not say when and why GitHub could not be asked about it' }
  return { owed: { ...read.owed, v: 3, remoteless: { at: r.at, why: r.why } } }
}

// A question built from parts, of any kind. An urgent or a released one keeps the fields its kind
// is read by, so one converted from an older format is still that kind; its words are its parts.
const readOwed4: OwedReader = (id, x) => {
  if (x.id !== id) return { unread: 'it is kept under another id than its own' }
  if (!among(OWED_KINDS, x.kind) && x.kind !== 'worded') return { unread: 'its kind is none a question has' }
  if (!words(x.subject) || typeof x.main !== 'string' || !x.main.startsWith('/') || (x.branch !== null && typeof x.branch !== 'string') || typeof x.lasting !== 'boolean' || !words(x.shown))
    return { unread: 'it does not say what it is about' }
  if (!isTime(x.at)) return { unread: 'it does not say when it was written' }
  if (!words(x.session) || (x.headless !== null && typeof x.headless !== 'boolean')) return { unread: 'it does not say what session wrote it' }
  if (!words(x.called)) return { unread: 'it does not say what a list calls it' }
  const made = asked(x.parts as Parameters<typeof asked>[0])
  if ('fault' in made) return { unread: `its parts do not read as a question (${made.unquoted})` }
  const parts = made.asked
  const owed: Owed = { v: 4, id, kind: x.kind, subject: x.subject, main: x.main, branch: x.branch, lasting: x.lasting, shown: x.shown, at: x.at, session: x.session, headless: x.headless, called: x.called, parts }
  if (x.offer !== undefined) {
    if (typeof x.offer !== 'string' || !OFFER_ID.test(x.offer)) return { unread: 'it names an offer by no id an offer has' }
    owed.offer = x.offer
  }
  if (x.kind === 'urgent') {
    if (!words(x.broken)) return { unread: 'it is an urgent patch and does not say what was broken' }
    owed.broken = x.broken
    if (x.remoteless !== undefined) {
      const r = isFields(x.remoteless) ? x.remoteless : {}
      if (!isTime(r.at) || !among(REMOTELESS, r.why)) return { unread: 'it does not say when and why GitHub could not be asked about it' }
      owed.remoteless = { at: r.at, why: r.why }
    }
  } else if (x.remoteless !== undefined) return { unread: 'it says GitHub could not be asked about it, which only an urgent patch says' }
  if (x.kind === 'released') {
    if (owed.offer === undefined || !among(ABSENT, x.absent) || !words(x.asked)) return { unread: 'it is a release and does not say what was released, or why nobody could answer' }
    const two = words(x.bigger) && words(x.promises)
    if (two === words(x.basis)) return { unread: 'it is a release and does not say what bigger version waits' }
    owed.absent = x.absent
    owed.asked = x.asked
    if (words(x.bigger) && words(x.promises)) {
      owed.bigger = x.bigger
      owed.promises = x.promises
    } else if (words(x.basis)) owed.basis = x.basis
  }
  if (x.due !== undefined) {
    const d = isFields(x.due) ? x.due : {}
    const by = x.kind === 'worded' ? d.by === 'asked' : x.kind === 'released' ? d.by === 'released' : d.by === 'merged' || d.by === 'live'
    if (!isTime(d.at) || !by || (d.pr !== undefined && !isCount(d.pr))) return { unread: 'it is marked due and its record of that does not read' }
    owed.due = { at: d.at, by: d.by as DueBy | 'asked', ...(d.pr !== undefined ? { pr: d.pr } : {}) }
  } else if (x.kind === 'worded') return { unread: 'it does not say when it came due' }
  if (x.noted !== undefined) {
    if (!isTime(x.noted)) return { unread: 'it is marked noted for the morning report and does not say when' }
    owed.noted = x.noted
  }
  if (x.answer !== undefined) {
    const a = isFields(x.answer) ? x.answer : {}
    if (!isTime(a.at) || !words(a.session) || !isCount(a.wording) || a.wording > parts.wording) return { unread: 'it holds an answer and its record of that does not read' }
    const offered = parts.answers.map(p => p.chose)
    const since = standingSince(a)
    if (!among(offered, a.chose) || (a.recommended !== undefined && !among(offered, a.recommended))) return { unread: 'it holds an answer its question does not offer' }
    owed.answer = { at: a.at, session: a.session, chose: a.chose, wording: a.wording, ...(a.recommended !== undefined ? { recommended: a.recommended } : {}), ...(since !== undefined ? { by: 'standing', on: since } : {}) }
  }
  if (x.askedInBatch !== undefined) {
    const b = isFields(x.askedInBatch) ? x.askedInBatch : {}
    if (!isTime(b.at) || !words(b.session) || !words(b.batch) || (b.typed !== undefined && b.typed !== true)) return { unread: 'it says Dan was asked it in a batch and its record of that does not read' }
    owed.askedInBatch = { at: b.at, session: b.session, batch: b.batch, ...(b.typed === true ? { typed: true } : {}) }
  }
  return { owed }
}

// An urgent question as format 1 holds it, with or without format 3's `remoteless`, and the issue
// the first dispatch under it named.
const readOwed5: OwedReader = (id, x) => {
  if (x.kind !== 'urgent') return { unread: 'it is not an urgent patch, the one kind this format holds' }
  const read = x.remoteless === undefined ? readOwed1(id, x) : readOwed3(id, x)
  if ('unread' in read) return read
  const d = isFields(x.dispatched) ? x.dispatched : {}
  if (!isCount(d.issue) || d.issue < 1 || !words(d.subject) || !isTime(d.at)) return { unread: 'it does not say which issue its patch was dispatched for' }
  return { owed: { ...read.owed, v: 5, dispatched: { issue: d.issue, subject: d.subject, at: d.at } } }
}

// An urgent question built from parts, as format 4 holds it, and the issue the first dispatch
// under it named.
const readOwed6: OwedReader = (id, x) => {
  if (x.kind !== 'urgent') return { unread: 'it is not an urgent patch, the one kind this format holds' }
  const read = readOwed4(id, x)
  if ('unread' in read) return read
  const d = isFields(x.dispatched) ? x.dispatched : {}
  if (!isCount(d.issue) || d.issue < 1 || !words(d.subject) || !isTime(d.at)) return { unread: 'it does not say which issue its patch was dispatched for' }
  return { owed: { ...read.owed, v: 6, dispatched: { issue: d.issue, subject: d.subject, at: d.at } } }
}

// One reader a format. A question is judged by the reader of the format it names, so a rule a later
// format adds cannot unread a question already written.
const OWED_READERS: ReadonlyMap<number, OwedReader> = new Map<number, OwedReader>([
  [1, readOwed1],
  [2, readOwed2],
  [3, readOwed3],
  [4, readOwed4],
  [5, readOwed5],
  [6, readOwed6],
  [ASKING_FORMAT, readOwed7],
])

// A question with a dialog open on it: the question as the format it names holds it, read by that
// format's reader under that format's rules, and the record of the dialog, read whole.
function readOwed7(id: string, x: Fields): { owed: Owed } | { unread: string } {
  const asking = readAsking(x.asking)
  if (asking === undefined) return { unread: 'it says a dialog on it is open and its record of that does not read' }
  const reader = typeof x.under === 'number' && x.under !== ASKING_FORMAT ? OWED_READERS.get(x.under) : undefined
  if (reader === undefined) return { unread: 'it does not name the format its question was written under' }
  const { under, asking: _record, ...rest } = x
  const read = reader(id, { ...rest, v: under })
  return 'unread' in read ? read : { owed: { ...read.owed, asking } }
}

// A question as it is written to the store: one with a dialog open on it lies under ASKING_FORMAT
// and names the format it rests in, and any other lies under its own.
const asStored = (o: Owed): Record<string, unknown> => {
  const { asking, ...rest } = o
  return asking === undefined ? rest : { ...rest, v: ASKING_FORMAT, under: o.v, asking }
}
// A question as it rests once the dialog on it is over.
const atRest = (o: Owed): Owed => {
  const { asking: _closed, ...rest } = o
  return rest
}

/**
 * A value the store holds under a question's id, read as a question again, all of it, or the
 * reason it is none. One naming a format with no reader here, or none, is judged by no reader.
 */
export const readOwed = (id: string, kept: unknown): { owed: Owed } | { unread: string } => {
  const x: Fields = isFields(kept) ? kept : {}
  const format: unknown = x.v
  const reader = typeof format === 'number' ? OWED_READERS.get(format) : undefined
  if (reader === undefined)
    return { unread: typeof format === 'number' && Number.isInteger(format) ? `it was written under format ${format}, and this version of the guard reads only format ${[...OWED_READERS.keys()].join(', ')}` : 'it names no format it was written under' }
  return reader(id, x)
}
reads('owed', (id, kept) => {
  const read = readOwed(id, kept)
  if ('unread' in read) return undefined
  const o = read.owed
  return { kind: o.kind, subject: o.subject, session: o.session, due: o.due !== undefined, ...(o.offer !== undefined ? { offer: o.offer } : {}), ...(o.answer !== undefined ? { answeredAt: Date.parse(o.answer.at) } : {}) }
})

// ---- What Dan reads ----

const msg = (err: unknown) => errorText(err, MOD)
const many = (n: number, one: string, more = `${one}s`) => `${n} ${n === 1 ? one : more}`

const REMOTELESS_WHY: Record<Remoteless, (repo: string) => string> = {
  'no-remote': repo => `git lists no remote for ${repo}`,
  'no-github-remote': repo => `gh finds no GitHub host among the remotes of ${repo}`,
}
const LABELS: Record<Choice, string> = { patch: 'Leave it at the patch', deeper: 'Build the deeper fix', keep: 'Keep what was built', bigger: 'Build the bigger one next', 'look-again': 'Look for a bigger version' }
const ABSENT_NOW: Record<Absent, string> = { away: 'while you are away', asleep: 'while you are asleep', headless: 'with nobody at the prompt' }
const ABSENT_THEN: Record<Absent, string> = { away: 'while you were away', asleep: 'while you were asleep', headless: 'with nobody at the prompt' }

// The label Dan reads for a choice a question offers. A question built from parts gives its
// recommended answer's label with its mark, which is how the dialog hands back a pick of it.
const labelOf = (o: Owed, chose: string): string =>
  (o.parts !== undefined ? labelShown(o.parts, chose) : o.worded?.options.find(p => p.chose === chose)?.label) ?? (among(CHOICES, chose) ? LABELS[chose] : chose)

// ---- The question a job's own record asks ----

export type Built = 'merged' | 'committed' | 'started' | 'nothing' | 'unknown' | 'merge-unknown'
/**
 * What a release's question takes from its stored offer: the job's subject, each fact of its two
 * versions the offer's own picker draws, whether the offer still waits on Dan's choice (`waits`),
 * and whether no version of it takes anything away or deletes a file (`removesNothing`).
 */
export type OfferSaid = { subject?: string; versions?: ReturnType<typeof versionsSaid>; waits?: boolean; removesNothing?: boolean }

// Whether an answer that names a version at the nothing built question can be recorded on the
// offer as his pick: the offer still waits, and no version of it removes anything. That question
// draws neither what a version takes away nor the files it deletes, so a version that removes
// something is picked only at the offer's own picker, which does. What the offer does not say
// counts against it.
const picksOn = (offer: OfferSaid | undefined): boolean => offer?.waits === true && offer.removesNothing === true

// What the record text of that question says an answer that names a version does: it is his pick
// where picksOn says so, and anywhere else the job is offered to him again.
const PICK_RECORDED = 'recorded as your pick on its offer'
const OFFERED_AGAIN = 'offered to you again first, for your pick'

/**
 * What came of an answer that names a version once it stood on its question: his pick written to
 * the offer from it (`picked`), an offer that already held that pick (`stood`) or another pick of
 * his (`other`), or no pick, with the job offered again (`again`).
 */
type Came = 'picked' | 'stood' | 'other' | 'again'
const CAME: Record<Came, string> = { picked: PICK_RECORDED, stood: 'already your pick on its offer', other: 'no pick, as its offer holds another pick of yours', again: OFFERED_AGAIN }

const THEN: Record<Absent, string> = { away: 'while you were away', asleep: 'while you slept', headless: 'with nobody at the prompt' }
const COULD_NOT_TELL = { unknown: 'The guard could not tell whether it was built.', 'merge-unknown': 'The guard could not tell whether it was merged.' }
const GOT_TO = { merged: 'What you asked for is merged.', committed: 'What you asked for is committed but not merged.', started: 'What you asked for is started but not committed.' }
const LISTED_AS: Record<Built, string> = { merged: 'built', committed: 'built', started: 'started', nothing: 'to be built', unknown: 'to be built', 'merge-unknown': 'to be built' }
const capital = (s: string): string => `${s.slice(0, 1).toUpperCase()}${s.slice(1)}`
const labeled = (label: string, value: string): string => labeledFact(label, value).join(' ')

// What a list calls each of the two.
const urgentCalled = (o: Owed): string => `the deeper fix after the urgent patch for ${o.shown}`
const releasedCalled = (o: Owed, built: Built): string => `what was ${LISTED_AS[built]} as asked ${ABSENT_THEN[o.absent ?? 'away']} for ${o.shown}`

/**
 * The deeper fix question of an urgent patch's record: the patch, and the day it merged, was live
 * or, asked before the guard saw either, was declared. `mergedAt` is when the merge itself
 * happened, where that is known; without it the day is the one the guard marked the question due.
 */
export const urgentParts = (o: Owed, mergedAt?: string): Parts => {
  const dayAt = (at: string): string => dayOf(Date.parse(at))
  const pr = o.due?.pr !== undefined ? `, as pull request #${o.due.pr}` : ''
  const [day, seen, since] =
    o.due === undefined
      ? [dayAt(o.at), `The patch was declared on ${dayAt(o.at)}, and the guard has not seen it merge.`, 'before the guard has seen it merge']
      : o.due.by === 'live'
        ? [dayAt(o.due.at), `The patch was live on ${dayAt(o.due.at)}${pr}, by its is it live card.`, 'now that it is live']
        : mergedAt !== undefined
          ? [dayAt(mergedAt), `The patch merged on ${dayAt(mergedAt)}${pr}.`, 'now that it is merged']
          : [dayAt(o.due.at), `The guard saw the patch merged on ${dayAt(o.due.at)}${pr}.`, 'now that it is merged']
  return {
    header: 'Deeper fix',
    about: { kind: 'happened', what: `The urgent patch for ${o.shown}`, day },
    facts: [seen, `What broke: ${bare(o.broken ?? '')}.`],
    question: `Build the deeper fix, ${since}?`,
    answers: [
      { chose: 'deeper', label: 'Start the deeper fix', does: 'a new job, offered to you as two versions', tells: `it is a new job: work out the fix under the patch, ${OFFER_FIRST}.` },
      { chose: 'patch', label: 'Keep the patch', does: 'nothing more is built', tells: 'nothing more is built for it.' },
    ],
  }
}

/** The choice only the question of a release nothing was built under offers: the version asked for, still to be built. */
const AS_ASKED = 'asked'

const subjectSaid = (offer: OfferSaid | undefined): string | undefined => (offer?.subject !== undefined && words(offer.subject) ? bare(offer.subject) : undefined)
const jobOf = (o: Owed, offer: OfferSaid | undefined): string => subjectSaid(offer) ?? `the job on ${o.shown}`

export const releasedParts = (o: Owed, at: { built: Built; offer?: OfferSaid }): Parts => {
  const subject = subjectSaid(at.offer)
  const job = jobOf(o, at.offer)
  const day = dayOf(Date.parse(o.at))
  const when = `on ${day}, ${THEN[o.absent ?? 'away']}${subject === undefined ? `: ${bare(o.asked ?? '')}.` : '.'}`
  const about = (what: string): Parts['about'] => ({ kind: 'happened', what, day })
  const header = 'On return'
  const { built } = at
  const unknown = built === 'unknown' || built === 'merge-unknown'
  const find = unknown ? ` The guard could not tell whether what he asked for was ${built === 'unknown' ? 'built' : 'merged'}, so find that first and tell him.` : ''
  const went = built === 'nothing' ? [] : unknown ? [`It went ahead as you asked ${when}`, COULD_NOT_TELL[built]] : [`${GOT_TO[built]} It went ahead ${when}`]
  // An answer that names a version is his pick of the offer where picksOn says so: the hook that
  // reads his answer writes it there and tells the session so, and what the answer `tells` here is
  // what the session is told where no pick was written. Anywhere else the job is offered again.
  // What it `does` is what the question says before he answers; the record of his answer says
  // what came of it (answeredText).
  const picks = picksOn(at.offer) && o.offer !== undefined
  const again = picks
    ? `nothing was built for it, and this answer could not be recorded as his pick on offer ${o.offer}: make the offer for it again with ${OFFER_TOOL} and ask him, before its first change.`
    : `nothing was built for it, and this answer is no pick the claim tool reads: make the offer for it again with ${OFFER_TOOL} and ask him, before its first change. He picks once more there.`
  const version = (chose: string, label: string) => ({ chose, label, does: picks ? PICK_RECORDED : OFFERED_AGAIN, tells: again })
  const asAsked = version(AS_ASKED, 'Build it as asked')
  const stands = (tells: string) => ({ chose: 'keep', label: 'Leave the job as it stands', does: 'nothing more is built', tells: `${tells}${find}` })
  if (o.bigger === undefined) {
    const none = `No bigger version was offered then: ${bare(o.basis ?? '')}.`
    const look = { chose: 'look-again', label: 'Look for a bigger version', does: 'a new job, offered to you once worked out', tells: `he does not accept that there is none. It is a new job: work one out, ${OFFER_FIRST}.${find}` }
    if (at.built === 'nothing') return { header, about: about(`${capital(job)} was not built`), facts: [`It was offered ${when}`, none], question: 'Build it as asked?', answers: [asAsked, look] }
    return {
      header,
      about: about(capital(job)),
      facts: [...went, none],
      question: 'Look for a bigger version of it?',
      answers: [look, unknown ? stands('no bigger version is looked for.') : { chose: 'keep', label: built === 'started' ? 'Leave it as asked' : 'Leave it as built', does: 'nothing more is built', tells: 'no bigger version is looked for.' }],
    }
  }
  const said = at.offer?.versions
  const whatItIs = `The bigger version: ${bare(o.bigger)}.`
  if (at.built === 'nothing') {
    const each = said?.map(f => rowsFact(comparedFact(f.label, { name: ASKED_NAME, value: f.asked }, { name: BIGGER_NAME, value: f.bigger }).apart)).filter(words)
    return {
      header,
      about: about(`No version of ${job} was built`),
      facts: [`It was offered ${when}`, ...(each ?? [whatItIs, labeled('You get', bare(o.promises ?? ''))])],
      question: 'Build which?',
      answers: [version('bigger', 'Build the bigger version'), asAsked],
      // Both versions' facts make it the tallest of these questions: closed, the dialog's chip stays in a 24 row window.
      closed: true,
    }
  }
  // Of the bigger version alone: its risk and its cost in the offer's words, and what it promises as the record holds it.
  const alone = [...(said?.filter(f => f.field !== 'gets').map(f => labeled(f.label, f.bigger)) ?? [whatItIs]), labeled('You get', bare(o.promises ?? ''))]
  const build = `it is a new job, and this answer is no pick the claim tool reads: ${OFFER_FIRST}. ${whatItIs}${find}`
  return {
    header,
    about: about(`The bigger version of ${job}`),
    facts: [...went, ...alone],
    question: unknown ? 'Build it?' : 'Build it as well?',
    answers: unknown
      ? [{ chose: 'bigger', label: 'Build the bigger version', does: 'a new job, offered to you first', tells: build }, stands('the bigger version is not built.')]
      : [
          { chose: 'bigger', label: 'Build the bigger version too', does: 'a new job, offered to you first', tells: build },
          { chose: 'keep', label: built === 'started' ? 'Stop at what you asked for' : 'Stop at what was built', does: 'the bigger version is not built', tells: 'the bigger version is not built.' },
        ],
  }
}

// Whether a question holds words to be asked in: its parts, or the words an older version kept.
const hasWords = (o: Owed): boolean => o.parts !== undefined || o.worded !== undefined

/**
 * The question a stored record asks, in the guard's own words: the one text Dan's answer is
 * recorded against. Throws QuestionUnworded for the record of a job whose question has not been
 * put into words yet.
 */
export const pickerOf = (o: Owed): Picker => {
  if (o.parts !== undefined) return askedPicker(o.parts)
  if (o.worded !== undefined) return { question: o.worded.lines.join('\n'), header: o.worded.header, options: o.worded.options.map(p => ({ label: p.label, description: p.description })), multiSelect: false }
  throw new QuestionUnworded(`the question on ${o.id} has not been put into words`)
}

/** `metadata.source` of a question the guard owes, followed by `:<the question's id>`. The offer's own picker has another. Held in mod-kit, where a mod that records pickers reads it too. */
export const OWED_SOURCE = BIGGER_IS_BETTER_OWED_SOURCE
const HANDED = 'exactly this input:'
const askInput = (id: string, picker: Picker): { questions: Picker[]; metadata: { source: string } } => ({ questions: [picker], metadata: { source: `${OWED_SOURCE}:${id}` } })

// What a question is about, as a list names it.
const named = (o: Owed, nowMs: number): string => {
  const made = `made ${ago(Date.parse(o.at), nowMs)}`
  if (o.called !== undefined) return `${o.called} (${o.kind === 'urgent' && o.due !== undefined ? `${o.due.by === 'live' ? 'live' : 'merged'}, ` : ''}${made})`
  if (o.worded !== undefined) return `${o.worded.about} (${made})`
  // A release with no words yet was never measured, so it is not said to be built.
  if (o.kind === 'released') return `${releasedCalled(o, 'unknown')} (${made})`
  if (o.due === undefined) return `the patch for ${o.shown} (${made})`
  return `${urgentCalled(o)} (${o.due.by === 'live' ? 'live' : 'merged'}, ${made})`
}
const some = (items: readonly string[]): string => `${items.slice(0, LISTED_MAX).join('; ')}${items.length > LISTED_MAX ? `; and ${items.length - LISTED_MAX} more` : ''}`

export const RECOMMEND_TOOL = `mcp__${MOD}__recommend`
export const BATCH_TOOL = `mcp__${MOD}__batch`

const BIGGER_OF = 'The bigger version of '
const batchRowOf = (o: Owed): Omit<BatchRow, 'reached'> | undefined => {
  const p = o.parts
  if (o.kind !== 'released' || o.answer !== undefined || o.due === undefined || p === undefined) return undefined
  if (p.answers.length !== 2 || p.answers[0]?.chose !== 'bigger' || p.answers[1]?.chose !== 'keep') return undefined
  const newest = p.typed.at(-1)
  if ((newest !== undefined && newest.reply === undefined) || p.about.kind !== 'happened' || !p.about.what.startsWith(BIGGER_OF)) return undefined
  return { id: o.id, wording: p.wording, job: p.about.what.slice(BIGGER_OF.length), gets: o.promises ?? '' }
}

// What stands between a question built from parts and its asking: a reply to what Dan typed, the
// session's recommendation, or nothing.
const wants = (o: Owed): 'reply' | 'recommendation' | undefined => {
  if (o.parts === undefined) return undefined
  const newest = o.parts.typed.at(-1)
  if (newest !== undefined && newest.reply === undefined) return 'reply'
  return o.parts.recommend === undefined ? 'recommendation' : undefined
}

// What a session is told for a question it may not ask yet: the call that gives its recommendation,
// and the question as it stands, so the recommendation is made from the facts Dan will read.
const recommendFirst = (o: Owed, want: 'reply' | 'recommendation'): string => {
  const answers = (o.parts?.answers ?? []).map(p => `"${p.chose}" for ${p.label}`).join(', ')
  const reply = want === 'reply' ? ' "reply" (one line that answers what Dan typed, which opens the question below),' : ''
  return `It is not asked yet: ${want === 'reply' ? 'Dan typed in place of choosing, so it needs your reply and your recommendation' : 'it needs your recommendation'} first. Call ${loadFirst(RECOMMEND_TOOL)} with "question": "${o.id}", "why" (one line of why, short enough to share a row with the answer's label),${reply} and "recommend" (${answers}). It hands back the input to ask him with, or says his standing answer took it. The question as it stands:\n${o.parts === undefined ? '' : dialogText(o.parts)}`
}

/**
 * How a session asks a question: the AskUserQuestion call with its input, or, for a question built
 * from parts that has no recommendation yet or holds typed words not replied to, the call that
 * gives them first.
 */
export const askSaid = (o: Owed): string => {
  const want = wants(o)
  return want === undefined ? `Ask him now with AskUserQuestion and exactly this input: ${callFor(o)}` : recommendFirst(o, want)
}

const callsFor = (list: readonly Owed[], nowMs: number, most = LISTED_MAX): string =>
  [
    ...list.slice(0, most).map((o, i) => {
      const want = wants(o)
      return `${i + 1}. ${named(o, nowMs)}:\n${!hasWords(o) ? UNWORDED : want === undefined ? JSON.stringify(askInput(o.id, pickerOf(o))) : recommendFirst(o, want)}`
    }),
    ...(list.length > most ? [`And ${list.length - most} more, handed over once these are answered.`] : []),
  ].join('\n')
// What stands under a listed question the guard could not put into words, which it has said in a line of its own.
const UNWORDED = 'It could not be put into words, so it is not asked now. It is asked once it can be.'
// What follows "call AskUserQuestion with exactly the input on the line under it" where a listed question may need a recommendation first.
const OR_RECOMMEND = 'Where the line under one asks for your recommendation first, give that, then ask only where it hands an input back: where his standing answer took the question, it says so and hands back none.'

/**
 * What a session is told to do where Dan's answer starts more work: the work is a new job, so its
 * offer and his pick come before its first change.
 */
export const OFFER_FIRST = `make the offer for it with ${OFFER_TOOL} and ask him, before its first change`

// What the session is told once Dan chose.
const tells = (o: Owed, chose: string): string => {
  const said = o.parts?.answers.find(p => p.chose === chose)
  if (o.parts !== undefined) return `Dan chose ${said?.label ?? chose}: ${said?.tells ?? 'it is recorded.'}`
  return `Dan chose ${labelOf(o, chose)}: ${o.worded?.options.find(p => p.chose === chose)?.tells ?? 'it is recorded.'}`
}

// ---- What the tools take ----

const text = (description: string) => ({ type: 'string', description })
const PATH = text(PATH_THERE)

export const URGENT_SCHEMA = {
  type: 'object',
  properties: { broken: text('One sentence: what is broken in production right now, and for whom. Dan is shown it.'), path: PATH },
  required: ['broken', 'path'],
}
export const URGENT_DESCRIPTION =
  'Pass a patch for something broken in production right now, with no offer of two versions first. The guard shows Dan a line with what is broken. ' +
  'It records that the deeper fix is owed to him, and asks him once it sees the patch merge or its is it live card say live, never on your word. ' +
  'Only the main session declares one, and it never replaces a pick of his.'
export const RELEASE_SCHEMA = {
  type: 'object',
  properties: { offer: text('The id of the offer this session made for the job, still waiting on Dan.'), path: PATH },
  required: ['offer', 'path'],
}
export const RELEASE_DESCRIPTION =
  `Pass a job as it was asked for while nobody can answer its offer: the Mac asleep, or a session with nobody at the prompt. Make the offer with ${OFFER_TOOL} first. ` +
  'The guard keeps the bigger version as a question for his return and passes only the version he asked for. A release is no pick. ' +
  'With Dan at the prompt it is refused: ask him. Only the main session releases.'

export const RECOMMEND_SCHEMA = {
  type: 'object',
  properties: {
    question: text('The id of a question the guard owes Dan, as the guard named it when it handed the question over.'),
    why: text("One line of why you recommend that answer, short enough to share a row with the answer's label."),
    reply: text('One line that answers what Dan typed at the question. Given only while his words wait for a reply.'),
    recommend: text('The answer you recommend, by the name the guard listed it under.'),
  },
  required: ['question', 'why', 'recommend'],
}
export const RECOMMEND_DESCRIPTION =
  'Give your recommendation on a question the guard owes Dan, before he is asked it: the answer you recommend and one line of why, read from the facts the guard hands over with the question. ' +
  'After he typed at the question in place of choosing, give a one line reply to his words with it. ' +
  'The guard keeps both with the question and hands back the input to ask him with. Where his standing answer takes the answer you recommend, the guard records that answer as the standing answer\'s, shows him one line, and hands back no input: he is not asked, and you list it under "Decided for you". Only the main session recommends.'

export const URGENT_TOOL = `mcp__${MOD}__urgent`
export const RELEASE_TOOL = `mcp__${MOD}__release`

const brokenFault = (v: unknown): string[] => {
  const short = '"broken" must say what is broken and for whom, in a sentence of its own'
  if (typeof v !== 'string' || !v.trim()) return [short]
  const broken = v.trim()
  if (/[\r\n]/.test(broken)) return ['"broken" must be one line']
  if (broken.length > BROKEN_MAX) return [`"broken" must be at most ${BROKEN_MAX} characters`]
  if (broken.split(/\s+/).length < BROKEN_MIN_WORDS) return [short]
  const unseen = shownFault(broken)
  return unseen === undefined ? [] : [`"broken" would not reach Dan as written: ${unseen}`]
}

/** Why an input is no urgent patch, or undefined when it is one. */
export const urgentProblem = (input: Record<string, unknown>): string | undefined => {
  const faults = [...strangers(input, URGENT_SCHEMA, 'urgent'), ...brokenFault(input.broken), ...pathFault(input.path)]
  return faults.length ? refusal('urgent patch', faults) : undefined
}
/** Why an input releases nothing, or undefined when it names an offer and a path. */
export const releaseProblem = (input: Record<string, unknown>): string | undefined => {
  const offer = typeof input.offer === 'string' && OFFER_ID.test(input.offer) ? [] : [`"offer" must be the id of an offer ${OFFER_TOOL} stored`]
  const faults = [...strangers(input, RELEASE_SCHEMA, 'release'), ...offer, ...pathFault(input.path)]
  return faults.length ? refusal('release', faults) : undefined
}

// ---- Questions in the store ----

const PREFIX = 'owed:'
const keyOf = (id: string) => `${PREFIX}${id}`

/** What a stored question that does not read is thrown as, apart from a store that failed: sending the same call again reads it no better. */
export class QuestionUnread extends Error {}

async function owedAt($: EngineInterface, id: string): Promise<{ version: number; owed?: Owed; value?: unknown }> {
  const r = await storeRead($, keyOf(id))
  if (r.value === undefined || r.value === null) return { version: r.version }
  const read = readOwed(id, r.value)
  if ('unread' in read) throw new QuestionUnread(`what the store holds as question ${id} no longer reads as one: ${read.unread}`)
  return { version: r.version, owed: read.owed, value: r.value }
}

// Every question the store holds. The ids come from the store's keys, never from a stored value.
// One that cannot be read is counted, with why the first could not, and the others are still read.
async function allOwed($: EngineInterface): Promise<{ owed: Owed[]; unread: number; why: string }> {
  const ids = (await $.store.keys()).filter(k => k.startsWith(PREFIX)).map(k => k.slice(PREFIX.length))
  const owed: Owed[] = []
  let unread = 0
  let why = ''
  for (const id of ids) {
    try {
      if (!OFFER_ID.test(id)) throw new Error('it is kept under a key no question has')
      const held = await owedAt($, id)
      if (held.owed !== undefined) owed.push(held.owed)
    } catch (err) {
      unread += 1
      why ||= msg(err)
    }
  }
  return { owed, unread, why }
}

// A new question, written where nothing was and read back. It answers the version it is held at.
async function keepOwed($: EngineInterface, o: Owed): Promise<number> {
  const held = await storeRead($, keyOf(o.id))
  if (held.value !== undefined && held.value !== null) throw new Error('a question is already kept under this id')
  if (!(await storeWrite($, keyOf(o.id), asStored(o), held.version))) throw new Error('another write got there first')
  const back = await owedAt($, o.id)
  if (back.owed === undefined || back.owed.at !== o.at || back.owed.kind !== o.kind) throw new Error('the store did not keep it')
  return back.version
}

/**
 * Each field `o` holds that the reader of the format it names would not read back, in key order.
 * Formats 4 and 5 each hold a field the other's reader drops (`parts` and `called`, `dispatched`),
 * so a rewrite from one to the other would lose it silently. Format 6 holds them all.
 */
export function fieldsDropped(id: string, o: Owed): string[] {
  const read = readOwed(id, asStored(o))
  const back: Record<string, unknown> = 'owed' in read ? read.owed : {}
  return Object.entries(o)
    .filter(([k, v]) => v !== undefined && back[k] === undefined)
    .map(([k]) => k)
    .sort()
}

/** What a change a stored question's format cannot hold is thrown as: sending the same call again changes nothing. */
export class QuestionUnwritable extends Error {}

// Why `next` cannot be written as question `id`, or undefined where its format reads it back whole.
function unwritable(id: string, next: Owed): string | undefined {
  const read = readOwed(id, asStored(next))
  if ('unread' in read) return `question ${id} as changed would not read under format ${next.v}: ${read.unread}`
  const dropped = fieldsDropped(id, next)
  return dropped.length ? `format ${next.v} would drop ${dropped.join(', ')} from question ${id}` : undefined
}

// One change to a stored question, written over the version it was read at. A change its format
// cannot read back whole is refused, never written.
async function changedOwed($: EngineInterface, id: string, change: (o: Owed) => Owed | undefined): Promise<Owed | undefined> {
  for (let i = 0; i < TRIES; i++) {
    const held = await owedAt($, id)
    if (held.owed === undefined) return undefined
    const next = change(held.owed)
    if (next === undefined) return undefined
    const why = unwritable(id, next)
    if (why !== undefined) throw new QuestionUnwritable(why)
    if (await storeWrite($, keyOf(id), asStored(next), held.version)) return next
  }
  throw new Error('the question was changed by another write each time it was tried')
}

// An urgent question tied to the issue a dispatch under it names, under the format that holds the
// tie beside what the question already holds. The one place the tie is built, so whether a
// question can take it is asked of exactly what is written.
const withTie = (was: Owed, tie: NonNullable<Owed['dispatched']>): Owed => ({ ...was, v: was.parts !== undefined ? TIED_ASKED_FORMAT : DISPATCHED_FORMAT, dispatched: tie })

// Whether an urgent question's format can take a dispatch's tie to an issue.
const takesTie = (o: Owed): boolean => unwritable(o.id, withTie(o, { issue: 1, subject: `issue:${o.main}#1`, at: o.at })) === undefined

// ---- A question another feature of the guard owes ----

/** What a question that cannot be worded is thrown as: its parts are no question Dan could answer from the dialog. */
export class QuestionUnworded extends Error {}

/** What a feature hands over to have a question built from parts asked: an id to keep it under, what it is about, what a list calls it, and its parts. */
export type AskingParts = { id: string; subject: string; main: string; branch: string | null; lasting: boolean; shown: string; offer?: string; called: string; parts: Parts }

/**
 * Keeps a question built from parts, due from now, with its decisions line, and answers it as kept.
 * Where the id handed over is taken, or is none, it is kept under one made from the clock. Throws
 * QuestionUnworded when the parts are no question, and otherwise when the store fails or does not
 * keep it.
 */
export async function oweAsked($: EngineInterface, q: AskingParts): Promise<Owed> {
  const made = asked(q.parts)
  if ('fault' in made) throw new QuestionUnworded(made.fault)
  const now = await $.clock.now()
  const taken = OFFER_ID.test(q.id) ? (await storeRead($, keyOf(q.id))).value : null
  const id = OFFER_ID.test(q.id) && (taken === undefined || taken === null) ? q.id : `w${now.toString(36)}`
  const o: Owed = {
    v: ASKED_FORMAT,
    id,
    kind: 'worded',
    subject: q.subject,
    main: q.main,
    branch: q.branch,
    lasting: q.lasting,
    shown: q.shown,
    at: iso(now),
    session: await $.session.id(),
    headless: await headlessOf($),
    ...(q.offer !== undefined ? { offer: q.offer } : {}),
    due: { at: iso(now), by: 'asked' },
    called: q.called,
    parts: made.asked,
  }
  const why = unwritable(id, o)
  if (why !== undefined) throw new QuestionUnworded(why)
  await keepOwed($, o)
  await logged(
    $,
    DECISIONS,
    'owed',
    { owed: id, owedKind: 'worded', about: q.called, subject: q.subject, lasting: q.lasting, ...(made.asked.step !== undefined ? { step: made.asked.step } : {}), ...(q.offer !== undefined ? { offer: q.offer } : {}) },
    'write the decisions line for a question it owes Dan',
    `the question stands in the guard's store and is missing from ${DECISIONS}`,
  )
  return o
}

/**
 * Rewrites question `id` from an older format as one built from parts, in place: one write over the
 * version it was read at, keeping when it was written, came due and was noted, read back before it
 * is answered. Answers the question as it now stands, or undefined where it was gone, answered or
 * already built from parts. Throws QuestionUnworded when the parts are no question.
 */
export async function converted($: EngineInterface, id: string, called: string, parts: Parts): Promise<Owed | undefined> {
  const made = asked(parts)
  if ('fault' in made) throw new QuestionUnworded(made.fault)
  const next = await changedOwed($, id, was => {
    if (was.parts !== undefined || was.answer !== undefined || was.kind !== 'worded') return undefined
    const { worded: _older, ...rest } = was
    return { ...rest, v: ASKED_FORMAT, called, parts: made.asked }
  })
  if (next === undefined) return undefined
  const back = (await owedAt($, id)).owed
  if (back?.parts === undefined) throw new Error('the store did not keep it')
  await event($, 'owed-converted', { owed: id, from: WORDED_FORMAT, to: ASKED_FORMAT })
  return back
}

/** A question by its id, as the store holds it now, or undefined where none is kept. Throws when what is kept there does not read as one. */
export async function questionAt($: EngineInterface, id: string): Promise<Owed | undefined> {
  return OFFER_ID.test(id) ? (await owedAt($, id)).owed : undefined
}

/**
 * Ties urgent question `id` to the issue a dispatch under it names, once that dispatch is kept.
 * The first dispatch writes its issue onto the question, under DISPATCHED_FORMAT; a later one must
 * name the same. Answers `tied` where the question is now tied to `subject`, `other` with the issue
 * and subject it is tied to where that is another, and `gone` where it is no longer an urgent
 * question still waiting. Throws when the store fails or does not keep the write, QuestionUnread
 * when what it holds as the question does not read, and QuestionUnwritable when the question's
 * format cannot hold the tie.
 */
export async function urgentTied($: EngineInterface, id: string, subject: string, issue: number): Promise<{ tied: true } | { other: { issue: number; subject: string } } | { gone: true }> {
  const at = iso(await $.clock.now())
  let found: { tied: true } | { other: { issue: number; subject: string } } | { gone: true } = { gone: true }
  const next = await changedOwed($, id, was => {
    if (was.kind !== 'urgent' || was.due !== undefined || was.answer !== undefined) {
      found = { gone: true }
      return undefined
    }
    if (was.dispatched !== undefined) {
      found = was.dispatched.subject === subject ? { tied: true } : { other: { issue: was.dispatched.issue, subject: was.dispatched.subject } }
      return undefined
    }
    return withTie(was, { issue, subject, at })
  })
  if (next === undefined) return found
  if ((await owedAt($, id)).owed?.dispatched?.subject !== subject) throw new Error('the store did not keep it')
  await event($, 'owed-dispatched', { owed: id, issue, subject })
  return { tied: true }
}

/**
 * A question as a record keeps it, its text and its answers' labels: for one built from parts the
 * record text, which holds no words Dan typed, no reply and no reason for a recommendation; for an
 * older one the text it is asked in.
 */
export const recordedText = (o: Owed): { text: string; options: string[] } =>
  o.parts !== undefined ? { text: recordText(o.parts), options: o.parts.answers.map(p => p.label) } : { text: pickerOf(o).question, options: pickerOf(o).options.map(p => p.label) }

/**
 * The record text of a question once Dan has answered it with `chose`. The question's own record
 * text says what each answer does before he answers, and a pick is written after his answer, by a
 * write that can find the offer gone, answered or changed. So here the answer he chose says what
 * came of it (`came`), and an answer he did not choose never says it is recorded as his pick. Only
 * the answer he chose, with `picked`, says a pick was recorded.
 */
const answeredText = (o: Owed, chose: string, came?: Came): string => {
  if (o.parts === undefined) return recordedText(o).text
  // An answer worded as his pick with nothing said of what came of it wrote none, and its `tells`
  // told the session to make the offer again.
  const chosen = (does: string): string => (came !== undefined ? CAME[came] : does === PICK_RECORDED ? CAME.again : does)
  return recordText({ ...o.parts, answers: o.parts.answers.map(a => ({ ...a, does: a.chose === chose ? chosen(a.does) : a.does === PICK_RECORDED ? 'not chosen' : a.does })) })
}

/** The input of the call that asks a question, as the session is handed it. */
export const callFor = (o: Owed): string => JSON.stringify(askInput(o.id, pickerOf(o)))

/**
 * Takes back a question another feature worded, where Dan has not answered it and what it asked
 * about no longer stands. It answers whether one was removed: false means there was none to take
 * back, because it is gone or he has answered it. A question another write changed between its
 * read and its removal is read again. Throws where the store fails, or goes on changing the
 * question, so a question left standing is never answered as taken back or as gone.
 */
export async function withdrawn($: EngineInterface, id: string): Promise<boolean> {
  if (!OFFER_ID.test(id)) return false
  for (let i = 0; i < TRIES; i++) {
    const held = await owedAt($, id)
    const about = held.owed?.called ?? held.owed?.worded?.about
    if (held.owed === undefined || held.owed.kind !== 'worded' || about === undefined || held.owed.answer !== undefined) return false
    if (!(await storeRemove($, keyOf(id), held.version))) continue
    await event($, 'owed-withdrawn', { owed: id, about, subject: held.owed.subject })
    return true
  }
  throw new Error('other writes kept changing it')
}

/** The offer each released job was released from, by the job's subject: the newest release of each. */
export async function releasedFrom($: EngineInterface): Promise<Map<string, string>> {
  const newest = new Map<string, Owed>()
  for (const o of (await allOwed($)).owed) {
    if (o.kind !== 'released' || o.offer === undefined) continue
    const held = newest.get(o.subject)
    if (held === undefined || Date.parse(o.at) > Date.parse(held.at)) newest.set(o.subject, o)
  }
  return new Map([...newest].flatMap(([subject, o]) => (o.offer !== undefined ? [[subject, o.offer] as [string, string]] : [])))
}

// ---- Who is there to answer ----

type Scope = {
  isAway: () => Promise<boolean>
  isAsleep: () => Promise<boolean>
  sleepNote: (note: { kind: string } & Record<string, unknown>) => Promise<{ isNoted?: boolean } | undefined>
}
type Live = { verdict: (q: { repo: string; pr: number }) => Promise<{ state?: unknown } | null> }

/** What scope modes says, or that it is not loaded, or that it could not answer. Never throws. */
export async function scopeSays($: EngineInterface, what: 'isAsleep' | 'isAway'): Promise<boolean | 'not-loaded' | 'unread'> {
  try {
    if (what === 'isAsleep') return (await ($ as unknown as { scopeModes: Scope }).scopeModes.isAsleep()) === true
    return (await ($ as unknown as { scopeModes: Scope }).scopeModes.isAway()) === true
  } catch (err) {
    if (missingOf(err)?.noun === 'scopeModes') return 'not-loaded'
    await event($, 'scope-unread', { what, error: clip(msg(err)) })
    return 'unread'
  }
}

/**
 * Why nobody can answer an offer now, with what was read to know it, or null with Dan at the prompt.
 * The session start's interactive flag is read before scope modes, and asleep before away. Scope
 * modes not loaded, or failing, reads as home and awake.
 */
export async function absence($: EngineInterface): Promise<{ absent: Absent | null; read: string; headless: boolean | null }> {
  const headless = await headlessOf($)
  if (headless === true) return { absent: 'headless', read: "the session start's interactive flag", headless }
  const asleep = await scopeSays($, 'isAsleep')
  if (asleep === true) return { absent: 'asleep', read: 'scope modes says the Mac is asleep', headless }
  const away = await scopeSays($, 'isAway')
  if (away === true) return { absent: 'away', read: 'scope modes says Dan is away', headless }
  const start = headless === null ? 'no session start has said whether anybody is at the prompt' : 'the session start said somebody is at the prompt'
  const scope = asleep === 'not-loaded' ? 'scope modes is not loaded, which reads as home and awake' : asleep === 'unread' || away === 'unread' ? 'scope modes could not answer, which reads as home and awake' : 'scope modes says Dan is home and awake'
  return { absent: null, read: `${start}, and ${scope}`, headless }
}

/** The issue that has scope modes take its away switch from Dan alone. */
export const AWAY_ISSUE = '#5019'

/**
 * Who a release rests on being gone: `absence`, with one reading set aside. A session's own
 * command can make scope modes say Dan is away, so until AWAY_ISSUE lands that reading passes
 * nothing, and only a session with nobody at the prompt counts as away. `away` is set where that
 * reading was the one set aside.
 */
export async function releaseAbsence($: EngineInterface): Promise<{ absent: Exclude<Absent, 'away'> | null; read: string; headless: boolean | null; away: boolean }> {
  const who = await absence($)
  if (who.absent !== 'away') return { absent: who.absent, read: who.read, headless: who.headless, away: false }
  return { absent: null, read: `${who.read}, and until scope modes takes that from Dan alone (${AWAY_ISSUE}) only a session with nobody at the prompt counts as away`, headless: who.headless, away: true }
}

// ---- A job's own question put into words ----

const gitAt = ($: EngineInterface, main: string, ...args: string[]) => ran($, ['git', '--no-optional-locks', '-C', main, ...args], { timeoutMs: GIT_MS })

type Work = 'committed' | 'started' | 'on-default' | 'unplaced' | 'nothing' | 'gone' | 'unknown'

async function changedSince($: EngineInterface, root: string, paths: readonly string[], fromMs: number): Promise<'started' | 'unplaced' | 'nothing'> {
  let isUndated = false
  for (const path of paths) {
    try {
      if ((await $.fs.stat(`${root}/${path}`)).mtimeMs >= fromMs) return 'started'
    } catch {
      isUndated = true
    }
  }
  return isUndated ? 'unplaced' : 'nothing'
}

async function workOn($: EngineInterface, main: string, ref: string, at: string, changedFromMs?: number): Promise<Work> {
  const newest = ['rev-list', '-n', '1', '--no-merges', `--since=${at}`]
  const commitSince = (revisions: readonly string[]) => ran($, ['git', '--no-optional-locks', '-C', main, ...newest, ...revisions, '--'], { timeoutMs: GIT_MS })
  const any = await commitSince([ref])
  if (any.exitCode !== 0) return (await gitAt($, main, 'show-ref', '--verify', '--quiet', ref)).exitCode === 1 ? 'gone' : 'unknown'
  const hasCommits = any.stdout.trim() !== ''
  if (hasCommits) {
    const stands = await $.modkit.branch({ path: main })
    if (stands === null || !('branch' in stands) || stands.defaultBranch === null) return 'unplaced'
    const own = await commitSince([`^refs/remotes/origin/${stands.defaultBranch}`, ref])
    if (own.exitCode !== 0) return 'unplaced'
    if (own.stdout.trim() !== '') return 'committed'
  }
  const trees = await gitAt($, main, 'worktree', 'list', '--porcelain')
  if (trees.exitCode !== 0) return 'unknown'
  let isUndated = false
  for (const tree of trees.stdout.split('\n\n')) {
    const said = tree.split('\n')
    if (!said.includes(`branch ${ref}`)) continue
    const root = said.find(l => l.startsWith('worktree '))?.slice('worktree '.length)
    if (root === undefined) return 'unknown'
    const status = await statusRun($, root, GIT_MS, (argv, init) => ran($, argv, init))
    if (status.exitCode !== 0) return 'unknown'
    const paths = statusFiles(status.stdout).map(f => f.path)
    if (!paths.length) continue
    const changed = changedFromMs === undefined ? 'started' : await changedSince($, root, paths, changedFromMs)
    if (changed === 'started') return 'started'
    if (changed === 'unplaced') isUndated = true
  }
  if (isUndated) return 'unplaced'
  return hasCommits ? 'on-default' : 'nothing'
}

async function mayHaveCommittedOn($: EngineInterface, main: string, ref: string, at: string): Promise<boolean> {
  const log = await gitAt($, main, 'reflog', 'show', '--date=unix', '--format=%gd %gs', ref)
  if (log.exitCode !== 0 || log.stdout.trim() === '') return true
  const from = Math.floor(Date.parse(at) / 1000)
  return log.stdout.split('\n').some(line => {
    const made = /@\{(\d+)\} (?:commit(?! \(merge\))|cherry-pick|revert|am)\b/.exec(line)
    return made !== null && Number(made[1]) >= from
  })
}

const MERGE_KEPT_MS = 2 * 60 * 1000
const MERGE_ASKS = 8
type MergeAsks = { left: number }
const mergeAsks = (): MergeAsks => ({ left: MERGE_ASKS })
const mergesRef = { plugin: 'bigger-is-better', key: 'owedMerges' } as const

type BranchMerge = { at: number; head?: string }

async function lastMerge($: EngineInterface, main: string, branch: string, asks: MergeAsks): Promise<BranchMerge | 'none' | 'unread'> {
  const now = await $.clock.now()
  const kept = (await $.state.get(mergesRef)).value ?? {}
  const mine = JSON.stringify([main, branch])
  const fresh = [kept[mine], kept[main]].find(x => x !== undefined && now - x.at < MERGE_KEPT_MS)
  if (fresh !== undefined) return fresh.merged
  if (asks.left <= 0) return kept[mine]?.merged ?? 'unread'
  asks.left -= 1
  let merged: BranchMerge | 'none' | 'unread'
  try {
    const last = (await branchMerged($, main, branch, 0)).at(-1)
    merged = last === undefined ? 'none' : { at: last.at, ...(last.head !== undefined ? { head: last.head } : {}) }
  } catch (err) {
    merged = 'unread'
    await event($, 'released-merge-unread', { main, branch, error: clip(msg(err)) })
  }
  try {
    await $.state.set(mergesRef, { ...kept, [merged === 'unread' ? main : mine]: { at: now, merged } })
  } catch (err) {
    await event($, 'released-merge-unkept', { main, branch, error: clip(msg(err)) })
  }
  return merged
}

async function sinceMerge($: EngineInterface, main: string, ref: string, mergedMs: number): Promise<Built> {
  const from = (Math.floor(mergedMs / 1000) + 1) * 1000
  const later = await workOn($, main, ref, new Date(from).toISOString(), from)
  if (later === 'committed' || later === 'started') return later
  return later === 'unplaced' || later === 'unknown' ? 'merge-unknown' : 'merged'
}

type Place = { main: string; branch: string | null }
type Reached = { built: Built; merge?: BranchMerge }
const samePlace = (a: Place, b: Place): boolean => a.main === b.main && a.branch === b.branch

async function reachedOn($: EngineInterface, main: string, branch: string, at: string, asks: MergeAsks): Promise<Reached> {
  const ref = `refs/heads/${branch}`
  const work = await workOn($, main, ref, at)
  if (work === 'nothing') return { built: 'nothing' }
  const last = await lastMerge($, main, branch, asks)
  if (typeof last === 'object' && last.at >= Date.parse(at)) return { built: await sinceMerge($, main, ref, last.at), merge: last }
  if (work === 'unknown' || work === 'gone') return { built: 'unknown' }
  if (last === 'unread' || work === 'unplaced') return { built: 'merge-unknown' }
  if (work === 'on-default') return { built: (await mayHaveCommittedOn($, main, ref, at)) ? 'merge-unknown' : 'nothing' }
  return { built: work }
}

async function takenInto($: EngineInterface, main: string, branch: string, built: 'committed' | 'merge-unknown', merges: readonly BranchMerge[]): Promise<Built> {
  const ref = `refs/heads/${branch}`
  for (const { at, head } of merges)
    if (head !== undefined && (await gitAt($, main, 'merge-base', '--is-ancestor', ref, head)).exitCode === 0) return sinceMerge($, main, ref, at)
  const isLater = built === 'committed' && (await sinceMerge($, main, ref, Math.max(...merges.map(m => m.at)))) === 'committed'
  return isLater ? 'committed' : 'merge-unknown'
}

const together = (reached: readonly Built[]): Built => {
  const has = (b: Built) => reached.includes(b)
  if (has('unknown')) return reached.every(b => b === 'unknown' || b === 'nothing') ? 'unknown' : 'merge-unknown'
  if (has('merge-unknown') || (has('merged') && has('started') && !has('committed'))) return 'merge-unknown'
  return (['committed', 'merged', 'started'] as const).find(has) ?? 'nothing'
}

const besideAgents = (reached: Built, hasMerged: boolean, isShared: boolean, agents: Built): Built => {
  const own = reached !== 'started' ? reached : hasMerged ? 'merged' : 'nothing'
  if (!isShared || own === 'nothing') return own
  if (agents === 'committed' || agents === 'merged') return 'nothing'
  return own === 'unknown' ? 'unknown' : 'merge-unknown'
}

async function builtUnder($: EngineInterface, o: Owed, asks: MergeAsks = mergeAsks()): Promise<Built> {
  const reading = <T>(read: () => Promise<T>) => step($, `read whether anything was built for ${clip(o.shown)}`, 'its question says the guard could not tell', read)
  const reachedAt = async ({ main, branch }: Place): Promise<Reached> => {
    const read = branch === null ? undefined : await reading(() => reachedOn($, main, branch, o.at, asks))
    return read === undefined || 'said' in read ? { built: 'unknown' } : read.value
  }
  const listed = await reading(async () => (o.offer === undefined ? [] : (await handedReleased($, o.offer)).handed))
  if ('said' in listed) return 'unknown'
  const handed = listed.value
  if (handed.length === 0) return (await reachedAt(o)).built

  const read: (Place & Reached)[] = []
  for (const { main, branch } of handed) read.push({ main, branch, ...(await reachedAt({ main, branch })) })
  const hasOwn = o.branch !== null && !handed.some(h => samePlace(h, o))
  const sharing = hasOwn ? await reading(async () => (await allOwed($)).owed.some(x => x.id !== o.id && x.kind === 'released' && samePlace(x, o))) : { value: false }
  if ('said' in sharing) return 'unknown'
  const isShared = sharing.value
  if (hasOwn && !(isShared && together(read.map(r => r.built)) === 'merged')) read.push({ main: o.main, branch: o.branch, ...(await reachedAt(o)) })

  const settled: Built[] = []
  for (const r of read) {
    const { main, branch, built } = r
    const merges = read.flatMap(x => (x !== r && x.main === main && x.merge !== undefined ? [x.merge] : []))
    if (branch === null || merges.length === 0 || (built !== 'committed' && built !== 'merge-unknown')) settled.push(built)
    else {
      const taken = await reading(() => takenInto($, main, branch, built, merges))
      settled.push('said' in taken ? 'merge-unknown' : taken.value)
    }
  }
  const agents = settled.slice(0, handed.length)
  const own = settled.slice(handed.length).map((b, i) => besideAgents(b, read[handed.length + i]?.merge !== undefined, isShared, together(agents)))
  const built = together([...agents, ...own])
  return built === 'nothing' ? 'started' : built
}

// What a release's question takes from its offer, where the store still holds one that reads.
// Throws where the store fails the read, which says nothing of the offer.
async function offerSaid($: EngineInterface, id: string | undefined): Promise<OfferSaid | undefined> {
  let stored: Stored | undefined
  try {
    stored = id === undefined ? undefined : await storedOffer($, id)
  } catch (err) {
    if (!(err instanceof OfferUnread)) throw err
  }
  return stored === undefined ? undefined : saidBy(stored)
}

// What a release's question takes from an offer as the store holds it.
const saidBy = (stored: Stored): OfferSaid => {
  const subject = 'subject' in stored.offer && words(stored.offer.subject) ? stored.offer.subject : undefined
  return { ...(subject !== undefined ? { subject } : {}), ...('bigger' in stored.offer ? { versions: versionsSaid(stored.offer) } : {}), waits: stored.state === 'pending', removesNothing: removesNothing(stored.offer) }
}

// The words the record of a job asks in as things stand now, and what a list calls it.
async function wordsNow($: EngineInterface, o: Owed, asks?: MergeAsks): Promise<{ called: string; parts: Parts }> {
  if (o.kind === 'urgent') return { called: urgentCalled(o), parts: urgentParts(o) }
  const built = await builtUnder($, o, asks)
  const offer = await offerSaid($, o.offer)
  return { called: releasedCalled(o, built), parts: releasedParts(o, { built, ...(offer !== undefined ? { offer } : {}) }) }
}

const sameWords = (a: Asked, b: Asked): boolean =>
  JSON.stringify([a.header, a.about, a.facts, a.question, a.answers, a.closed === true]) === JSON.stringify([b.header, b.about, b.facts, b.question, b.answers, b.closed === true])

// `was` asking in `parts`, under the format that holds parts beside whatever else it holds, or
// undefined where it asks in those words already. A question worded again keeps what Dan typed at
// it, takes its next wording number and loses its recommendation, which was given for other words.
// Throws QuestionUnworded where the parts are no question.
const wordedAs = (was: Owed, called: string, parts: Parts): Owed | undefined => {
  const p = was.parts
  const made = asked(p === undefined ? parts : { ...parts, typed: p.typed, wording: p.wording + 1, ...(p.lastAsked !== undefined ? { lastAsked: p.lastAsked } : {}) })
  if ('fault' in made) throw new QuestionUnworded(made.fault)
  if (p !== undefined && sameWords(p, made.asked)) return undefined
  return { ...was, v: was.dispatched !== undefined ? TIED_ASKED_FORMAT : ASKED_FORMAT, called, parts: made.asked }
}

// Whether the record of a job is put into words now: one that holds none, and a release's until
// Dan is first shown it, whose words follow what its branch holds.
const toWord = (o: Owed): boolean =>
  o.kind !== 'worded' && o.answer === undefined && (o.parts === undefined ? o.worded === undefined : o.kind === 'released' && o.parts.lastAsked === undefined && o.parts.typed.length === 0)

// The question of a job's record put into words in place, under the same id, in one write over the
// version it was read at, and read back. `wrote` says whether this call changed its words. Every
// other question is answered as it is. Throws where it cannot be worded or the store does not keep it.
async function ownWorded($: EngineInterface, o: Owed, asks?: MergeAsks): Promise<{ owed: Owed; wrote: boolean }> {
  if (!toWord(o)) return { owed: o, wrote: false }
  const now = await wordsNow($, o, asks)
  const next = await changedOwed($, o.id, was => (toWord(was) ? wordedAs(was, now.called, now.parts) : undefined))
  const back = (await owedAt($, o.id)).owed
  if (next === undefined) return { owed: back ?? o, wrote: false }
  if (back?.parts === undefined) throw new Error('the store did not keep it')
  if (o.parts === undefined) await event($, 'owed-converted', { owed: o.id, from: o.v, to: back.v })
  else await event($, 'owed-reworded', { owed: o.id, wording: back.parts.wording })
  return { owed: back, wrote: true }
}

// ownWorded where a failure is said and the question handed back as it was, in no words to ask it
// in where it had none. Never throws.
async function wordedOr($: EngineInterface, o: Owed, asks?: MergeAsks): Promise<Owed> {
  const s = await step($, `word the question on ${o.id} from its record`, 'it is not asked until it can be', () => ownWorded($, o, asks))
  return 'said' in s ? o : s.value.owed
}

// ---- A pick given on return ----

// Whether an answer names a version at the question of a release nothing was built under.
const namesVersion = (o: Owed, chose: string): o is Owed & { offer: string; parts: Asked } =>
  o.kind === 'released' && o.offer !== undefined && o.parts !== undefined && (chose === 'bigger' || chose === AS_ASKED) && o.parts.answers.some(a => a.chose === AS_ASKED)

// The pick a version named on return stands for, on an offer of that many versions.
const pickNamed = (chose: string, stored: Stored): StoredPick | undefined =>
  'bigger' in stored.offer ? (chose === 'bigger' ? 'bigger' : 'asked') : chose === 'bigger' ? undefined : 'none-bigger-confirmed'

/**
 * The pick of its offer an answer is, or undefined where it is none. It is one only where the
 * question Dan answered is, to the character and in what its record says each answer does, the one
 * the guard words now for nothing built from the offer as the store holds it, and that offer still
 * waits and removes nothing. So a question about what was built, one worded while its offer was
 * gone or answered, one worded from an offer that has changed since, and one on an offer a version
 * of which takes something away or deletes a file are each no pick, whatever words they are in.
 */
export const pickAnswered = (o: Owed, chose: string, stored: Stored): StoredPick | undefined => {
  const said = saidBy(stored)
  if (!namesVersion(o, chose) || !picksOn(said) || (o.bigger !== undefined) !== ('bigger' in stored.offer)) return undefined
  const now = asked(releasedParts(o, { built: 'nothing', offer: said }))
  if ('fault' in now || !sameWords(o.parts, now.asked)) return undefined
  return pickNamed(chose, stored)
}

// What the session is told of a pick that stands on an offer.
const pickStands = (label: string, opens: string, s: Stored): string => `Dan chose ${label}: ${opens} Claim it with ${CLAIM_TOOL} before the first change, and ${versionBuilt(s)}`

/**
 * What the session is told (`told`) once Dan's answer stands on a question that names a version,
 * and what came of the answer (`came`), which the record of his answer says; undefined for any
 * other question. `read` is given only by the hook that read his answer from the dialog's
 * own result, with the label he chose there, and only then is anything written: his answer is
 * written to the offer as his pick, by the offer's own write, where pickAnswered says it is one.
 * Without it the store is only read, and a pick is said only where the offer holds it. An answer
 * that is no pick is told as the question's own words tell it, or, where the offer already holds
 * another pick of his, with both answers; either way an events line says why. Never throws.
 */
async function pickTold($: EngineInterface, o: Owed, chose: string, read?: { label: string }): Promise<{ told: string; came: Came } | undefined> {
  if (!namesVersion(o, chose)) return undefined
  const { id, offer } = o
  const label = o.parts.answers.find(a => a.chose === chose)?.label ?? chose
  const none = async (why: string, told = tells(o, chose), came: Came = 'again'): Promise<{ told: string; came: Came }> => {
    await event($, 'owed-pick-none', { owed: id, offer, why })
    return { told, came }
  }
  const done = await step($, `record Dan's pick on offer ${offer} from his answer on ${id}`, 'his answer stands on the question and no pick is recorded', async (): Promise<{ told: string; came: Came }> => {
    let stored: Stored | undefined
    try {
      stored = await storedOffer($, offer)
    } catch (err) {
      if (!(err instanceof OfferUnread)) throw err
      return none('unread')
    }
    if (stored === undefined) return none('gone')
    const stands = async (s: Stored): Promise<{ told: string; came: Came }> => {
      if (read !== undefined) await event($, 'owed-pick-none', { owed: id, offer, why: 'already-picked' })
      return { told: pickStands(label, `offer ${offer} already holds this pick of his, so it is not asked again.`, s), came: 'stood' }
    }
    if (stored.state === 'picked' && stored.picked !== undefined) {
      if (holdsAnswer(stored, pickNamed(chose, stored))) return stands(stored)
      const both = `Dan chose ${label}, and ${answeredSaid(stored).replace(/^O/, 'o')} Nothing is changed on the offer and no pick is recorded from this answer. Tell him so in one line, with both answers, and build nothing on either until he says which stands: a pick other than the one the offer holds needs a new offer made with ${OFFER_TOOL}.`
      return none('answered-otherwise', both, 'other')
    }
    if (stored.state !== 'pending') return none('declined')
    if (!removesNothing(stored.offer)) return none('removes')
    const pick = pickAnswered(o, chose, stored)
    if (pick === undefined) return none('other-words')
    if (read === undefined) return none('not-written')
    // The line for the pick is written only once the offer holds it, so it says the pick was recorded.
    const { kept, stood } = await pickedAt($, offer, pick, stored.offer, { owed: id, label: read.label, question: answeredText(o, chose, 'picked') })
    // The offer's own picker can be answered between the read above and that write.
    if (stood) return stands(kept)
    return { told: pickStands(label, `it is his pick on offer ${offer}, recorded there from this answer, so that offer is not asked again.`, kept), came: 'picked' }
  })
  return 'said' in done ? { told: `${done.said} ${tells(o, chose)} Tell him in one line that his pick was not recorded.`, came: 'again' } : done.value
}

// ---- When an urgent question comes due ----

// Marks an urgent question due, once, with its decisions line, and words it from its record in the
// same write: one asked before it was due is worded again. `mergedAt` is when the merge happened,
// where that is known. Where it cannot be worded it is still marked due, and the failure is said.
// It answers the question as the store now holds it.
async function markDue($: EngineInterface, o: Owed, by: DueBy, pr: number | undefined, mergedAt?: string): Promise<Owed> {
  const at = iso(await $.clock.now())
  let unworded: unknown
  let from: number | undefined
  const next = await changedOwed($, o.id, was => {
    if (was.due !== undefined || was.answer !== undefined) return undefined
    const due: Owed = { ...was, due: { at, by, ...(pr !== undefined ? { pr } : {}) } }
    unworded = undefined
    from = undefined
    try {
      const worded = wordedAs(due, urgentCalled(due), urgentParts(due, mergedAt))
      if (worded !== undefined && was.parts === undefined) from = was.v
      return worded ?? due
    } catch (err) {
      if (!(err instanceof QuestionUnworded)) throw err
      unworded = err
      return due
    }
  })
  if (next === undefined) return (await owedAt($, o.id)).owed ?? o
  await logged($, DECISIONS, 'owed-due', { owed: o.id, by, ...(pr !== undefined ? { pr } : {}), subject: o.subject }, 'write the decisions line for a deeper fix coming due', `it is due in the guard's store and the line is missing from ${DECISIONS}`)
  if (from !== undefined) await event($, 'owed-converted', { owed: o.id, from, to: next.v })
  if (unworded !== undefined) await fault($, `word the question on ${o.id} from its record`, 'it is not asked until it can be', unworded)
  return next
}

// Whether `p` is the pass the agent's urgent claim kept beside `h`: written at the record's own time,
// as an urgent patch. A later claim on the same branch replaces the pass and fails both.
const urgentPassOf = (p: Pass | undefined, h: Handed): boolean => p !== undefined && p.at === h.at && p.kind === 'exempt' && p.exempt?.reason === URGENT_REASON

// The engine lists what a module keeps from the words of its reference, so the plugin is spelled out here.
const handedToldRef = { plugin: 'bigger-is-better', key: 'handedUnreadTold' } as const
const HANDED_TOLD_MAX = 200

// Of the records that do not read, those this session has not yet been told of, marked as told now.
// Where the session cannot read or keep what it was told, every one is said again rather than left unsaid.
async function untold($: EngineInterface, unread: { key: string; why: string }[]): Promise<{ key: string; why: string }[]> {
  if (!unread.length) return []
  try {
    const session = await $.session.id()
    for (let i = 0; i < TRIES; i++) {
      const held = await $.state.get(handedToldRef)
      const kept = isFields(held.value) && held.value.session === session && Array.isArray(held.value.told) ? held.value.told.filter((k): k is string => typeof k === 'string') : []
      const fresh = unread.filter(r => !kept.includes(r.key))
      if (!fresh.length) return []
      const told = [...kept, ...fresh.map(r => r.key)].slice(-HANDED_TOLD_MAX)
      if ((await $.state.set(handedToldRef, { session, told }, { ifVersion: held.version })).isSet) return fresh
    }
  } catch {
    // Said below, every one of them.
  }
  return unread
}

// A waiting urgent question whose pass the guard ended at a merge it saw is due: the pass of the
// checkout that declared it, or of a branch an agent built it on, while that pass is still the one
// the agent's claim kept beside its record. Never throws.
async function passDue($: EngineInterface, o: Owed): Promise<Owed> {
  if (o.kind !== 'urgent' || o.due !== undefined || o.answer !== undefined) return o
  const s = await step($, `read whether the urgent patch for ${clip(o.shown)} merged`, 'the deeper fix after it is still waiting to be offered', async () => {
    const mergedSince = (p: Pass | undefined) => p?.ended?.why === 'merged' && Date.parse(p.ended.at) >= Date.parse(o.at)
    const pass = await passOf($, o.subject, o.lasting, o.session)
    if (mergedSince(pass)) return await markDue($, o, 'merged', pass?.ended?.pr, pass?.ended?.at)
    const records = await handedUrgent($, o.id)
    // A record that does not read stays in the store for good and is met by every waiting patch at
    // every start and turn end, so each one is said once a session, by whichever patch meets it
    // first; where gh is asked about the same records after this, it is passed over unsaid.
    for (const r of await untold($, records.unread))
      await fault(
        $,
        `read a record of what an agent branch is built under, while looking for one built under the urgent patch for ${clip(o.shown)}`,
        `if it is one of that patch's, that branch's merge does not make the deeper fix after it due, and this is said once a session for this record`,
        new Error(r.why),
      )
    for (const h of records.handed) {
      const built = await passOf($, h.subject, h.lasting, h.session)
      if (urgentPassOf(built, h) && mergedSince(built)) return await markDue($, o, 'merged', built?.ended?.pr, built?.ended?.at)
    }
    return o
  })
  return 'said' in s ? o : s.value
}

// What is it live's newest card in this session says of a pull request; false where it is not loaded.
async function isLive($: EngineInterface, repo: string, pr: number): Promise<boolean> {
  try {
    return (await ($ as unknown as { isItLive: Live }).isItLive.verdict({ repo, pr }))?.state === 'live'
  } catch (err) {
    if (missingOf(err)?.noun === 'isItLive') return false
    throw err
  }
}

// How gh begins what it says of a checkout that has no GitHub remote for it to ask about.
const GH_NO_REMOTE = /^no git remotes found\b/
const GH_NO_GITHUB_REMOTE = /^none of the git remotes configured for this repository point to a known GitHub host\b/

/**
 * Why GitHub can never be asked about a checkout, from what gh said when it failed and from what
 * git lists as the checkout's remotes (null where git was not asked). Null is every other
 * failure: one that may pass, and one nothing here can place.
 */
const remotelessOf = (ghSaid: string, remotes: { exitCode: number; stdout: string } | null): Remoteless | null => {
  const said = ghSaid.trim()
  if (GH_NO_REMOTE.test(said) || (remotes !== null && remotes.exitCode === 0 && remotes.stdout.trim() === '')) return 'no-remote'
  return GH_NO_GITHUB_REMOTE.test(said) ? 'no-github-remote' : null
}

// What git lists as a checkout's remotes.
async function remotesAt($: EngineInterface, main: string): Promise<{ exitCode: number; stdout: string }> {
  return ran($, ['git', '--no-optional-locks', '-C', main, 'remote'], { timeoutMs: GIT_MS })
}

/**
 * A checkout with no GitHub remote, said to Dan once for a question, which then keeps that it was
 * said. The line comes before the record of it, so no question is marked for a line Dan was not
 * shown. It answers the question as the store now holds it. Never throws.
 */
export async function remotelessSaid($: EngineInterface, o: Owed, why: Remoteless): Promise<Owed> {
  if (o.remoteless !== undefined) return o
  const shown = await step($, `say that the checkout of an urgent patch has no GitHub remote (${clip(o.shown)})`, 'it is said the next time GitHub is asked', async () => {
    await $.ui.log(
      `${GUARD_SAID} cannot ask GitHub whether the urgent patch for ${o.shown} merged: ${REMOTELESS_WHY[why](base(o.main))}. The deeper fix after it comes due only from a merge the guard sees itself, and this is said once. To settle it, tell the session to ask you about it.`,
    )
  })
  if ('said' in shown) return o
  const s = await step($, `keep on question ${o.id} that it said its checkout has no GitHub remote`, 'the same line is said again the next time GitHub is asked', async () => {
    const at = iso(await $.clock.now())
    const next = await changedOwed($, o.id, was => {
      if (was.kind !== 'urgent' || was.remoteless !== undefined || was.due !== undefined || was.answer !== undefined) return undefined
      // A question tied to its issue or asking from parts stays in the format that holds those, which holds this too.
      if (was.dispatched !== undefined || was.parts !== undefined) return { ...was, remoteless: { at, why } }
      return { ...was, v: REMOTELESS_FORMAT, remoteless: { at, why } }
    })
    const back = (await owedAt($, o.id)).owed
    if (next === undefined) return back ?? o
    if (back?.remoteless?.at !== at) throw new Error('the store did not keep it')
    await event($, 'owed-remoteless', { owed: o.id, why, subject: o.subject })
    return back
  })
  return 'said' in s ? o : s.value
}

// GitHub answered for a question kept as having no remote: it waits on a merge like any other
// again. It answers the question as the store now holds it. Never throws.
async function remoteFound($: EngineInterface, o: Owed): Promise<Owed> {
  if (o.remoteless === undefined) return o
  const s = await step($, `keep on question ${o.id} that GitHub answers for its checkout again`, 'it is still listed as one GitHub cannot be asked about', async () => {
    const next = await changedOwed($, o.id, was => {
      if (was.remoteless === undefined) return undefined
      const { remoteless: _said, ...rest } = was
      // The format of a tie or of parts is kept: the older one holds neither.
      if (was.dispatched !== undefined || was.parts !== undefined) return rest
      return { ...rest, v: OWED_FORMAT }
    })
    if (next === undefined) return (await owedAt($, o.id)).owed ?? o
    await event($, 'owed-remote-found', { owed: o.id, subject: o.subject })
    return next
  })
  return 'said' in s ? o : s.value
}

// A waiting urgent question, asked of GitHub: due where its branch has a pull request merged since
// the patch was declared, or an open one is it live says is live. A checkout with no GitHub remote
// is said once and kept on the question; every other failure to ask is the guard's own, said each
// time. Never throws.
async function sought($: EngineInterface, asked: Owed): Promise<Owed> {
  if (asked.kind !== 'urgent' || asked.due !== undefined || asked.answer !== undefined || asked.branch === null) return asked
  let o = asked
  const branch = asked.branch
  const s = await step($, `ask GitHub whether an urgent patch merged (${clip(asked.shown)})`, 'the deeper fix after it is still waiting to be offered', async () => {
    // Another account cannot give a checkout a remote, so gh's own word for that is not asked about again.
    const r = await askAnyAccount(
      (argv, env) => ran($, argv, { cwd: o.main, timeoutMs: GH_MS, ...(env ? { env } : {}) }),
      ['pr', 'list', '--head', branch, '--state', 'all', '--json', 'number,state,mergedAt,url', '--limit', '20'],
      f => remotelessOf(f.stderr, null) === null,
    )
    if ('failures' in r) {
      const said = r.failures[0]?.stderr ?? ''
      const why = remotelessOf(said, null) ?? remotelessOf(said, await remotesAt($, o.main))
      if (why !== null) return await remotelessSaid($, o, why)
      throw new Error(clip(said.trim().split('\n')[0] || 'gh gave no reason'))
    }
    const listed: unknown = JSON.parse(r.stdout)
    if (!Array.isArray(listed)) throw new Error("gh's answer does not read as a list of pull requests")
    o = await remoteFound($, o)
    const prs = listed.flatMap((p: unknown) => (isFields(p) && isCount(p.number) && typeof p.state === 'string' ? [{ number: p.number, state: p.state, mergedAt: p.mergedAt, url: p.url }] : []))
    const merged = prs.find(p => p.state === 'MERGED' && isTime(p.mergedAt) && Date.parse(p.mergedAt) >= Date.parse(o.at))
    if (merged !== undefined) return await markDue($, o, 'merged', merged.number, isTime(merged.mergedAt) ? merged.mergedAt : undefined)
    for (const p of prs.filter(p => p.state === 'OPEN')) {
      const repo = typeof p.url === 'string' ? await $.modkit.linkRepo({ link: p.url }) : null
      if (repo !== null && (await isLive($, repo, p.number))) return await markDue($, o, 'live', p.number)
    }
    // A branch an agent built the patch on, while its pass is still the one the claim kept.
    for (const h of (await handedUrgent($, o.id)).handed) {
      if (h.branch === null || !urgentPassOf(await passOf($, h.subject, h.lasting, h.session), h)) continue
      const b = await askAnyAccount(
        (argv, env) => ran($, argv, { cwd: h.main, timeoutMs: GH_MS, ...(env ? { env } : {}) }),
        ['pr', 'list', '--head', h.branch, '--state', 'all', '--json', 'number,state,mergedAt', '--limit', '20'],
      )
      if ('failures' in b) throw new Error(clip(b.failures[0]?.stderr.trim().split('\n')[0] || 'gh gave no reason'))
      const built: unknown = JSON.parse(b.stdout)
      if (!Array.isArray(built)) throw new Error("gh's answer does not read as a list of pull requests")
      const landed = built.find((p: unknown) => isFields(p) && isCount(p.number) && p.state === 'MERGED' && isTime(p.mergedAt) && Date.parse(p.mergedAt) >= Date.parse(o.at)) as { number: number; mergedAt: string } | undefined
      if (landed !== undefined) return await markDue($, o, 'merged', landed.number, landed.mergedAt)
    }
    return o
  })
  return 'said' in s ? o : s.value
}

// ---- A question noted, listed and held for ----

// The engine lists what a module keeps from the words of its reference, so the plugin is spelled out here.
const owedRef = { plugin: 'bigger-is-better', key: 'owed' } as const

// When the session's start asked GitHub about each question. The start alone writes it and the turn
// end alone writes the other key, so neither write can undo the other's.
const startRef = { plugin: 'bigger-is-better', key: 'owedStart' } as const

const timesIn = (kept: unknown): Record<string, number> => {
  const out: Record<string, number> = {}
  if (isFields(kept)) for (const [k, v] of Object.entries(kept)) if (typeof v === 'number') out[k] = v
  return out
}

const stateIn = (kept: unknown): BiggerIsBetterOwed => {
  const x = isFields(kept) ? kept : {}
  return { held: Array.isArray(x.held) ? x.held.filter((s): s is string => typeof s === 'string') : [], sought: timesIn(x.sought) }
}

// One due question handed to the morning report, once. Never throws.
async function noted($: EngineInterface, held: Owed, asks: MergeAsks): Promise<void> {
  if (held.noted !== undefined) return
  const o = await wordedOr($, held, asks)
  if (!hasWords(o)) return
  await step($, `note the question on ${o.id} for the morning report`, 'it is asked at a later turn end or session start instead', async () => {
    const { text, options } = recordedText(o)
    const r = await ($ as unknown as { scopeModes: Scope }).scopeModes.sleepNote({ kind: 'question', cwd: o.main, text, options, guard: MOD, owed: o.id })
    if (r?.isNoted !== true) return
    const at = iso(await $.clock.now())
    await changedOwed($, o.id, was => (was.noted !== undefined ? undefined : { ...was, noted: at }))
    await event($, 'owed-noted', { owed: o.id })
  })
}

// The repository the session stands in, by its main working tree; null outside any checkout.
async function mainAt($: EngineInterface, cwd: string): Promise<string | null> {
  return (await subjectAt($, cwd))?.main ?? null
}

/** What another feature has waiting on Dan in this repository at a session start: the lines to say, each count for the list's own line in the events file, and what that feature does once its lines have been said. */
export type Waiting = { lines: string[]; counts: Record<string, number>; said?: () => Promise<void> }

export async function listed($: EngineInterface, cwd: string, more: Waiting = { lines: [], counts: {} }): Promise<void> {
  await step($, 'list the questions it owes Dan at this start', 'they are not listed here, and a turn end is still held for one that is due', async () => {
    const all = await allOwed($)
    if (all.unread) await fault($, `read ${all.unread} of the questions it owes Dan`, 'what could not be read is not listed, held for or asked', new Error(all.why))
    const now = await $.clock.now()
    const open = all.owed.filter(o => o.answer === undefined)
    if (!open.length && !more.lines.length) return
    const here = await mainAt($, cwd)
    const mine = open.filter(o => o.main === here)
    if (!mine.length && !more.lines.length) return
    const fresh: Owed[] = []
    const asked: Record<string, number> = {}
    const told = new Set<string>()
    for (const o of mine) {
      let f = await passDue($, o)
      if (f.kind === 'urgent' && f.due === undefined && f.branch !== null && Object.keys(asked).length < SEEK_AT_ONCE) {
        asked[f.id] = now
        const before = f.remoteless
        f = await sought($, f)
        if (before === undefined && f.remoteless !== undefined) told.add(f.id)
      }
      fresh.push(f)
    }
    if (Object.keys(asked).length) await $.state.set(startRef, asked)
    const due = fresh.filter(o => o.due !== undefined)
    const waiting = fresh.filter(o => o.due === undefined && o.remoteless === undefined)
    const remoteless = fresh.filter(o => o.due === undefined && o.remoteless !== undefined)
    let said = false
    const asks = mergeAsks()
    if ((await scopeSays($, 'isAsleep')) === true) {
      for (const o of due) await noted($, o, asks)
    } else if ((await headlessOf($)) === false && (await scopeSays($, 'isAway')) !== true) {
      const repo = base(here ?? '')
      const listed: Owed[] = []
      for (const [i, o] of due.entries()) listed.push(o.kind === 'released' && i < LISTED_MAX ? await wordedOr($, o, asks) : o)
      if (listed.length) await $.ui.log(`${GUARD_SAID} has ${many(listed.length, 'question')} waiting on you in ${repo}: ${some(listed.map(o => named(o, now)))}. The session asks at the end of its first turn.`)
      if (waiting.length)
        await $.ui.log(
          `${GUARD_SAID} is waiting to see ${many(waiting.length, 'urgent patch', 'urgent patches')} merge in ${repo}: ${some(waiting.map(o => named(o, now)))}. The deeper fix is offered once it does. To settle one now, tell the session to ask you about it.`,
        )
      for (const line of more.lines) await $.ui.log(line)
      await more.said?.()
      const alone = remoteless.filter(o => !told.has(o.id))
      if (alone.length)
        await $.ui.log(
          `${GUARD_SAID} cannot ask GitHub about ${many(alone.length, 'urgent patch', 'urgent patches')} in ${repo}, where the checkout has no GitHub remote: ${some(alone.map(o => named(o, now)))}. The deeper fix after ${alone.length === 1 ? 'it' : 'each'} comes due only from a merge the guard sees itself. To settle ${alone.length === 1 ? 'it' : 'one'}, tell the session to ask you about it.`,
        )
      said = true
    }
    await event($, 'owed-listed', { repo: here, due: due.length, waiting: waiting.length, remoteless: remoteless.length, ...more.counts, said })
  })
}

// Whether another session has its dialog open on a question, read as the dialog's own refusal
// reads it, so a turn end is held for, and a batch holds, exactly the questions this session could
// ask. `own` keeps this session's process once ps has named it. A reading that failed is said, and
// the question is then treated like one nobody is asking, which `otherwise` says.
async function askedElsewhere($: EngineInterface, o: Owed, own: { process?: Process }, nowMs: number, otherwise = 'this turn end is held for it like one nobody is asking'): Promise<boolean> {
  const asking = o.asking
  if (asking === undefined) return false
  const read = await step($, `read whether the question on ${o.id} is being asked in another session`, otherwise, async () => {
    own.process ??= await ownProcess($)
    return (await stillOpen($, asking, own.process, nowMs)).open
  })
  return 'value' in read && read.value
}

// What a turn's end is held with, or nothing. A question is this session's where the session made
// it or stands in its repository. `asleep` is the hook's own reading of the sleep predicate, asked
// only once a question is due: asleep, a due one is noted and nothing is held. A hold needs a
// start that said somebody is at the prompt, and Dan not away. `chained` is a turn end that follows
// a held one: a question held for earlier in that chain is not held for again.
async function turnEnd($: EngineInterface, chained: boolean, asleep: () => Promise<boolean>): Promise<string | undefined> {
  const all = await allOwed($)
  if (all.unread) await event($, 'owed-unread', { count: all.unread, why: clip(all.why) })
  const open = all.owed.filter(o => o.answer === undefined)
  const state = stateIn((await $.state.get(owedRef)).value)
  const before = chained ? state.held : []
  if (!open.length) {
    if (state.held.length || Object.keys(state.sought).length) await $.state.set(owedRef, { held: [], sought: {} })
    return undefined
  }
  const session = await $.session.id()
  const here = await mainAt($, await $.session.cwd())
  const fresh: Owed[] = []
  for (const o of open.filter(o => o.session === session || o.main === here)) fresh.push(await passDue($, o))
  const now = await $.clock.now()
  const due = fresh.filter(o => o.due !== undefined)
  const atStart = timesIn((await $.state.get(startRef)).value)
  const seek = fresh.filter(o => o.kind === 'urgent' && o.due === undefined && o.branch !== null && now - (state.sought[o.id] ?? atStart[o.id] ?? 0) >= SEEK_EVERY_MS).slice(0, SEEK_AT_ONCE)
  const soughtAt: Record<string, number> = {}
  for (const o of fresh) {
    const at = seek.includes(o) ? now : state.sought[o.id]
    if (at !== undefined) soughtAt[o.id] = at
  }
  let held = before
  let block: string | undefined
  if (due.length) {
    const asks = mergeAsks()
    if (await asleep()) {
      for (const o of due) await noted($, o, asks)
    } else if ((await headlessOf($)) === false && (await scopeSays($, 'isAway')) !== true) {
      // One that cannot be put into words is not held for: its failure was said, and it is tried again at the next turn end.
      // Neither is one Dan is being asked in another session, whose dialog here would be refused:
      // it is held for at the first turn end after that dialog stops counting as open.
      const hold: Owed[] = []
      const elsewhere: string[] = []
      const own: { process?: Process } = {}
      for (const o of due.filter(o => !before.includes(o.id))) {
        if (await askedElsewhere($, o, own, now)) {
          elsewhere.push(o.id)
          continue
        }
        const w = await wordedOr($, o, asks)
        if (hasWords(w)) hold.push(w)
      }
      if (elsewhere.length) await event($, 'owed-not-held', { owed: elsewhere, why: 'asked-elsewhere' })
      if (hold.length) {
        held = [...before, ...hold.map(o => o.id)].slice(-HELD_MAX)
        // Two or more that ask whether to build a bigger version next are asked as one picker (#4561).
        const rows = hold.filter(o => batchRowOf(o) !== undefined)
        const together = rows.length > 1 ? rows : []
        const single = hold.filter(o => !together.includes(o))
        const each = `call AskUserQuestion with exactly the input on the line under it and nothing beside it. The words are the guard's own, and only his choice in the dialog closes one.${single.some(o => wants(o) !== undefined) ? ` ${OR_RECOMMEND}` : ''}\n${callsFor(single, now)}`
        const asOne = `${together.length} of them ask whether to build a bigger version of a job that went ahead as asked: ask them together: call ${loadFirst(BATCH_TOOL)} with "bigger" (the ids whose bigger version you recommend building next, or an empty list) and "why" (one line of why), and ask only where it hands an input back: the rows his standing answer took are not asked. They are:\n${together.map(o => `${o.id}: ${batchRowOf(o)?.job ?? ''}`).join('\n')}`
        block = `${GUARD_SAID} owes Dan ${many(hold.length, 'question')} before this turn ends. ${together.length ? `${asOne}${single.length ? `\nAsk each of the other ${single.length} now: ${each}` : ''}` : `Ask each one now: ${each}`}`
        await event($, 'owed-held', { owed: hold.map(o => o.id) })
      }
    }
  }
  await $.state.set(owedRef, { held, sought: soughtAt })
  if (seek.length)
    $.clock.after(0, () => {
      void (async () => {
        for (const o of seek) await sought($, o)
      })()
    })
  return block
}

// ---- The tools ----

// What follows the guard's own failure line in a refusal. `unkept` leaves it off on a Claude Code
// too old, which no second send can mend.
const AGAIN = 'Send it again, and if it fails again tell Dan.'

// The subject a tool's path stands in with no pass from Dan's own answer on it, or the answer that refuses the call.
async function placedUnanswered($: EngineInterface, path: string, tool: 'urgent' | 'release', called: string): Promise<{ subject: Subject } | Answer> {
  const read = await step($, `read which branch this ${called} is for`, 'nothing was recorded', async () => {
    const subject = await subjectAt($, path)
    let standing: Pass | undefined
    if (subject !== null) {
      const found = await passFor($, subject)
      if ('pass' in found && found.pass.from === 'dan') standing = found.pass
    }
    return { subject, standing }
  })
  if ('said' in read) return unkept(read, AGAIN)
  const { subject, standing } = read.value
  if (subject === null) return refused($, tool, 'no-checkout', `${clip(path)} is in no git checkout. The guard judges only changes inside one, so there is nothing to record ${tool === 'urgent' ? 'an urgent patch' : 'a release'} for.`)
  // Asked before the standing pass is judged: a path not on disk was placed in the checkout above it, whose pass is another job's.
  const gone = await notOnDisk($, path, tool, called)
  if (gone !== undefined) return gone
  if (standing !== undefined) return refused($, tool, 'claimed', under(subject, standing, tool), { subject: subject.key })
  return { subject }
}
const under = (subject: Subject, standing: Pass, tool: 'urgent' | 'release'): string =>
  `${subject.shown} is already being built under ${standing.offer !== undefined ? `Dan's pick (offer ${standing.offer})` : "a pass from Dan's own answer"}, and ${tool === 'urgent' ? 'an urgent pass' : 'a release'} never replaces his answer. Carry on under that pass.`

const idFor = (callId: unknown, nowMs: number): string => (typeof callId === 'string' && OFFER_ID.test(callId) ? callId : `w${nowMs.toString(36)}`)

// Takes back a question written for a pass that was then not kept. Never throws.
async function unkeepOwed($: EngineInterface, id: string, version: number, what: string): Promise<void> {
  await step($, `take back the question it wrote for ${what}`, `question ${id} may be asked of Dan with no pass behind it`, async () => {
    if (!(await storeRemove($, keyOf(id), version))) throw new Error('it had changed since it was written')
  })
}

async function takeUrgent($: EngineInterface, input: Record<string, unknown>, callId: unknown, agent: string | null): Promise<Answer> {
  if (agent !== null) return refused($, 'urgent', 'subagent', `Only the main session declares an urgent patch. ${SUBAGENT}`, { agent })
  const problem = urgentProblem(input)
  if (problem !== undefined) return refused($, 'urgent', 'input', problem)
  const broken = (input.broken as string).trim()
  const at = await placedUnanswered($, input.path as string, 'urgent', 'urgent patch')
  if (!('subject' in at)) return at
  const { subject } = at
  const now = await $.clock.now()
  const session = await $.session.id()
  const headless = await headlessOf($)
  // The question first: a patch declared again for the same branch keeps the one it has, with the
  // newer words. One a dispatch has tied to an issue stays that patch's, so a new question is kept;
  // so is one whose format cannot take a tie, which no dispatch could be made under. The tie is
  // read again inside the versioned write, so a dispatch tying it meanwhile keeps its words.
  const owing = await step($, 'keep the record that a deeper fix is owed', 'no urgent pass was given', async (): Promise<{ id: string; written?: number }> => {
    const waits = (o: Owed): boolean => o.kind === 'urgent' && o.due === undefined && o.answer === undefined && o.dispatched === undefined
    const again = (await allOwed($)).owed.find(o => waits(o) && o.subject === subject.key && o.session === session && takesTie(o))
    // One already asking in words asks in the newer ones.
    const rebroken = (was: Owed): Owed => {
      const next = { ...was, broken }
      return was.parts === undefined ? next : (wordedAs(next, urgentCalled(next), urgentParts(next)) ?? next)
    }
    const reused = again === undefined ? undefined : await changedOwed($, again.id, was => (waits(was) ? rebroken(was) : undefined))
    if (reused !== undefined) return { id: reused.id }
    const id = idFor(callId, now)
    return { id, written: await keepOwed($, { v: OWED_FORMAT, id, kind: 'urgent', subject: subject.key, main: subject.main, branch: subject.branch, lasting: subject.lasting, shown: subject.shown, at: iso(now), session, headless, broken }) }
  })
  if ('said' in owing) return unkept(owing, AGAIN)
  const { id, written } = owing.value
  // A pass that is not kept takes back the question written for it first, and only then is the failure said.
  const keeping = await step($, 'keep the pass for this urgent patch', 'no urgent pass was given', async () => {
    try {
      return await passKept($, subject, {
        v: PASS_FORMAT,
        subject: subject.key,
        kind: 'exempt',
        from: 'tool',
        at: iso(now),
        session,
        headless,
        agent: null,
        lasting: subject.lasting,
        used: iso(now),
        kindOfWork: 'bug fix',
        exempt: { reason: URGENT_REASON, why: broken, files: [], lines: 0 },
      })
    } catch (err) {
      if (written !== undefined) await unkeepOwed($, id, written, 'this urgent patch')
      throw err
    }
  })
  if ('said' in keeping) return unkept(keeping, AGAIN)
  const kept = keeping.value
  if ('standing' in kept) {
    if (written !== undefined) await unkeepOwed($, id, written, 'this urgent patch')
    return refused($, 'urgent', 'claimed', under(subject, kept.standing, 'urgent'), { subject: subject.key })
  }
  await $.ui.log(`Urgent patch, with no bigger version offered first: ${bare(broken)}. For ${subject.shown}. The deeper fix is offered to you once the patch merges.${subject.lasting ? '' : ' The pass is for this session only.'}`)
  await logged(
    $,
    DECISIONS,
    'owed',
    { owed: id, owedKind: 'urgent', broken, subject: subject.key, lasting: subject.lasting, ...(written === undefined ? { again: true } : {}) },
    'write the decisions line for the deeper fix this patch owes',
    `the question stands in the guard's store and is missing from ${DECISIONS}`,
  )
  await logged(
    $,
    DECISIONS,
    'exempt',
    { reason: URGENT_REASON, why: broken, kindOfWork: 'bug fix', subject: subject.key, lasting: subject.lasting, owed: id, ...replacedSaid(replacedBy(kept)) },
    'write the decisions line for this urgent patch',
    `the pass stands in the guard's store and is missing from ${DECISIONS}`,
  )
  return {
    result: `Recorded for ${subject.shown}: the urgent pass stands, and Dan was shown a line with what is broken. Patch what is broken and no more. The deeper fix is owed to him as question ${id}: the guard asks once it sees this patch merge, or its is it live card say live, never when you say so.`,
  }
}

async function takeRelease($: EngineInterface, input: Record<string, unknown>, callId: unknown, agent: string | null): Promise<Answer> {
  if (agent !== null) return refused($, 'release', 'subagent', `Only the main session releases a job. ${SUBAGENT}`, { agent })
  const problem = releaseProblem(input)
  if (problem !== undefined) return refused($, 'release', 'input', problem)
  const offer = input.offer as string
  const read = await step($, `read offer ${offer}`, 'nothing was released', () => storedOffer($, offer))
  if ('said' in read) return unkept(read, AGAIN)
  const s: Stored | undefined = read.value
  const session = await $.session.id()
  if (s === undefined) return refused($, 'release', 'unknown-offer', `No offer is stored under ${offer}. A job is released only once its offer is stored: make the offer with ${OFFER_TOOL} first.`, { offer })
  if (s.state === 'picked') return refused($, 'release', 'answered', `Offer ${offer} was already answered by Dan, so there is nothing to release: claim it with ${CLAIM_TOOL} and build what he chose.`, { offer })
  if (s.state === 'declined')
    return refused($, 'release', 'declined', `Offer ${offer} was closed with no pick: Dan does not accept that there is no bigger version. Work out a bigger version and make a new offer with ${OFFER_TOOL}.`, { offer })
  if (s.session !== session) return refused($, 'release', 'another-session', `Offer ${offer} was made in another session, and a release passes a job this session offered. Make the offer again here with ${OFFER_TOOL}.`, { offer })
  const who = await releaseAbsence($)
  if (who.away)
    return refused(
      $,
      'release',
      'away-at-the-prompt',
      `Scope modes says Dan is away, and this session is at the prompt, so nothing is released: until scope modes takes that switch from Dan alone (${AWAY_ISSUE}), only a session with nobody at the prompt counts as away. Leave the offer waiting for his pick, and carry on with work that needs none.`,
      { offer, read: who.read },
    )
  if (who.absent === null)
    return refused($, 'release', 'at-the-prompt', `Dan is at the prompt, so nothing is released: ask him with the call the offer tool handed over, and build what he picks. What the guard read: ${who.read}.`, { offer, read: who.read })
  const absent = who.absent
  const at = await placedUnanswered($, input.path as string, 'release', 'release')
  if (!('subject' in at)) return at
  const { subject } = at
  const now = await $.clock.now()
  const asked = s.offer.asked.what
  // The question first, due from the start: a job released again keeps the one it has.
  const owing = await step($, 'keep the question this release owes Dan', 'nothing was released', async (): Promise<{ id: string; written?: number }> => {
    const again = (await allOwed($)).owed.find(o => o.kind === 'released' && o.offer === offer && o.subject === subject.key && o.answer === undefined)
    if (again !== undefined) return { id: again.id }
    const id = idFor(callId, now)
    const written = await keepOwed($, {
      v: OWED_FORMAT,
      id,
      kind: 'released',
      subject: subject.key,
      main: subject.main,
      branch: subject.branch,
      lasting: subject.lasting,
      shown: subject.shown,
      at: iso(now),
      session,
      headless: who.headless,
      offer,
      absent,
      asked,
      ...('bigger' in s.offer ? { bigger: s.offer.bigger.what, promises: s.offer.bigger.promises.text } : { basis: s.offer.noBigger.basis }),
      due: { at: iso(now), by: 'released' },
    })
    return { id, written }
  })
  if ('said' in owing) return unkept(owing, AGAIN)
  const { id, written } = owing.value
  // A pass that is not kept takes back the question written for it first, and only then is the failure said.
  const keeping = await step($, 'keep the pass for this release', 'nothing was released', async () => {
    try {
      return await passKept($, subject, {
        v: PASS_FORMAT,
        subject: subject.key,
        kind: 'released',
        from: 'tool',
        at: iso(now),
        session,
        headless: who.headless,
        agent: null,
        lasting: subject.lasting,
        used: iso(now),
        kindOfWork: s.offer.kindOfWork,
        whatItIsFor: s.offer.whatItIsFor,
      })
    } catch (err) {
      if (written !== undefined) await unkeepOwed($, id, written, 'this release')
      throw err
    }
  })
  if ('said' in keeping) return unkept(keeping, AGAIN)
  const kept = keeping.value
  if ('standing' in kept) {
    if (written !== undefined) await unkeepOwed($, id, written, 'this release')
    return refused($, 'release', 'claimed', under(subject, kept.standing, 'release'), { subject: subject.key })
  }
  const waits = 'bigger' in s.offer ? 'The bigger version waits as a question for your return.' : 'Whether to look for a bigger version waits as a question for your return.'
  await $.ui.log(`Built as asked ${ABSENT_NOW[absent]}, with no pick of yours: ${bare(asked)}. For ${subject.shown}, offer ${offer}. ${waits}`)
  await logged(
    $,
    DECISIONS,
    'owed',
    { owed: id, owedKind: 'released', offer, absent, subject: subject.key, lasting: subject.lasting, ...(written === undefined ? { again: true } : {}) },
    'write the decisions line for the question this release owes',
    `the question stands in the guard's store and is missing from ${DECISIONS}`,
  )
  await logged(
    $,
    DECISIONS,
    'released',
    { offer, owed: id, absent, read: who.read, kindOfWork: s.offer.kindOfWork, whatItIsFor: s.offer.whatItIsFor, subject: subject.key, lasting: subject.lasting, ...replacedSaid(replacedBy(kept)) },
    'write the decisions line for this release',
    `the release stands in the guard's store and is missing from ${DECISIONS}`,
  )
  return {
    result: `Released for ${subject.shown} ${ABSENT_NOW[absent].replace('you are', 'Dan is')}: build the version Dan asked for (${bare(asked)}) and nothing of the bigger one. This is no pick of his: offer ${offer} still waits, and the guard asks him on his return, as question ${id}, whether to go on to a bigger version.`,
  }
}

// ---- The guard's own question ----

type AskInput = { questions?: unknown; answers?: unknown; metadata?: { source?: unknown } }
type AskResult = { answers?: Record<string, unknown>; questions?: { question?: unknown }[]; afkTimeoutMs?: unknown }
// ---- The session's recommendation, and what Dan types in place of choosing ----

/** The calendar day of a time in this Mac's own time zone, as YYYY-MM-DD: the day Dan's clock shows. */
export const dayOf = (ms: number): string => {
  const d = new Date(ms)
  const two = (n: number) => String(n).padStart(2, '0')
  return `${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())}`
}

// How much of one typed entry the store keeps, in whole characters, before the cut mark.
const TYPED_KEPT = 300
// What Dan typed as the store keeps it: whole, or its first TYPED_KEPT characters and the cut mark.
// Counted in characters, so one of two UTF-16 code units is never cut in half.
const typedCut = (flat: string): string => {
  const chars = Array.from(flat)
  return chars.length > TYPED_KEPT ? `${chars.slice(0, TYPED_KEPT).join('')}${CUT_MARK}` : flat
}

const oneLine = (v: unknown): v is string => typeof v === 'string' && v.trim() !== '' && !/[\r\n]/.test(v)
const answersSaid = (p: Asked): string => p.answers.map(a => `"${a.chose}" for ${a.label}`).join(', ')

type Recommending = { question: string; why: string; reply?: string; recommend: string }

/** Why an input is no recommendation, judged before the question is read, or undefined. */
export const recommendProblem = (input: Record<string, unknown>): string | undefined => {
  const faults = [
    ...strangers(input, RECOMMEND_SCHEMA, 'recommend'),
    ...(typeof input.question === 'string' && OFFER_ID.test(input.question) ? [] : ['"question" must be the id of a question the guard owes Dan']),
    ...(oneLine(input.why) ? [] : ['"why" must be one line that says why you recommend that answer']),
    ...(input.reply === undefined || oneLine(input.reply) ? [] : ['"reply" must be one line that answers what Dan typed']),
    ...(typeof input.recommend === 'string' && input.recommend ? [] : ['"recommend" must name the answer you recommend']),
  ]
  return faults.length ? refusal('recommendation', faults) : undefined
}

// The question with the session's recommendation on it, at its next wording number, or why it takes
// none as it stands. Pure, so the write judges the question it read and not an earlier reading.
const recommendedOn = (was: Owed, x: Recommending, at: string, session: string): { next: Owed } | { why: string; deny: string } => {
  const id = was.id
  if (was.answer !== undefined) return { why: 'answered', deny: `The question on ${id} was already answered: ${whoChose(was.answer)} ${labelOf(was, was.answer.chose)}. It takes no recommendation.` }
  const p = was.parts
  if (p === undefined)
    return was.worded === undefined
      ? { why: 'unworded', deny: `The question on ${id} could not be put into words, so it takes no recommendation and nothing was recorded. Tell Dan so in one line.` }
      : { why: 'not-from-parts', deny: `The question on ${id} is asked as it is worded and takes no recommendation. Ask him now with AskUserQuestion and exactly this input: ${callFor(was)}` }
  const picked = p.answers.find(a => a.chose === x.recommend)
  if (picked === undefined) return { why: 'input', deny: refusal('recommendation', [`"recommend" must be one of its answers: ${answersSaid(p)}`]) }
  const newest = p.typed.at(-1)
  const waits = newest !== undefined && newest.reply === undefined
  if (waits && x.reply === undefined)
    return { why: 'no-reply', deny: refusal('recommendation', [`Dan typed at it and his words have no reply yet, so "reply" must be one line that answers them${newest.words !== undefined ? `: "${clip(newest.words, 200)}"` : ''}`]) }
  if (!waits && x.reply !== undefined) return { why: 'no-typed', deny: refusal('recommendation', ['Dan typed nothing at it that waits for a reply, so leave "reply" out']) }
  if (!waits && p.recommend !== undefined && p.lastAsked?.wording === p.wording) {
    const stands = p.answers.find(a => a.chose === p.recommend?.chose)?.label ?? p.recommend.chose
    return {
      why: 'asked',
      deny: `The question on ${id} was asked with your recommendation of ${stands}, and Dan has not answered. It is not recommended again until he types at it. Ask him again with AskUserQuestion and exactly this input: ${callFor(was)}`,
    }
  }
  const typed = waits && x.reply !== undefined ? [...p.typed.slice(0, -1), { ...newest, reply: { at, text: x.reply.trim() } }] : p.typed
  const made = asked({ ...p, typed, recommend: { chose: picked.chose, why: x.why.trim(), at, session }, wording: p.wording + 1 })
  if ('fault' in made) return { why: 'unworded', deny: `${made.fault} Nothing was recorded.` }
  const cuts = sessionCuts(made.asked)
  if (cuts.length) {
    const said = cuts.map(c =>
      c.part === 'why'
        ? `"why" is cut to its one row beside the answer's label, so Dan would not read it whole. Shorten it to ${c.room} characters or fewer`
        : `"reply" is cut to its one row, so Dan would not read it whole. Shorten it to ${c.room} characters or fewer`,
    )
    return { why: 'cut', deny: refusal('recommendation', said) }
  }
  return { next: { ...was, parts: made.asked } }
}

async function takeRecommend($: EngineInterface, input: Record<string, unknown>, agent: string | null): Promise<Answer> {
  const no = async (why: string, deny: string, rest: Record<string, unknown> = {}): Promise<Answer> => {
    await event($, 'recommend-refused', { why, ...rest })
    return { deny }
  }
  if (agent !== null) return no('subagent', `Only the main session recommends an answer to Dan. ${SUBAGENT}`, { agent })
  const problem = recommendProblem(input)
  if (problem !== undefined) return no('input', problem)
  const x = input as Recommending
  const id = x.question
  let refusedAs: { why: string; deny: string } | undefined
  // A recommendation is given for words the session has read, so one that arrives as the question
  // is put into words, or into other words, is not kept.
  let wordedNow: { owed: Owed; first: boolean } | undefined
  const kept = await step($, `keep the recommendation on ${id}`, 'nothing was recorded', async () => {
    const held = (await owedAt($, id)).owed
    if (held !== undefined) {
      const w = await ownWorded($, held)
      if (w.wrote) {
        wordedNow = { owed: w.owed, first: held.parts === undefined }
        return undefined
      }
    }
    const at = iso(await $.clock.now())
    const session = await $.session.id()
    const next = await changedOwed($, id, was => {
      const r = recommendedOn(was, x, at, session)
      if ('next' in r) return r.next
      refusedAs = r
      return undefined
    })
    if (next === undefined) return undefined
    const back = (await owedAt($, id)).owed
    if (back?.parts?.recommend?.at !== at || back.parts.wording !== next.parts?.wording) throw new Error('the store did not keep it')
    return back
  })
  if ('said' in kept) return unkept(kept, AGAIN)
  if (wordedNow !== undefined)
    return no(
      'worded-now',
      `The question on ${id} was ${wordedNow.first ? 'put into words' : 'worded again'} just now, from what its job holds, so your recommendation was for words Dan will not read and nothing was recorded. ${recommendFirst(wordedNow.owed, 'recommendation')}`,
      { owed: id },
    )
  if (refusedAs !== undefined) return no(refusedAs.why, refusedAs.deny, { owed: id })
  const back = kept.value
  if (back?.parts?.recommend === undefined) return no('unknown', `No question is kept under ${id}. Nothing was recorded.`)
  const replied = x.reply !== undefined
  await event($, 'owed-recommended', { owed: id, chose: back.parts.recommend.chose, wording: back.parts.wording, reply: replied, ...(back.parts.step !== undefined ? { step: back.parts.step } : {}) })
  const label = back.parts.answers.find(a => a.chose === back.parts?.recommend?.chose)?.label ?? back.parts.recommend.chose
  const settled = await settledResult($, back)
  if (settled !== undefined) return { result: settled }
  return { result: `Kept on ${id}: your recommendation of ${label}${replied ? ', with your reply to what Dan typed' : ''}. ${askSaid(back)}` }
}

type Untaken = 'typed' | 'no-standing-answer' | 'answer' | 'built-unknown' | 'merge-unknown' | 'asked' | 'batched' | 'asked-in-batch' | 'offer-unread' | 'offer-answered' | 'offer-changed' | 'offered-line-missing' | 'offered-line-unread' | 'offer-replaces' | 'conditions'
type Taken = { standing: StandingAnswer; shows: string; listed: string; machineTime: boolean }

const versionMeant = (o: Owed, chose: string): VersionName | undefined =>
  o.parts === undefined || o.parts.answers.some(a => a.chose === AS_ASKED) ? undefined : chose === 'bigger' ? 'bigger' : chose === 'keep' ? 'asked' : undefined

const sameJob = (o: Owed, offer: Stored['offer']): boolean => offer.asked.what === o.asked && ('bigger' in offer ? offer.bigger.what === o.bigger : o.bigger === undefined && offer.noBigger.basis === o.basis)

const offeredSaid = (line: Record<string, unknown>, offer: Stored['offer']): { sentTo?: SentTo; costKinds?: CostKinds; replaces: boolean } | undefined => {
  if (line.kindOfWork !== offer.kindOfWork || line.whatItIsFor !== offer.whatItIsFor) return undefined
  const sentTo = SENT_TO.find(s => s === line.sentTo)
  if (line.sentTo !== undefined && sentTo === undefined) return undefined
  const costs = costKindsKept(line.costKinds)
  if (costs === undefined) return undefined
  if (line.replaced !== undefined && !Array.isArray(line.replaced)) return undefined
  const replaces = line.replaces !== undefined || (Array.isArray(line.replaced) && line.replaced.some(r => !isFields(r) || r.what === 'pick'))
  return { ...(sentTo === undefined ? {} : { sentTo }), ...costs, replaces }
}

type Looked = { line: (offer: string) => Promise<Record<string, unknown> | undefined>; batched: () => Promise<ReadonlySet<string>> }

async function batchedRows($: EngineInterface): Promise<ReadonlySet<string>> {
  const ids = new Set<string>()
  const kept: [string, unknown][] = [
    ['the batch it keeps', (await $.state.get(batchRef)).value],
    ['the batch it last ended', (await $.state.get(endedRef)).value],
  ]
  for (const [what, held] of kept) {
    if (held === undefined || held === null) continue
    const batch = readBatch(held)
    if (batch === undefined) throw new Error(`what the guard holds as ${what} does not read as a batch, so the rows Dan was already asked in one are not known`)
    for (const row of batch.rows) ids.add(row.id)
    for (const id of batch.left?.ids ?? []) ids.add(id)
  }
  return ids
}

const lookedFor = ($: EngineInterface, offers: readonly string[]): Looked => {
  let lines: Promise<Map<string, Record<string, unknown>>> | undefined
  let rows: Promise<ReadonlySet<string>> | undefined
  return {
    line: async offer => (await (lines ??= offeredLines($, offers.includes(offer) ? offers : [offer]))).get(offer),
    batched: () => (rows ??= batchedRows($)),
  }
}

async function releaseTaken($: EngineInterface, o: Owed, chose: string, looked: Looked): Promise<{ job: string; version: VersionName; machineTime: string | undefined } | { not: Untaken }> {
  const version = versionMeant(o, chose)
  if (version === undefined || o.offer === undefined) return { not: 'answer' }
  if (o.parts?.facts.includes(COULD_NOT_TELL.unknown)) return { not: 'built-unknown' }
  if (o.parts?.facts.includes(COULD_NOT_TELL['merge-unknown'])) return { not: 'merge-unknown' }
  if (o.parts?.lastAsked !== undefined) return { not: 'asked' }
  if ((await looked.batched()).has(o.id)) return { not: 'batched' }
  if (o.askedInBatch !== undefined) return { not: 'asked-in-batch' }
  let stored: Stored | undefined
  try {
    stored = await storedOffer($, o.offer)
  } catch (err) {
    if (!(err instanceof OfferUnread)) throw err
  }
  if (stored === undefined) return { not: 'offer-unread' }
  if (stored.state !== 'pending') return { not: 'offer-answered' }
  if (!sameJob(o, stored.offer)) return { not: 'offer-changed' }
  const line = await looked.line(o.offer)
  if (line === undefined) return { not: 'offered-line-missing' }
  const said = offeredSaid(line, stored.offer)
  if (said === undefined) return { not: 'offered-line-unread' }
  if (said.replaces) return { not: 'offer-replaces' }
  if (!standingTakes(stored.offer, version, said.sentTo, said.costKinds)) return { not: 'conditions' }
  return { job: jobOf(o, saidBy(stored)), version, machineTime: machineTimeOf(stored.offer, version, said.costKinds) }
}

async function standingOn($: EngineInterface, o: Owed, chose: string, looked: Looked): Promise<Taken | undefined> {
  const p = o.parts
  if (p === undefined) return undefined
  const typed = p.typed.length > 0
  if (p.step !== undefined) {
    const standing = typed ? undefined : await standingFor($, 'results')
    if (standing === undefined) return undefined
    const answer = p.answers.find(a => a.chose === chose)
    return { standing, shows: `${answer?.label ?? chose}, for ${o.shown}: ${bare(answer?.does ?? 'it is recorded')}`, listed: '', machineTime: false }
  }
  if (o.kind !== 'released') return undefined
  const none = async (why: Untaken): Promise<undefined> => {
    await event($, 'owed-standing-none', { owed: o.id, why })
    return undefined
  }
  if (typed) return none('typed')
  const standing = await standingFor($, 'versions')
  if (standing === undefined) return none('no-standing-answer')
  const read = await step($, `read whether Dan's standing answer takes the answer recommended on ${o.id}`, 'he is asked instead', () => releaseTaken($, o, chose, looked))
  if ('said' in read) return undefined
  if ('not' in read.value) return none(read.value.not)
  const { job, version, machineTime } = read.value
  const other = p.answers.find(a => a.chose !== chose)?.label ?? 'the one not taken'
  const decided = version === 'bigger' ? `the bigger version of ${job} is taken up as a new job, with an offer of its own first` : o.bigger !== undefined ? `the bigger version of ${job} is not built` : `no bigger version of ${job} is looked for`
  const costs = machineTime === undefined ? undefined : { said: bare(machineTime), whose: version === 'bigger' ? 'the bigger version' : 'the version built' }
  const shown = costs === undefined ? '' : ` ${version === 'bigger' ? 'Its recurring cost' : `The recurring cost of ${costs.whose}`} is machine time already paid for: ${costs.said}.`
  const listedToo = costs === undefined ? '' : `, and the machine time ${costs.whose} costs, ${costs.said}`
  return { standing, shows: `${decided}.${shown} Say so for the other answer, ${other}`, listed: `, with the answer not taken, ${other}${listedToo}`, machineTime: costs !== undefined }
}

const askedSince = (was: Owed, read: Owed): boolean =>
  was.askedInBatch?.at !== read.askedInBatch?.at || was.parts?.lastAsked?.at !== read.parts?.lastAsked?.at || was.parts?.typed.length !== read.parts?.typed.length

async function standingRecorded($: EngineInterface, o: Owed, chose: string, standing: StandingAnswer): Promise<Owed | undefined> {
  const held = await step($, `record what Dan's standing answer chose on ${o.id}`, 'he is asked instead', async () => {
    const at = iso(await $.clock.now())
    const session = await $.session.id()
    const next = await changedOwed($, o.id, was =>
      was.answer !== undefined || was.asking !== undefined || was.parts?.wording !== o.parts?.wording || askedSince(was, o) ? undefined : { ...was, answer: { at, session, chose, wording: was.parts?.wording, recommended: chose, ...byStanding(standing) } },
    )
    if (next === undefined) return undefined
    const back = (await owedAt($, o.id)).owed
    if (back?.answer?.chose !== chose || back.answer.at !== at) throw new Error('the store did not keep it')
    return back
  })
  if ('said' in held || held.value === undefined) return undefined
  await answerLine($, held.value, chose)
  return held.value
}

async function standingSettled($: EngineInterface, o: Owed, chose: string, looked: Looked = lookedFor($, [])): Promise<{ kept: Owed; listed: string; machineTime: boolean } | undefined> {
  const on = await standingOn($, o, chose, looked)
  if (on === undefined) return undefined
  const kept = await standingRecorded($, o, chose, on.standing)
  if (kept === undefined) return undefined
  await step($, `show Dan what was decided for him on ${o.id}`, 'the answer stands, and he was not shown the line', async () => $.ui.log(`Decided for you under your standing answer: ${on.shows}. Question ${o.id}.`))
  return { kept, listed: on.listed, machineTime: on.machineTime }
}

async function settledResult($: EngineInterface, o: Owed): Promise<string | undefined> {
  const chose = o.parts?.recommend?.chose
  if (o.parts === undefined || chose === undefined) return undefined
  const settled = await standingSettled($, o, chose)
  if (settled === undefined) return undefined
  const answer = o.parts.answers.find(a => a.chose === chose)
  const label = answer?.label ?? chose
  const then = chose === 'not-met' ? 'It is recorded as partly or not met, and what happens next is a question of its own, which you recommend an answer on.' : `So ${answer?.tells ?? 'it is recorded.'}`
  return `${whoChose(settled.kept.answer)} ${label}, as you recommended, so he is not asked. ${then} List it under "Decided for you" in your reply${settled.listed}. Recorded on ${o.id}.`
}

const settledTold = (done: readonly { o: Owed; chose: string; listed: string; machineTime: boolean }[]): string => {
  const first = done[0]
  if (first === undefined) return ''
  const n = done.length
  const rows = done.map(d => `${d.o.id}: ${labelOf(d.o, d.chose)}${d.listed}, so ${d.o.parts?.answers.find(a => a.chose === d.chose)?.tells ?? 'it is recorded.'}`)
  return `${whoChose(first.o.answer)} for ${many(n, 'question')}, as you recommended, so he is not asked ${n === 1 ? 'it' : 'them'}. ${rows.join(' ')} List each under "Decided for you" in your reply, with its answer not taken${done.some(d => d.machineTime) ? ' and the machine time its row names' : ''}.`
}

const rowsAndLeft = (b: Batch): string[] => [...b.rows.map(row => row.id), ...(b.left?.ids ?? [])]

async function askedInBatch($: EngineInterface, b: Batch, ids: readonly string[], typed: boolean): Promise<void> {
  for (const id of ids)
    await step($, `keep on ${id} that Dan was asked it in batch ${b.id}`, 'a later session holds no record that he was, and his standing answer can settle it there', async () => {
      const at = iso(await $.clock.now())
      const session = await $.session.id()
      await changedOwed($, id, was =>
        was.parts === undefined || was.answer !== undefined ? undefined : { ...was, askedInBatch: { at, session, batch: b.id, ...(typed || was.askedInBatch?.typed === true ? { typed: true as const } : {}) } },
      )
    })
}

// That a question built from parts is being asked now, at the wording it holds.
async function askedNow($: EngineInterface, id: string): Promise<void> {
  const at = iso(await $.clock.now())
  const session = await $.session.id()
  await changedOwed($, id, was => (was.parts === undefined || was.answer !== undefined ? undefined : { ...was, parts: { ...was.parts, lastAsked: { at, wording: was.parts.wording, session } } }))
}

// What Dan typed at a question built from parts, kept with the question and in no record file, and
// what the session is told to do next.
async function typedKept($: EngineInterface, ready: Ready, typed: string): Promise<string> {
  const { id, call } = ready
  const flat = typed.replace(/\s+/g, ' ').trim()
  const kept = await step($, `keep what Dan typed at the question on ${id}`, 'his words are not kept', async () => {
    const now = await $.clock.now()
    const entry: Typed = { at: iso(now), day: dayOf(now), words: typedCut(flat) }
    const next = await changedOwed($, id, was =>
      was.parts === undefined || was.answer !== undefined ? undefined : { ...was, parts: { ...was.parts, typed: [...was.parts.typed, { ...entry, wording: was.parts.wording }].slice(-TYPED_MAX) } },
    )
    if (next === undefined) return undefined
    const back = (await owedAt($, id)).owed
    if (back?.parts?.typed.at(-1)?.at !== entry.at) throw new Error('the store did not keep them')
    return back
  })
  const still = `the question on ${id} is still owed`
  const opened = `Dan typed "${clip(flat, 80)}" instead of choosing an answer, so no answer is recorded, and ${still}.`
  if ('said' in kept) return `${opened} ${kept.said} Tell him so in one line, answer what he said, then ask him again with the same call: AskUserQuestion with ${call}`
  const back = kept.value
  if (back === undefined) return `${opened} The question was answered or taken back while the dialog was open, so his words are not kept. Tell him so in one line.`
  await logged(
    $,
    DECISIONS,
    'owed-typed',
    { owed: id, owedKind: back.kind, subject: back.subject, ...(back.parts?.step !== undefined ? { step: back.parts.step } : {}), ...(back.offer !== undefined ? { offer: back.offer } : {}) },
    `write the decisions line for what Dan typed on ${id}`,
    `that he typed there is missing from ${DECISIONS}`,
  )
  let told = ''
  try {
    await $.modkit.typedAnswer({ guard: GUARD_SAID, typed: clip(flat, 80), still, again: 'ask him again once you have replied', kept: true })
  } catch (err) {
    told = ` Mod-kit could not tell him so (${msg(err)}), so tell him in one line.`
  }
  return `${opened} His words are kept with the question, on this Mac only, and open it when it is asked again.${told} ${recommendFirst(back, 'reply')}`
}

type Ready = { id: string; owed: Owed; own: Picker; call: string }
type Unready = { deny: string; why: string }

// The question a picker asks, by its source; undefined for a picker that is not one the guard owes.
const owedOf = (e: unknown): string | undefined => biggerOwed((e as AskInput | undefined)?.metadata?.source)

// What the guard must know before Dan is asked: the question, still open, and that the call holds
// the guard's own wording and nothing beside it.
async function readied($: EngineInterface, e: Record<string, unknown>, id: string): Promise<Ready | Unready> {
  const held = OFFER_ID.test(id) ? (await owedAt($, id)).owed : undefined
  if (held === undefined) {
    const session = await $.session.id()
    const here = await mainAt($, await $.session.cwd())
    const open = (await allOwed($)).owed.filter(o => o.answer === undefined && (o.session === session || o.main === here))
    const listed: Owed[] = []
    const asks = mergeAsks()
    for (const o of open.slice(0, LISTED_MAX)) listed.push(await wordedOr($, o, asks))
    const how = 'What waits here, each asked by calling AskUserQuestion with exactly the input on the line under it'
    const waits = open.length
      ? `${how}${listed.some(o => wants(o) !== undefined) ? `. ${OR_RECOMMEND}` : ':'}\n${callsFor([...listed, ...open.slice(LISTED_MAX)], await $.clock.now())}`
      : 'No question waits on Dan in this repository.'
    return { why: 'unknown', deny: `This source names no question ${GUARD} owes Dan. ${waits}` }
  }
  if (held.answer !== undefined) return { why: 'already-answered', deny: `The question on ${id} was already answered: ${whoChose(held.answer)} ${labelOf(held, held.answer.chose)}. It is not asked again.` }
  const owed = await wordedOr($, await passDue($, held))
  if (!hasWords(owed)) return { why: 'unworded', deny: `The question on ${id} could not be put into words, so nothing was asked and nothing is recorded. Tell Dan so in one line.` }
  const own = pickerOf(owed)
  const call = JSON.stringify(askInput(id, own))
  // Dan is asked a question built from parts only with the session's recommendation on it, and
  // after he typed only with a reply to his words.
  const want = wants(owed)
  if (want !== undefined) return { why: want === 'reply' ? 'typed-unreplied' : 'no-recommendation', deny: `Nothing was asked and nothing is recorded. ${recommendFirst(owed, want)}` }
  const args = toolArgs(e) as AskInput & Record<string, unknown>
  const again = `Nothing was asked and nothing is recorded. Call AskUserQuestion with ${HANDED} ${call}`
  if (args.answers !== undefined && (typeof args.answers !== 'object' || args.answers === null || Object.keys(args.answers).length > 0))
    return { why: 'prefilled', deny: `Ask Dan without answers already filled in: only his choice in the dialog decides this. ${again}` }
  if (!Object.keys(args).every(k => k === 'questions' || k === 'metadata' || k === 'answers') || !samePicker(args.questions, own))
    return {
      why: 'other-text',
      deny: `This is not the question ${GUARD} worded for ${id}. Dan's choice is recorded against the words he reads, so under this source only the guard's own wording is asked, with nothing sent beside it. ${again}`,
    }
  return { id, owed, own, call }
}

// ---- One dialog on a question at a time ----

// How the record of an open dialog is kept on a question: written with it, the question lies under
// ASKING_FORMAT, and written without it, under the format it rests in.
function dialogOn($: EngineInterface, id: string): Dialog<Owed> {
  return {
    read: async () => {
      const held = await owedAt($, id)
      return { now: held.owed, version: held.version }
    },
    asking: now => now.asking,
    write: async (now, asking, version) => {
      const next: Owed = asking === undefined ? atRest(now) : { ...now, asking }
      const why = unwritable(id, next)
      if (why !== undefined) throw new QuestionUnwritable(why)
      return storeWrite($, keyOf(id), asStored(next), version)
    },
  }
}

/**
 * The record that this session's dialog on a question is open, written before Dan is asked.
 * Answers a refusal where another session has its dialog open on the question, naming that
 * session, or where the question was answered or taken back since this call was checked: he is
 * not asked. Otherwise it answers the process the record names, for closedOn. The guard's own
 * failure never holds the dialog: it is said, and the dialog goes ahead with no record.
 */
async function openedOn($: EngineInterface, id: string): Promise<{ deny: string } | { own: Process | undefined }> {
  const opening = await step($, `record that the dialog on ${id} is open`, 'the dialog went ahead with no record of it, and another session can open one on the same question', () =>
    dialogOpened($, dialogOn($, id), now => now.answer === undefined),
  )
  if ('said' in opening) return { own: undefined }
  const opened = opening.value
  const again = 'a question still owed is asked then, and one already answered is refused naming his answer.'
  if ('elsewhere' in opened) {
    await event($, 'owed-ask-refused', { owed: id, why: 'asked-elsewhere', asking: opened.elsewhere })
    return { deny: elsewhereSaid(`the question on ${id}`, opened.elsewhere, opened.nowMs, again) }
  }
  if ('gone' in opened) {
    await event($, 'owed-ask-refused', { owed: id, why: 'changed' })
    return { deny: `The question on ${id} is no longer owed as it was when this call was checked: it was answered or taken back since. Nothing was asked and nothing is recorded. Send the same call again: ${again}` }
  }
  if (opened.lapsed !== undefined) await event($, 'asking-lapsed', { owed: id, ...opened.lapsed })
  return { own: opened.own }
}

// This session's record of an open dialog taken off a question, once the dialog is over with no
// answer written or its hook was cut. Never throws: a record it could not take off is said.
async function closedOn($: EngineInterface, id: string, own?: Process): Promise<void> {
  await step($, `clear the record that the dialog on ${id} is open`, LEFT_OPEN, () => dialogClosed($, dialogOn($, id), own))
}

// The decisions line for Dan's answer. `came` is what pickTold said came of an answer that names a
// version, so the line is written after it and its text never says a pick that was not recorded.
async function answerLine($: EngineInterface, o: Owed, chose: string, came?: Came): Promise<boolean> {
  return logged(
    $,
    DECISIONS,
    'owed-answered',
    {
      owed: o.id,
      owedKind: o.kind,
      chose,
      label: labelOf(o, chose),
      // A record answered under a version that kept no words of its question has none to write here.
      ...(hasWords(o) ? { question: answeredText(o, chose, came) } : {}),
      subject: o.subject,
      ...(o.offer !== undefined ? { offer: o.offer } : {}),
      // What the session recommended on the wording he answered, for the weekly review's count.
      ...(o.parts !== undefined ? { wording: o.answer?.wording ?? o.parts.wording, typed: o.parts.typed.length } : {}),
      ...(o.parts?.step !== undefined ? { step: o.parts.step } : {}),
      ...(o.answer?.recommended !== undefined ? { recommended: o.answer.recommended } : {}),
      ...(standingSince(o.answer) !== undefined ? { by: 'standing', standingSince: standingSince(o.answer) } : {}),
    },
    `write the decisions line for Dan's answer on ${o.id}`,
    `his answer stands in the guard's store and is missing from ${DECISIONS}`,
  )
}

// Dan's answer, read from the dialog's own result, the one place it comes from him.
async function recorded<R extends { readonly result?: unknown; readonly context?: readonly string[] }>($: EngineInterface, r: R, ready: Ready): Promise<R> {
  // The id is the one the picker's source named, never one read out of the stored value.
  const { id, owed, own, call } = ready
  const say = (said: string): R => ({ ...r, context: [...(r.context ?? []), said] })
  const out = (r.result ?? {}) as AskResult
  const waits = `the question on ${id} is still owed`
  if (out.afkTimeoutMs !== undefined) {
    await event($, 'owed-unanswered', { owed: id, why: 'closed-by-itself' })
    return say(`Dan did not answer: the dialog closed by itself while he was away, so nothing is recorded and ${waits}. Ask him again when he is back, with the same call.`)
  }
  const shown = out.questions?.[0]?.question
  const chosen = out.answers?.[typeof shown === 'string' ? shown : own.question] ?? out.answers?.[own.question]
  if (typeof chosen !== 'string' || !chosen.trim()) {
    await event($, 'owed-unanswered', { owed: id, why: 'empty' })
    return say(`Dan gave no answer, so nothing is recorded and ${waits}. Ask him again with the same call, or leave it for the next turn end.`)
  }
  const chose = choicesOf(owed).find(c => labelOf(owed, c) === chosen)
  if (chose === undefined) {
    // His own words are answered by the session and kept by no file of the guard's.
    await event($, 'owed-unanswered', { owed: id, why: 'typed' })
    if (owed.parts !== undefined) return say(await typedKept($, ready, chosen))
    const parts = { still: waits, again: `ask him again with the same call: AskUserQuestion with ${call}` }
    try {
      return say(await $.modkit.typedAnswer({ guard: GUARD_SAID, typed: chosen, ...parts }))
    } catch (err) {
      return say(`Dan typed "${clip(chosen, 80)}" instead of choosing, so nothing is recorded, and ${parts.still}; mod-kit could not tell him so (${msg(err)}). Tell him that in one line, answer what he said, then ${parts.again}.`)
    }
  }
  const recorded = await step($, `record Dan's answer on ${id}`, `his choice of ${chosen} is not recorded`, async () => {
    // The dialog answers with the question it drew. Other words there mean he read something the
    // guard did not word, and that choice is not one of this question.
    if (typeof shown === 'string' && shown !== own.question) throw new Error('the dialog answered for other words than the guard sent')
    const at = iso(await $.clock.now())
    const session = await $.session.id()
    const held = { stood: false }
    const next = await changedOwed($, id, was => {
      if (was.answer !== undefined) {
        // The same choice, of the question in the words this dialog drew, is recorded already and
        // stands as it was written. Any other answer there is never written over.
        held.stood = was.answer.chose === chose && hasWords(was) && pickerOf(was).question === own.question
        if (held.stood) return undefined
        // Both answers are named, so the same answer given twice can be told from two in the errors file.
        throw new Error(`the question was answered while this dialog was open (${whoChose(was.answer)} ${labelOf(was, was.answer.chose)}. The answer refused here is ${bare(chosen)}.)`)
      }
      // A question built from parts is answered at the wording it holds, the one this dialog drew,
      // and keeps which answer was recommended. An answered question has no dialog open on it, so
      // the write of his answer takes the record of one away.
      if (was.parts !== undefined) {
        if (pickerOf(was).question !== own.question) throw new Error('the question was worded again while this dialog was open')
        return { ...atRest(was), answer: { at, session, chose, wording: was.parts.wording, ...(was.parts.recommend !== undefined ? { recommended: was.parts.recommend.chose } : {}) } }
      }
      return { ...atRest(was), answer: { at, session, chose } }
    })
    if (next === undefined && !held.stood) throw new Error('the question is no longer in the store')
    const back = (await owedAt($, id)).owed
    if (back?.answer?.chose !== chose) throw new Error(`the store did not keep it: read back, the question ${back === undefined ? 'is gone' : 'holds no such answer'}`)
    return { kept: back, stood: held.stood }
  })
  if ('said' in recorded) {
    const unrecorded = `${recorded.said} Dan chose ${chosen}, and it is not recorded. Tell him so in one line`
    // A question built from parts can have been worded again while the dialog was open, so the
    // session is handed it as the store holds it now, never the call that was just refused.
    // Where it cannot be read again, the failure above is already said and the call he was asked with is handed back.
    const now = owed.parts === undefined ? undefined : (await owedAt($, id).catch(() => undefined))?.owed
    if (now !== undefined && now.answer === undefined && now.parts !== undefined) return say(`${unrecorded}; then ask him again as the question now stands. ${askSaid(now)}`)
    return say(`${unrecorded}; then, where the question is still owed, ask him again with the same call: AskUserQuestion with ${call}`)
  }
  const { kept, stood } = recorded.value
  if (stood) await event($, 'owed-answer-stood', { owed: id, chose })
  // The pick comes before the line for his answer, which says what came of it. A hook cut between
  // the two leaves the line to the catch, which reads what came of it from the store.
  const pick = await pickTold($, kept, chose, { label: chosen })
  // The write that stored an answer wrote its decisions line, so one that stood gets no second line here.
  if (!stood) await answerLine($, kept, chose, pick?.came)
  return say(`${pick?.told ?? tells(kept, chose)} Recorded on ${id}.${stood ? ' The question already held this answer of his when this dialog was answered, so nothing was written to it and it is not asked again.' : ''}`)
}

type Answered = { readonly result?: unknown; readonly context?: readonly string[]; readonly deny?: unknown; readonly isError?: unknown }

async function unfinished<E, R extends Answered>($: EngineInterface, e: E, next: ((e: E) => R | Promise<R>) & Caught): Promise<R> {
  const id = owedOf(e)
  const mine = id !== undefined && OFFER_ID.test(id)
  const named = mine ? await step($, `read the batch on ${id}`, `whether it names a batch is not known. For each row of one, ${LEFT_OPEN}`, () => batchNamed($, id)) : undefined
  const was = named !== undefined && 'value' in named ? named.value : undefined
  let batch = was
  // The rows of a batch read as ended had this session's record taken off before it was ended.
  let cleared = was?.ended === true
  let r: R
  try {
    r = await next(e)
  } finally {
    // The cut hook can end a batch it still kept while the dialog's result is replayed, and only a
    // batch still kept is asked again with the same call. So a kept one is read again, and one that
    // cannot be read again is taken as ended, which hands its rows to the batch tool. A batch only
    // taken as ended may still carry this session's record on its rows.
    if (mine && was?.ended === false) {
      const now = await step($, `read the batch on ${id} again`, 'whether the guard still keeps it is not known, and it is taken as ended', () => batchNamed($, id))
      const read = 'value' in now ? now.value : undefined
      batch = read ?? { b: was.b, ended: true }
      cleared = read?.ended === true
    }
    if (mine && !cleared) await closedOnEach($, batch !== undefined ? batch.b.rows.map(row => row.id) : [id])
  }
  if (r.deny !== undefined || r.isError || !mine) return r
  const say = (said: string): R => ({ ...r, context: [...(r.context ?? []), said] })
  const cut = new Error(cutWhy(next.error))
  const nothing = NOTHING_ON_IT
  if (batch !== undefined) return unfinishedBatch($, r, batch, cut)
  // A read that fails is said as the cut it follows, which is what left his answer unrecorded.
  const reading = async (): Promise<Owed | undefined> => {
    const kept: unknown = await $.store.get(keyOf(id))
    if (kept === undefined || kept === null) return undefined
    const read = readOwed(id, kept)
    if ('unread' in read) throw new Error(read.unread)
    return read.owed
  }
  const stored = await step($, `record Dan's answer on ${id}`, 'whether his answer is recorded is not known', () => reading().catch(() => Promise.reject(cut)))
  if ('said' in stored) return say(`${stored.said} ${nothing}, then send the same call again: a question still owed is asked again, and one already answered is refused naming his answer.`)
  const o = stored.value
  if (o === undefined || o.answer === undefined) {
    await event($, 'owed-unanswered', { owed: id, why: 'hook-cut' })
    if (o === undefined && named !== undefined && 'said' in named) {
      const said = await fault($, `record Dan's answer on ${id}`, `whether his answer is recorded is not known: the guard holds no question under that id`, cut)
      return say(`${said} ${nothing}, then call ${BATCH_TOOL} again and ask with the input it hands back, which leaves out every question that holds an answer of his.`)
    }
    const said = await fault($, `record Dan's answer on ${id}`, 'his answer is not recorded', cut)
    return say(`${said} ${nothing}, then ask him again with the same call.`)
  }
  const out = (r.result ?? {}) as AskResult
  const own = hasWords(o) ? pickerOf(o).question : ''
  const shown = out.questions?.[0]?.question
  const gave = out.answers?.[typeof shown === 'string' ? shown : own] ?? out.answers?.[own]
  const holds = labelOf(o, o.answer.chose)
  if (gave !== holds) {
    // The errors file names both answers, so the same answer given twice can be told from two.
    // Only the session is told words he typed, in the line below.
    const refused = typeof gave === 'string' && gave.trim() ? new Error(`${cut.message}, and the store already held ${holds}. ${refusedOf(gave, choicesOf(o).some(c => labelOf(o, c) === gave))}`) : cut
    const said = await fault($, `record Dan's answer on ${id}`, 'his answer in this dialog is not recorded', refused)
    return say(`${said} For the store holds ${holds} for ${id}, and this dialog answered ${typeof gave === 'string' && gave.trim() ? clip(gave, 80) : 'nothing the guard can read'}. ${nothing}, with both answers, and do what he then says.`)
  }
  // What came of an answer that names a version is read from the store before a missing line is
  // written, so the line says a pick only where the offer holds one.
  const pick = await pickTold($, o, o.answer.chose)
  let line: string
  try {
    const there = (await readRecords($, DECISIONS)).lines.some(l => l.owed === id && l.kind === 'owed-answered')
    line = there ? 'his answer was recorded before that' : (await answerLine($, o, o.answer.chose, pick?.came)) ? `his answer stands in the guard's store and its ${DECISIONS} line, which was missing, is now written` : `his answer stands in the guard's store and its ${DECISIONS} line is still missing`
  } catch {
    line = `his answer stands in the guard's store, and whether ${DECISIONS} holds its line could not be read`
  }
  const said = await fault($, `finish answering after Dan's answer on ${id}`, line, cut)
  return say(`${said} ${pick?.told ?? tells(o, o.answer.chose)}`)
}

// What the question's catch answers when the hook was cut before it passed the call on: the
// refusal every cut call gets. No dialog of this call's is open, so this session's record of one
// is taken off the question, or off each row of the batch, first.
async function unopened($: EngineInterface, e: unknown, cut: Caught): Promise<ToolCallResult> {
  await closedOnEach($, await dialogsOf($, e))
  return { deny: cutRefusal(GUARD, cut.error) }
}

// ---- The questions of one night, asked together (#4561) ----

const WHY_MAX = 100
export const BATCH_SCHEMA = {
  type: 'object',
  properties: {
    bigger: { type: 'array', items: { type: 'string' }, description: 'The ids of the questions whose bigger version you recommend building next: an empty list where you recommend leaving each as it stands.' },
    why: text(`One line of why you recommend that, at most ${WHY_MAX} characters. Dan reads it under the rows.`),
    choose: { type: 'boolean', description: 'True only once Dan chose to pick the rows himself: the rows are then asked as tick boxes, up to three to a picker, one picker after another.' },
  },
  required: ['bigger', 'why'],
} as const
export const BATCH_DESCRIPTION =
  'Word the keep or build bigger questions the guard owes Dan as one question, in place of one picker each: every job that went ahead as asked while he was gone and has a bigger version on offer, with how far each got. Up to three are tick boxes, more are one stated answer. It answers with the exact AskUserQuestion input to ask him with, in a picker of its own. Each row\'s answer is recorded on its own question. Without "choose", a row whose answer here his standing answer takes (left as it stands unless you name it under "bigger") is recorded as the standing answer\'s before anything is asked, with one line shown to him, and the tool names each such row for you to list under "Decided for you". The input covers only the rows left, and where none is left the tool hands back no input for them and he is not asked. Every other row is recorded from his choice in the dialog.'

const idList = (v: unknown, name: string): string[] => (Array.isArray(v) && v.every(x => typeof x === 'string' && OFFER_ID.test(x)) ? [] : [`"${name}" must be a list of question ids`])
export const batchProblem = (input: Record<string, unknown>): string | undefined => {
  const faults = [
    ...strangers(input, BATCH_SCHEMA, 'the batch tool'),
    ...idList(input.bigger, 'bigger'),
    ...(oneLine(input.why) && input.why.trim().length <= WHY_MAX ? [] : [`"why" must be one line of why you recommend that, at most ${WHY_MAX} characters`]),
    ...(input.choose === undefined || typeof input.choose === 'boolean' ? [] : ['"choose" must be true or false']),
  ]
  return faults.length ? refusal('the batch', faults) : undefined
}

const batchRef = { plugin: 'bigger-is-better', key: 'owedBatch' } as const
// The batch last ended is kept whole: a hook cut once its batch is ended reads each row from it.
const endedRef = { plugin: 'bigger-is-better', key: 'owedBatchEnded' } as const
const NOTHING_ON_IT = 'Start nothing on the strength of this answer. Tell Dan so in one line'
const listOf = (items: readonly string[]): string => (items.length <= 1 ? items.join('') : `${items.slice(0, -1).join(', ')} and ${items.at(-1)}`)

async function batchable($: EngineInterface): Promise<{ found: { owed: Owed; row: BatchRow }[]; alone: Owed[]; elsewhere: { id: string; asking: Asking }[] }> {
  const session = await $.session.id()
  const here = await mainAt($, await $.session.cwd())
  const now = await $.clock.now()
  const own: { process?: Process } = {}
  const found: { owed: Owed; row: BatchRow }[] = []
  const alone: Owed[] = []
  const elsewhere: { id: string; asking: Asking }[] = []
  const asks = mergeAsks()
  const waiting = (await allOwed($)).owed.filter(o => o.answer === undefined && o.kind === 'released' && (o.session === session || o.main === here))
  for (const o of waiting.sort((a, b) => a.at.localeCompare(b.at))) {
    const worded = await wordedOr($, await passDue($, o), asks)
    if (worded.due === undefined || worded.answer !== undefined) continue
    if (worded.asking !== undefined && (await askedElsewhere($, worded, own, now, 'it is asked here like one nobody is asking'))) {
      elsewhere.push({ id: worded.id, asking: worded.asking })
      continue
    }
    const row = batchRowOf(worded)
    if (row !== undefined && found.length === BATCH_MAX) continue
    const built = row === undefined ? 'nothing' : await builtUnder($, worded, asks)
    if (row === undefined || built === 'nothing') alone.push(worded)
    else found.push({ owed: worded, row: { ...row, reached: built === 'merge-unknown' ? 'unknown' : built } })
  }
  return { found, alone, elsewhere }
}

const besideBatch = (alone: readonly Owed[], nowMs: number): string => {
  if (!alone.length) return ''
  const one = alone.length === 1
  return `\n${listOf(alone.map(o => o.id))} ${one ? 'is' : 'are'} not in this batch, and Dan is still owed an answer on ${one ? 'it' : 'each'}. Ask him ${one ? 'it by itself' : 'each by itself, one at a time'}: call AskUserQuestion with exactly the input on the line under it and nothing beside it.${alone.some(o => wants(o) !== undefined) ? ` ${OR_RECOMMEND}` : ''}\n${callsFor(alone, nowMs, alone.length)}`
}

// What the session is told of the questions left out of a batch: where Dan is being asked each.
const leftOut = (elsewhere: readonly { id: string; asking: Asking }[]): string => {
  const one = elsewhere.length === 1
  const where = elsewhere.map(x => `${x.id} in the one working in ${x.asking.cwd || 'a folder it did not name'}, session ${x.asking.session}`).join('; ')
  return `${listOf(elsewhere.map(x => x.id))} ${one ? 'is' : 'are'} left out: Dan is already being asked ${one ? 'it' : 'each'} in another session (${where}). One dialog on a question is open at a time, and one still owed once that dialog is closed is asked then.`
}

// The batch this session keeps under `id`, or undefined: one batch stands at a time, and a newer one replaces it.
async function batchKept($: EngineInterface, id: string): Promise<Batch | undefined> {
  return batchOfSession($, id, (await $.state.get(batchRef)).value)
}

// What the guard's state holds, read as this session's batch under `id`, or undefined.
async function batchOfSession($: EngineInterface, id: string, held: unknown): Promise<Batch | undefined> {
  const kept = readBatch(held)
  return kept !== undefined && kept.id === id && kept.session === (await $.session.id()) ? kept : undefined
}

// The batch a call whose hook was cut names: the one kept while it is asked, or the one last ended.
async function batchNamed($: EngineInterface, id: string): Promise<{ b: Batch; ended: boolean } | undefined> {
  const kept = await batchKept($, id)
  if (kept !== undefined) return { b: kept, ended: false }
  const ended = await batchOfSession($, id, (await $.state.get(endedRef)).value)
  return ended === undefined ? undefined : { b: ended, ended: true }
}

async function takeBatch($: EngineInterface, input: Record<string, unknown>, callId: unknown, agent: string | null): Promise<Answer> {
  if (agent !== null) {
    await event($, 'batch-refused', { why: 'subagent' })
    return { deny: `Only the main session asks Dan a question the guard owes him. ${SUBAGENT}` }
  }
  const problem = batchProblem(input)
  if (problem !== undefined) return { deny: problem }
  const settled: { o: Owed; chose: 'bigger' | 'keep'; listed: string; machineTime: boolean }[] = []
  const lost = () => (settled.length ? `nothing was asked, and what his standing answer chose on ${listOf(settled.map(d => d.o.id))} stands` : 'nothing was asked and nothing is recorded')
  const made = await step($, 'word the keep or build bigger questions as one', lost, async (): Promise<Answer> => {
    const { found, alone, elsewhere } = await batchable($)
    const now = await $.clock.now()
    const beside = besideBatch(alone, now)
    if (alone.length) await event($, 'owed-not-batched', { owed: alone.map(o => o.id), why: 'asked-alone' })
    const there = elsewhere.length ? ` ${leftOut(elsewhere)}` : ''
    if (elsewhere.length) await event($, 'owed-not-batched', { owed: elsewhere.map(x => x.id), why: 'asked-elsewhere' })
    if (!found.length)
      return {
        deny: elsewhere.length
          ? `${there.trim()} No other keep or build bigger question waits on Dan here, so there is nothing to ask together here. Tell Dan in one line where ${elsewhere.length === 1 ? 'it waits' : 'they wait'} for him.${beside}`
          : `No keep or build bigger question waits on Dan here, so there is nothing to ask together. A question of another kind is asked by itself, with the input its own line hands you.${beside}`,
      }
    const ids = found.map(f => f.row.id)
    const waiting = `Those waiting: ${found.map(f => `${f.row.id} (${f.row.job})`).join('; ')}${there ? `.${there}` : ''}`
    const wanted = input.bigger as string[]
    const stray = wanted.find(x => !ids.includes(x))
    if (stray !== undefined) return { deny: `"bigger" names ${stray}, which is no keep or build bigger question waiting here. ${waiting}${beside}` }
    const looked = lookedFor($, [...new Set(found.flatMap(f => (f.owed.offer === undefined ? [] : [f.owed.offer])))])
    if (input.choose !== true)
      for (const f of found) {
        const chose = wanted.includes(f.row.id) ? 'bigger' : 'keep'
        const taken = await standingSettled($, f.owed, chose, looked)
        if (taken !== undefined) settled.push({ o: taken.kept, chose, listed: taken.listed, machineTime: taken.machineTime })
      }
    const told = settledTold(settled)
    const open = ids.filter(x => !settled.some(d => d.o.id === x))
    if (!open.length) return { result: `${told} No keep or build bigger question is left to ask.${there}${beside}` }
    const bigger = open.filter(x => wanted.includes(x))
    const asked = input.choose === true ? [...bigger, ...open.filter(x => !bigger.includes(x))].slice(0, TICK_ROWS) : open
    const later = open.filter(x => !asked.includes(x))
    const b = batchOf({
      id: idFor(callId, now),
      at: iso(now),
      session: await $.session.id(),
      rows: found.filter(f => asked.includes(f.row.id)).map(f => f.row),
      recommended: bigger.filter(x => asked.includes(x)),
      why: (input.why as string).trim(),
      ...(input.choose === true ? { left: { ids: later, bigger: bigger.filter(x => later.includes(x)) } } : {}),
    })
    const unread = askFault({ questions: [b.question] })
    if (unread !== undefined) return { deny: `${told ? `${told} ` : ''}${unread.what} would not reach Dan as written: ${unread.fault}. ${told ? `Of the ${many(open.length, 'question')} left, none was asked` : 'Nothing was asked'}. Give a shorter "why".${beside}` }
    await $.state.set(batchRef, b)
    await event($, 'owed-batched', { batch: b.id, owed: asked, form: b.form, recommended: b.recommended })
    const source = `${OWED_SOURCE}:${b.id}`
    return {
      result: `${told ? `${told} ` : ''}${GUARD_SAID} worded ${many(asked.length, 'question')} as one, batch ${b.id}: ${listOf(asked)}.${there}${later.length ? ` ${many(later.length, 'more question')} ${later.length === 1 ? 'is' : 'are'} asked after it.` : ''} Ask Dan now with AskUserQuestion and ${HANDED} ${JSON.stringify({ questions: [b.question], metadata: { source } })}${beside}`,
    }
  })
  return 'said' in made ? unkept(made, AGAIN) : made.value
}

// The rows a batch's dialog recorded as open, and the process the records name: undefined where
// none was written.
type OpenRows = { rows: string[]; own: Process | undefined }

async function dialogsOf($: EngineInterface, e: unknown): Promise<string[]> {
  const id = owedOf(e)
  if (id === undefined || !OFFER_ID.test(id)) return []
  const batch = await step($, `read the batch on ${id}`, `whether it names a batch is not known. For each row of one, ${LEFT_OPEN}`, () => batchKept($, id))
  return 'value' in batch && batch.value !== undefined ? batch.value.rows.map(row => row.id) : [id]
}

// This session's record of an open dialog taken off each of these questions. ps is asked once for
// them all where the caller has no process to hand it. Never throws: what could not be taken off is said.
async function closedOnEach($: EngineInterface, ids: readonly string[], own?: Process): Promise<void> {
  let mine = own
  if (mine === undefined && ids.length > 1) {
    const looked = await step($, `clear the record that the dialog on ${listOf(ids)} is open`, LEFT_OPEN, () => ownProcess($))
    if ('said' in looked) return
    mine = looked.value
  }
  for (const id of ids) await closedOn($, id, mine)
}

/**
 * The record that this session's dialog is open, written on each row of a batch before Dan is
 * asked: the batch's dialog is a dialog on each of its questions. Where another session has its
 * dialog open on a row, or a row was answered since the batch was read, it answers a refusal and
 * leaves this session's record on no row: he is not asked. The guard's own failure never holds the
 * dialog: it is said, once where ps does not name this session's process and for each row it is
 * about otherwise, and what it left without a record is asked with none.
 */
async function openedOnEach($: EngineInterface, b: Batch): Promise<{ deny: string } | OpenRows> {
  const open: OpenRows = { rows: [], own: undefined }
  const again = `call ${BATCH_TOOL} again`
  const own = await step($, `record that the dialog on batch ${b.id} is open`, 'the dialog went ahead with no record of it on any of its questions, and another session can open one on each', () => ownProcess($))
  if ('said' in own) return open
  for (const row of b.rows) {
    const opening = await step($, `record that the dialog on ${row.id} is open`, 'the dialog went ahead with no record of it on that question, and another session can open one on it', () =>
      dialogOpened($, dialogOn($, row.id), now => now.answer === undefined, own.value),
    )
    if ('said' in opening) continue
    const opened = opening.value
    if ('elsewhere' in opened || 'gone' in opened) {
      await closedOnEach($, open.rows, open.own)
      if ('elsewhere' in opened) {
        await event($, 'owed-ask-refused', { batch: b.id, owed: row.id, why: 'asked-elsewhere', asking: opened.elsewhere })
        const held = `the batch is asked then where each of its rows still stands. To ask the other rows now, ${again}, which leaves out a question he is being asked in another session, and ask with the input it hands back.`
        return { deny: elsewhereSaid(`the question on ${row.id}, a row of batch ${b.id},`, opened.elsewhere, opened.nowMs, held) }
      }
      await event($, 'owed-ask-refused', { batch: b.id, owed: row.id, why: 'changed' })
      return { deny: `Batch ${b.id} no longer stands: ${row.id} was answered or taken back since this call was checked. Nothing was asked and nothing is recorded. To ask the rows still owed, ${again} and ask with the input it hands back.` }
    }
    if (opened.lapsed !== undefined) await event($, 'asking-lapsed', { owed: row.id, ...opened.lapsed })
    if (opened.own !== undefined) {
      open.own = opened.own
      open.rows.push(row.id)
    }
  }
  return open
}

// What Dan gave the batch's question, read from the dialog's own result: each row's answer goes
// onto its own question, at the wording the batch read, as a single pick does. `open` is the rows
// this dialog recorded as open: the write of an answer takes a row's record off with it, and a row
// left with no answer written has it taken off here.
async function batchRecorded<R extends { readonly result?: unknown; readonly context?: readonly string[] }>($: EngineInterface, r: R, b: Batch, open: OpenRows): Promise<R> {
  const say = (said: string): R => ({ ...r, context: [...(r.context ?? []), said] })
  const out = (r.result ?? {}) as AskResult
  const n = b.rows.length
  const still = `nothing is recorded and the ${many(n, 'question')} of batch ${b.id} ${n === 1 ? 'is' : 'are'} still owed`
  const again = `call ${BATCH_TOOL} again${b.left !== undefined ? ', with "choose": true still in it,' : ''} and ask with the input it hands back`
  const unanswered = async (why: string, said: string): Promise<R> => {
    await event($, 'owed-unanswered', { batch: b.id, why })
    await closedOnEach($, open.rows, open.own)
    await askedInBatch($, b, rowsAndLeft(b), why === 'typed')
    return say(said)
  }
  if (out.afkTimeoutMs !== undefined) return unanswered('closed-by-itself', `Dan did not answer: the dialog closed by itself while he was away, so ${still}. When he is back, ${again}.`)
  const choice = batchChoices(b, ticksIn(b.question, out.answers))
  if ('none' in choice) {
    if (choice.none === 'unanswered') return unanswered('empty', `Dan gave no answer to the guard's question, so ${still}. To ask him again, ${again}.`)
    if (choice.none === 'typed') return unanswered('typed', `Dan typed "${clip(choice.words, 80)}" in place of choosing, so ${still}. Answer what he said, then ${again}.`)
    if (choice.none === 'mixed') {
      const names = new Map(namedRows(b).map(p => [p.key, p.label]))
      const settle = batchOf({ ...b, settles: choice.ticked })
      const kept = await step($, `keep the question that settles batch ${b.id}`, 'nothing is recorded', async () => $.state.set(batchRef, settle))
      const both = `Dan ticked None as well as ${listOf(choice.ticked.map(id => names.get(id) ?? id))}, so ${still}`
      return unanswered('mixed', 'said' in kept ? `${both}. Tell him the two cannot both stand, then ${again}.` : `${both}. Ask him now which he meant, with AskUserQuestion and ${HANDED} ${JSON.stringify({ questions: [settle.question], metadata: { source: `${OWED_SOURCE}:${b.id}` } })}`)
    }
    return unanswered(
      choice.none,
      `Dan chose to pick the rows himself, so ${still}. Call ${BATCH_TOOL} again now with ${HANDED} ${JSON.stringify({ bigger: b.recommended, why: b.why, choose: true })}, which asks them as tick boxes, up to three to a picker, and ask with the input it hands back.`,
    )
  }
  const session = await $.session.id()
  const done: { o: Owed; chose: 'bigger' | 'keep' }[] = []
  const failed: string[] = []
  const unlined: string[] = []
  for (const row of b.rows) {
    const chose = choice.chose[row.id] ?? 'keep'
    const kept = await step($, `record Dan's answer on ${row.id}`, `his choice for it is not recorded`, async () => {
      const at = iso(await $.clock.now())
      const next = await changedOwed($, row.id, was => {
        // Both answers are named, so the same answer given twice can be told from two in the errors file.
        // The one refused is a label of the question's own, never words he typed.
        if (was.answer !== undefined) throw new Error(`the question was answered while this dialog was open (Dan chose ${labelOf(was, was.answer.chose)}. The answer refused here is ${bare(labelOf(was, chose))}.)`)
        if (was.parts === undefined || was.parts.wording !== row.wording) throw new Error('the question was worded again while this dialog was open')
        // An answered question has no dialog open on it, so the write of his answer takes the record of one away.
        return { ...atRest(was), answer: { at, session, chose, wording: was.parts.wording, recommended: b.recommended.includes(row.id) ? 'bigger' : 'keep' } }
      })
      if (next === undefined) throw new Error('the question is no longer in the store')
      const back = (await owedAt($, row.id)).owed
      if (back?.answer?.chose !== chose || back.answer.at !== at) throw new Error(`the store did not keep it: read back, the question ${back === undefined ? 'is gone' : 'holds no such answer'}`)
      return back
    })
    if ('said' in kept) {
      failed.push(`${row.id} was not recorded: ${kept.said}`)
      continue
    }
    // The answer stands in the store either way, and a line that failed to write is said with it.
    if (!(await answerLine($, kept.value, chose))) unlined.push(row.id)
    done.push({ o: kept.value, chose })
  }
  // Before the batch is ended: a hook cut from here on finds the rows in the batch it still keeps.
  const unwritten = open.rows.filter(id => !done.some(d => d.o.id === id))
  await closedOnEach($, unwritten, open.own)
  await step($, `end batch ${b.id}`, 'the batch stays kept, and a second answer to it finds each row already answered', async () => {
    await $.state.set(endedRef, b as never)
    await $.state.set(batchRef, null as never)
  })
  await askedInBatch($, b, rowsAndLeft(b).filter(id => !done.some(d => d.o.id === id)), false)
  const said = [
    ...batchTold(b, done),
    ...(unlined.length ? [`The ${DECISIONS} line for ${listOf(unlined)} is still missing: ${unlined.length === 1 ? 'that answer stands' : 'those answers stand'} in the guard's store.`] : []),
    ...failed,
    ...(failed.length ? ['Tell Dan in one line which were not recorded; each is still asked by itself where it is still owed.'] : []),
    ...leftTold(b),
  ]
  return say(said.join(' '))
}

const leftTold = (b: Batch): string[] => {
  if (b.left === undefined || !b.left.ids.length) return []
  const input = { bigger: b.left.bigger, ...(b.recommended.length ? {} : { why: b.why }), choose: true }
  return [
    `He still has ${many(b.left.ids.length, 'more question')} to choose. Call ${BATCH_TOOL} now with ${HANDED} ${JSON.stringify(input)}${b.recommended.length ? ', and beside it a new "why" (one line) for the rows left' : ''}, and ask him with the input it hands back.`,
  ]
}

const batchTold = (b: Batch, done: readonly { o: Owed; chose: string }[]): string[] => {
  const names = new Map(namedRows(b).map(p => [p.key, p.label]))
  const bigger = done.filter(d => d.chose === 'bigger')
  const keeps = done.length - bigger.length
  return [
    ...bigger.map(d => `Dan chose ${labelOf(d.o, 'bigger')} for ${names.get(d.o.id) ?? d.o.id}: ${d.o.parts?.answers.find(a => a.chose === 'bigger')?.tells ?? 'it is recorded.'}`),
    ...(keeps && !bigger.length ? [`Dan left ${keeps === 1 ? 'it' : keeps === 2 ? 'both' : `all ${keeps}`} as ${stand(keeps)}: no bigger version is built.`] : keeps ? [`The other ${keeps} ${keeps === 1 ? 'is' : 'are'} left as ${stand(keeps)}.`] : []),
    ...(done.length ? [`Recorded on ${listOf(done.map(d => d.o.id))}.`] : []),
  ]
}

async function unfinishedBatch<R extends Answered>($: EngineInterface, r: R, at: { b: Batch; ended: boolean }, cut: Error): Promise<R> {
  const { b, ended } = at
  const n = b.rows.length
  const out = (r.result ?? {}) as AskResult
  const choice = out.afkTimeoutMs !== undefined ? undefined : batchChoices(b, ticksIn(b.question, out.answers))
  const gave = choice !== undefined && 'chose' in choice ? choice.chose : undefined
  const holds: { o: Owed; chose: string }[] = []
  const other: { id: string; holds: string; gave: string | undefined }[] = []
  const open: string[] = []
  const unread: string[] = []
  const unknown: { id: string; why: string }[] = []
  for (const row of b.rows) {
    let o: Owed | undefined
    try {
      o = (await owedAt($, row.id)).owed
    } catch (err) {
      // A stored value that does not read as a question is no question of the row's. A read that
      // failed says nothing of what the store holds for it.
      if (!(err instanceof QuestionUnread)) {
        unknown.push({ id: row.id, why: err instanceof Error ? err.message : String(err) })
        continue
      }
    }
    const g = gave?.[row.id]
    if (o === undefined) unread.push(row.id)
    else if (o.answer === undefined) open.push(row.id)
    else if (g === o.answer.chose) holds.push({ o, chose: o.answer.chose })
    else other.push({ id: row.id, holds: labelOf(o, o.answer.chose), gave: g === undefined ? undefined : labelOf(o, g) })
  }
  let lines = ''
  if (holds.length) {
    try {
      const have = (await readRecords($, DECISIONS)).lines
      const written: string[] = []
      const missing: string[] = []
      for (const h of holds) {
        if (have.some(l => l.owed === h.o.id && l.kind === 'owed-answered')) continue
        ;((await answerLine($, h.o, h.chose)) ? written : missing).push(h.o.id)
      }
      const of = (ids: readonly string[]) => `the ${DECISIONS} ${ids.length === 1 ? 'line' : 'lines'} for ${listOf(ids)}`
      lines = [
        ...(written.length ? [`${of(written)}, which ${written.length === 1 ? 'was' : 'were'} missing, ${written.length === 1 ? 'is' : 'are'} now written`] : []),
        ...(missing.length ? [`${of(missing)} ${missing.length === 1 ? 'is' : 'are'} still missing`] : []),
      ].join(', and ')
    } catch {
      lines = `whether ${DECISIONS} holds ${holds.length === 1 ? 'its line' : 'their lines'} could not be read`
    }
  }
  const whole = holds.length === n
  const every = n === 1 ? 'his answer' : `his answer for each of its ${n} rows`
  const held = listOf(holds.map(h => h.o.id))
  const clauses = [
    ...(holds.length ? [`his answer is recorded for ${held}${open.length ? ` but not for ${listOf(open)}` : ''}`] : []),
    ...(open.length && !holds.length ? [open.length < n ? `his answer is not recorded for ${listOf(open)}` : n === 1 ? 'his answer is not recorded' : `his answer is not recorded for any of its ${n} rows`] : []),
    ...(other.length ? [`${listOf(other.map(x => x.id))} ${other.length === 1 ? 'holds' : 'hold'} another answer than this dialog gave`] : []),
    ...(unread.length ? [`the store holds no question the guard can read under ${listOf(unread)}`] : []),
    ...(unknown.length ? [`whether his answer is recorded for ${listOf(unknown.map(x => x.id))} is not known: the store could not be read`] : []),
    ...(lines ? [lines] : []),
  ]
  const stands = whole ? (lines ? `${every} stands in the guard's store, and ${lines}` : `${every} was recorded before that`) : clauses.length > 1 ? `${clauses.slice(0, -1).join(', ')}, and ${clauses.at(-1)}` : (clauses[0] ?? '')
  const unknownIds = unknown.map(x => x.id)
  const rest = b.rows.map(row => row.id).filter(id => open.includes(id) || unread.includes(id) || unknownIds.includes(id))
  if (rest.length) await event($, 'owed-unanswered', { batch: b.id, owed: rest, why: 'hook-cut' })
  const answered = (x: { gave: string | undefined }) => (x.gave !== undefined ? `answered ${x.gave}` : 'gave no answer the guard reads for it')
  // The errors file names both answers, each a label of the question's own, so the same answer given twice can be told from two.
  const causes = [
    ...(other.length ? [`the store already held ${other.map(x => `${x.holds} for ${x.id}, where this dialog ${answered(x)}`).join('; ')}`] : []),
    ...unknown.map(x => `the read of ${x.id} failed: ${x.why}`),
  ]
  const err = causes.length ? new Error(`${cut.message}, and ${causes.join(', and ')}`) : cut
  const said = await fault($, whole ? `finish answering after Dan's answers to batch ${b.id}` : `record Dan's answers to batch ${b.id}`, stands, err)
  // Dan knows a row by its job, so the session is handed each row it must name to him with it.
  const names = new Map(namedRows(b).map(p => [p.key, p.label]))
  const called = (id: string) => `${id} (${names.get(id) ?? 'a row of the batch'})`
  const both = other.length
    ? [...other.map(x => `The store holds ${x.holds} for ${called(x.id)}, and this dialog ${answered(x)}.`), `Start nothing on the strength of this dialog's answer for ${listOf(other.map(x => x.id))}. Tell Dan both answers in one line, and do what he then says.`]
    : []
  let again: string[] = []
  if (rest.length && !ended && open.length === n) {
    again = [`${NOTHING_ON_IT}, then ask him again with the same call.`]
  } else if (rest.length) {
    // A row whose question could not be read may still be owed, so its recommendation stands: the
    // tool reads the store itself and refuses a row that no longer waits, naming those that do.
    const mayWait = (id: string) => open.includes(id) || unknownIds.includes(id)
    const bigger = [...b.recommended.filter(mayWait), ...(b.left?.bigger ?? [])]
    const dropped = b.recommended.filter(id => !mayWait(id))
    // The reason was given for the batch's whole recommendation. Beside a recommendation that lost
    // a row it would be read as the reason for what is left, so the session writes a new one.
    const input = { bigger, ...(dropped.length ? {} : { why: b.why }), ...(b.left !== undefined ? { choose: true } : {}) }
    const call = dropped.length
      ? `The "why" you gave covered ${listOf(dropped)}, which this input no longer names, so write a new "why" (one line) for the rows left and call it with that beside ${HANDED} ${JSON.stringify(input)}`
      : `Call it with ${HANDED} ${JSON.stringify(input)}`
    again = [
      `Start nothing on the strength of his answer for ${listOf(rest.map(called))}. Tell Dan so in one line, then ask him again for ${rest.length === 1 ? 'that row' : 'those rows'} only: call ${BATCH_TOOL} again and ask with the input it hands back, which leaves out every question that holds an answer of his. ${call}`,
    ]
  } else again = leftTold(b)
  return { ...r, context: [...(r.context ?? []), [said, ...batchTold(b, holds), ...both, ...again].join(' ')] }
}

async function askedBatch($: EngineInterface, e: Record<string, unknown>, next: (e: never) => Promise<Answered>, b: Batch): Promise<Answered> {
  const args = toolArgs(e) as AskInput & Record<string, unknown>
  const questions: unknown[] = Array.isArray(args.questions) ? args.questions : []
  const refuse = async (why: string, deny: string): Promise<Answered> => {
    await event($, 'owed-ask-refused', { batch: b.id, why })
    return { deny }
  }
  const again = `Nothing was asked and nothing is recorded. Call ${BATCH_TOOL} again and ask with the input it hands back.`
  if (args.answers !== undefined && (typeof args.answers !== 'object' || args.answers === null || Object.keys(args.answers).length > 0))
    return refuse('prefilled', `Ask Dan without answers already filled in: only his choice in the dialog decides this. ${again}`)
  if (!Object.keys(args).every(k => k === 'questions' || k === 'metadata' || k === 'answers') || questions.length !== 1) return refuse('other-text', `This is not the question ${GUARD} worded for batch ${b.id}: under this source it is asked alone, with nothing sent beside it. ${again}`)
  if (!sameQuestion(questions[0], b.question))
    return refuse('other-text', `This is not the question ${GUARD} worded for batch ${b.id}. Dan's choice is recorded against the words he reads, so under this source only the guard's own wording is asked. ${again}`)
  const stale = await step($, `read the questions of batch ${b.id}`, 'nothing was asked and nothing is recorded', async () => {
    const changed: string[] = []
    for (const row of b.rows) {
      const held = (await owedAt($, row.id)).owed
      const now = held === undefined || held.answer !== undefined ? undefined : await wordedOr($, held, { left: 0 })
      if (now?.parts?.wording !== row.wording || batchRowOf(now) === undefined) changed.push(row.id)
    }
    return changed
  })
  if ('said' in stale) return unkept(stale, AGAIN)
  if (stale.value.length) return refuse('stale', `Batch ${b.id} no longer stands: ${listOf(stale.value)} ${stale.value.length === 1 ? 'was' : 'were'} answered or worded again since it was made. ${again}`)
  const unread = askFault({ questions: [b.question] })
  if (unread !== undefined) return refuse('unreadable', `${unread.what} would not reach Dan as written: ${unread.fault}. Nothing was asked and nothing is recorded. Tell Dan that the guard's question could not be drawn.`)
  // One dialog on a question is open at a time, and this one is a dialog on each row: this session's
  // is recorded on each before he is asked, and a session that finds another's on one is told where.
  const open = await openedOnEach($, b)
  if ('deny' in open) return { deny: open.deny }
  // A stated answer names only the first rows, so every row is put on his screen in the guard's own words first.
  if (b.rows.length > LISTED_ROWS)
    await step($, `name the rows of batch ${b.id} to Dan`, 'the rows past those the question lists are not named on his screen', async () =>
      $.ui.log(`${GUARD_SAID}: the ${b.rows.length} jobs its question is about: ${namedRows(b).map((p, i) => `${i + 1}. ${p.label} (${p.reached})`).join('; ')}`),
    )
  const r = await next(e as never)
  // The write of an answer takes a row's record off with it; any other end of the dialog leaves it to this.
  if (r.deny !== undefined || r.isError) {
    await closedOnEach($, open.rows, open.own)
    await askedInBatch($, b, rowsAndLeft(b), false)
    return r
  }
  return batchRecorded($, r, b, open)
}

const agentOf = (x: Record<string, unknown>): string | null => (typeof x.agentId === 'string' ? x.agentId : null)

export const owed = (on: On, tool: OffersTool) => {
  tool({ name: 'urgent', description: URGENT_DESCRIPTION, inputSchema: URGENT_SCHEMA })
  // A headless session has it too: nobody at the prompt is one of the three reasons for a release.
  tool({ name: 'release', description: RELEASE_DESCRIPTION, inputSchema: RELEASE_SCHEMA })
  tool({ name: 'recommend', description: RECOMMEND_DESCRIPTION, inputSchema: RECOMMEND_SCHEMA })
  tool({ name: 'batch', description: BATCH_DESCRIPTION, inputSchema: BATCH_SCHEMA })

  on('tool.call', { tool: BATCH_TOOL }, async ($, e) => {
    const refusedBeneath = await $.modkit.screen(e)
    if (refusedBeneath) return refusedBeneath
    const x = e as unknown as Record<string, unknown>
    return takeBatch($, toolArgs(x), x.tool_use_id, agentOf(x))
  }).catch(($, e, next) => cutOwn(GUARD, next))

  on('tool.call', { tool: URGENT_TOOL }, async ($, e) => {
    const refusedBeneath = await $.modkit.screen(e)
    if (refusedBeneath) return refusedBeneath
    const x = e as unknown as Record<string, unknown>
    return takeUrgent($, toolArgs(x), x.tool_use_id, agentOf(x))
  }).catch(($, e, next) => cutOwn(GUARD, next))

  on('tool.call', { tool: RELEASE_TOOL }, async ($, e) => {
    const refusedBeneath = await $.modkit.screen(e)
    if (refusedBeneath) return refusedBeneath
    const x = e as unknown as Record<string, unknown>
    return takeRelease($, toolArgs(x), x.tool_use_id, agentOf(x))
  }).catch(($, e, next) => cutOwn(GUARD, next))

  on('tool.call', { tool: RECOMMEND_TOOL }, async ($, e) => {
    const refusedBeneath = await $.modkit.screen(e)
    if (refusedBeneath) return refusedBeneath
    const x = e as unknown as Record<string, unknown>
    return takeRecommend($, toolArgs(x), agentOf(x))
  }).catch(($, e, next) => cutOwn(GUARD, next))

  // A question the guard owes, asked in Claude Code's own dialog. The hook hears every picker and
  // judges only those under its own source, so its catch answers nothing for any other.
  on('tool.call', { tool: 'AskUserQuestion' }, async ($, e, next) => {
    const x = e as unknown as Record<string, unknown>
    const id = owedOf(e)
    if (id === undefined) return next(e)
    if (e.agentId !== undefined) {
      await event($, 'owed-ask-refused', { owed: clip(id, 80), why: 'subagent' })
      return { deny: `Only the main session asks Dan a question the guard owes him. ${SUBAGENT}` }
    }
    const batch = await step($, `read the batch on ${clip(id, 80)}`, 'nothing was asked and nothing is recorded', () => batchKept($, id))
    if ('said' in batch) return unkept(batch, AGAIN)
    if (batch.value !== undefined) return askedBatch($, x, next as never, batch.value) as never
    const checked = await step($, `read the question on ${clip(id, 80)}`, 'nothing was asked and nothing is recorded', () => readied($, e as unknown as Record<string, unknown>, id))
    // Under this source only the guard's own words are asked, so a question it cannot read is not asked at all.
    if ('said' in checked) return unkept(checked, AGAIN)
    const ready: Ready | Unready = checked.value
    if ('deny' in ready) {
      await event($, 'owed-ask-refused', { owed: clip(id, 80), why: ready.why })
      return { deny: ready.deny }
    }
    // He decides on the words he reads, so the call is judged as the dialog will get it before he is asked.
    const sent = { ...e, questions: [ready.own] } as typeof e
    const unread = askFault({ ...toolArgs(e as unknown as Record<string, unknown>), questions: [ready.own] })
    if (unread !== undefined) {
      await event($, 'owed-ask-refused', { owed: id, why: 'unreadable' })
      return { deny: `${unread.what} would not reach Dan as written: ${unread.fault}. Nothing was asked and nothing is recorded. Tell Dan that the question on ${id} could not be drawn.` }
    }
    // One dialog on a question is open at a time: this session's is recorded on the question before
    // he is asked, and a session that finds another's there is told where he is being asked.
    const opened = await openedOn($, id)
    if ('deny' in opened) return { deny: opened.deny }
    if (ready.owed.parts !== undefined) await step($, `note that the question on ${id} is being asked`, 'a recommendation given while its dialog is open is not refused for that', () => askedNow($, id))
    const r = await next(sent)
    // The write of his answer takes the record off with it; any other end of the dialog leaves it to this.
    const answered = r.deny !== undefined || r.isError ? r : await recorded($, r, ready)
    if (opened.own !== undefined) await closedOn($, id, opened.own)
    return answered
  }).catch(($, e, next) => cutCall(GUARD, e, next, { mine: () => owedOf(e) !== undefined, held: () => unopened($, e, next), after: () => unfinished($, e, next) }))

  // The hold leads to a question for Dan, so this hook reads the sleep predicate itself and the
  // hold is decided on that reading: while the Mac is asleep nothing is held and nothing is asked.
  on('classic.Stop', async ($, e, next) => {
    const r = await next(e)
    const asleep = async () => (await scopeSays($, 'isAsleep')) === true
    // A turn end is never held on a reading that failed, and the failure is still said.
    const s = await step($, 'read what it owes Dan at this turn end', 'the turn end was not held, and a question that is due is asked at a later turn end', () =>
      turnEnd($, (e as { stop_hook_active?: unknown }).stop_hook_active === true, asleep),
    )
    const block = 'value' in s ? s.value : undefined
    if (block === undefined) return r
    return { ...r, block: typeof r.block === 'string' && r.block ? `${r.block}\n\n${block}` : block }
  }).catch(() => cutPasses('a turn end is held only for a question this hook read as due, and a hold it could not read would cost a turn on a guess'))
}

/**
 * The questions kept for the releases of an offer, as the store holds them now. Throws where a
 * kept question does not read, since the one that does not may be this offer's release.
 */
export async function releasesOf($: EngineInterface, offer: string): Promise<Owed[]> {
  const all = await allOwed($)
  if (all.unread > 0) throw new Error(`${all.unread} of the questions kept do not read (${all.why})`)
  return all.owed.filter(o => o.kind === 'released' && o.offer === offer)
}
