// The agents feature: how a job the main session hands to an agent is built under Dan's pick.
//
// The main session records a dispatch for the issue an agent will work on: the offer Dan picked a
// version of, or an exemption. The agent, whose worktree is on a branch that names no issue, makes
// one call first, a claim naming that issue, and the pass it gets is the one the dispatch allows.
// An agent whose issue has no dispatch from its own main session gets no pass and is told to hand
// back both versions. Nothing else an agent can call makes a pass.
//
// A reviewer's worktree is on a throwaway branch and is not judged. The shape of that branch's name
// is REVIEWER_BRANCH_SHAPE, here and nowhere else in the mod: the orchestrate skill's brief spells
// the same shape, and that skill's suite fails when the two differ.
//
// It holds and refuses no edit. What it refuses is input to the mod's own tools.
//
// A caller can rely on: readDispatch giving a dispatch whole or the reason it is none, by the reader
// of the format that wrote it; a dispatch under an exemption never replacing one this session
// recorded from Dan's answer; an agent's claim reading the offer again where the dispatch names
// one, so the pass holds the pick the store holds; and sweptDispatches never throwing.

import type { EngineInterface, On } from 'claude-code'
import { GUARD, GUARD_SAID, MOD, type OffersTool } from './feature.ts'
import { cutOwn } from './mod-kit/hold.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
import { OFFER_ID, isFields, type Fields } from './offer-format-1.ts'
import { KINDS_OF_WORK, WHAT_IT_IS_FOR, storedOffer, type Stored } from './offer.ts'
import {
  CLAIM_SCHEMA,
  CLAIM_TOOL,
  EXEMPT_REASONS,
  KEEP_DAYS,
  PASS_FORMAT,
  SMALL_EDIT_TEST_BAR,
  SUBAGENT,
  SWEEP_EVERY_MS,
  TRIES,
  ago,
  among,
  bare,
  base,
  claimLine,
  deleteAt,
  exemptLine,
  heldAt,
  isCount,
  isTime,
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
  readAt,
  refusal,
  refused,
  setAt,
  sha256,
  strangers,
  versionOf,
  whyFault,
  type Answer,
  type ExemptReason,
  type Pass,
} from './passes.ts'
import { DECISIONS, event, failed, headlessOf, logged } from './records.ts'

// ---- A reviewer's branch ----

/** The branch an orchestrated reviewer's worktree is put on, as the orchestrate skill's brief spells it. */
export const REVIEWER_BRANCH_SHAPE = 'review/<pull request or issue number>-<round>-throwaway'
// What each named part of the shape may hold. A part with no entry here matches no branch.
const SHAPE_PARTS: Record<string, string> = { 'pull request or issue number': '[0-9]+', round: '[A-Za-z0-9]+' }
const literal = (s: string) => s.replace(/[.*+?^${}()|[\]\\/]/g, '\\$&')
const REVIEWER_BRANCH = new RegExp(
  `^${REVIEWER_BRANCH_SHAPE.split(/<([^>]+)>/)
    .map((part, i) => (i % 2 === 1 ? (SHAPE_PARTS[part] ?? '(?!)') : literal(part)))
    .join('')}$`,
)
/** Whether a branch is a reviewer's throwaway one, which the guard does not judge. */
export const isReviewerBranch = (branch: string | null): boolean => branch !== null && REVIEWER_BRANCH.test(branch)

// ---- What an agent with no pick to build under is told ----

export const HAND_BACK =
  'Stop here and change no file. In your report, hand back both versions of this job to the main session: the one asked for and the deeper one, each with its size, its risk and its ceiling. ' +
  'Dan picks between them, and the main session then dispatches the build under his pick.'

// ---- A dispatch ----

/** The format a dispatch is stored under now. A stored dispatch names the format that wrote it (`v`) and is read by that format's reader and no other. */
export const DISPATCH_FORMAT = 1

/**
 * A dispatch as the store holds it: the issue an agent of `session` may build, and under what. It
 * names an offer Dan picked a version of, or holds an exemption, never both.
 */
export type Dispatch = {
  v: 1
  subject: string
  issue: number
  at: string
  session: string
  headless: boolean | null
  kindOfWork: (typeof KINDS_OF_WORK)[number]
  whatItIsFor: (typeof WHAT_IT_IS_FOR)[number]
  offer?: string
  exempt?: { reason: ExemptReason; why: string }
}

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

// One reader a format. A dispatch is judged by the reader of the format it names.
const DISPATCH_READERS: ReadonlyMap<number, DispatchReader> = new Map([[1, readDispatch1]])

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

