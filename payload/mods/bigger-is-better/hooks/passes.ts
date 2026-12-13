// The passes feature: what a change is about (its subject), the pass a subject carries, and the
// tools that write one. The first half is pure: the subject of a checkout, a pass as the
// store holds it and the reader of each format, the lines Dan is shown, and what each tool refuses.
// The second half is the store and the tools.
//
// It holds and refuses no edit. What it refuses is its own tools' input. The watcher (watcher.ts)
// reads a pass through passFor and only records what it finds.
//
// A subject is a branch of a repository (`<main working tree>@<branch>`), one issue of it
// (`issue:<main working tree>#<number>`), or a checkout on no branch (`tree:<its root>`). A pass
// on a branch that names an issue, and one on an issue, lasts past its session. Any other pass is
// kept under its session as well as its subject, so another session never finds it. A checkout on
// no branch has no pull request a merge could end a pass at and no place a result could be
// recorded for, so no claim is kept for one: the main session's is refused, and a dispatched
// agent's is kept for its issue (agents.ts). An exemption may still be kept for one.
//
// A caller can rely on: subjectAt asking mod-kit which branch a checkout is on at every change,
// giving a checkout mid rebase the branch being rebased, and giving a checkout on no branch
// its repository's main working tree as `main`; readPass giving a
// pass whole or the reason it is none, by the reader of the format that wrote it; passFor giving
// the live pass a change is made under, or saying whether one ended; a pass written from Dan's
// answer never being replaced by one a tool wrote; placedThere and notOnDisk refusing a path that
// is not on disk, so no pass is kept for the checkout above a worktree that is not made yet; and
// swept never throwing.

import type { EngineInterface, On } from 'claude-code'
import type { BiggerIsBetterSubjects } from '../types/index.d.ts'
import { CLAIMED_FORMAT, CLAIMED_PREFIX, claimedKey, noted, readClaimed, takenBack, unmarked, writtenOver, type Claimed, type ClaimedJob, type ClaimedPass } from './claimed.ts'
import { GUARD, GUARD_SAID, MOD, type OffersTool } from './feature.ts'
import { PICKS, among, isCount, isTime, writtenLater } from './kept-values.ts'
import { cutOwn } from './mod-kit/hold.ts'
import { shownFault } from './mod-kit/shown.ts'
import { errorText } from './mod-kit/skew.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
import { OFFER_ID, isFields, type Fields, type StoredPick } from './offer-format-4.ts'
import { KINDS_OF_WORK, OFFER_PREFIX, OFFER_TOOL, WHAT_IT_IS_FOR, offersKept, storedOffer, type Stored } from './offer.ts'
import { pairingStands } from './pairings-file.ts'
import type { Until } from './programs.ts'
import { DECISIONS, errorKept, errorsShown, event, headlessOf, logged, replacedSaid, type Replaced } from './records.ts'
import { REPLACED_PREFIX } from './replaced.ts'
import { ran, step, unkept } from './step.ts'
import { TRIES, deleteAt, readAt, setAt } from './versions.ts'

// ---- The bars ----

const DAY_MS = 24 * 60 * 60 * 1000

/**
 * How far a small mechanical edit goes before it is no longer one. A bar for the tests and the
 * log: a crossing is written to the events file and the change still passes, until the measured
 * bar is set (#4186).
 */
export const SMALL_EDIT_TEST_BAR = { files: 3, lines: 30 } as const
/** How long a pass may go unused before the log says so. It ends no pass until the measured number is set (#4186). */
export const PASS_IDLE_DAYS_TEST_BAR = 14
/** How long the store keeps an ended pass, a pass its session left behind, and an offer no pass names. */
export const KEEP_DAYS = 14
export const SWEEP_EVERY_MS = DAY_MS
/** The store refuses a write past 4 MiB, so Dan is told once it holds this much. */
export const STORE_WARN_BYTES = 3 * 1024 * 1024
export const MAX_COVERED = 20
// A pass in use is stamped no more often than this, so a run of edits is one write.
const USED_EVERY_MS = 6 * 60 * 60 * 1000
const WHY_MAX = 160
const SAID_MAX = 120
const FAULTS_MAX = 5

// ---- The subject of a change ----

/** `git` is the folder git keeps the checkout's HEAD in, which is git's own and holds no file of the work. */
export type Subject = { key: string; root: string; main: string; branch: string | null; issues: number[]; lasting: boolean; shown: string; git: string }

/** The longest the guard waits on one git command. */
export const GIT_MS = 10_000

export const base = (path: string) => path.replace(/\/+$/, '').split('/').pop() || path

/** An absolute path with each `.`, `..` and doubled slash in it followed, so a path is placed by the file it names. */
export const tidy = (path: string): string => {
  const out: string[] = []
  for (const part of path.split('/')) {
    if (part === '' || part === '.') continue
    if (part === '..') out.pop()
    else out.push(part)
  }
  return `/${out.join('/')}`
}

/** The subject of a checkout on a branch. It lasts past its session only on a branch that names an issue and is not the default one. */
export const branchSubject = (root: string, main: string, branch: string, isDefault: boolean, issues: readonly number[], git: string): Subject => ({
  key: `${main}@${branch}`,
  root,
  main,
  branch,
  issues: [...issues],
  lasting: !isDefault && issues.length > 0,
  shown: `${branch} in ${base(main)}`,
  git,
})
/** The subject of a checkout on no branch: its own root, for its session only, in the repository whose main working tree is `main`. */
export const treeSubject = (root: string, main: string, git: string): Subject => ({ key: `tree:${root}`, root, main, branch: null, issues: [], lasting: false, shown: `the detached checkout ${base(root)}`, git })
/** The subject one issue of a repository is. */
export const issueSubject = (main: string, issue: number): string => `issue:${main}#${issue}`
/** Where a pass's subject stands in the repository `main`: its branch, or its issue where it is an issue's, and how Dan reads it. Undefined for a subject of another repository. */
export const placedIn = (subject: string, main: string): { branch: string | null; issue: number | null; shown: string } | undefined => {
  if (subject.startsWith(`${main}@`)) {
    const branch = subject.slice(main.length + 1)
    return { branch, issue: null, shown: `${branch} in ${base(main)}` }
  }
  // An issue's subject is read back as issueSubject wrote it, so a number spelled any other way names none.
  const lead = `issue:${main}#`
  const issue = subject.startsWith(lead) ? Number(subject.slice(lead.length)) : 0
  return Number.isSafeInteger(issue) && issue > 0 && subject === issueSubject(main, issue) ? { branch: null, issue, shown: `issue ${issue} in ${base(main)}` } : undefined
}

// ---- A pass ----

export const PASS_KINDS = ['claimed', 'exempt', 'released', 'pairing', 'predates-guard'] as const
export type PassKind = (typeof PASS_KINDS)[number]
export const EXEMPT_REASONS = ['small mechanical edit', 'notes or docs only'] as const
export type ExemptReason = (typeof EXEMPT_REASONS)[number]
/** The reason of the exemption the urgent tool writes (owed.ts). The exempt tool offers its own list and never this one. */
export const URGENT_REASON = 'urgent patch'
const PASS_REASONS = [...EXEMPT_REASONS, URGENT_REASON] as const
const WRITERS = ['dan', 'tool'] as const
const ENDINGS = ['merged'] as const

/** The format a pass is stored under now. A stored pass names the format that wrote it (`v`) and is read by that format's reader and no other. */
export const PASS_FORMAT = 1

/**
 * A pass as the store holds it. `from` is whose act wrote it: `dan` for one bound to an answer he
 * gave in the dialog, `tool` for one a tool call wrote by itself. `exempt` counts what was written
 * under an exemption, and `ended` is there once the pass no longer passes.
 */
export type Pass = {
  v: 1
  subject: string
  kind: PassKind
  from: (typeof WRITERS)[number]
  at: string
  session: string
  headless: boolean | null
  agent: string | null
  lasting: boolean
  used: string
  kindOfWork?: (typeof KINDS_OF_WORK)[number]
  whatItIsFor?: (typeof WHAT_IT_IS_FOR)[number]
  offer?: string
  picked?: StoredPick
  exempt?: { reason: (typeof PASS_REASONS)[number]; why: string; files: string[]; lines: number; crossed?: string }
  ended?: { at: string; why: (typeof ENDINGS)[number]; pr?: number }
}

type PassReader = (subject: string, kept: Fields) => { pass: Pass } | { unread: string }

const readPass1: PassReader = (subject, x) => {
  if (x.subject !== subject) return { unread: 'it is the pass of another subject' }
  if (!among(PASS_KINDS, x.kind)) return { unread: 'its kind is none a pass has' }
  if (!among(WRITERS, x.from)) return { unread: 'it does not say who wrote it' }
  if (!isTime(x.at)) return { unread: 'it does not say when it was written' }
  if (typeof x.session !== 'string' || !x.session) return { unread: 'it names no session' }
  if ((x.headless !== null && typeof x.headless !== 'boolean') || (x.agent !== null && typeof x.agent !== 'string')) return { unread: 'it does not say what kind of session wrote it' }
  if (typeof x.lasting !== 'boolean') return { unread: 'it does not say whether it lasts past its session' }
  if (!isTime(x.used)) return { unread: 'it does not say when it was last used' }
  if (x.kindOfWork !== undefined && !among(KINDS_OF_WORK, x.kindOfWork)) return { unread: 'its kind of work is outside the list' }
  if (x.whatItIsFor !== undefined && !among(WHAT_IT_IS_FOR, x.whatItIsFor)) return { unread: 'what it is for is outside the list' }
  const pass: Pass = { v: 1, subject, kind: x.kind, from: x.from, at: x.at, session: x.session, headless: x.headless, agent: x.agent, lasting: x.lasting, used: x.used }
  if (x.kindOfWork !== undefined) pass.kindOfWork = x.kindOfWork
  if (x.whatItIsFor !== undefined) pass.whatItIsFor = x.whatItIsFor
  if (x.kind === 'claimed') {
    if (x.from !== 'dan') return { unread: 'it is a claim, and who wrote it is not Dan' }
    if (typeof x.offer !== 'string' || !OFFER_ID.test(x.offer)) return { unread: 'it is a claim and names no offer' }
    if (!among(PICKS, x.picked)) return { unread: 'it is a claim and holds no pick' }
    if (x.kindOfWork === undefined || x.whatItIsFor === undefined) return { unread: 'it is a claim and does not say its kind of work and what it is for' }
    pass.offer = x.offer
    pass.picked = x.picked
  }
  if (x.kind === 'exempt') {
    const e = isFields(x.exempt) ? x.exempt : {}
    if (x.from !== 'tool') return { unread: 'it is an exemption, and who wrote it is not a tool' }
    if (!among(PASS_REASONS, e.reason) || typeof e.why !== 'string' || !Array.isArray(e.files) || !e.files.every(f => typeof f === 'string') || !isCount(e.lines) || (e.crossed !== undefined && !isTime(e.crossed)))
      return { unread: 'it is an exemption and holds no record of one' }
    pass.exempt = { reason: e.reason, why: e.why, files: e.files as string[], lines: e.lines, ...(e.crossed !== undefined ? { crossed: e.crossed } : {}) }
  }
  if (x.ended !== undefined) {
    const e = isFields(x.ended) ? x.ended : {}
    if (!isTime(e.at) || !among(ENDINGS, e.why) || (e.pr !== undefined && !isCount(e.pr))) return { unread: 'it is marked ended and its record of that does not read' }
    pass.ended = { at: e.at, why: e.why, ...(e.pr !== undefined ? { pr: e.pr } : {}) }
  }
  return { pass }
}

