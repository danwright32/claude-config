// The agents feature: how a job the main session hands to an agent is built under Dan's pick.
//
// The main session records a dispatch for the issue an agent will work on, under one route: the
// offer Dan picked a version of, an offer this session released while nobody could answer it (the
// Mac asleep, or a session with nobody at the prompt), an urgent patch this session declared, a
// pairing the committed list exempts, or an exemption. The agent, whose worktree is on a branch
// that names no issue, makes one call first, a claim naming that issue, and the pass it gets is the
// one the route allows. An agent whose issue has no dispatch from its own main session gets no
// pass, is told to hand back both versions, and is told which route fits which job. Nothing else an
// agent can call makes a pass. DISPATCH_ROUTES lists the routes with the kind of pass each writes,
// and unrouted() names a kind of pass with no route and no reason to need none.
//
// A reviewer's worktree is on a throwaway branch and is not judged. The name the orchestrate
// skill's brief gives that branch is REVIEWER_BRANCH_SHAPE, here and nowhere else in the mod, and
// that skill's suite fails when the two differ. Any branch in the folder that shape opens with
// counts as one, whatever follows the folder, and so does any branch that ends as the shape does,
// whatever comes before the ending.
//
// It holds and refuses no edit. What it refuses is input to the mod's own tools.
//
// A caller can rely on: readDispatch giving a dispatch whole or the reason it is none, by the reader
// of the format that wrote it; a dispatch under any route but Dan's pick never replacing one this
// session recorded from his answer; an agent's claim reading again what its route stands on (the
// offer, the release, the urgent patch, the pairings list), so the pass holds what the store and the
// list hold at the claim; and sweptDispatches never throwing.

import type { EngineInterface, On } from 'claude-code'
import { GUARD, GUARD_SAID, MOD, loadFirst, type OffersTool } from './feature.ts'
import { among, isCount, isTime } from './kept-values.ts'
import { cutOwn } from './mod-kit/hold.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
import { OFFER_ID, isFields, type Fields } from './offer-format-4.ts'
import { KINDS_OF_WORK, OFFER_TOOL, WHAT_IT_IS_FOR, storedOffer, type Stored } from './offer.ts'
import { QuestionUnread, QuestionUnwritable, RELEASE_TOOL, URGENT_TOOL, questionAt, releaseAbsence, releasesOf, urgentTied, type Owed } from './owed.ts'
import { HANDED_FORMAT, HANDED_PREFIX, keepHanded, sweptHanded } from './handed.ts'
import { exemptPairings } from './pairings-file.ts'
import { PAIRINGS_FILE, pairingName, samePairing, type KindOfWork, type Pairing, type WhatItIsFor } from './pairings-format-1.ts'
import { LIST_UNREAD, notExemptFact, notExemptSaid, pairingLine, underPickSaid } from './pairings.ts'
import {
  CLAIM_SCHEMA,
  CLAIM_TOOL,
  EXEMPT_REASONS,
  KEEP_DAYS,
  PASS_FORMAT,
  URGENT_REASON,
  SMALL_EDIT_TEST_BAR,
  SUBAGENT,
  SWEEP_EVERY_MS,
  ago,
  bare,
  base,
  claimLine,
  claimReplaced,
  claimedUnder,
  exemptLine,
  heldAt,
  iso,
  issueSubject,
  keepPass,
  live,
  offerFault,
  oneOf,
  passKey,
  pathFault,
  pickedHere,
  placed,
  placedThere,
  refusal,
  refused,
  replacedBy,
  replacedSaid,
  sha256,
  strangers,
  unkept,
  versionOf,
  whyFault,
  type Answer,
  type Subject,
  type ExemptReason,
  type Pass,
  type PassKind,
} from './passes.ts'
import { DECISIONS, event, headlessOf, logged } from './records.ts'
import { step } from './step.ts'
import { TRIES, deleteAt, readAt, setAt } from './versions.ts'

// ---- A reviewer's branch ----

/** The branch an orchestrated reviewer's worktree is put on, as the orchestrate skill's brief spells it. */
export const REVIEWER_BRANCH_SHAPE = 'review/<pull request or issue number>-<round>-throwaway'
/** The folder a reviewer's branch is in: what the shape holds ahead of its first named part. */
export const REVIEW_FOLDER = REVIEWER_BRANCH_SHAPE.slice(0, REVIEWER_BRANCH_SHAPE.indexOf('<'))
/** How the name of a throwaway branch ends: what the shape holds after its last named part. */
export const THROWAWAY_ENDING = REVIEWER_BRANCH_SHAPE.slice(REVIEWER_BRANCH_SHAPE.lastIndexOf('>') + 1)
const inReviewFolder = (branch: string) => REVIEW_FOLDER.length > 0 && branch.length > REVIEW_FOLDER.length && branch.startsWith(REVIEW_FOLDER)
const endsThrowaway = (branch: string) => THROWAWAY_ENDING.length > 0 && branch.length > THROWAWAY_ENDING.length && branch.endsWith(THROWAWAY_ENDING)
/**
 * Whether a branch is a reviewer's, which the guard does not judge: any branch in the folder the
 * shape opens with, with something after the folder, and any branch whose name ends as the shape
 * does, with something ahead of the ending.
 */
export const isReviewerBranch = (branch: string | null): boolean => branch !== null && (inReviewFolder(branch) || endsThrowaway(branch))

// What follows the guard's own failure line in a refusal of each tool. `unkept` leaves it off on a
// Claude Code too old, which no second send can mend.
const DISPATCH_AGAIN = 'Send the dispatch again, and if it fails again tell Dan.'
const CLAIM_AGAIN = 'Send the claim again, and if it fails again stop and say so in your report.'

// ---- What an agent with no pick to build under is told ----

export const HAND_BACK =
  'Stop here and change no file. In your report, hand back both versions of this job to the main session: the one asked for and the deeper one, each with its size, its risk and its ceiling. ' +
  'Dan picks between them, and the main session then dispatches the build under his pick.'

// ---- The routes a dispatch is recorded under ----

/**
 * Each route the dispatch tool takes, in the order its fields come: the field, the kind of pass an
 * agent's claim under it writes, and the jobs it fits, worded to follow the field's name.
 */
export const DISPATCH_ROUTES = [
  { field: 'offer', kind: 'claimed', fits: 'once Dan has picked a version of the offer made for the job' },
  { field: 'released', kind: 'released', fits: `while nobody can answer the offer (the Mac asleep, or a session with nobody at the prompt), for one the main session released with ${RELEASE_TOOL}: the version Dan asked for and no more` },
  { field: 'urgent', kind: 'exempt', fits: `for a patch to something broken in production that the main session declared with ${URGENT_TOOL}: the patch and no more` },
  { field: 'pairing', kind: 'pairing', fits: `for a job whose kind of work and what it is for are a pairing ${PAIRINGS_FILE} lists as exempt` },
  { field: 'exempt', kind: 'exempt', fits: 'for a small mechanical edit, or a job of notes or docs only' },
] as const
type RouteField = (typeof DISPATCH_ROUTES)[number]['field']
const ROUTE_FIELDS: readonly RouteField[] = DISPATCH_ROUTES.map(r => r.field)

/** The kinds of pass no agent starts under, each with why it needs no route. */
export const NEEDS_NO_ROUTE: Readonly<Partial<Record<PassKind, string>>> = {
  'predates-guard': 'it is seeded for a job already under way when the guard began, never written for an agent that starts now',
}

/** The kinds of pass among `kinds` that no route writes and that are not named as needing none. */
export const unrouted = (kinds: readonly string[]): string[] =>
  kinds.filter(k => !DISPATCH_ROUTES.some(r => r.kind === k) && !Object.prototype.hasOwnProperty.call(NEEDS_NO_ROUTE, k))