/** The dispatch tool's input, in the order it is thought: the issue, what it is built under, then where. */
export const DISPATCH_SCHEMA = {
  type: 'object',
  properties: {
    issue: { type: 'integer', minimum: 1, description: 'The number of the issue the agent will work on.' },
    offer: text('The id of the offer Dan picked a version of, where the job is built under his pick. Leave "exempt" out.'),
    exempt: {
      type: 'object',
      description: 'Where the job needs no offer of two versions: why. Leave "offer" out.',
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
  'Record what an agent you are about to send to build something builds under, before you send it: the offer Dan picked a version of, or an exemption with its reason. ' +
  `The agent makes ${CLAIM_TOOL} its first call, naming the issue, and is passed only where this record is there. ` +
  'The guard shows Dan a line for each dispatch. Only the main session dispatches, and the record is for agents this session sends. ' +
  'An offer he answered in another session is taken only for an issue the cover tool already put under it.'

const issueFault = (v: unknown, whose: string): string[] => (isCount(v) && v >= 1 ? [] : [`"issue" must be the number of the issue ${whose}`])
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

/** Why an input is no dispatch, or undefined when it is one. */
export const dispatchProblem = (input: Record<string, unknown>): string | undefined => {
  const under =
    (input.offer !== undefined) === (input.exempt !== undefined) ? ['a dispatch must name either "offer" or "exempt", never both'] : input.offer !== undefined ? offerFault(input.offer) : exemptFaults(input.exempt)
  const faults = [...strangers(input, DISPATCH_SCHEMA, 'dispatch'), ...issueFault(input.issue, 'the agent will work on'), ...under, ...pathFault(input.path)]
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

// A dispatch written over what the store held when it was read, and an exemption never over a
// dispatch this session recorded from Dan's answer. It answers the dispatch that stands in its
// way, or what it wrote with what it replaced.
async function keepDispatch($: EngineInterface, next: Dispatch): Promise<{ kept: Dispatch; replaced?: Dispatch } | { standing: Dispatch }> {
  const key = await dispatchKey(next.subject)
  for (let i = 0; i < TRIES; i++) {
    const held = await dispatchAt($, next.subject)
    const was = held.dispatch
    if (next.exempt !== undefined && was?.offer !== undefined && was.session === next.session) return { standing: was }
    if (!(await setAt($, key, next, held.version))) continue
    const back = await dispatchAt($, next.subject)
    if (back.dispatch === undefined || back.dispatch.at !== next.at || back.dispatch.offer !== next.offer || back.dispatch.session !== next.session) throw new Error('the store did not keep it')
    return { kept: next, ...(was !== undefined ? { replaced: was } : {}) }
  }
  throw new Error('the dispatch was changed by another write each time it was tried')
}

/**
 * The clearing out of dispatch records, at a session start where none has finished within
 * SWEEP_EVERY_MS: a record goes once it is KEEP_DAYS old. A record passes only agents of the
 * session that wrote it, and the decisions file keeps every dispatch, so nothing is lost with the
 * stored copy. What cannot be read is left where it is and counted. Never throws.
 */
export async function sweptDispatches($: EngineInterface): Promise<void> {
  try {
    const keys = (await $.store.keys()).filter(k => k.startsWith(DISPATCH_PREFIX))
    if (!keys.length) return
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
    // Written once the records have been gone through, so a clearing out that failed runs again at the next start.
    await $.store.set(DISPATCH_SWEPT_KEY, now)
    await event($, 'dispatches-swept', { ...count, keepDays: KEEP_DAYS })
  } catch (err) {
    await failed($, 'clear out its dispatch records', 'no more of them were removed, and they stay until a later start clears them', err)
  }
}

// ---- The tools ----

const asked = (s: Stored): string => versionOf(s).name.replace('you asked', 'Dan asked')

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
  let covered: Pass | undefined
  try {
    const held = await heldAt($, await passKey(name, true, session), name)
    covered = live(held.pass) ? held.pass : undefined
  } catch (err) {
    return { deny: `${await failed($, `read what issue #${issue} is already built under`, 'nothing was dispatched', err)} Send the dispatch again, and if it fails again tell Dan.` }
  }
  const common = { v: DISPATCH_FORMAT, subject: name, issue, at: iso(now), session, headless: await headlessOf($) } as const
  let next: Dispatch
  let stored: Stored | undefined
  if (input.offer !== undefined) {
    const id = input.offer as string
    const offer = await pickedHere($, id, 'dispatch', covered?.kind === 'claimed' && covered.offer === id)
    if (!('stored' in offer)) return offer
    stored = offer.stored
    next = { ...common, kindOfWork: stored.offer.kindOfWork, whatItIsFor: stored.offer.whatItIsFor, offer: id }
  } else {
    if (covered?.from === 'dan') {
      const under = covered.offer !== undefined ? `Dan's pick (offer ${covered.offer})` : "a pass from Dan's own answer"
      return refused($, 'dispatch', 'claimed', `${of} is already built under ${under}, and an exemption never replaces his answer. Dispatch it under that offer.`, { subject: name })
    }
    const e = input.exempt as Fields
    next = { ...common, kindOfWork: e.kindOfWork as Dispatch['kindOfWork'], whatItIsFor: e.whatItIsFor as Dispatch['whatItIsFor'], exempt: { reason: e.reason as ExemptReason, why: (e.why as string).trim() } }
  }
  let kept: Awaited<ReturnType<typeof keepDispatch>>
  try {
    kept = await keepDispatch($, next)
  } catch (err) {
    return { deny: `${await failed($, `keep the dispatch for issue #${issue}`, 'nothing was dispatched', err)} Send the dispatch again, and if it fails again tell Dan.` }
  }
  if ('standing' in kept)
    return refused($, 'dispatch', 'claimed', `${of} is already dispatched under Dan's pick (offer ${kept.standing.offer}), and an exemption never replaces his answer. The agent builds under that dispatch.`, { subject: name })
  const replaced = kept.replaced !== undefined ? { replaced: kept.replaced.offer !== undefined ? 'offer' : 'exempt' } : {}
  const first = `Tell the agent to make ${CLAIM_TOOL} its first call, with issue ${issue} and a path inside its worktree. The record is for agents this session sends.`
  if (stored !== undefined) {
    const v = versionOf(stored)
    await $.ui.log(`Dispatching an agent under your pick, ${v.name} (chosen ${ago(Date.parse(stored.picked?.at ?? stored.at), now)}): ${bare(v.what)}. For ${where}, offer ${stored.id}.`)
    await logged(
      $,
      DECISIONS,
      'dispatched',
      { issue, subject: name, offer: stored.id, picked: stored.picked?.picked, kindOfWork: next.kindOfWork, whatItIsFor: next.whatItIsFor, ...replaced },
      `write the decisions line for the dispatch of issue #${issue}`,
      `the dispatch stands in the guard's store and is missing from ${DECISIONS}`,
    )
    return { result: `${of} is recorded as dispatched under offer ${stored.id}, ${asked(stored)}, and Dan was shown a line saying so. Put that version, and no other, in the brief. ${first}` }
  }
  const { reason, why } = next.exempt as NonNullable<Dispatch['exempt']>
  await $.ui.log(exemptLine(reason, why, `${where}, by a dispatched agent`, true))
  await logged(
    $,
    DECISIONS,
    'dispatched',
    { issue, subject: name, reason, why, kindOfWork: next.kindOfWork, whatItIsFor: next.whatItIsFor, ...replaced },
    `write the decisions line for the dispatch of issue #${issue}`,
    `the dispatch stands in the guard's store and is missing from ${DECISIONS}`,
  )
  return { result: `${of} is recorded as dispatched with no offer of two versions, and Dan was shown a line with your reason. ${first}` }
}

// A claim by an agent the main session dispatched: the pass its issue's dispatch allows, on the
// branch its worktree is on.
async function agentClaim($: EngineInterface, input: Record<string, unknown>, agent: string): Promise<Answer> {
  const problem = agentClaimProblem(input)
  if (problem !== undefined) return refused($, 'claim', 'input', problem, { agent })
  const issue = input.issue as number
  const at = await placed($, input.path as string, 'claim')
  if (!('subject' in at)) return at
  const { subject } = at
  if (isReviewerBranch(subject.branch)) return { result: `${subject.shown} is a reviewer's throwaway branch, which the guard does not judge, so there is nothing to claim. Carry on with the review.` }
  const of = `issue #${issue} of ${base(subject.main)}`
  const session = await $.session.id()
  let d: Dispatch | undefined
  try {
    d = (await dispatchAt($, issueSubject(subject.main, issue))).dispatch
  } catch (err) {
    return { deny: `${await failed($, `read the dispatch for issue #${issue}`, 'nothing was claimed', err)} Send the claim again, and if it fails again stop and say so in your report.` }
  }
  if (d === undefined) return refused($, 'claim', 'no-dispatch', `No dispatch is recorded for ${of}, so there is no pick of Dan's to build under. ${HAND_BACK}`, { agent, issue })
  if (d.session !== session)
    return refused($, 'claim', 'another-session', `The dispatch for ${of} was recorded by another session, and an agent builds only under one its own main session recorded. ${HAND_BACK}`, { agent, issue })
  const now = await $.clock.now()
  const headless = await headlessOf($)
  const key = await passKey(subject.key, subject.lasting, session)
  const where = `${subject.shown}, issue #${issue}, by a dispatched agent`
  const more = 'If the job turns out to need more than that, stop and hand back both versions to the main session in your report.'
  const start = { v: PASS_FORMAT, subject: subject.key, at: iso(now), session, headless, agent, lasting: subject.lasting, used: iso(now) } as const
  let kept: Awaited<ReturnType<typeof keepPass>>

  if (d.offer !== undefined) {
    const id = d.offer
    let stored: Stored | undefined
    try {
      stored = await storedOffer($, id)
    } catch (err) {
      return { deny: `${await failed($, `read offer ${id}`, 'nothing was claimed', err)} Send the claim again, and if it fails again stop and say so in your report.` }
    }
    if (stored === undefined || stored.picked === undefined || stored.state === 'declined')
      return refused($, 'claim', 'offer-gone', `The dispatch for ${of} names offer ${id}, and the guard no longer holds an answer of Dan's for it. ${HAND_BACK}`, { agent, issue, offer: id })
    const pass: Pass = { ...start, kind: 'claimed', from: 'dan', kindOfWork: stored.offer.kindOfWork, whatItIsFor: stored.offer.whatItIsFor, offer: id, picked: stored.picked.picked }
    try {
      kept = await keepPass($, key, () => pass)
    } catch (err) {
      return { deny: `${await failed($, 'keep the pass for this claim', 'nothing was claimed', err)} Send the claim again, and if it fails again stop and say so in your report.` }
    }
    if ('standing' in kept) return { deny: `${GUARD_SAID} could not replace the pass ${subject.shown} already has. Nothing was claimed.` }
    await $.ui.log(claimLine(stored, where, subject.lasting, now))
    await logged(
      $,
      DECISIONS,
      'claimed',
      { offer: id, subject: subject.key, picked: pass.picked, kindOfWork: pass.kindOfWork, whatItIsFor: pass.whatItIsFor, lasting: subject.lasting, issue, agent, ...(kept.replaced !== undefined ? { replaced: kept.replaced.kind } : {}) },
      `write the decisions line for the claim of offer ${id}`,
      `the claim stands in the guard's store and is missing from ${DECISIONS}`,
    )
    return { result: `Changes to ${subject.shown} are now built under offer ${id}, ${asked(stored)}: ${bare(versionOf(stored).what)}. Build that version and no other. ${more}` }
  }

  const { reason, why } = d.exempt as NonNullable<Dispatch['exempt']>
  try {
    kept = await keepPass($, key, was => ({
      ...start,
      kind: 'exempt',
      from: 'tool',
      kindOfWork: d.kindOfWork,
      whatItIsFor: d.whatItIsFor,
      // What was already written under an exemption for the same reason stays counted, so a second claim starts no new count.
      exempt: was?.exempt?.reason === reason ? { ...was.exempt, reason, why } : { reason, why, files: [], lines: 0 },
    }))
  } catch (err) {
    return { deny: `${await failed($, 'keep the pass for this claim', 'nothing was claimed', err)} Send the claim again, and if it fails again stop and say so in your report.` }
  }
  if ('standing' in kept) {
    const under = kept.standing.offer !== undefined ? `Dan's pick (offer ${kept.standing.offer})` : "a pass from Dan's own answer"
    return refused($, 'claim', 'claimed', `${subject.shown} is already being built under ${under}, and an exemption never replaces his answer. Carry on under that pass.`, { subject: subject.key, agent })
  }
  await $.ui.log(exemptLine(reason, why, where, subject.lasting))
  await logged(
    $,
    DECISIONS,
    'exempt',
    { reason, why, kindOfWork: d.kindOfWork, whatItIsFor: d.whatItIsFor, subject: subject.key, lasting: subject.lasting, issue, agent, ...(kept.replaced !== undefined ? { replaced: kept.replaced.kind } : {}) },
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
  tool({ name: 'dispatch', description: DISPATCH_DESCRIPTION, inputSchema: DISPATCH_SCHEMA, isDeferred: false })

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