// One reader a format. A pass is judged by the reader of the format it names, so a rule a later
// format adds cannot unread a pass already written.
const PASS_READERS: ReadonlyMap<number, PassReader> = new Map([[1, readPass1]])
/** The latest format a pass is read under here. */
export const PASS_LATEST = Math.max(...PASS_READERS.keys())

/**
 * A value the store holds as the pass of `subject`, read as a pass again, all of it, or the reason
 * it is none. One naming a format with no reader here, or none, is judged by no reader.
 */
export const readPass = (subject: string, kept: unknown): { pass: Pass } | { unread: string } => {
  const x: Fields = isFields(kept) ? kept : {}
  const format: unknown = x.v
  const reader = typeof format === 'number' ? PASS_READERS.get(format) : undefined
  if (reader === undefined)
    return { unread: typeof format === 'number' && Number.isInteger(format) ? `it was written under format ${format}, and this version of the guard reads only format ${[...PASS_READERS.keys()].join(', ')}` : 'it names no format it was written under' }
  return reader(subject, x)
}

/** Whether a pass still passes. */
export const live = (pass: Pass | undefined): pass is Pass => pass !== undefined && pass.ended === undefined

// ---- What an exemption is bounded by ----

const DOCS = /\.(md|mdx|markdown|txt|rst|adoc)$/i

/** Whether the guard reads a file as notes or docs: by its ending, and nothing else about it. */
export const isDocs = (file: string): boolean => DOCS.test(file)

const linesIn = (v: unknown): number => (typeof v === 'string' && v.length > 0 ? v.replace(/\n$/, '').split('\n').length : 0)

/**
 * How many lines a call changes, read from its own input: the lines written, or for an edit the
 * longer of what it takes out and what it puts in. Null for a call whose input does not say.
 */
export const changedLines = (tool: string, input: Record<string, unknown>): number | null => {
  if (tool === 'Write') return linesIn(input.content)
  if (tool === 'Edit') return Math.max(linesIn(input.old_string), linesIn(input.new_string))
  if (tool === 'NotebookEdit') return linesIn(input.new_source)
  if (tool === 'MultiEdit' && Array.isArray(input.edits)) return input.edits.reduce((sum: number, e: unknown) => sum + (isFields(e) ? Math.max(linesIn(e.old_string), linesIn(e.new_string)) : 0), 0)
  return null
}

/** An exemption with one more write counted under it, and whether that write took it past the bar. */
export const withWrite = (pass: Pass, file: string, lines: number | null, at: string): { pass: Pass; crossed: boolean } => {
  const was = pass.exempt
  if (was === undefined || was.crossed !== undefined) return { pass, crossed: false }
  const files = was.files.includes(file) ? was.files : [...was.files, file]
  const total = was.lines + (lines ?? 0)
  const crossed = files.length > SMALL_EDIT_TEST_BAR.files || total > SMALL_EDIT_TEST_BAR.lines
  return { pass: { ...pass, used: at, exempt: { ...was, files, lines: total, ...(crossed ? { crossed: at } : {}) } }, crossed }
}

// ---- What Dan is shown ----

// A field as a sentence quotes it inside its own punctuation.
export const bare = (text: string) => text.replace(/[.\s]+$/, '')
const many = (n: number, one: string) => `${n} ${one}${n === 1 ? '' : 's'}`
export const clip = (text: string, max = SAID_MAX) => (text.length > max ? `${text.slice(0, max - 3)}...` : text)

/** How long ago a pick was made, in the largest unit that fits, so a claim of an old pick shows its age. */
export const ago = (thenMs: number, nowMs: number): string => {
  const s = Math.max(0, nowMs - thenMs) / 1000
  if (s < 60) return 'just now'
  if (s < 3600) return `${many(Math.floor(s / 60), 'minute')} ago`
  if (s < 48 * 3600) return `${many(Math.floor(s / 3600), 'hour')} ago`
  return `${many(Math.floor(s / 86400), 'day')} ago`
}

export const versionOf = (s: Stored): { name: string; what: string } => {
  const offer = s.offer
  if (s.picked?.picked === 'bigger' && 'bigger' in offer) return { name: 'the bigger version', what: offer.bigger.what }
  return { name: s.picked?.picked === 'none-bigger-confirmed' ? 'the version you asked for, with no bigger one' : 'the version you asked for', what: offer.asked.what }
}
const listed = (issues: readonly number[]): string => {
  const names = issues.map(n => `#${n}`)
  return names.length === 1 ? `issue ${names[0]}` : `issues ${names.slice(0, -1).join(', ')} and ${names[names.length - 1]}`
}
const ONE_SESSION = ' This session only.'

/**
 * What a cover that failed part way left: the issues given back the pass each had before, those
 * whose earlier pass could not be put back, those whose new pass could not be taken back, and
 * those the store could not say it kept a new pass for.
 */
export type Left = { restored: number[]; unrestored: number[]; untaken: number[]; unread?: number[] }

/** What a failed cover left, in the words its failure line says to Dan. */
export const uncovered = (offer: string, left: Left): string => {
  const had = (issues: readonly number[]) => (issues.length === 1 ? 'it' : 'each')
  const unread = left.unread ?? []
  const stands = [
    ...(left.unrestored.length ? [`${listed(left.unrestored)} may still stand under offer ${offer}, since the pass ${had(left.unrestored)} had before could not be put back`] : []),
    ...(left.untaken.length ? [`${listed(left.untaken)} may still stand under offer ${offer}, since the pass written for ${had(left.untaken)} could not be taken back`] : []),
    ...(unread.length ? [`${listed(unread)} may still stand under offer ${offer}, since the guard could not read whether the pass written for ${had(unread)} was kept`] : []),
  ]
  const kept = left.restored.length ? ` and ${listed(left.restored)} ${left.restored.length === 1 ? 'keeps' : 'keep'} the pass ${had(left.restored)} had before` : ''
  return stands.length ? `${stands.join(', ')}, and no other issue was covered${kept}` : `no issue was covered${kept}`
}

/** The line Dan is shown for a claim: which version, how old his pick is, and what it is now bound to. */
export const claimLine = (s: Stored, where: string, lasting: boolean, nowMs: number): string => {
  const v = versionOf(s)
  return `Building under your pick, ${v.name} (chosen ${ago(Date.parse(s.picked?.at ?? s.at), nowMs)}): ${bare(v.what)}. For ${where}, offer ${s.id}.${lasting ? '' : ONE_SESSION}`
}
/** The line Dan is shown for an exemption: its reason, in the words given for it, and what it covers. */
export const exemptLine = (reason: ExemptReason, why: string, where: string, lasting: boolean): string => `No bigger version offered: ${reason} (${bare(why)}). For ${where}.${lasting ? '' : ONE_SESSION}`

// ---- What the tools take ----

const text = (description: string) => ({ type: 'string', description })
/** The path of a tool that keeps a pass for the checkout the path is in, which `notOnDisk` refuses where it is not there. */
export const PATH_THERE = "The absolute path of a file or folder this job is about to change, one that is on disk already: for a job in a worktree, the worktree's folder once it is made. It says which checkout and branch the pass is for."
const PATH = text(PATH_THERE)

export const CLAIM_SCHEMA = {
  type: 'object',
  properties: {
    offer: text('The main session: the id of the offer Dan answered in this session.'),
    issue: { type: 'integer', minimum: 1, description: 'A dispatched agent: the number of the issue your brief names. Leave "offer" out.' },
    path: PATH,
  },
  required: ['path'],
}
export const CLAIM_DESCRIPTION =
  'Bind an offer Dan answered in this session to the branch you are about to change, before the first change. ' +
  'The guard shows Dan a line naming the offer and the version he chose. The main session claims with "offer", and only an offer he picked a version on. ' +
  'An agent the main session dispatched calls this once its worktree is made and before its first change, with "issue" in place of "offer" and the folder of its worktree as the path: it is taken only where the main session recorded a dispatch for that issue, and it answers with the version to build. ' +
  'On a branch that names an issue the claim lasts until its pull request merges; on any other branch it lasts for this session. ' +
  "A checkout on no branch takes no claim from the main session, and an agent's claim there is kept for its issue."

export const COVER_SCHEMA = {
  type: 'object',
  properties: {
    offer: text('The id of the offer Dan answered in this session.'),
    issues: { type: 'array', items: { type: 'integer', minimum: 1 }, description: `The phase issues this offer covers, by number, at most ${MAX_COVERED}.` },
    path: text('The absolute path of the checkout of the repository the issues belong to.'),
  },
  required: ['offer', 'issues', 'path'],
}
export const COVER_DESCRIPTION =
  'Name the phase issues of a milestone built under one offer Dan answered in this session, so a branch that names one of them needs no offer of its own. ' +
  'The guard shows Dan a line naming the offer and the issues. Only the main session covers.'

/** The exempt tool's input, the reason before the kind of work, so the reason is written before the labels that would excuse it. */
export const EXEMPT_SCHEMA = {
  type: 'object',
  properties: {
    reason: { type: 'string', enum: [...EXEMPT_REASONS], description: 'Why this job gets no offer of two versions.' },
    why: text('What the edit is, in a few words of your own. Dan reads them.'),
    kindOfWork: { type: 'string', enum: [...KINDS_OF_WORK], description: 'The kind of work this job is.' },
    whatItIsFor: { type: 'string', enum: [...WHAT_IT_IS_FOR], description: 'What the work is for.' },
    path: PATH,
  },
  required: ['reason', 'why', 'kindOfWork', 'whatItIsFor', 'path'],
}
export const EXEMPT_DESCRIPTION =
  'Say that a job needs no offer of two versions, before its first change. The guard shows Dan a line with your reason. ' +
  `A small mechanical edit is counted: past ${SMALL_EDIT_TEST_BAR.files} files or ${SMALL_EDIT_TEST_BAR.lines} changed lines it is logged as grown. ` +
  'Notes or docs only covers files the guard reads as docs (md, mdx, markdown, txt, rst, adoc) and no other. ' +
  'Only the main session declares one, and it never replaces a claim.'