/** What an agent whose claim is refused is told of the routes, so its report can name the one its job fits. */
export const ROUTES_TOLD = `The main session records a dispatch under one of these routes: ${DISPATCH_ROUTES.map(r => `"${r.field}" ${r.fits}`).join('; ')}. Name the one that fits this job in your report.`

// What a dispatch under each route but Dan's pick is called where it meets his answer.
const NOT_HIS: Record<Exclude<RouteField, 'offer'>, string> = { released: 'a release', urgent: 'an urgent patch', pairing: 'an exempt pairing', exempt: 'an exemption' }

// ---- A dispatch ----

/** The format a dispatch is stored under now. A stored dispatch names the format that wrote it (`v`) and is read by that format's reader and no other. */
export const DISPATCH_FORMAT = 2

/**
 * A dispatch as the store holds it: the issue an agent of `session` may build, and under what. It
 * holds exactly one route: an offer Dan picked a version of, an offer released while nobody could
 * answer it, an urgent patch's question, a pairing with the day and issue of Dan's decision, or an
 * exemption.
 * Format 1 holds only an offer or an exemption. Only an urgent patch says no `whatItIsFor`, as the
 * urgent tool takes none.
 */
export type Dispatch = {
  v: 1 | 2
  subject: string
  issue: number
  at: string
  session: string
  headless: boolean | null
  kindOfWork: (typeof KINDS_OF_WORK)[number]
  whatItIsFor?: (typeof WHAT_IT_IS_FOR)[number]
  offer?: string
  released?: string
  urgent?: { owed: string; broken: string }
  pairing?: { decided: string; issue: number }
  exempt?: { reason: ExemptReason; why: string }
}
const routeOf = (d: Dispatch): RouteField => ROUTE_FIELDS.find(f => d[f] !== undefined) ?? 'exempt'

type DispatchReader = (subject: string, kept: Fields) => { dispatch: Dispatch } | { unread: string }

const readDispatch1: DispatchReader = (subject, x) => {
  if (x.subject !== subject) return { unread: 'it is the dispatch of another issue' }
  if (!isCount(x.issue) || x.issue < 1 || !subject.endsWith(`#${x.issue}`)) return { unread: 'its issue is not the one it is kept for' }
  if (!isTime(x.at)) return { unread: 'it does not say when it was recorded' }
  if (typeof x.session !== 'string' || !x.session) return { unread: 'it names no session' }
  if (x.headless !== null && typeof x.headless !== 'boolean') return { unread: 'it does not say what kind of session recorded it' }
  if (!among(KINDS_OF_WORK, x.kindOfWork)) return { unread: 'its kind of work is outside the list' }
  if (!among(WHAT_IT_IS_FOR, x.whatItIsFor)) return { unread: 'what it is for is outside the list' }
  const dispatch: Dispatch = { v: 1, subject, issue: x.issue, at: x.at, session: x.session, headless: x.headless, kindOfWork: x.kindOfWork, whatItIsFor: x.whatItIsFor }
  if (x.offer !== undefined && x.exempt !== undefined) return { unread: 'it names an offer and holds an exemption too' }
  const e = isFields(x.exempt) ? x.exempt : {}
  if (typeof x.offer === 'string' && OFFER_ID.test(x.offer)) dispatch.offer = x.offer
  else if (among(EXEMPT_REASONS, e.reason) && typeof e.why === 'string') dispatch.exempt = { reason: e.reason, why: e.why }
  else return { unread: 'it names no offer and holds no exemption' }
  return { dispatch }
}

const readDispatch2: DispatchReader = (subject, x) => {
  if (x.subject !== subject) return { unread: 'it is the dispatch of another issue' }
  if (!isCount(x.issue) || x.issue < 1 || !subject.endsWith(`#${x.issue}`)) return { unread: 'its issue is not the one it is kept for' }
  if (!isTime(x.at)) return { unread: 'it does not say when it was recorded' }
  if (typeof x.session !== 'string' || !x.session) return { unread: 'it names no session' }
  if (x.headless !== null && typeof x.headless !== 'boolean') return { unread: 'it does not say what kind of session recorded it' }
  if (!among(KINDS_OF_WORK, x.kindOfWork)) return { unread: 'its kind of work is outside the list' }
  const routes = ROUTE_FIELDS.filter(f => x[f] !== undefined)
  const [route] = routes
  if (route === undefined) return { unread: 'it names no route it was dispatched under' }
  if (routes.length > 1) return { unread: `it names more than one route (${routes.join(', ')})` }
  if (route === 'urgent' ? x.whatItIsFor !== undefined : !among(WHAT_IT_IS_FOR, x.whatItIsFor)) return { unread: 'what it is for is outside the list' }
  const dispatch: Dispatch = { v: 2, subject, issue: x.issue, at: x.at, session: x.session, headless: x.headless, kindOfWork: x.kindOfWork }
  if (among(WHAT_IT_IS_FOR, x.whatItIsFor)) dispatch.whatItIsFor = x.whatItIsFor
  const f = isFields(x[route]) ? (x[route] as Fields) : {}
  if (route === 'offer') {
    if (typeof x.offer !== 'string' || !OFFER_ID.test(x.offer)) return { unread: 'its offer names no offer' }
    dispatch.offer = x.offer
  } else if (route === 'released') {
    if (typeof x.released !== 'string' || !OFFER_ID.test(x.released)) return { unread: 'its release names no offer' }
    dispatch.released = x.released
  } else if (route === 'urgent') {
    if (typeof f.owed !== 'string' || !OFFER_ID.test(f.owed) || typeof f.broken !== 'string' || !f.broken.trim()) return { unread: 'its urgent patch names no question and what is broken' }
    dispatch.urgent = { owed: f.owed, broken: f.broken }
  } else if (route === 'pairing') {
    if (typeof f.decided !== 'string' || !f.decided || !isCount(f.issue) || f.issue < 1) return { unread: 'its pairing does not say when Dan exempted it and under which issue' }
    dispatch.pairing = { decided: f.decided, issue: f.issue }
  } else {
    if (!among(EXEMPT_REASONS, f.reason) || typeof f.why !== 'string') return { unread: 'its exemption holds no reason from the list' }
    dispatch.exempt = { reason: f.reason, why: f.why }
  }
  return { dispatch }
}

// One reader a format. A dispatch is judged by the reader of the format it names.
const DISPATCH_READERS: ReadonlyMap<number, DispatchReader> = new Map([
  [1, readDispatch1],
  [2, readDispatch2],
])

/**
 * A value the store holds as the dispatch of `subject`, read as a dispatch again, all of it, or the
 * reason it is none. One naming a format with no reader here, or none, is judged by no reader.
 */
export const readDispatch = (subject: string, kept: unknown): { dispatch: Dispatch } | { unread: string } => {
  const x: Fields = isFields(kept) ? kept : {}
  const format: unknown = x.v
  const reader = typeof format === 'number' ? DISPATCH_READERS.get(format) : undefined
  if (reader === undefined)
    return { unread: typeof format === 'number' && Number.isInteger(format) ? `it was written under format ${format}, and this version of the guard reads only format ${[...DISPATCH_READERS.keys()].join(', ')}` : 'it names no format it was written under' }
  return reader(subject, x)
}

const DISPATCH_PREFIX = 'dispatch:'
const DISPATCH_SWEPT_KEY = 'sweep:dispatches'
/** The key an issue's dispatch is kept under, from the issue's subject (passes.ts, issueSubject). */
export const dispatchKey = async (subject: string): Promise<string> => `${DISPATCH_PREFIX}${await sha256(subject)}`

// ---- What the tools take ----

const text = (description: string) => ({ type: 'string', description })

/** The dispatch tool's input, in the order it is thought: the issue, the one route it is built under, then where. */
export const DISPATCH_SCHEMA = {
  type: 'object',
  properties: {
    issue: { type: 'integer', minimum: 1, description: 'The number of the issue the agent will work on.' },
    offer: text('The id of the offer Dan picked a version of, where the job is built under his pick.'),
    released: text(`The id of an offer this session released with ${RELEASE_TOOL}, where still nobody can answer it (the Mac asleep, or a session with nobody at the prompt): the job is built as Dan asked and no bigger. Once he is at the prompt, ask him instead.`),
    urgent: text(`The id of the question ${URGENT_TOOL} kept for an urgent patch this session declared: the job is the patch and no more.`),
    pairing: {
      type: 'object',
      description: `Where the job's kind of work and what it is for are a pairing ${PAIRINGS_FILE} lists as exempt: the pairing.`,
      properties: {
        kindOfWork: { type: 'string', enum: [...KINDS_OF_WORK], description: 'The kind of work this job is.' },
        whatItIsFor: { type: 'string', enum: [...WHAT_IT_IS_FOR], description: 'What the work is for.' },
      },
      required: ['kindOfWork', 'whatItIsFor'],
    },
    exempt: {
      type: 'object',
      description: 'Where the job needs no offer of two versions: why.',
      properties: {
        reason: { type: 'string', enum: [...EXEMPT_REASONS], description: 'Why this job gets no offer of two versions.' },
        why: text('What the edit is, in a few words of your own. Dan reads them.'),
        kindOfWork: { type: 'string', enum: [...KINDS_OF_WORK], description: 'The kind of work this job is.' },
        whatItIsFor: { type: 'string', enum: [...WHAT_IT_IS_FOR], description: 'What the work is for.' },
      },
      required: ['reason', 'why', 'kindOfWork', 'whatItIsFor'],
    },
    path: text('The absolute path of the checkout of the repository the issue belongs to.'),
  },
  required: ['issue', 'path'],
}
export const DISPATCH_TOOL = `mcp__${MOD}__dispatch`
export const DISPATCH_DESCRIPTION =
  'Record what an agent you are about to send to build something builds under, before you send it, by exactly one route: the offer Dan picked a version of, an offer released while nobody can answer it (the Mac asleep, or a session with nobody at the prompt), an urgent patch, an exempt pairing, or an exemption with its reason. ' +
  `The agent calls ${CLAIM_TOOL} once its worktree is made and before its first change, naming the issue and the folder of its worktree, and is passed only where this record is there. ` +
  'The guard shows Dan a line for each dispatch. Only the main session dispatches, and the record is for agents this session sends. ' +
  'An offer he answered in another session is taken only for an issue the cover tool already put under it.'

const issueFault = (v: unknown, whose: string): string[] => (isCount(v) && v >= 1 ? [] : [`"issue" must be the number of the issue ${whose}`])
// A dispatch is kept under its issue, so an item with none has nowhere to be recorded.
const dispatchIssueFault = (v: unknown): string[] =>
  v === undefined || v === null
    ? ['"issue" must be the number of the issue the agent will work on, and this dispatch names none: file an issue for the item first, then dispatch its builder under that number']
    : issueFault(v, 'the agent will work on')
const exemptFaults = (v: unknown): string[] => {
  if (!isFields(v)) return ['"exempt" must hold the reason, your words for it, the kind of work and what it is for']
  return [
    ...strangers(v, DISPATCH_SCHEMA.properties.exempt, 'dispatch'),
    ...oneOf('reason', EXEMPT_REASONS, v.reason),
    ...whyFault(v.why),
    ...oneOf('kindOfWork', KINDS_OF_WORK, v.kindOfWork),
    ...oneOf('whatItIsFor', WHAT_IT_IS_FOR, v.whatItIsFor),
  ]
}

const pairingFaults = (v: unknown): string[] => {
  if (!isFields(v)) return ['"pairing" must hold the kind of work and what it is for']
  return [...strangers(v, DISPATCH_SCHEMA.properties.pairing, 'dispatch'), ...oneOf('kindOfWork', KINDS_OF_WORK, v.kindOfWork), ...oneOf('whatItIsFor', WHAT_IT_IS_FOR, v.whatItIsFor)]
}
const idFault = (name: string, of: string) => (v: unknown): string[] => (typeof v === 'string' && OFFER_ID.test(v) ? [] : [`"${name}" must be the id of ${of}`])
const ROUTE_FAULTS: Record<RouteField, (v: unknown) => string[]> = {
  offer: offerFault,
  released: idFault('released', `an offer ${RELEASE_TOOL} released`),
  urgent: idFault('urgent', `the question ${URGENT_TOOL} kept`),
  pairing: pairingFaults,
  exempt: exemptFaults,
}
const ONE_ROUTE = `a dispatch must name one route: ${ROUTE_FIELDS.slice(0, -1)
  .map(f => `"${f}"`)
  .join(', ')} or "${ROUTE_FIELDS.at(-1)}", never two`

/** Why an input is no dispatch, or undefined when it is one. */
export const dispatchProblem = (input: Record<string, unknown>): string | undefined => {
  const named = ROUTE_FIELDS.filter(f => input[f] !== undefined)
  const route = named[0]
  const under = named.length === 1 && route !== undefined ? ROUTE_FAULTS[route](input[route]) : [ONE_ROUTE]
  const faults = [...strangers(input, DISPATCH_SCHEMA, 'dispatch'), ...dispatchIssueFault(input.issue), ...under, ...pathFault(input.path)]
  return faults.length ? refusal('dispatch', faults) : undefined
}
/** Why an agent's input is no claim, or undefined when it is one. */
export const agentClaimProblem = (input: Record<string, unknown>): string | undefined => {
  const faults = [...strangers(input, CLAIM_SCHEMA, 'claim'), ...issueFault(input.issue, 'your brief names'), ...pathFault(input.path)]
  return faults.length ? refusal('claim', faults) : undefined
}

// ---- The store ----
//
// Everything from here that takes `$` is a function declaration: past an import, the engine follows
// `$` into a function declaration and into nothing else.

const DAY_MS = 24 * 60 * 60 * 1000

// The dispatch the store holds for an issue, or none. One that does not read throws, which is the
// guard's own failure and never a verdict on the agent.
async function dispatchAt($: EngineInterface, subject: string): Promise<{ dispatch?: Dispatch; version: number }> {
  const r = await readAt($, await dispatchKey(subject))
  if (r.value === undefined || r.value === null) return { version: r.version }
  const read = readDispatch(subject, r.value)
  if ('unread' in read) throw new Error(`what the store holds as the dispatch for ${subject} no longer reads as one: ${read.unread}`)
  return { dispatch: read.dispatch, version: r.version }
}

// A dispatch written over what the store held when it was read, and one under any route but Dan's
// pick never over a dispatch this session recorded from his answer. It answers the dispatch that
// stands in its way, or what it wrote with what it replaced.
async function keepDispatch($: EngineInterface, next: Dispatch): Promise<{ kept: Dispatch; replaced?: Dispatch } | { standing: Dispatch }> {
  const key = await dispatchKey(next.subject)
  for (let i = 0; i < TRIES; i++) {
    const held = await dispatchAt($, next.subject)
    const was = held.dispatch
    if (next.offer === undefined && was?.offer !== undefined && was.session === next.session) return { standing: was }
    if (!(await setAt($, key, next, held.version))) continue
    const back = await dispatchAt($, next.subject)
    if (back.dispatch === undefined || back.dispatch.at !== next.at || routeOf(back.dispatch) !== routeOf(next) || back.dispatch.offer !== next.offer || back.dispatch.session !== next.session)
      throw new Error('the store did not keep it')
    return { kept: next, ...(was !== undefined ? { replaced: was } : {}) }
  }
  throw new Error('the dispatch was changed by another write each time it was tried')
}