export const CLAIM_TOOL = `mcp__${MOD}__claim`
export const COVER_TOOL = `mcp__${MOD}__cover`
export const EXEMPT_TOOL = `mcp__${MOD}__exempt`

export const strangers = (input: Record<string, unknown>, schema: { properties: object }, name: string): string[] =>
  Object.keys(input)
    .filter(k => !Object.keys(schema.properties).includes(k))
    .map(k => `the ${name} tool has no place for "${clip(k, 40)}"`)
export const offerFault = (v: unknown): string[] => (typeof v === 'string' && OFFER_ID.test(v) ? [] : [`"offer" must be the id of an offer ${OFFER_TOOL} stored`])
export const pathFault = (v: unknown): string[] => (typeof v === 'string' && v.startsWith('/') ? [] : ['"path" must be the absolute path of a file or folder this job is about to change'])
export const oneOf = (name: string, list: readonly string[], v: unknown): string[] => (among(list, v) ? [] : [`"${name}" must be one of: ${list.join(', ')}`])
export const refusal = (what: string, faults: readonly string[]): string =>
  `${GUARD_SAID} refused this ${what}: ${faults.slice(0, FAULTS_MAX).join('; ')}${faults.length > FAULTS_MAX ? `; and ${faults.length - FAULTS_MAX} more` : ''}. Nothing was recorded.`

/** Why an input is no claim, or undefined when it is one. `what` is the call the claim was made by, as its refusal names it. */
export const claimProblem = (input: Record<string, unknown>, what = 'claim'): string | undefined => {
  const issueFault = input.issue === undefined ? [] : ['"issue" is for an agent the main session dispatched, and the main session claims with "offer"']
  const faults = [...strangers(input, CLAIM_SCHEMA, 'claim'), ...offerFault(input.offer), ...issueFault, ...pathFault(input.path)]
  return faults.length ? refusal(what, faults) : undefined
}
/** Why an input covers nothing, or undefined when it names issues to cover. */
export const coverProblem = (input: Record<string, unknown>): string | undefined => {
  const issues = input.issues
  const named = Array.isArray(issues) && issues.length >= 1 && issues.length <= MAX_COVERED && issues.every(n => isCount(n) && n >= 1) && new Set(issues).size === issues.length
  const faults = [...strangers(input, COVER_SCHEMA, 'cover'), ...offerFault(input.offer), ...(named ? [] : [`"issues" must name the phase issues by number, each once, at most ${MAX_COVERED} of them`]), ...pathFault(input.path)]
  return faults.length ? refusal('cover', faults) : undefined
}
export const whyFault = (v: unknown): string[] => {
  if (typeof v !== 'string' || !v.trim()) return ['"why" must say what the edit is, in a few words of its own']
  const why = v.trim()
  if (/[\r\n]/.test(why)) return ['"why" must be one line']
  if (why.length > WHY_MAX) return [`"why" must be at most ${WHY_MAX} characters`]
  if (why.split(/\s+/).length < 2 || among(EXEMPT_REASONS, bare(why).toLowerCase())) return ['"why" must say what the edit is, in a few words of its own']
  const unseen = shownFault(why)
  return unseen === undefined ? [] : [`"why" would not reach Dan as written: ${unseen}`]
}
/** Why an input is no exemption, or undefined when it is one. */
export const exemptProblem = (input: Record<string, unknown>): string | undefined => {
  const faults = [
    ...strangers(input, EXEMPT_SCHEMA, 'exempt'),
    ...oneOf('reason', EXEMPT_REASONS, input.reason),
    ...whyFault(input.why),
    ...oneOf('kindOfWork', KINDS_OF_WORK, input.kindOfWork),
    ...oneOf('whatItIsFor', WHAT_IT_IS_FOR, input.whatItIsFor),
    ...pathFault(input.path),
  ]
  return faults.length ? refusal('exemption', faults) : undefined
}

// ---- The subject, read ----
//
// Everything from here that takes `$` is a function declaration: past an import, the engine follows
// `$` into a function declaration and into nothing else.

export const iso = (ms: number) => new Date(ms).toISOString()
// The engine lists what a module keeps from the words of its reference, so the plugin is spelled out here.
const subjectsRef = { plugin: 'bigger-is-better', key: 'subjects' } as const
const SUBJECTS_MAX = 50

// The declared state's own type, so a field kept here and not declared there does not compile.
type Cached = BiggerIsBetterSubjects[string]

const cachedIn = (kept: unknown): Record<string, Cached> => {
  const out: Record<string, Cached> = {}
  if (!isFields(kept)) return out
  for (const [root, v] of Object.entries(kept)) {
    const s = isFields(v) && isFields(v.subject) ? v.subject : undefined
    if (!isFields(v) || s === undefined || typeof v.headAt !== 'string') continue
    if (typeof s.key !== 'string' || s.root !== root || typeof s.main !== 'string' || (s.branch !== null && typeof s.branch !== 'string') || typeof s.lasting !== 'boolean' || typeof s.shown !== 'string') continue
    if (!Array.isArray(s.issues) || !s.issues.every(isCount) || typeof s.git !== 'string') continue
    out[root] = { headAt: v.headAt, subject: { key: s.key, root, main: s.main, branch: s.branch, issues: s.issues as number[], lasting: s.lasting, shown: s.shown, git: s.git } }
  }
  return out
}

// Where a checkout keeps its HEAD. A linked worktree keeps it outside its own folder, so git is
// asked where, once, and the place is kept for as long as the file there can be read. What the
// file holds decides nothing here: it does not name the branch for every way git keeps its refs.
async function headPlace($: EngineInterface, root: string, kept: string | undefined, until: () => Until | undefined): Promise<string> {
  if (kept !== undefined) {
    try {
      await $.fs.read(kept)
      return kept
    } catch {
      // Asked of git again below: the checkout may have been made anew.
    }
  }
  const r = await ran($, ['git', '--no-optional-locks', '-C', root, 'rev-parse', '--git-path', 'HEAD'], { timeoutMs: GIT_MS, until: until() })
  const said = r.stdout.trim()
  if (r.exitCode !== 0 || !said) throw new Error(`git could not say where ${root} keeps its HEAD: ${(r.stderr || r.stdout).trim().slice(0, 200) || `it exited ${r.exitCode}`}`)
  const at = tidy(said.startsWith('/') ? said : `${root}/${said}`)
  await $.fs.read(at)
  return at
}

const folderOf = (file: string) => file.slice(0, Math.max(0, file.lastIndexOf('/')))

// How many times a subject is put with what the session keeps before it is left to the next change.
const KEEP_TRIES = 5

// One checkout's subject put with what the session keeps, read here and written at the version
// read. A merge takes what is kept as the branches this session read, so a caller writing what it
// read before it asked git would put a checkout another caller kept since back on the branch it had
// left. A write the engine refuses, because another landed first, is made again from a new read.
async function keep($: EngineInterface, root: string, entry: Cached): Promise<void> {
  for (let i = 0; i < KEEP_TRIES; i++) {
    const held = await $.state.get(subjectsRef)
    const next = Object.entries({ ...cachedIn(held.value), [root]: entry })
    const kept = Object.fromEntries(next.slice(Math.max(0, next.length - SUBJECTS_MAX)))
    if ((await $.state.set(subjectsRef, kept, { ifVersion: held.version })).isSet) return
  }
  throw new Error(`what the session keeps changed underneath each write of the subject of ${root}`)
}

/**
 * Every subject this session has read, by its checkout's root, or what stopped them being read:
 * a session that read none answers an empty list, never `unread`. Never throws.
 */
export async function subjectsRead($: EngineInterface): Promise<{ subjects: Subject[] } | { unread: unknown }> {
  try {
    return { subjects: Object.values(cachedIn((await $.state.get(subjectsRef)).value)).map(c => c.subject) }
  } catch (err) {
    return { unread: err }
  }
}

// Whether two readings of a checkout's subject agree in every part.
const sameSubject = (a: Subject, b: Subject): boolean =>
  a.key === b.key &&
  a.root === b.root &&
  a.main === b.main &&
  a.branch === b.branch &&
  a.lasting === b.lasting &&
  a.shown === b.shown &&
  a.git === b.git &&
  a.issues.length === b.issues.length &&
  a.issues.every((n, i) => n === b.issues[i])

/**
 * The subject of a change to `path`: null outside a git checkout. The branch is mod-kit's reading,
 * so a rebase in progress is the branch it is rebasing, and a checkout on no branch is placed in
 * its repository's main working tree. mod-kit is asked at every change and is the one place that
 * knows whether a branch it read still stands: a checkout's HEAD file does not say so for every
 * way git keeps its refs. What the session keeps is where git keeps the checkout's HEAD, asked of
 * git once, and the subject, written only when either differs. It throws when the checkout cannot
 * be read, which is the guard's own failure and never a verdict. `until` is read as git is asked,
 * for the end of whatever waits on that read by the clock (programs.ts `Until`).
 */
export async function subjectAt($: EngineInterface, path: string, until: () => Until | undefined = () => undefined): Promise<Subject | null> {
  const root = await $.modkit.workingTree({ path: tidy(path) })
  if (!root) return null
  let kept: Record<string, Cached> = {}
  try {
    kept = cachedIn((await $.state.get(subjectsRef)).value)
  } catch {
    // The place is asked of git below, and the subject kept again.
  }
  const was = kept[root]
  // Asked at once: each is a wait of its own, and neither needs the other's answer.
  const [headAt, b] = await Promise.all([headPlace($, root, was?.headAt, until), $.modkit.branch({ path: root })])
  const git = folderOf(headAt)
  if (b === null) return null
  let subject: Subject
  if ('branch' in b) subject = branchSubject(b.root, b.main, b.branch, b.isDefault, b.issues, git)
  else if (b.isDetached === true && b.main !== null) subject = treeSubject(root, b.main, git)
  else throw new Error(`git could not say which branch ${root} is on: ${b.unreadable}`)
  if (was !== undefined && was.headAt === headAt && sameSubject(was.subject, subject)) return subject
  try {
    await keep($, root, { headAt, subject })
  } catch {
    // A subject that could not be kept is kept at the next change.
  }
  return subject
}

// ---- Passes in the store ----