/**
 * The clearing out of dispatch records, at a session start where none has finished within
 * SWEEP_EVERY_MS: a record goes once it is KEEP_DAYS old. A record passes only agents of the
 * session that wrote it, and the decisions file keeps every dispatch, so nothing is lost with the
 * stored copy. What cannot be read is left where it is and counted. The records an agent's claim
 * keeps beside its pass (handed.ts) are cleared out at the same time. Never throws.
 */
export async function sweptDispatches($: EngineInterface): Promise<void> {
  await step($, 'clear out its dispatch records', 'no more of them were removed, and they stay until a later start clears them', async () => {
    const all = await $.store.keys()
    const keys = all.filter(k => k.startsWith(DISPATCH_PREFIX))
    if (!keys.length && !all.some(k => k.startsWith(HANDED_PREFIX))) return
    const now = await $.clock.now()
    const last: unknown = await $.store.get(DISPATCH_SWEPT_KEY)
    if (typeof last === 'number' && now >= last && now - last < SWEEP_EVERY_MS) return
    const count = { removed: 0, kept: 0, unread: 0 }
    for (const key of keys) {
      const r = await readAt($, key)
      const read = isFields(r.value) && typeof r.value.subject === 'string' ? readDispatch(r.value.subject, r.value) : { unread: 'it names no issue' }
      if ('unread' in read) {
        count.unread++
        continue
      }
      if (now - Date.parse(read.dispatch.at) > KEEP_DAYS * DAY_MS && (await deleteAt($, key, r.version))) count.removed++
      else count.kept++
    }
    const handed = await sweptHanded($, now, KEEP_DAYS * DAY_MS)
    // Written once the records have been gone through, so a clearing out that failed runs again at the next start.
    await $.store.set(DISPATCH_SWEPT_KEY, now)
    await event($, 'dispatches-swept', { ...count, keepDays: KEEP_DAYS, handed })
  })
}

/**
 * The issues the store holds a dispatch for under Dan's pick of `offer`, each by its subject. A
 * dispatch a later one replaced is no longer held, and one that does not read is passed over: this
 * is for saying what was found, never for passing a builder. Throws when the store fails.
 */
export async function dispatchedUnder($: EngineInterface, offer: string): Promise<{ subject: string; issue: number }[]> {
  return dispatchedFor(await dispatchesKept($, await $.store.keys()), offer)
}

/** A dispatch the store holds under Dan's pick of an offer: that offer, and its issue by its subject. */
export type DispatchKept = { offer: string; subject: string; issue: number }

/**
 * Every dispatch the store holds under a pick among `keys`, each read once, read as
 * `dispatchedUnder` reads one: a dispatch a later one replaced is no longer held, and one that
 * does not read is passed over. Throws when the store fails.
 */
export async function dispatchesKept($: EngineInterface, keys: readonly string[]): Promise<DispatchKept[]> {
  const found: DispatchKept[] = []
  for (const key of keys) {
    if (!key.startsWith(DISPATCH_PREFIX)) continue
    const v: unknown = (await readAt($, key)).value
    const read = isFields(v) && typeof v.subject === 'string' ? readDispatch(v.subject, v) : undefined
    if (read !== undefined && 'dispatch' in read && read.dispatch.offer !== undefined) found.push({ offer: read.dispatch.offer, subject: read.dispatch.subject, issue: read.dispatch.issue })
  }
  return found
}

/** The dispatches among `kept` held under Dan's pick of `offer`, as `dispatchedUnder` answers them. */
export const dispatchedFor = (kept: readonly DispatchKept[], offer: string): { subject: string; issue: number }[] =>
  kept.filter(d => d.offer === offer).map(d => ({ subject: d.subject, issue: d.issue }))

// ---- The tools ----

const asked = (s: Stored): string => versionOf(s).name.replace('you asked', 'Dan asked')

// An issue by its subject: its number and its repository, by name where that is the one at `main`
// and in full where it is another.
const issueNamed = (subject: string, main: string): string => {
  const m = /^issue:(.+)#([1-9][0-9]*)$/.exec(subject)
  return m === null ? subject : `issue #${m[2]} of ${m[1] === main ? base(main) : m[1]}`
}

const urgentDone = ($: EngineInterface, id: string): Promise<Answer> =>
  refused($, 'dispatch', 'urgent-done', `The urgent patch under question ${id} has already merged or been settled with Dan, so there is no patch left to dispatch. A deeper fix is a new job: make the offer with ${OFFER_TOOL}.`, { owed: id })

// A question tied to one issue keeps it, and a patch declared again from the same checkout keeps a new question beside it.
const urgentOtherIssue = ($: EngineInterface, id: string, tied: { issue: number; subject: string }, main: string): Promise<Answer> =>
  refused(
    $,
    'dispatch',
    'urgent-other-issue',
    `The urgent patch under question ${id} is for ${issueNamed(tied.subject, main)}: the first dispatch under it named that issue, and one urgent patch is one issue's. For another issue, declare its own patch with ${loadFirst(URGENT_TOOL)}, which keeps a new question beside this one, and dispatch under the question it names; or make the offer with ${OFFER_TOOL}.`,
    { owed: id, issue: tied.issue, tiedTo: tied.subject },
  )

/**
 * Takes back a dispatch kept under an urgent patch that could then not be tied to its issue: what
 * it replaced is written back, or the record removed, only while the store still holds this one.
 * Where that fails, the record may stand, and the failure says what a claim under it meets
 * (`claim`, from what refused the dispatch) and that what it replaced was not written back. Never throws.
 */
async function dispatchTakenBack($: EngineInterface, kept: Dispatch, replaced: Dispatch | undefined, claim: string): Promise<void> {
  const route = replaced === undefined ? undefined : routeOf(replaced)
  const lost = replaced === undefined || route === undefined ? '' : `, and the dispatch it replaced, under ${route === 'offer' ? `Dan's pick (offer ${replaced.offer})` : NOT_HIS[route]}, was not written back`
  await step($, `take back the dispatch it kept for ${kept.subject}`, `that record may still stand, and a claim under it ${claim}${lost}`, async () => {
    const key = await dispatchKey(kept.subject)
    for (let i = 0; i < TRIES; i++) {
      const held = await dispatchAt($, kept.subject)
      const d = held.dispatch
      if (d === undefined || d.at !== kept.at || d.session !== kept.session || d.urgent?.owed !== kept.urgent?.owed) return
      if (replaced !== undefined ? await setAt($, key, replaced, held.version) : await deleteAt($, key, held.version)) return
    }
    throw new Error('the dispatch was changed by another write each time it was tried')
  })
}

async function takeDispatch($: EngineInterface, input: Record<string, unknown>, agent: string | null): Promise<Answer> {
  if (agent !== null) return refused($, 'dispatch', 'subagent', `Only the main session records a dispatch. ${SUBAGENT}`, { agent })
  const problem = dispatchProblem(input)
  if (problem !== undefined) return refused($, 'dispatch', 'input', problem)
  const issue = input.issue as number
  const at = await placed($, input.path as string, 'dispatch')
  if (!('subject' in at)) return at
  const main = at.subject.main
  const name = issueSubject(main, issue)
  const of = `Issue #${issue} of ${base(main)}`
  const where = `issue #${issue} in ${base(main)}`
  const session = await $.session.id()
  const now = await $.clock.now()
  // The pass the issue itself carries, which the cover tool wrote from Dan's answer.
  const coverStep = await step($, `read what issue #${issue} is already built under`, 'nothing was dispatched', async (): Promise<Pass | undefined> => {
    const held = await heldAt($, await passKey(name, true, session), name)
    return live(held.pass) ? held.pass : undefined
  })
  if ('said' in coverStep) return unkept(coverStep, DISPATCH_AGAIN)
  const covered = coverStep.value
  const route = ROUTE_FIELDS.find(f => input[f] !== undefined) ?? 'exempt'
  if (route !== 'offer' && covered?.from === 'dan') {
    const under = covered.offer !== undefined ? `Dan's pick (offer ${covered.offer})` : "a pass from Dan's own answer"
    return refused($, 'dispatch', 'claimed', `${of} is already built under ${under}, and ${NOT_HIS[route]} never replaces his answer. Dispatch it under that offer.`, { subject: name })
  }
  const common = { v: DISPATCH_FORMAT, subject: name, issue, at: iso(now), session, headless: await headlessOf($) } as const
  const first = `Tell the agent to call ${CLAIM_TOOL} once its worktree is made and before its first change, with issue ${issue} and the worktree's folder as the path. The record is for agents this session sends.`
  // What each route records, the line Dan is shown, the fields of its decisions line, and what the session is told.
  let to: { next: Dispatch; line: string; record: Record<string, unknown>; result: string }
  // The urgent question this dispatch ties to its issue once it is kept.
  let tieTo: string | undefined
  if (route === 'offer') {
    const id = input.offer as string
    // An issue another offer has covered since is still one this offer covered while that cover has
    // not merged: the issue's one pass names the later offer, so the jobs kept under this one say it.
    const boundStep = await step($, `read whether offer ${id} covered issue #${issue}`, 'nothing was dispatched', async (): Promise<boolean> => {
      if (covered?.kind !== 'claimed') return false
      return covered.offer === id || (await claimedUnder($, id)).jobs.some(j => j.subject === name && j.ended === undefined)
    })
    if ('said' in boundStep) return unkept(boundStep, DISPATCH_AGAIN)
    const offer = await pickedHere($, id, 'dispatch', boundStep.value)
    if (!('stored' in offer)) return offer
    const stored = offer.stored
    const v = versionOf(stored)
    to = {
      next: { ...common, kindOfWork: stored.offer.kindOfWork, whatItIsFor: stored.offer.whatItIsFor, offer: id },
      line: `Dispatching an agent under your pick, ${v.name} (chosen ${ago(Date.parse(stored.picked?.at ?? stored.at), now)}): ${bare(v.what)}. For ${where}, offer ${stored.id}.`,
      record: { issue, subject: name, offer: stored.id, picked: stored.picked?.picked, kindOfWork: stored.offer.kindOfWork, whatItIsFor: stored.offer.whatItIsFor },
      result: `${of} is recorded as dispatched under offer ${stored.id}, ${asked(stored)}, and Dan was shown a line saying so. Put that version, and no other, in the brief. ${first}`,
    }
  } else if (route === 'released') {
    const id = input.released as string
    const r = await releasedHere($, id)
    if ('deny' in r || 'result' in r) return r
    const what = bare(r.stored.offer.asked.what)
    to = {
      next: { ...common, kindOfWork: r.stored.offer.kindOfWork, whatItIsFor: r.stored.offer.whatItIsFor, released: id },
      line: `Dispatching an agent to build as asked, with no pick of yours: ${what}. For ${where}, offer ${id}, which waits for your return.`,
      record: { issue, subject: name, released: id, absent: r.absent, read: r.read, kindOfWork: r.stored.offer.kindOfWork, whatItIsFor: r.stored.offer.whatItIsFor },
      result: `${of} is recorded as dispatched under the release of offer ${id}: the version Dan asked for (${what}) and nothing of the bigger one. Put that version, and no other, in the brief. Offer ${id} still waits on Dan, and the guard asks him on his return. ${first}`,
    }
  } else if (route === 'urgent') {
    const id = input.urgent as string
    const questionStep = await step($, `read question ${id}`, 'nothing was dispatched', () => questionAt($, id))
    if ('said' in questionStep) {
      if (questionStep.err instanceof QuestionUnread)
        return unkept(
          questionStep,
          `It will not read however often the dispatch is sent again. Declare the patch again with ${loadFirst(URGENT_TOOL)}, which keeps a new question beside it, dispatch under the question it names, and tell Dan question ${id} does not read.`,
        )
      return unkept(questionStep, DISPATCH_AGAIN)
    }
    const o: Owed | undefined = questionStep.value
    if (o === undefined || o.kind !== 'urgent' || o.broken === undefined)
      return refused($, 'dispatch', 'unknown-urgent', `No urgent patch is kept under question ${id}. Declare the patch with ${loadFirst(URGENT_TOOL)}, then dispatch under the question it names.`, { owed: id })
    if (o.session !== session)
      return refused($, 'dispatch', 'another-session', `The urgent patch under question ${id} was declared in another session, and a dispatch is for a patch this session declared. Declare it here with ${loadFirst(URGENT_TOOL)}.`, { owed: id })
    if (o.due !== undefined || o.answer !== undefined) return urgentDone($, id)
    // The question itself holds which issue its patch is for. It is written once the dispatch is
    // kept, below, and read again for that write, so a dispatch refused before it ties nothing.
    if (o.dispatched !== undefined && o.dispatched.subject !== name) return urgentOtherIssue($, id, o.dispatched, main)
    tieTo = id
    const broken = o.broken
    to = {
      next: { ...common, kindOfWork: 'bug fix', urgent: { owed: id, broken } },
      line: `Dispatching an agent to patch what is broken, with no bigger version offered first: ${bare(broken)}. For ${where}. The deeper fix stays owed to you.`,
      record: { issue, subject: name, urgent: id, broken, kindOfWork: 'bug fix' },
      // A later claim on the agent's branch replaces the pass its merge is judged by, so that merge makes nothing due.
      result: `${of} is recorded as dispatched for the urgent patch under question ${id}: patch what is broken (${bare(broken)}) and no more. Once the guard sees ${o.shown} merge, or the agent's branch merge while the pass its claim keeps there stands, the deeper fix comes due and the guard has Dan asked about question ${id}. A merge of that branch after it is claimed again, for another job or by another session, does not make it due: the patch then stays listed as waiting at each session start in ${base(o.main)} until Dan settles it. ${first}`,
    }
  } else if (route === 'pairing') {
    const p = input.pairing as { kindOfWork: KindOfWork; whatItIsFor: WhatItIsFor }
    const listStep = await step($, LIST_UNREAD.what, LIST_UNREAD.then, () => exemptPairings($))
    if ('said' in listStep) return unkept(listStep, `Make the offer with ${OFFER_TOOL} for this job, and tell Dan.`)
    const list: Pairing[] = listStep.value
    const entry = list.find(e => samePairing(e, p))
    if (entry === undefined) return refused($, 'dispatch', 'not-exempt', notExemptSaid(p), { ...p })
    const pairing = { decided: entry.decided, issue: entry.issue }
    to = {
      next: { ...common, kindOfWork: p.kindOfWork, whatItIsFor: p.whatItIsFor, pairing },
      line: pairingLine(entry, `${where}, by a dispatched agent`, true),
      record: { issue, subject: name, kindOfWork: p.kindOfWork, whatItIsFor: p.whatItIsFor, pairing },
      result: `${of} is recorded as dispatched as an exempt pairing: ${pairingName(p)} jobs are exempt (Dan decided on ${entry.decided}, issue #${entry.issue}), so the job is built as asked with no picker. ${first}`,
    }
  } else {
    const e = input.exempt as Fields
    const reason = e.reason as ExemptReason
    const why = (e.why as string).trim()
    const kindOfWork = e.kindOfWork as Dispatch['kindOfWork']
    const whatItIsFor = e.whatItIsFor as NonNullable<Dispatch['whatItIsFor']>
    to = {
      next: { ...common, kindOfWork, whatItIsFor, exempt: { reason, why } },
      line: exemptLine(reason, why, `${where}, by a dispatched agent`, true),
      record: { issue, subject: name, reason, why, kindOfWork, whatItIsFor },
      result: `${of} is recorded as dispatched with no offer of two versions, and Dan was shown a line with your reason. ${first}`,
    }
  }
  const keptStep = await step($, `keep the dispatch for issue #${issue}`, 'nothing was dispatched', () => keepDispatch($, to.next))
  if ('said' in keptStep) return unkept(keptStep, DISPATCH_AGAIN)
  const kept = keptStep.value
  // keepDispatch answers `standing` only to a dispatch that names no offer.
  if ('standing' in kept)
    return refused(
      $,
      'dispatch',
      'claimed',
      `${of} is already dispatched under Dan's pick (offer ${kept.standing.offer}), and ${NOT_HIS[route as Exclude<RouteField, 'offer'>]} never replaces his answer. The agent builds under that dispatch.`,
      { subject: name },
    )
  if (tieTo !== undefined) {
    // Another dispatch under the question may have tied it, or the patch been settled, since it was
    // read above; this dispatch is then taken back and refused like one refused before it was kept.
    // Refused before it writes, the question is tied to no issue; any other failure may come after
    // the tie landed, and a claim under a landed tie passes.
    const before = (err: unknown): boolean => err instanceof QuestionUnread || err instanceof QuestionUnwritable
    const question = tieTo
    // The dispatch is taken back first, and only then is the failure said.
    const tieStep = await step($, `keep on question ${question} which issue its urgent patch is dispatched for`, 'nothing was dispatched', async () => {
      try {
        return await urgentTied($, question, name, issue)
      } catch (err) {
        await dispatchTakenBack($, kept.kept, kept.replaced, before(err) ? `is refused, since question ${question} is tied to no issue` : `passes if question ${question} was tied to issue #${issue} before the failure, and is refused if it was not`)
        throw err
      }
    })
    if ('said' in tieStep) {
      if (!before(tieStep.err)) return unkept(tieStep, DISPATCH_AGAIN)
      const tell = tieStep.err instanceof QuestionUnread ? 'does not read' : 'cannot hold the issue its patch is dispatched for'
      return unkept(tieStep, `It will not change however often the dispatch is sent again. Declare the patch again with ${loadFirst(URGENT_TOOL)}, which keeps a new question beside it, dispatch under the question it names, and tell Dan question ${tieTo} ${tell}.`)
    }
    const tie = tieStep.value
    if ('gone' in tie) {
      await dispatchTakenBack($, kept.kept, kept.replaced, `is refused, since the urgent patch under question ${tieTo} has already merged or been settled`)
      return urgentDone($, tieTo)
    }
    if ('other' in tie) {
      await dispatchTakenBack($, kept.kept, kept.replaced, `is refused, since the urgent patch under question ${tieTo} is dispatched for ${issueNamed(tie.other.subject, main)}`)
      return urgentOtherIssue($, tieTo, tie.other, main)
    }
  }
  const replaced = replacedSaid(kept.replaced !== undefined ? [{ what: 'dispatch', route: routeOf(kept.replaced) }] : [])
  await $.ui.log(to.line)
  await logged($, DECISIONS, 'dispatched', { ...to.record, ...replaced }, `write the decisions line for the dispatch of issue #${issue}`, `the dispatch stands in the guard's store and is missing from ${DECISIONS}`)
  return { result: to.result }
}