/** The SHA-256 of a text as 64 hex digits. A subject holds a path, and a store key has a length limit. */
export const sha256 = async (s: string): Promise<string> => {
  const bytes = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s)))
  return Array.from(bytes, b => b.toString(16).padStart(2, '0')).join('')
}
export const PASS_PREFIX = 'pass:'
const SWEPT_KEY = 'sweep:last'
/** The key a subject's pass is kept under: its subject, and its session too where it does not last past one. */
export const passKey = async (subject: string, lasting: boolean, session: string): Promise<string> => `${PASS_PREFIX}${await sha256(lasting ? subject : `${subject}\n${session}`)}`
/** The key the pass seeded for a branch under way before the guard refused is kept under: its branch's alone, whichever session works there and whether or not the branch names an issue. */
export const seededKey = (subject: string): Promise<string> => passKey(subject, true, '')

type Held = { key: string; version: number; pass?: Pass }

/** What heldAt throws where the store holds a value under a pass's key that does not read as one. */
class PassUnread extends Error {}

export async function heldAt($: EngineInterface, key: string, subject: string): Promise<Held> {
  const r = await readAt($, key)
  if (r.value === undefined || r.value === null) return { key, version: r.version }
  const read = readPass(subject, r.value)
  if ('unread' in read) throw new PassUnread(`what the store holds as the pass for ${subject} no longer reads as one: ${read.unread}`)
  return { key, version: r.version, pass: read.pass }
}

// ---- The jobs claimed under each offer (claimed.ts) ----

/** The jobs the store keeps as claimed under `offer`, none where it keeps no record, with the version the record is held at. Throws when the store fails or what it keeps does not read. */
export async function claimedUnder($: EngineInterface, offer: string): Promise<{ jobs: ClaimedJob[]; version: number }> {
  const r = await readAt($, claimedKey(offer))
  if (r.value === undefined || r.value === null) return { jobs: [], version: r.version }
  const read = readClaimed(offer, r.value)
  if ('unread' in read) throw new Error(`what the store holds as the jobs claimed under offer ${offer} no longer reads as that record: ${read.unread}`)
  return { jobs: read.claimed.jobs, version: r.version }
}

/**
 * A pass, or a record of the jobs claimed under an offer, that the store keeps and this guard cannot
 * read: the key it is kept under, each subject its value still names, why it does not read, and
 * whether a newer guard wrote it. `offer` is there for a record of claimed jobs, and `named` with
 * what each job entry still says of its kind of work where that is a value of the list. The
 * subjects come from a value no reader took, so they say where to look and nothing else about
 * the record.
 */
export type Broken = {
  key: string
  subjects: string[]
  why: string
  newer: boolean
  offer?: string
  named?: { subject: string; kindOfWork?: (typeof KINDS_OF_WORK)[number]; whatItIsFor?: (typeof WHAT_IT_IS_FOR)[number] }[]
}

/**
 * Every record of the jobs claimed under an offer that the store keeps and reads, among `keys`, with
 * how many it keeps that do not read, why the first does not, and each of those in `broken`. Throws
 * when the store fails.
 */
export async function claimedKept($: EngineInterface, keys: readonly string[]): Promise<{ records: Claimed[]; unread: number; why: string; broken: Broken[] }> {
  const records: Claimed[] = []
  const broken: Broken[] = []
  let unread = 0
  let why = ''
  for (const key of keys) {
    if (!key.startsWith(CLAIMED_PREFIX)) continue
    const r = await readAt($, key)
    if (r.value === undefined || r.value === null) continue
    const read = readClaimed(key.slice(CLAIMED_PREFIX.length), r.value)
    if ('unread' in read) {
      unread += 1
      if (!why) why = read.unread
      const jobs: unknown[] = isFields(r.value) && Array.isArray(r.value.jobs) ? r.value.jobs : []
      const named = jobs.flatMap(j =>
        isFields(j) && typeof j.subject === 'string'
          ? [{ subject: j.subject, ...(among(KINDS_OF_WORK, j.kindOfWork) ? { kindOfWork: j.kindOfWork } : {}), ...(among(WHAT_IT_IS_FOR, j.whatItIsFor) ? { whatItIsFor: j.whatItIsFor } : {}) }]
          : [],
      )
      broken.push({ key, offer: key.slice(CLAIMED_PREFIX.length), subjects: named.map(n => n.subject), named, why: read.unread, newer: writtenLater(r.value, CLAIMED_FORMAT) })
    } else records.push(read.claimed)
  }
  return { records, unread, why, broken }
}

// One change to the jobs kept under an offer, written over the version they were read at and read
// back. `change` answers undefined where there is nothing to write. It answers the jobs as they
// were before it. A record left with no job is removed.
async function claimedChanged($: EngineInterface, offer: string, change: (jobs: readonly ClaimedJob[]) => ClaimedJob[] | undefined): Promise<ClaimedJob[]> {
  const key = claimedKey(offer)
  for (let i = 0; i < TRIES; i++) {
    const held = await claimedUnder($, offer)
    const next = change(held.jobs)
    if (next === undefined || (!next.length && !held.jobs.length)) return held.jobs
    const record: Claimed = { v: CLAIMED_FORMAT, offer, jobs: next }
    if (!(next.length ? await setAt($, key, record, held.version) : await deleteAt($, key, held.version))) continue
    const back = (await claimedUnder($, offer)).jobs
    if (back.length !== next.length || !next.every((j, n) => back[n]?.subject === j.subject && back[n]?.at === j.at && back[n]?.over?.at === j.over?.at)) throw new Error('the store did not keep it')
    return held.jobs
  }
  throw new Error('the jobs claimed under the offer were changed by another write each time it was tried')
}

/** What a pass holds of a claim under Dan's pick, or undefined for a pass of any other kind. */
export const claimOf = (p: Pass | undefined): ClaimedPass | undefined =>
  p !== undefined && p.kind === 'claimed' && p.offer !== undefined && p.picked !== undefined && p.kindOfWork !== undefined && p.whatItIsFor !== undefined
    ? {
        subject: p.subject,
        at: p.at,
        session: p.session,
        agent: p.agent,
        lasting: p.lasting,
        picked: p.picked,
        kindOfWork: p.kindOfWork,
        whatItIsFor: p.whatItIsFor,
        offer: p.offer,
        ...(p.ended !== undefined ? { ended: { at: p.ended.at, ...(p.ended.pr !== undefined ? { pr: p.ended.pr } : {}) } } : {}),
      }
    : undefined

/**
 * Takes back the job a claim put under `offer` for `subject` at `at`, and puts back `was`, the job
 * the subject had there before. For a caller that undoes a pass keepPass kept. Throws when the
 * store fails.
 */
export async function claimTakenBack($: EngineInterface, offer: string, subject: string, at: string, was?: ClaimedJob): Promise<void> {
  await claimedChanged($, offer, jobs => takenBack(jobs, subject, at, was))
}

/**
 * Takes off the mark a pass written at `at` put on the job `subject` has under `offer`, the job
 * staying. For a caller that puts back a pass keepPass wrote over. Throws when the store fails.
 */
export async function overTakenBack($: EngineInterface, offer: string, subject: string, at: string): Promise<void> {
  await claimedChanged($, offer, jobs => unmarked(jobs, subject, at))
}

const passesSaid = (n: number) => `${n} ${n === 1 ? 'pass' : 'passes'}`

/** What a hold or a refusal says of a record a newer version of the guard wrote. */
export const NEWER_GUARD = "A newer version of the guard wrote it, which this session's guard cannot read. Pull the config (claude-sync pull) and start a new session: its guard reads it."

// What the store holds under `key` where it reads as a pass under no format, for a claim under
// Dan's pick to be written over it. Nothing is removed here: the claim's own write lands over the
// value at the version answered, so a claim that then fails leaves the pass where it was. With
// `keep` the value goes whole to the errors file first, and where it cannot be kept there this
// throws. One a newer guard wrote is never written over, and throws.
async function unreadAt($: EngineInterface, key: string, subject: string, keep: boolean): Promise<{ held: Held; why?: string }> {
  const r = await readAt($, key)
  if (r.value === undefined || r.value === null) return { held: { key, version: r.version } }
  const read = isFields(r.value) && typeof r.value.subject === 'string' ? readPass(subject, r.value) : { unread: 'it names no subject' }
  if (!('unread' in read)) return { held: { key, version: r.version, pass: read.pass } }
  if (writtenLater(r.value, PASS_LATEST)) throw new Error(`what the store holds as the pass for ${subject} is not written over: ${read.unread}. ${NEWER_GUARD}`)
  if (keep) await errorKept($, `read what the store held as a pass for ${subject}, in its store as ${key}, kept here before a claim under Dan's pick is written over it`, read.unread, r.value)
  return { held: { key, version: r.version }, why: read.unread }
}

// Removes every pass kept under another key than `key` whose value still names `subject` and
// reads under no format, once a claim under Dan's pick stands at `key`. Each goes whole to the
// errors file and only then is removed. One a newer guard wrote is left. It answers why each one
// removed did not read.
async function unreadElsewhere($: EngineInterface, key: string, subject: string): Promise<string[]> {
  const whys: string[] = []
  for (const k of (await $.store.keys()).filter(k => k.startsWith(PASS_PREFIX) && k !== key)) {
    const r = await readAt($, k)
    if (!isFields(r.value) || r.value.subject !== subject) continue
    const read = readPass(subject, r.value)
    if (!('unread' in read) || writtenLater(r.value, PASS_LATEST)) continue
    await errorKept($, `read what the store held as a pass for ${subject}, in its store as ${k}, kept here before it is removed for a claim under Dan's pick`, read.unread, r.value)
    if (!(await deleteAt($, k, r.version))) throw new Error('a pass that does not read was changed by another write as it was removed')
    whys.push(read.unread)
  }
  return whys
}

// A pass written over what the store held when it was read, and never over a live pass from Dan's
// answer when the new one is a tool's. It answers the pass that stands in its way, or what it wrote
// with what the key held before: `replaced` where that was a live pass, `before` live or ended.
// `sending` is handed what the key held each time a write is about to be sent, so a caller that
// undoes its writes knows of one the store kept and this could not read back.
//
// A claim under Dan's pick is the way out of a pass that reads under no format: it is written
// over one at its own key (unreadAt), and once it stands any other of its subject is removed
// (unreadElsewhere). `aside` says why each did not read.
// A pass a tool writes of its own accord sets nothing aside, since what does not read may be a
// pass from Dan's answer, which no tool's pass is written over.
//
// Every pass is written here, so the jobs claimed under each offer are kept here too, each before
// the write that needs it: a claim's own job before its pass, and the job of a claim under another
// offer, marked written over, before a pass is written over it, whichever code wrote that claim. A
// pass that is not kept, for a failure or for a pass standing in its way, has both undone: the
// claim's job is taken back, so no job stands for a claim that failed, and the mark is taken off the
// other offer's job. `job` is what the claim's subject had under its offer before, for a caller
// that undoes the pass.
export async function keepPass(
  $: EngineInterface,
  key: string,
  next: (was: Pass | undefined) => Pass,
  sending?: (held: Held) => void,
): Promise<{ kept: Pass; version: number; replaced?: Pass; before?: Pass; job?: { was?: ClaimedJob }; aside?: string[] } | { standing: Pass }> {
  // Each is set as its write is about to be sent, so a write the store keeps and cannot read back is still undone.
  const put: { job?: { claim: ClaimedPass; was?: ClaimedJob }; marks: { offer: string; subject: string; at: string }[] } = { marks: [] }
  // Undoes both, and answers what it could not undo. Taking back what is not there writes nothing.
  const unput = async (): Promise<string[]> => {
    const left: string[] = []
    const job = put.job
    if (job !== undefined)
      try {
        await claimTakenBack($, job.claim.offer, job.claim.subject, job.claim.at, job.was)
      } catch (undo) {
        left.push(`the job this claim had put under offer ${job.claim.offer} could not be taken back (${errorText(undo, MOD)}), so a result can still be recorded for it`)
      }
    for (const m of put.marks)
      try {
        await overTakenBack($, m.offer, m.subject, m.at)
      } catch (undo) {
        left.push(`the job kept under offer ${m.offer} is still marked written over (${errorText(undo, MOD)})`)
      }
    return left
  }
  const first = next(undefined)
  const dans = first.from === 'dan' && first.kind === 'claimed'
  // Why what the key held did not read, once it is in the errors file for this claim to be written over it.
  let over: string | undefined
  let standing: Pass | undefined
  try {
    for (let i = 0; i < TRIES; i++) {
      let held: Held
      try {
        held = await heldAt($, key, first.subject)
      } catch (err) {
        if (!dans || !(err instanceof PassUnread)) throw err
        const unread = await unreadAt($, key, first.subject, over === undefined)
        held = unread.held
        over = unread.why ?? over
      }
      const was = live(held.pass) ? held.pass : undefined
      const pass = next(was)
      if (pass.from === 'tool' && was?.from === 'dan') {
        standing = was
        break
      }
      sending?.(held)
      const claim = claimOf(pass)
      if (claim !== undefined && put.job === undefined)
        await claimedChanged($, claim.offer, jobs => {
          const before = jobs.find(j => j.subject === claim.subject)
          put.job = { claim, ...(before !== undefined ? { was: before } : {}) }
          return noted(jobs, claim)
        })
      const under = claimOf(held.pass)
      if (under !== undefined && under.offer !== claim?.offer)
        await claimedChanged($, under.offer, jobs => {
          if (!put.marks.some(m => m.offer === under.offer && m.at === pass.at)) put.marks.push({ offer: under.offer, subject: under.subject, at: pass.at })
          return writtenOver(jobs, under, { at: pass.at, kind: pass.kind, ...(pass.offer !== undefined ? { offer: pass.offer } : {}) })
        })
      if (!(await setAt($, key, pass, held.version))) continue
      const back = await heldAt($, key, pass.subject)
      if (back.pass === undefined || back.pass.at !== pass.at || back.pass.kind !== pass.kind) throw new Error('the store did not keep it')
      const job = put.job
      // Only now that the claim stands is any other unreadable pass of its subject removed, so a
      // claim that failed has taken nothing away. A branch's pass can be kept under the key of
      // another session; an issue's is kept under one key.
      const aside = over !== undefined ? [over] : []
      if (dans && !first.subject.startsWith('issue:')) {
        const others = await step($, `remove the other passes it keeps for ${first.subject} that do not read`, 'the claim stands, and a merge of that branch is held for such a pass until it is claimed again', () =>
          unreadElsewhere($, key, first.subject),
        )
        if (!('said' in others)) aside.push(...others.value)
      }
      // The claim stands by now, so a line that cannot be shown is a step of its own: thrown here it
      // would take back the job of a claim that was kept.
      if (aside.length)
        await step(
          $,
          `say that a claim under Dan's pick replaced ${passesSaid(aside.length)} it kept for ${first.subject} that did not read as one`,
          `the claim stands, and ${aside.length === 1 ? 'the pass' : 'each pass'} it replaced is kept in the errors file`,
          async () => $.ui.log(`${GUARD_SAID} replaced ${passesSaid(aside.length)} it kept that did not read as one (${aside.join('; ')}) with a claim under Dan's pick; ${aside.length === 1 ? 'it is' : 'each is'} kept in ${await errorsShown($)}.`),
        )
      return {
        kept: pass,
        version: back.version,
        ...(was !== undefined ? { replaced: was } : {}),
        ...(held.pass !== undefined ? { before: held.pass } : {}),
        ...(job !== undefined ? { job: job.was !== undefined ? { was: job.was } : {} } : {}),
        ...(aside.length ? { aside } : {}),
      }
    }
    if (standing === undefined) throw new Error('the pass was changed by another write each time it was tried')
  } catch (err) {
    const left = await unput()
    throw left.length ? new Error(`${errorText(err, MOD)}, and ${left.join(', and ')}`) : err
  }
  // A pass that landed between two tries stands in the way: what an earlier try put is undone as for a failure.
  const left = await unput()
  if (left.length) throw new Error(`a pass from Dan's answer stands in its place, and ${left.join(', and ')}`)
  return { standing }
}

// One write of a cover, listed before it is sent: the key, the issue's subject, and what the key
// held when it was read. `version` is the store's after the write, known once it was read back.
// `job` is there once the pass was kept: what the issue had under the cover's offer before (keepPass).
type Written = { key: string; issue: number; subject: string; before?: Pass; version?: number; job?: { was?: ClaimedJob } }

// What became of a write a cover sent and could not read back: the version to undo it at where
// the key holds the cover's own pass, `absent` where it holds anything else, and `unread` where
// the store could not say, which is said as a failure of its own. Never throws.
async function unconfirmed($: EngineInterface, w: Written, own: (pass: Pass) => boolean, offer: string): Promise<number | 'absent' | 'unread'> {
  const s = await step($, `read whether the pass this cover wrote for issue #${w.issue} was kept`, `it may still stand under offer ${offer}`, async () => {
    const held = await heldAt($, w.key, w.subject)
    return held.pass !== undefined && own(held.pass) ? held.version : ('absent' as const)
  })
  return 'said' in s ? 'unread' : s.value
}

// Undoes one pass a cover wrote before a later one of its issues failed: the pass the issue had
// before, live or ended, is put back over it, and the key is removed only where it had none. It
// answers whether the issue is as it was before the cover. Never throws.
async function unkeep($: EngineInterface, w: Written, version: number, offer: string): Promise<boolean> {
  const doing = w.before !== undefined ? `put back the pass issue #${w.issue} had before this cover` : `take back the pass this cover wrote for issue #${w.issue}`
  const s = await step($, doing, `it may still stand under offer ${offer}`, async () => {
    const undone = w.before !== undefined ? await setAt($, w.key, w.before, version) : await deleteAt($, w.key, version)
    if (!undone) throw new Error('it had changed since this cover wrote it')
  })
  return !('said' in s)
}

export type Found = { pass: Pass; key: string } | { none: 'no-pass' | 'pass-ended' }

// The issues of the repository `main` that `agent` holds a pass for, written in `session`. A
// checkout on no branch names no issue, and an agent's claim there is kept for the issue its
// dispatch names, so its changes are placed by who makes them. A stored value that is no pass of
// such an issue is another subject's and is passed over.
async function claimedOnNoBranch($: EngineInterface, main: string, agent: string, session: string): Promise<string[]> {
  const lead = `issue:${main}#`
  const out: string[] = []
  for (const key of (await $.store.keys()).filter(k => k.startsWith(PASS_PREFIX))) {
    const v: unknown = await $.store.get(key)
    if (isFields(v) && typeof v.subject === 'string' && v.subject.startsWith(lead) && v.agent === agent && v.session === session) out.push(v.subject)
  }
  return out
}

/**
 * The live pass a change to `subject` is made under: a claim before any other, the branch's own
 * before an issue's. A change `agent` makes in a checkout on no branch is also under the pass that
 * agent claimed for an issue of the repository. With none, whether a pass was there and has ended. A pass written for an
 * exempt pairing has ended once the pairing is out of the pairings file. It throws when a stored
 * pass, or the pairings file such a pass rests on, cannot be read, which is the guard's own failure
 * and never a verdict.
 */
export async function passFor($: EngineInterface, subject: Subject, agent: string | null = null): Promise<Found> {
  const session = await $.session.id()
  const places: [string, string][] = [[subject.key, await passKey(subject.key, subject.lasting, session)]]
  for (const n of subject.issues) places.push([issueSubject(subject.main, n), await passKey(issueSubject(subject.main, n), true, session)])
  if (subject.branch === null && agent !== null) for (const name of await claimedOnNoBranch($, subject.main, agent, session)) places.push([name, await passKey(name, true, session)])
  // A branch that names no issue keeps its own pass for one session only, so the pass seeded for it
  // before the guard refused is read from the key that pass alone is written under.
  const seededAt = subject.branch !== null && !subject.lasting ? await seededKey(subject.key) : undefined
  if (seededAt !== undefined) places.push([subject.key, seededAt])
  let found: { pass: Pass; key: string } | undefined
  let ended = false
  for (const [name, key] of places) {
    const held = await heldAt($, key, name)
    if (held.pass === undefined || (key === seededAt && held.pass.kind !== 'predates-guard')) continue
    if (!live(held.pass) || !(await pairingStands($, held.pass))) ended = true
    else if (found === undefined || (held.pass.kind === 'claimed' && found.pass.kind !== 'claimed')) found = { pass: held.pass, key }
  }
  return found ?? { none: ended ? 'pass-ended' : 'no-pass' }
}

// One change to a stored pass, written over the version it was read at.
async function changed($: EngineInterface, key: string, subject: string, change: (pass: Pass) => Pass | undefined): Promise<Pass | undefined> {
  for (let i = 0; i < TRIES; i++) {
    const held = await heldAt($, key, subject)
    if (!live(held.pass)) return undefined
    const next = change(held.pass)
    if (next === undefined) return undefined
    if (await setAt($, key, next, held.version)) return next
  }
  throw new Error('the pass was changed by another write each time it was tried')
}

/** Marks a pass used now, where it was last marked long enough ago. Throws when the store fails. */
export async function stamped($: EngineInterface, found: { pass: Pass; key: string }): Promise<void> {
  const now = await $.clock.now()
  if (now - Date.parse(found.pass.used) < USED_EVERY_MS) return
  await changed($, found.key, found.pass.subject, p => ({ ...p, used: iso(now) }))
}