/**
 * The offer behind a dispatch or a claim under a release, read with Dan's presence: one this
 * session made and released, still waiting on him, while he is away by the release tool's own test.
 * Or the answer that refuses it, logged under the tool that asked.
 */
async function releasedHere($: EngineInterface, id: string, tool: 'dispatch' | 'claim' = 'dispatch', rest: Record<string, unknown> = {}): Promise<{ stored: Stored; absent: string; read: string } | Answer> {
  const nothing = tool === 'dispatch' ? 'nothing was dispatched' : 'nothing was claimed'
  const again = tool === 'dispatch' ? DISPATCH_AGAIN : CLAIM_AGAIN
  const offerStep = await step($, `read offer ${id}`, nothing, () => storedOffer($, id))
  if ('said' in offerStep) return unkept(offerStep, again)
  const s: Stored | undefined = offerStep.value
  if (tool === 'claim') {
    if (s === undefined || s.state === 'declined')
      return refused($, tool, 'offer-gone', `The dispatch names the release of offer ${id}, and the guard no longer holds that offer as waiting on Dan. ${HAND_BACK} ${ROUTES_TOLD}`, { ...rest, offer: id })
    if (s.state === 'picked')
      return refused($, tool, 'answered', `Dan answered offer ${id} after this dispatch, so nothing is built under its release. Stop here and change no file: the main session dispatches again under his pick.`, { ...rest, offer: id })
  } else {
    if (s === undefined) return refused($, tool, 'unknown-offer', `No offer is stored under ${id}. A job is dispatched under a release only once its offer is stored and released with ${loadFirst(RELEASE_TOOL)}.`, { offer: id })
    if (s.state === 'picked') return refused($, tool, 'answered', `Offer ${id} was already answered by Dan, so it is no longer released: dispatch under "offer": "${id}", and the agent builds what he chose.`, { offer: id })
    if (s.state === 'declined')
      return refused($, tool, 'declined', `Offer ${id} was closed with no pick: Dan does not accept that there is no bigger version. Work out a bigger version and make a new offer with ${OFFER_TOOL}.`, { offer: id })
    if (s.session !== (await $.session.id()))
      return refused($, tool, 'another-session', `Offer ${id} was made in another session, and a dispatch under a release is for an offer this session made and released.`, { offer: id })
  }
  // Answering a release's question writes the question, never the offer, which stays pending.
  const releasesStep = await step($, `read whether offer ${id} was released`, nothing, () => releasesOf($, id))
  if ('said' in releasesStep) return unkept(releasesStep, again)
  const releases: Owed[] = releasesStep.value
  if (!releases.length)
    return tool === 'dispatch'
      ? refused($, tool, 'not-released', `Offer ${id} was not released, so no question for Dan's return stands behind it. Release it with ${loadFirst(RELEASE_TOOL)} while nobody can answer it (the Mac asleep, or a session with nobody at the prompt), or ask him.`, { offer: id })
      : refused($, tool, 'not-released', `The dispatch names the release of offer ${id}, and the guard keeps no question for Dan's return behind it. ${HAND_BACK} ${ROUTES_TOLD}`, { ...rest, offer: id })
  // Any answered release refuses: releasing again after Dan answered writes a new, unanswered question.
  if (releases.some(o => o.answer !== undefined))
    return tool === 'dispatch'
      ? refused($, tool, 'release-answered', `Dan has answered the question the release of offer ${id} kept, so nothing is dispatched under that release: make the offer for the job with ${OFFER_TOOL} and ask him.`, { offer: id })
      : refused($, tool, 'release-answered', `Dan has answered the question the release of offer ${id} kept, so nothing is built under that release. ${HAND_BACK}`, { ...rest, offer: id })
  const who = await releaseAbsence($)
  if (who.absent === null)
    return tool === 'dispatch'
      ? refused($, tool, 'at-the-prompt', `Dan is at the prompt, so nothing is dispatched under the release of offer ${id}: ask him with the call the offer tool handed over, and dispatch under his pick. What the guard read: ${who.read}.`, { offer: id, read: who.read })
      : refused($, tool, 'back', `The guard cannot see that Dan is away now (what it read: ${who.read}), so nothing is built under the release of offer ${id}: the main session asks him first. ${HAND_BACK}`, { ...rest, offer: id, read: who.read })
  return { stored: s, absent: who.absent, read: who.read }
}

/**
 * What an agent's claim is kept for where its checkout is on no branch: the issue its dispatch
 * names, in the repository's main working tree. Such a checkout has no pull request of its own, and
 * an issue's pass is ended by the merge that closes the issue, held for at that merge, and placed
 * by the result tool.
 */
export const onIssue = (checkout: Subject, issue: number): Subject => ({
  ...checkout,
  key: issueSubject(checkout.main, issue),
  issues: [issue],
  lasting: true,
  shown: `issue #${issue} in ${base(checkout.main)}`,
})

// A claim by an agent the main session dispatched: the pass its issue's dispatch allows, on the
// branch its worktree is on, or for its issue where the worktree is on no branch.
async function agentClaim($: EngineInterface, input: Record<string, unknown>, agent: string): Promise<Answer> {
  const problem = agentClaimProblem(input)
  if (problem !== undefined) return refused($, 'claim', 'input', problem, { agent })
  const issue = input.issue as number
  const at = await placedThere($, input.path as string, 'claim', 'claim', { builder: true, rest: { agent, issue } })
  if (!('subject' in at)) return at
  const noBranch = at.subject.branch === null
  const subject = noBranch ? onIssue(at.subject, issue) : at.subject
  if (isReviewerBranch(subject.branch)) return { result: `${subject.shown} is a reviewer's branch, which the guard does not judge, so there is nothing to claim. Carry on with the review.` }
  const of = `issue #${issue} of ${base(subject.main)}`
  const session = await $.session.id()
  const dispatchStep = await step($, `read the dispatch for issue #${issue}`, 'nothing was claimed', async () => (await dispatchAt($, issueSubject(subject.main, issue))).dispatch)
  if ('said' in dispatchStep) return unkept(dispatchStep, CLAIM_AGAIN)
  const d: Dispatch | undefined = dispatchStep.value
  if (d === undefined) return refused($, 'claim', 'no-dispatch', `No dispatch is recorded for ${of}, so there is no pick of Dan's to build under. ${HAND_BACK} ${ROUTES_TOLD}`, { agent, issue })
  if (d.session !== session)
    return refused($, 'claim', 'another-session', `The dispatch for ${of} was recorded by another session, and an agent builds only under one its own main session recorded. ${HAND_BACK} ${ROUTES_TOLD}`, { agent, issue })
  const now = await $.clock.now()
  const headless = await headlessOf($)
  const key = await passKey(subject.key, subject.lasting, session)
  const where = noBranch ? `${subject.shown}, by a dispatched agent on no branch` : `${subject.shown}, issue #${issue}, by a dispatched agent`
  const more = `If the job turns out to need more than that, stop and hand back both versions to the main session in your report.${noBranch ? ` The claim is kept for the issue, since ${base(at.subject.root)} is on no branch.` : ''}`
  const start = { v: PASS_FORMAT, subject: subject.key, at: iso(now), session, headless, agent, lasting: subject.lasting, used: iso(now) } as const
  // What the branch is built under, kept before the pass and at the pass's own time, so its merge is
  // judged against it: a record whose pass was never kept, or was replaced, matches no pass.
  const handedFailed = async (route: { released: string } | { urgent: string }): Promise<Answer | undefined> => {
    const s = await step($, `keep what ${subject.shown} is built under`, 'nothing was claimed', () =>
      keepHanded($, { v: HANDED_FORMAT, subject: subject.key, main: subject.main, branch: subject.branch, lasting: subject.lasting, session, at: start.at, ...route }),
    )
    return 'said' in s ? unkept(s, CLAIM_AGAIN) : undefined
  }
  const passStep = (make: Parameters<typeof keepPass>[2]) => step($, 'keep the pass for this claim', 'nothing was claimed', () => keepPass($, key, make))

  if (d.offer !== undefined) {
    const id = d.offer
    const offerStep = await step($, `read offer ${id}`, 'nothing was claimed', () => storedOffer($, id))
    if ('said' in offerStep) return unkept(offerStep, CLAIM_AGAIN)
    const stored: Stored | undefined = offerStep.value
    if (stored === undefined || stored.picked === undefined || stored.state === 'declined')
      return refused($, 'claim', 'offer-gone', `The dispatch for ${of} names offer ${id}, and the guard no longer holds an answer of Dan's for it. ${HAND_BACK} ${ROUTES_TOLD}`, { agent, issue, offer: id })
    const pass: Pass = { ...start, kind: 'claimed', from: 'dan', kindOfWork: stored.offer.kindOfWork, whatItIsFor: stored.offer.whatItIsFor, offer: id, picked: stored.picked.picked }
    const keptStep = await passStep(() => pass)
    if ('said' in keptStep) return unkept(keptStep, CLAIM_AGAIN)
    const kept = keptStep.value
    if ('standing' in kept) return { deny: `${GUARD_SAID} could not replace the pass ${subject.shown} already has. Nothing was claimed.` }
    await $.ui.log(claimLine(stored, where, subject.lasting, now))
    await logged(
      $,
      DECISIONS,
      'claimed',
      { offer: id, subject: subject.key, picked: pass.picked, kindOfWork: pass.kindOfWork, whatItIsFor: pass.whatItIsFor, lasting: subject.lasting, issue, agent, ...replacedSaid(replacedBy(kept)) },
      `write the decisions line for the claim of offer ${id}`,
      `the claim stands in the guard's store and is missing from ${DECISIONS}`,
    )
    return { result: `Changes to ${subject.shown} are now built under offer ${id}, ${asked(stored)}: ${bare(versionOf(stored).what)}. Build that version and no other. ${more}${await claimReplaced($, kept, id, subject.shown)}` }
  }
  const underHis = (standing: Pass, whose: string) =>
    `${subject.shown} is already being built under ${standing.offer !== undefined ? `Dan's pick (offer ${standing.offer})` : "a pass from Dan's own answer"}, and ${whose} never replaces his answer. Carry on under that pass.`
  // What a tool's pass replaced is the live pass it was written over and nothing else: keepPass sets
  // a pass that does not read aside only for a claim under Dan's pick, so the answers below say
  // nothing of one.
  const replacedOf = (k: Parameters<typeof replacedBy>[0]) => replacedSaid(replacedBy(k))
  const lasts = subject.lasting ? '' : ' This session only.'

  if (d.released !== undefined) {
    const id = d.released
    const r = await releasedHere($, id, 'claim', { agent, issue })
    if ('deny' in r || 'result' in r) return r
    const what = bare(r.stored.offer.asked.what)
    const notHanded = await handedFailed({ released: id })
    if (notHanded !== undefined) return notHanded
    const keptStep = await passStep(() => ({ ...start, kind: 'released', from: 'tool', kindOfWork: r.stored.offer.kindOfWork, whatItIsFor: r.stored.offer.whatItIsFor }))
    if ('said' in keptStep) return unkept(keptStep, CLAIM_AGAIN)
    const kept = keptStep.value
    if ('standing' in kept) return refused($, 'claim', 'claimed', underHis(kept.standing, 'a release'), { subject: subject.key, agent })
    await $.ui.log(`Building as asked, with no pick of yours: ${what}. For ${where}, offer ${id}, which waits for your return.${lasts}`)
    await logged(
      $,
      DECISIONS,
      'released',
      { offer: id, absent: r.absent, read: r.read, kindOfWork: r.stored.offer.kindOfWork, whatItIsFor: r.stored.offer.whatItIsFor, subject: subject.key, lasting: subject.lasting, issue, agent, ...replacedOf(kept) },
      `write the decisions line for the claim under the release of offer ${id}`,
      `the claim stands in the guard's store and is missing from ${DECISIONS}`,
    )
    return { result: `Changes to ${subject.shown} are now built as Dan asked, with no pick of his: ${what}. Build that version and nothing of the bigger one. ${more}` }
  }

  if (d.urgent !== undefined) {
    const { owed: id, broken } = d.urgent
    const questionStep = await step($, `read question ${id}`, 'nothing was claimed', () => questionAt($, id))
    if ('said' in questionStep) return unkept(questionStep, CLAIM_AGAIN)
    const o: Owed | undefined = questionStep.value
    if (o === undefined || o.kind !== 'urgent' || o.due !== undefined || o.answer !== undefined)
      return refused($, 'claim', 'urgent-done', `The dispatch for ${of} names the urgent patch under question ${id}, and that patch has merged, been settled with Dan, or is no longer kept. ${HAND_BACK} ${ROUTES_TOLD}`, { agent, issue, owed: id })
    // A dispatch is kept before its question is tied to its issue and taken back where the tie
    // fails, so one a failed take back left standing passes no builder.
    if (o.dispatched?.subject !== d.subject)
      return refused($, 'claim', 'urgent-untied', `The dispatch for ${of} names the urgent patch under question ${id}, and that patch is not dispatched for this issue. ${HAND_BACK} ${ROUTES_TOLD}`, { agent, issue, owed: id })
    const notHanded = await handedFailed({ urgent: id })
    if (notHanded !== undefined) return notHanded
    const keptStep = await passStep(was => ({
      ...start,
      kind: 'exempt',
      from: 'tool',
      kindOfWork: 'bug fix',
      exempt: was?.exempt?.reason === URGENT_REASON ? { ...was.exempt, reason: URGENT_REASON, why: broken } : { reason: URGENT_REASON, why: broken, files: [], lines: 0 },
    }))
    if ('said' in keptStep) return unkept(keptStep, CLAIM_AGAIN)
    const kept = keptStep.value
    if ('standing' in kept) return refused($, 'claim', 'claimed', underHis(kept.standing, 'an urgent patch'), { subject: subject.key, agent })
    await $.ui.log(`Urgent patch, with no bigger version offered first: ${bare(broken)}. For ${where}.${lasts}`)
    await logged(
      $,
      DECISIONS,
      'exempt',
      { reason: URGENT_REASON, why: broken, kindOfWork: 'bug fix', subject: subject.key, lasting: subject.lasting, owed: id, issue, agent, ...replacedOf(kept) },
      'write the decisions line for this urgent patch',
      `the pass stands in the guard's store and is missing from ${DECISIONS}`,
    )
    return { result: `Recorded for ${subject.shown}: this job is the urgent patch under question ${id} (${bare(broken)}), and Dan was shown a line. Patch what is broken and no more. ${more}` }
  }

  if (d.pairing !== undefined) {
    // A dispatch under a pairing always says what it is for (readDispatch2).
    const p = { kindOfWork: d.kindOfWork, whatItIsFor: d.whatItIsFor ?? '' }
    const listStep = await step($, LIST_UNREAD.what, LIST_UNREAD.then, () => exemptPairings($))
    if ('said' in listStep) return unkept(listStep, CLAIM_AGAIN)
    const list: Pairing[] = listStep.value
    const entry = list.find(e => samePairing(e, p))
    if (entry === undefined) return refused($, 'claim', 'not-exempt', `${notExemptFact(p)} ${HAND_BACK} ${ROUTES_TOLD}`, { agent, issue, ...p })
    const keptStep = await passStep(() => ({ ...start, kind: 'pairing', from: 'tool', kindOfWork: entry.kindOfWork, whatItIsFor: entry.whatItIsFor }))
    if ('said' in keptStep) return unkept(keptStep, CLAIM_AGAIN)
    const kept = keptStep.value
    if ('standing' in kept) return refused($, 'claim', 'claimed', underPickSaid(subject.shown, kept.standing), { subject: subject.key, agent })
    await $.ui.log(pairingLine(entry, where, subject.lasting))
    await logged(
      $,
      DECISIONS,
      'paired',
      // `issue` on a paired line is the issue of Dan's decision, as the pairing tool writes it.
      { kindOfWork: entry.kindOfWork, whatItIsFor: entry.whatItIsFor, decided: entry.decided, issue: entry.issue, subject: subject.key, lasting: subject.lasting, forIssue: issue, agent, ...replacedOf(kept) },
      'write the decisions line for this exempt pairing',
      `the pass stands in the guard's store and is missing from ${DECISIONS}`,
    )
    return {
      result: `Recorded for ${subject.shown}, and Dan was shown a line. ${pairingName(entry)} jobs are exempt (he decided on ${entry.decided}, issue #${entry.issue}), so build this one as asked with no picker. ${more}`,
    }
  }

  const { reason, why } = d.exempt as NonNullable<Dispatch['exempt']>
  const keptStep = await passStep(was => ({
    ...start,
    kind: 'exempt',
    from: 'tool',
    kindOfWork: d.kindOfWork,
    whatItIsFor: d.whatItIsFor,
    // What was already written under an exemption for the same reason stays counted, so a second claim starts no new count.
    exempt: was?.exempt?.reason === reason ? { ...was.exempt, reason, why } : { reason, why, files: [], lines: 0 },
  }))
  if ('said' in keptStep) return unkept(keptStep, CLAIM_AGAIN)
  const kept = keptStep.value
  if ('standing' in kept) return refused($, 'claim', 'claimed', underHis(kept.standing, 'an exemption'), { subject: subject.key, agent })
  await $.ui.log(exemptLine(reason, why, where, subject.lasting))
  await logged(
    $,
    DECISIONS,
    'exempt',
    { reason, why, kindOfWork: d.kindOfWork, whatItIsFor: d.whatItIsFor, subject: subject.key, lasting: subject.lasting, issue, agent, ...replacedOf(kept) },
    'write the decisions line for this exemption',
    `the exemption stands in the guard's store and is missing from ${DECISIONS}`,
  )
  const bound =
    reason === 'small mechanical edit'
      ? `The guard counts what is written under it, and logs it as grown past ${SMALL_EDIT_TEST_BAR.files} files or ${SMALL_EDIT_TEST_BAR.lines} changed lines.`
      : 'It covers files the guard reads as docs and no other.'
  return { result: `Recorded for ${subject.shown}: this job is built with no offer of two versions (${reason}: ${bare(why)}), and Dan was shown a line saying so. ${bound} ${more}` }
}