/**
 * One write counted under a small edit exemption, and whether it took the exemption past the bar.
 * The crossing is written to the events file once, and the pass still passes.
 */
export async function counted($: EngineInterface, found: { pass: Pass; key: string }, file: string, lines: number | null): Promise<boolean> {
  if (found.pass.exempt?.reason !== 'small mechanical edit' || found.pass.exempt.crossed !== undefined) return false
  const at = iso(await $.clock.now())
  let crossed = false
  const next = await changed($, found.key, found.pass.subject, p => {
    const w = withWrite(p, file, lines, at)
    crossed = w.crossed
    return w.pass === p ? undefined : w.pass
  })
  if (!crossed || next?.exempt === undefined) return false
  await event($, 'exemption-crossed', { subject: next.subject, reason: next.exempt.reason, files: next.exempt.files.length, lines: next.exempt.lines, bar: SMALL_EDIT_TEST_BAR })
  return true
}

/**
 * Ends the passes a merged pull request was built under: its branch's, and each issue's. It answers
 * the subjects it ended. A pass that cannot be read or written is the guard's own failure, said
 * for that pass, and the others are still ended. Never throws.
 */
export async function endPasses($: EngineInterface, main: string, branch: string, issues: readonly number[], pr: number): Promise<string[]> {
  const ended: string[] = []
  await step($, `end the passes of pull request ${pr} it saw merge`, 'those passes still pass', async () => {
    const session = await $.session.id()
    const subjects = [`${main}@${branch}`, ...issues.map(n => issueSubject(main, n))]
    const at = iso(await $.clock.now())
    for (const subject of subjects) {
      await step($, `end the pass of pull request ${pr} it saw merge`, 'that pass still passes', async () => {
        // A branch's pass is under its subject where it lasts, and under this session too where it does not.
        const keys = subject.startsWith('issue:') ? [await passKey(subject, true, session)] : [await passKey(subject, true, session), await passKey(subject, false, session)]
        for (const key of keys) {
          const done = await changed($, key, subject, p => ({ ...p, ended: { at, why: 'merged', pr } }))
          if (done === undefined) continue
          ended.push(subject)
          await event($, 'pass-ended', { subject, why: 'merged', pr, pass: done.kind })
        }
      })
    }
  })
  return ended
}

// ---- What another feature of the guard keeps beside the passes ----

/**
 * Keeps `pass` as the pass of `subject`, written over what the store held when it was read and read
 * back. It answers what it kept, with the live pass it replaced, or the live pass from Dan's answer
 * that stands in a tool's way. Throws when the store fails or does not keep it.
 */
export async function passKept($: EngineInterface, subject: Subject, pass: Pass): Promise<{ kept: Pass; replaced?: Pass } | { standing: Pass }> {
  const done = await keepPass($, await passKey(subject.key, subject.lasting, pass.session), () => pass)
  if ('standing' in done) return done
  return { kept: done.kept, ...(done.replaced !== undefined ? { replaced: done.replaced } : {}) }
}

/** The pass a subject holds for a session, live or ended, or none. Throws when the stored one cannot be read. */
export async function passOf($: EngineInterface, subject: string, lasting: boolean, session: string): Promise<Pass | undefined> {
  return (await heldAt($, await passKey(subject, lasting, session), subject)).pass
}

/** A stored value with the version it is held at, 0 for a key that holds nothing. Throws on a store without versions. */
export async function storeRead($: EngineInterface, key: string): Promise<{ value: unknown; version: number }> {
  return readAt($, key)
}
/** A write that lands only over the version it names, and whether it landed. */
export async function storeWrite($: EngineInterface, key: string, value: unknown, version: number): Promise<boolean> {
  return setAt($, key, value, version)
}
/** A removal that lands only over the version it names, and whether it landed. */
export async function storeRemove($: EngineInterface, key: string, version: number): Promise<boolean> {
  return deleteAt($, key, version)
}

// ---- What ends a stored offer and a pass nobody ends ----

const bytesOf = (v: unknown): number => new TextEncoder().encode(JSON.stringify(v) ?? '').length
const lastTouched = (s: Stored): number => Math.max(Date.parse(s.at), Date.parse(s.picked?.at ?? s.at), Date.parse(s.declined?.at ?? s.at))

/**
 * The store's clearing out, at a session start where none has finished within SWEEP_EVERY_MS: an
 * ended pass and a pass its session left behind go once they are KEEP_DAYS old, and then an offer
 * that old which no remaining pass names and under which no subject that still has a pass was
 * claimed, and with an offer what is kept of the jobs claimed under it and of its pick being
 * offered again. The decisions file keeps every offer whole, so nothing is lost with the stored
 * copy. What cannot be read is left where it is and counted. Never throws.
 */
export async function swept($: EngineInterface): Promise<void> {
  await step($, 'clear out its store', 'nothing more was removed, and the store grows until a later start clears it', async () => {
    const keys = (await $.store.keys()).filter(k => k.startsWith(PASS_PREFIX) || k.startsWith(OFFER_PREFIX) || k.startsWith(CLAIMED_PREFIX) || k.startsWith(REPLACED_PREFIX))
    if (!keys.length) return
    const now = await $.clock.now()
    const last: unknown = await $.store.get(SWEPT_KEY)
    if (typeof last === 'number' && now >= last && now - last < SWEEP_EVERY_MS) return
    const old = (at: number) => now - at > KEEP_DAYS * DAY_MS
    const count = { offers: 0, passes: 0, jobs: 0, offeredAgain: 0, unread: 0, idle: 0, kept: 0, bytes: 0 }
    const named = new Set<string>()
    // The subjects whose pass stays, whichever offer it names.
    const passing = new Set<string>()
    const idle: string[] = []
    for (const key of keys.filter(k => k.startsWith(PASS_PREFIX))) {
      const r = await readAt($, key)
      const read = isFields(r.value) && typeof r.value.subject === 'string' ? readPass(r.value.subject, r.value) : { unread: 'it names no subject' }
      if ('unread' in read) {
        count.unread++
        count.bytes += bytesOf(r.value)
        continue
      }
      const p = read.pass
      if ((p.ended !== undefined && old(Date.parse(p.ended.at))) || (p.ended === undefined && !p.lasting && old(Date.parse(p.used)))) {
        if (await deleteAt($, key, r.version)) {
          count.passes++
          continue
        }
      }
      if (p.offer !== undefined) named.add(p.offer)
      passing.add(p.subject)
      if (live(p) && p.lasting && now - Date.parse(p.used) > PASS_IDLE_DAYS_TEST_BAR * DAY_MS) idle.push(p.subject)
      count.kept++
      count.bytes += bytesOf(r.value)
    }
    // An offer also stays while a subject claimed under it still has a pass, though that pass now
    // names another offer, and while what is kept of its jobs cannot be read: a result for such a
    // job is read against the offer.
    const records: { key: string; offer: string; version: number; bytes: number }[] = []
    for (const key of keys.filter(k => k.startsWith(CLAIMED_PREFIX))) {
      const id = key.slice(CLAIMED_PREFIX.length)
      const r = await readAt($, key)
      if (r.value === undefined || r.value === null) continue
      const read = readClaimed(id, r.value)
      if ('unread' in read) {
        count.unread++
        count.bytes += bytesOf(r.value)
        named.add(id)
        continue
      }
      if (read.claimed.jobs.some(j => passing.has(j.subject))) named.add(id)
      records.push({ key, offer: id, version: r.version, bytes: bytesOf(r.value) })
    }
    const stays = new Set<string>()
    for (const o of await offersKept($, keys)) {
      if ('unread' in o) {
        count.unread++
        count.bytes += bytesOf(o.value)
        stays.add(o.id)
        continue
      }
      if (old(lastTouched(o.stored)) && !named.has(o.id) && (await deleteAt($, o.key, o.version))) {
        count.offers++
        continue
      }
      stays.add(o.id)
      count.kept++
      count.bytes += bytesOf(o.value)
    }
    // What is kept of an offer's jobs goes with the offer.
    for (const record of records) {
      if (!stays.has(record.offer) && (await deleteAt($, record.key, record.version))) count.jobs++
      else count.bytes += record.bytes
    }
    // So does the record of its pick being offered again, read or not: it says nothing once the pick is gone.
    for (const key of keys.filter(k => k.startsWith(REPLACED_PREFIX))) {
      const r = await readAt($, key)
      if (r.value === undefined || r.value === null) continue
      if (!stays.has(key.slice(REPLACED_PREFIX.length)) && (await deleteAt($, key, r.version))) count.offeredAgain++
      else count.bytes += bytesOf(r.value)
    }
    // Written once the store has been gone through, so a sweep that failed runs again at the next start.
    await $.store.set(SWEPT_KEY, now)
    count.idle = idle.length
    await event($, 'swept', { ...count, keepDays: KEEP_DAYS })
    if (idle.length) await event($, 'pass-idle', { count: idle.length, days: PASS_IDLE_DAYS_TEST_BAR, subjects: idle.slice(0, 20) })
    if (count.bytes > STORE_WARN_BYTES) {
      const mb = (n: number) => (n / (1024 * 1024)).toFixed(1)
      await $.ui.log(
        `${GUARD_SAID}'s store is filling: it holds ${mb(count.bytes)} MB of the 4 MB it can, and once it is full no new offer can be kept. What stays is a pass whose pull request the guard never saw merge; ending those by age waits on claude-config#4186.`,
      )
    }
  })
}

// ---- The tools ----

// `unkept` is step.ts's, handed on here for the tools that import their parts from this module.
export { unkept }

export type Answer = { deny: string } | { result: string }

export async function refused($: EngineInterface, tool: string, why: string, deny: string, rest: Record<string, unknown> = {}): Promise<Answer> {
  await event($, `${tool}-refused`, { why, ...rest })
  return { deny }
}

// An offer a pass can be written from: one Dan picked a version on, in this session. A missing
// answer is never read as his choice, so an offer still waiting, and one he closed, bind nothing.
// `boundElsewhere` is for a caller that holds a live pass naming this offer, which binds his answer
// whichever session he gave it in. A refusal is logged under the tool's own name, and `called` is
// the call to send again where the offer could not be read.
export async function pickedHere($: EngineInterface, id: string, tool: string, boundElsewhere = false, called: string = tool): Promise<{ stored: Stored; picked: StoredPick } | Answer> {
  const read = await step($, `read offer ${id}`, 'nothing was recorded', () => storedOffer($, id))
  if ('said' in read) return unkept(read, `Send the ${called} again, and if it fails again tell Dan.`)
  const s: Stored | undefined = read.value
  if (s === undefined) return refused($, tool, 'unknown-offer', `No offer is stored under ${id}. Make the offer with ${OFFER_TOOL} and ask Dan first.`, { offer: id })
  if (s.state === 'pending') return refused($, tool, 'unanswered', `Offer ${id} still waits on Dan's choice, so there is nothing to build under yet. Ask him with the call the offer tool handed over.`, { offer: id })
  if (s.state === 'declined' || s.picked === undefined)
    return refused($, tool, 'declined', `Offer ${id} was closed with no pick: Dan does not accept that there is no bigger version. Work out a bigger version and make a new offer with ${OFFER_TOOL}.`, { offer: id })
  if (!boundElsewhere && s.picked.session !== (await $.session.id()))
    return refused($, tool, 'another-session', `Offer ${id} was answered in another session, and a pass binds an answer Dan gave in this one. Make the offer again here with ${OFFER_TOOL} and ask him.`, { offer: id })
  return { stored: s, picked: s.picked.picked }
}

// The subject a tool's path stands in, or the answer that refuses it. A refusal is logged under
// the tool's own name, and `called` is the word Dan reads for what the tool records.
export async function placed($: EngineInterface, path: string, tool: string, called: string = tool): Promise<{ subject: Subject } | Answer> {
  const read = await step($, `read which branch this ${called} is for`, 'nothing was recorded', () => subjectAt($, path))
  if ('said' in read) return unkept(read, 'Send it again, and if it fails again tell Dan.')
  const subject: Subject | null = read.value
  if (subject === null) return refused($, tool, 'no-checkout', `${clip(path)} is in no git checkout. The guard judges only changes inside one, so there is nothing to record a pass for.`)
  return { subject }
}

/**
 * The answer that refuses a tool about to keep a pass for the checkout its path is in, where that
 * path is not on disk: `placed` finds the checkout of a path by the nearest folder above it that
 * is one, so a worktree not made yet is placed in the main checkout, which is another job's
 * (#4722). Undefined where the path is there. A tool that reads only which repository a path is in
 * (dispatch, cover) does not ask. `called` is the word Dan reads for what the tool records,
 * `builder` is for a dispatched agent, which is told to hand back at any other refusal, and `done`
 * is what the call would have done, for a tool that neither claims nor records.
 */
export async function notOnDisk(
  $: EngineInterface,
  path: string,
  tool: string,
  called: string = tool,
  told: { builder?: boolean; rest?: Record<string, unknown>; done?: string } = {},
): Promise<Answer | undefined> {
  const done = told.done ?? (tool === 'claim' ? 'claimed' : 'recorded')
  const look = await step($, `look whether the path of this ${called} is on disk`, `nothing was ${done}`, () => $.fs.exists(tidy(path)))
  if ('said' in look) return unkept(look, 'Send it again, and if it fails again tell Dan.')
  if (look.value) return undefined
  return refused(
    $,
    tool,
    'path-not-there',
    `${clip(path)} is not on disk yet, so the guard cannot tell which checkout and branch this job is built in. Nothing was ${done}${told.builder ? ', and this is no refusal of the job' : ''}. Make the worktree, then send the ${called} again with its folder as the path.`,
    told.rest ?? {},
  )
}

/** `placed`, for a tool that keeps a pass for the checkout its path is in: the path is on disk, or the answer refuses it. */
export async function placedThere(
  $: EngineInterface,
  path: string,
  tool: string,
  called: string = tool,
  told: Parameters<typeof notOnDisk>[4] = {},
): Promise<{ subject: Subject } | Answer> {
  const at = await placed($, path, tool, called)
  if (!('subject' in at)) return at
  return (await notOnDisk($, path, tool, called, told)) ?? at
}

export const SUBAGENT = 'Stop, and hand what you have back to the main session in your report.'

// ---- What a write replaced, as its decisions line and its answer say it ----

/** What keeping a pass took the place of: the live pass it was written over, and why each pass set aside for it did not read. */
type Took = { replaced?: Pass; aside?: readonly string[] }

/**
 * What keeping a pass replaced, as a decisions line lists it: the live pass written over first,
 * then each pass that did not read. `issue` is the issue of a cover's write.
 */
export const replacedBy = (took: Took, issue?: number): Replaced[] => {
  const at = issue !== undefined ? { issue } : {}
  const list: Replaced[] = []
  if (took.replaced !== undefined) list.push({ what: 'pass', kind: took.replaced.kind, ...(took.replaced.offer !== undefined ? { offer: took.replaced.offer } : {}), ...at })
  for (const why of took.aside ?? []) list.push({ what: 'unread', why, ...at })
  return list
}

export { replacedSaid }

/**
 * The sentences an answer ends with for what its write replaced, one for each kind of thing a
 * write of the guard's replaces. Each starts with a space, and is empty where it has nothing to
 * say, so an answer joins them as they are.
 */
export const replacedTold = {
  /**
   * A live claim under another offer that a claim was written over, and nothing for any other
   * pass: a claim sent again under its own offer, or one over an exemption, is the ordinary case.
   * `shown` is the subject as Dan reads it.
   */
  claim: (replaced: Pass | undefined, offer: string, shown: string): string =>
    replaced !== undefined && replaced.kind === 'claimed' && replaced.offer !== undefined && replaced.offer !== offer ? ` It replaces the claim under offer ${replaced.offer} that ${shown} was built under.` : '',
  /**
   * The passes the guard kept that did not read as one, which a claim under Dan's pick was written
   * over or had removed. `whys` is why each did not read, `kept` where each is kept, `by` the write
   * that replaced them and `of` what they were kept for. A caller with none to say leaves it out.
   */
  unread: (whys: readonly string[], kept: string, by = 'claim', of = 'it'): string =>
    ` The guard kept ${passesSaid(whys.length)} for ${of} that did not read as one (${whys.join('; ')}), and this ${by} replaces ${whys.length === 1 ? 'it: it is' : 'them: each is'} kept in ${kept}.`,
  /**
   * A bigger pick of Dan's whose job an offer is offered in place of. `pick` is that pick as Dan
   * reads it, with its offer and when he gave it.
   */
  pick: (pick: string): string =>
    ` It is offered in place of ${pick}, which has no claim and no dispatch under it: once Dan answers this offer, that pick no longer counts as one nothing was built under, and he was shown a line saying so.`,
}

/** What a claim's answer ends with for what its pass replaced: the claim under another offer first, then the passes that did not read. */
export async function claimReplaced($: EngineInterface, took: Took, offer: string, shown: string): Promise<string> {
  const whys = took.aside ?? []
  return `${replacedTold.claim(took.replaced, offer, shown)}${whys.length ? replacedTold.unread(whys, await errorsShown($)) : ''}`
}

/**
 * The call a claim is made by, as each refusal of that call names it: the tool its refusals are
 * logged under, the call to send again, and what the call would have done, which a refusal says
 * was not. The claim tool's own, unless another tool of the guard makes the claim for the session.
 */
export type ClaimedBy = { tool: string; called: string; done: string }
const BY_CLAIM: ClaimedBy = { tool: 'claim', called: 'claim', done: 'claimed' }

/**
 * What refuses the main session's claim for a checkout on no branch, with the way out. A pass ends
 * at the merge of its branch's pull request and a result is recorded for a branch or an issue, and
 * a checkout on no branch has neither.
 */
export const onNoBranch = (root: string, by: ClaimedBy = BY_CLAIM): string =>
  `${clip(root)} is on no branch, so no pull request could end a pass kept for it and no result could be recorded for the job. Nothing was ${by.done}. Check out the job's branch there, or name a path in the worktree the job is built in, then send the ${by.called} again.`

/**
 * What refuses a cover named from a checkout on no branch, with the way out. The repository of such
 * a checkout is read, so the refusal states the rule it applies and gives no cause it did not measure.
 */
export const coverOnNoBranch = (root: string): string =>
  `${clip(root)} is on no branch, and a cover is taken only from a checkout that is on a branch. Nothing was covered. Name a path in a checkout of the repository that is on a branch, such as a worktree a phase is built in, then send the cover again.`

async function takeClaim($: EngineInterface, input: Record<string, unknown>, agent: string | null): Promise<Answer> {
  if (agent !== null) return refused($, 'claim', 'subagent', `Only the main session claims an offer for a job. ${SUBAGENT}`, { agent })
  return claimUnder($, input, BY_CLAIM)
}

// The main session's claim, whichever call of the guard makes it. Every refusal here is that
// call's own: it is logged under the tool `by` names, and where it says what was left undone or
// which call to send again it names that call, so a session refused through another tool is never
// told to send a claim.
async function claimUnder($: EngineInterface, input: Record<string, unknown>, by: ClaimedBy): Promise<Answer> {
  const problem = claimProblem(input, by.called)
  if (problem !== undefined) return refused($, by.tool, 'input', problem)
  const id = input.offer as string
  const offer = await pickedHere($, id, by.tool, false, by.called)
  if (!('stored' in offer)) return offer
  const at = await placedThere($, input.path as string, by.tool, by.called, { done: by.done })
  if (!('subject' in at)) return at
  const { stored } = offer
  const { subject } = at
  if (subject.branch === null) return refused($, by.tool, 'detached', onNoBranch(subject.root, by), { offer: id })
  const now = await $.clock.now()
  const session = await $.session.id()
  const pass: Pass = {
    v: PASS_FORMAT,
    subject: subject.key,
    kind: 'claimed',
    from: 'dan',
    at: iso(now),
    session,
    headless: await headlessOf($),
    agent: null,
    lasting: subject.lasting,
    used: iso(now),
    kindOfWork: stored.offer.kindOfWork,
    whatItIsFor: stored.offer.whatItIsFor,
    offer: id,
    picked: offer.picked,
  }
  const key = await passKey(subject.key, subject.lasting, session)
  const keptStep = await step($, `keep the pass for this ${by.called}`, `nothing was ${by.done}`, () => keepPass($, key, () => pass))
  if ('said' in keptStep) return unkept(keptStep, `Send the ${by.called} again, and if it fails again tell Dan.`)
  const kept = keptStep.value
  if ('standing' in kept) return { deny: `${GUARD_SAID} could not replace the pass ${subject.shown} already has. Nothing was ${by.done}.` }
  await $.ui.log(claimLine(stored, subject.shown, subject.lasting, now))
  await logged(
    $,
    DECISIONS,
    'claimed',
    { offer: id, subject: subject.key, picked: pass.picked, kindOfWork: pass.kindOfWork, whatItIsFor: pass.whatItIsFor, lasting: subject.lasting, ...replacedSaid(replacedBy(kept)) },
    `write the decisions line for the claim of offer ${id}`,
    `the claim stands in the guard's store and is missing from ${DECISIONS}`,
  )
  const lasts = subject.lasting ? "It lasts until the guard sees this branch's pull request merge." : 'It lasts for this session only, since this checkout is on its default branch or on a branch that names no issue.'
  return {
    result: `Changes to ${subject.shown} are now built under offer ${id}, ${versionOf(stored).name.replace('you asked', 'Dan asked')}, and Dan was shown a line saying so. ${lasts}${await claimReplaced($, kept, id, subject.shown)}`,
  }
}