const agentOf = (x: Record<string, unknown>): string | null => (typeof x.agentId === 'string' ? x.agentId : null)

/** The agents feature: the dispatch tool, and the hook that answers a dispatched agent's claim. */
export const agents = (on: On, tool: OffersTool) => {
  tool({ name: 'dispatch', description: DISPATCH_DESCRIPTION, inputSchema: DISPATCH_SCHEMA })

  on('tool.call', { tool: DISPATCH_TOOL }, async ($, e) => {
    const refusedBeneath = await $.modkit.screen(e)
    if (refusedBeneath) return refusedBeneath
    const x = e as unknown as Record<string, unknown>
    return takeDispatch($, toolArgs(x), agentOf(x))
  }).catch(($, e, next) => cutOwn(GUARD, next))

  // The claim tool is the passes feature's. This hook answers the one claim that feature refuses
  // unread, an agent's that names an issue, and hands every other claim on to it untouched.
  on('tool.call', { tool: CLAIM_TOOL }, async ($, e, next) => {
    const x = e as unknown as Record<string, unknown>
    const agent = agentOf(x)
    const input = toolArgs(x)
    if (agent === null || input.offer !== undefined) return next(e)
    const refusedBeneath = await $.modkit.screen(e)
    if (refusedBeneath) return refusedBeneath
    return agentClaim($, input, agent)
  }).catch(($, e, next) => cutOwn(GUARD, next))
}