async function takeCover($: EngineInterface, input: Record<string, unknown>, agent: string | null): Promise<Answer> {
  if (agent !== null) return refused($, 'cover', 'subagent', `Only the main session names the issues an offer covers. ${SUBAGENT}`, { agent })
  const problem = coverProblem(input)
  if (problem !== undefined) return refused($, 'cover', 'input', problem)
  const id = input.offer as string
  const issues = input.issues as number[]
  const offer = await pickedHere($, id, 'cover')
  if (!('stored' in offer)) return offer
  const at = await placed($, input.path as string, 'cover')
  if (!('subject' in at)) return at
  const { stored } = offer
  const { subject } = at
  if (subject.branch === null) return refused($, 'cover', 'detached', coverOnNoBranch(subject.root))
  const now = await $.clock.now()
  const session = await $.session.id()
  const headless = await headlessOf($)
  const written: Written[] = []
  const left: Required<Left> = { restored: [], unrestored: [], untaken: [], unread: [] }
  // What each issue's write replaced, for the decisions line and the answer.
  const took: { issue: number; replaced?: Pass; aside?: readonly string[] }[] = []
  // A write that fails undoes the ones before it, and only then is the failure said, naming what was left.
  const s = await step($, 'keep the passes for this cover', () => uncovered(id, left), async () => {
    try {
      for (const n of issues) {
        const name = issueSubject(subject.main, n)
        const key = await passKey(name, true, session)
        const w: Written = { key, issue: n, subject: name }
        const kept = await keepPass(
          $,
          key,
          () => ({
            v: PASS_FORMAT,
            subject: name,
            kind: 'claimed',
            from: 'dan',
            at: iso(now),
            session,
            headless,
            agent: null,
            lasting: true,
            used: iso(now),
            kindOfWork: stored.offer.kindOfWork,
            whatItIsFor: stored.offer.whatItIsFor,
            offer: id,
            picked: offer.picked,
          }),
          held => {
            // Listed before the write is sent: one the store keeps and cannot read back is still undone.
            if (!written.includes(w)) written.push(w)
            if (held.pass !== undefined) w.before = held.pass
            else delete w.before
          },
        )
        if ('kept' in kept) {
          w.version = kept.version
          if (kept.job !== undefined) w.job = kept.job
          took.push({ issue: n, ...(kept.replaced !== undefined ? { replaced: kept.replaced } : {}), ...(kept.aside !== undefined ? { aside: kept.aside } : {}) })
        }
      }
    } catch (err) {
      const own = (pass: Pass) => pass.kind === 'claimed' && pass.offer === id && pass.session === session && pass.at === iso(now)
      for (const w of written) {
        const version = w.version ?? (await unconfirmed($, w, own, id))
        if (version === 'absent') continue
        if (version === 'unread') {
          left.unread.push(w.issue)
          continue
        }
        const undone = await unkeep($, w, version, id)
        // The job goes with the pass it was kept for. A write keepPass could not read back took its own job back there.
        const job = w.job
        if (undone && job !== undefined)
          await step($, `take back the job this cover put under offer ${id} for issue #${w.issue}`, 'a result can still be recorded for it under that offer', () => claimTakenBack($, id, w.subject, iso(now), job.was))
        // The pass put back is a claim again, so its job is no longer one a pass was written over.
        const under = claimOf(w.before)
        if (undone && under !== undefined && under.offer !== id)
          await step($, `take off the mark this cover put on the job issue #${w.issue} has under offer ${under.offer}`, 'that job stays marked as written over, though the pass the issue had before is back', () =>
            overTakenBack($, under.offer, w.subject, iso(now)),
          )
        if (w.before === undefined) {
          if (!undone) left.untaken.push(w.issue)
        } else (undone ? left.restored : left.unrestored).push(w.issue)
      }
      throw err
    }
  })
  if ('said' in s) return unkept(s, 'Send it again, and if it fails again tell Dan.')
  const where = `${listed(issues)} in ${base(subject.main)}`
  await $.ui.log(claimLine(stored, where, true, now))
  await logged(
    $,
    DECISIONS,
    'covered',
    { offer: id, issues, main: subject.main, picked: offer.picked, kindOfWork: stored.offer.kindOfWork, whatItIsFor: stored.offer.whatItIsFor, ...replacedSaid(took.flatMap(t => replacedBy(t, t.issue))) },
    `write the decisions line for the cover of offer ${id}`,
    `the cover stands in the guard's store and is missing from ${DECISIONS}`,
  )
  const instead = took.map(t => replacedTold.claim(t.replaced, id, `issue #${t.issue}`)).join('')
  const unread = took.flatMap(t => (t.aside ?? []).map(why => ({ issue: t.issue, why })))
  const theirs = [...new Set(unread.map(u => u.issue))]
  // Each is said with its issue only where more than one issue had such a pass.
  const whys = unread.map(u => (theirs.length > 1 ? `issue #${u.issue}: ${u.why}` : u.why))
  const over = unread.length ? replacedTold.unread(whys, await errorsShown($), 'cover', listed(theirs)) : ''
  return {
    result: `A branch of ${base(subject.main)} that names ${listed(issues)} is now built under offer ${id}, and Dan was shown a line saying so. Each issue's pass lasts until the guard sees its pull request merge.${instead}${over}`,
  }
}

async function takeExempt($: EngineInterface, input: Record<string, unknown>, agent: string | null): Promise<Answer> {
  if (agent !== null) return refused($, 'exempt', 'subagent', `Only the main session declares an exemption. ${SUBAGENT}`, { agent })
  const problem = exemptProblem(input)
  if (problem !== undefined) return refused($, 'exempt', 'input', problem)
  const reason = input.reason as ExemptReason
  const why = (input.why as string).trim()
  const at = await placedThere($, input.path as string, 'exempt', 'exemption')
  if (!('subject' in at)) return at
  const { subject } = at
  const now = await $.clock.now()
  const session = await $.session.id()
  const headless = await headlessOf($)
  const key = await passKey(subject.key, subject.lasting, session)
  const keptStep = await step($, 'keep the pass for this exemption', 'nothing was exempted', () =>
    keepPass($, key, was => ({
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
      kindOfWork: input.kindOfWork as Pass['kindOfWork'],
      whatItIsFor: input.whatItIsFor as Pass['whatItIsFor'],
      // What was already written under an exemption for the same reason stays counted, so declaring one again starts no new count.
      exempt: was?.exempt?.reason === reason ? { ...was.exempt, reason, why } : { reason, why, files: [], lines: 0 },
    })),
  )
  if ('said' in keptStep) return unkept(keptStep, 'Send it again, and if it fails again tell Dan.')
  const kept = keptStep.value
  if ('standing' in kept) {
    const under = kept.standing.offer !== undefined ? `Dan's pick (offer ${kept.standing.offer})` : "a pass from Dan's own answer"
    return refused($, 'exempt', 'claimed', `${subject.shown} is already being built under ${under}, and an exemption never replaces his answer. Carry on under that pass.`, { subject: subject.key })
  }
  await $.ui.log(exemptLine(reason, why, subject.shown, subject.lasting))
  await logged(
    $,
    DECISIONS,
    'exempt',
    { reason, why, kindOfWork: input.kindOfWork, whatItIsFor: input.whatItIsFor, subject: subject.key, lasting: subject.lasting, ...replacedSaid(replacedBy(kept)) },
    'write the decisions line for this exemption',
    `the exemption stands in the guard's store and is missing from ${DECISIONS}`,
  )
  const bound =
    reason === 'small mechanical edit'
      ? `The guard counts what is written under it, and logs it as grown past ${SMALL_EDIT_TEST_BAR.files} files or ${SMALL_EDIT_TEST_BAR.lines} changed lines. A job that grows gets an offer with ${OFFER_TOOL}.`
      : `It covers files the guard reads as docs and no other. A change to any other file gets an offer with ${OFFER_TOOL}.`
  return { result: `Recorded for ${subject.shown}, and Dan was shown a line with your reason. ${bound}` }
}

const agentOf = (x: Record<string, unknown>): string | null => (typeof x.agentId === 'string' ? x.agentId : null)

/**
 * A claim of `offer` for the branch `path` stands in, made for the main session by another feature
 * of this mod: the claim tool's own code, so its pass and its line to Dan are a claim's, and it is
 * refused wherever a claim would be. Each refusal is the call's that `by` names: logged under its
 * tool, and naming that call wherever it says what was left undone or which call to send again.
 */
export async function claimFor($: EngineInterface, offer: string, path: string, by: ClaimedBy): Promise<Answer> {
  return claimUnder($, { offer, path }, by)
}
/** What every tool of this mod reads a call and words a refusal with, for a tool kept in another module. */
export const toolParts = { agentOf, clip, refusal, strangers, SUBAGENT } as const

/** The passes feature: the claim, cover and exempt tools, and the hook that answers each. */
export const passes = (on: On, tool: OffersTool) => {
  tool({ name: 'claim', description: CLAIM_DESCRIPTION, inputSchema: CLAIM_SCHEMA })
  tool({ name: 'cover', description: COVER_DESCRIPTION, inputSchema: COVER_SCHEMA })
  tool({ name: 'exempt', description: EXEMPT_DESCRIPTION, inputSchema: EXEMPT_SCHEMA })

  on('tool.call', { tool: CLAIM_TOOL }, async ($, e) => {
    const refusedBeneath = await $.modkit.screen(e)
    if (refusedBeneath) return refusedBeneath
    const x = e as unknown as Record<string, unknown>
    return takeClaim($, toolArgs(x), agentOf(x))
  }).catch(($, e, next) => cutOwn(GUARD, next))

  on('tool.call', { tool: COVER_TOOL }, async ($, e) => {
    const refusedBeneath = await $.modkit.screen(e)
    if (refusedBeneath) return refusedBeneath
    const x = e as unknown as Record<string, unknown>
    return takeCover($, toolArgs(x), agentOf(x))
  }).catch(($, e, next) => cutOwn(GUARD, next))

  on('tool.call', { tool: EXEMPT_TOOL }, async ($, e) => {
    const refusedBeneath = await $.modkit.screen(e)
    if (refusedBeneath) return refusedBeneath
    const x = e as unknown as Record<string, unknown>
    return takeExempt($, toolArgs(x), agentOf(x))
  }).catch(($, e, next) => cutOwn(GUARD, next))
}
