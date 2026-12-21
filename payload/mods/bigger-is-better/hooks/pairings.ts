// The exempt pairings feature: the pairing tool. A pairing is a kind of work with what it is for.
// With a path, the tool writes the pass a job of an exempt pairing is built under, and only for a
// pairing the committed list (pairings.json) holds. With `asking`, it keeps a question for Dan about
// exempting a pairing or switching one back, through the questions feature, so the turn end asks
// it and his answer is recorded as his.
//
// The guard never writes the list. His answer tells the session to open a pull request, and the
// pairing is exempt on a Mac only once that file is installed there.

import type { EngineInterface, On } from 'claude-code'
import type { Parts } from './asked.ts'
import { GUARD, MOD, type OffersTool } from './feature.ts'
import { among } from './kept-values.ts'
import { biggerOwed } from './mod-kit/biggerisbetter.ts'
import { cutCall, cutOwn } from './mod-kit/hold.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
import { KINDS_OF_WORK, OFFER_ID, WHAT_IT_IS_FOR, isFields } from './offer-format-4.ts'
import { OFFER_TOOL } from './offer.ts'
import { QuestionUnworded, askSaid, converted, dayOf, oweAsked, questionAt, withdrawn, type Owed } from './owed.ts'
import { exemptPairings } from './pairings-file.ts'
import { PAIRINGS_FILE, pairingName, samePairing, type KindOfWork, type Pairing, type WhatItIsFor } from './pairings-format-1.ts'
import { PASS_FORMAT, SUBAGENT, clip, iso, keepPass, oneOf, passKey, pathFault, placedThere, refusal, refused, replacedBy, replacedSaid, storeRead, storeWrite, strangers, subjectAt, unkept, type Answer } from './passes.ts'
import { DECISIONS, event, headlessOf, logged, readRecords } from './records.ts'
import { PAIRING_TOOL, tally } from './review.ts'
import { reads } from './settled.ts'
import { fault, step } from './step.ts'

/** What Dan can be asked about a pairing. */
export const ASKS = ['exempt', 'switch back'] as const
type Ask = (typeof ASKS)[number]

/** Where the list is in the repository, as a session is told it. */
export const PAIRINGS_IN_REPO = `payload/mods/${MOD}/${PAIRINGS_FILE}`

const text = (description: string) => ({ type: 'string', description })

export const PAIRING_SCHEMA = {
  type: 'object',
  properties: {
    kindOfWork: { type: 'string', enum: [...KINDS_OF_WORK], description: 'The kind of work.' },
    whatItIsFor: { type: 'string', enum: [...WHAT_IT_IS_FOR], description: 'What the work is for.' },
    path: text('To build a job of the pairing: the absolute path of a file or folder the job is about to change, one that is on disk already: for a job in a worktree, the folder of the worktree once it is made. It says which checkout and branch the pass is for. Leave it out when asking.'),
    asking: { type: 'string', enum: [...ASKS], description: 'To have Dan asked about the pairing instead: "exempt" for whether to stop offering two versions for it, "switch back" for whether to offer them again. Leave it out when building.' },
  },
  required: ['kindOfWork', 'whatItIsFor'],
}
export const PAIRING_DESCRIPTION =
  'For a pairing of a kind of work with what it is for. With "path", build this job as asked with no offer of two versions, because Dan exempted its pairing: the guard checks the pairing against its committed list, refuses one that is not on it, and shows Dan a line. ' +
  'With "asking", keep a question for Dan about exempting the pairing or switching it back, and get the call that asks him. The guard never changes the list: it changes by a pull request made after his answer. Only the main session calls this.'

type Read = { kindOfWork: KindOfWork; whatItIsFor: WhatItIsFor } & ({ path: string } | { asking: Ask })

/** A call's input read as one of the tool's two uses, or the sentence that refuses it. */
export const pairingInput = (input: Record<string, unknown>): Read | { problem: string } => {
  const faults = [...strangers(input, PAIRING_SCHEMA, 'pairing'), ...oneOf('kindOfWork', KINDS_OF_WORK, input.kindOfWork), ...oneOf('whatItIsFor', WHAT_IT_IS_FOR, input.whatItIsFor)]
  const { kindOfWork, whatItIsFor, path, asking } = input
  if ((path === undefined) === (asking === undefined)) faults.push('give "path" to build a job of the pairing, or "asking" to have Dan asked about it, and never both')
  else if (path !== undefined) faults.push(...pathFault(path))
  else faults.push(...oneOf('asking', ASKS, asking))
  if (faults.length || !among(KINDS_OF_WORK, kindOfWork) || !among(WHAT_IT_IS_FOR, whatItIsFor)) return { problem: refusal('pairing call', faults) }
  if (typeof path === 'string') return { kindOfWork, whatItIsFor, path }
  if (among(ASKS, asking)) return { kindOfWork, whatItIsFor, asking }
  return { problem: refusal('pairing call', faults) }
}

const ONE_SESSION = ' This session only.'

/** The line Dan reads when a job is built under an exempt pairing. */
export const pairingLine = (p: Pairing, where: string, lasting: boolean): string =>
  `No bigger version offered: ${pairingName(p)} jobs are exempt (you decided on ${p.decided}, issue #${p.issue}). For ${where}.${lasting ? '' : ONE_SESSION}`

type Paired = { kindOfWork: KindOfWork; whatItIsFor: WhatItIsFor }
type Picks = { asked: number; bigger: number; noneBigger: number }

// A pairing as a question opens with it: its jobs, in words Dan would use for them.
const jobsOf = (p: Paired): string => `${p.kindOfWork.slice(0, 1).toUpperCase()}${p.kindOfWork.slice(1)} jobs on ${p.whatItIsFor}`
const times = (n: number): string => (n === 0 ? 'never' : n === 1 ? 'once' : n === 2 ? 'twice' : `${n} times`)

/** What a list calls each question about a pairing. */
const CALLED: Record<Ask, (p: Paired) => string> = {
  exempt: p => `whether ${pairingName(p)} jobs stop getting an offer of two versions`,
  'switch back': p => `whether ${pairingName(p)} jobs get an offer of two versions again`,
}

/** The question that asks Dan whether to stop the picker for a pairing's jobs, with his picks for them counted up to `day`. */
export const exemptParts = (p: Paired, picks: Picks, day: string): Parts => {
  const entry = JSON.stringify({ kindOfWork: p.kindOfWork, whatItIsFor: p.whatItIsFor, decided: 'YYYY-MM-DD', issue: 0 })
  const none = picks.noneBigger > 0 ? `, no bigger version ${times(picks.noneBigger)}` : ''
  return {
    header: 'Pairing',
    about: { kind: 'happened', what: jobsOf(p), day },
    facts: [
      picks.asked + picks.bigger + picks.noneBigger === 0
        ? `You have picked no version for these jobs up to ${day}.`
        : `Your picks for these jobs up to ${day}: as asked ${times(picks.asked)}, bigger ${times(picks.bigger)}${none}.`,
    ],
    question: 'Stop asking you to pick a version for them?',
    answers: [
      {
        chose: 'exempt',
        label: 'Stop asking, build as asked',
        does: 'no picker for these jobs, once installed',
        tells:
          `open a pull request in claude-config that adds an entry shaped ${entry} to the "pairings" list in ${PAIRINGS_IN_REPO}, with "decided" set to the day he answered (US Eastern time) and "issue" to the number of the issue that records this answer. ` +
          `File that issue first if there is none. The pairing is exempt on a Mac once that change is installed there, and not before: until then make the offer with ${OFFER_TOOL} as usual.`,
      },
      { chose: 'keep-offering', label: 'Keep asking each time', does: 'nothing changes', tells: `nothing changes. Make the offer with ${OFFER_TOOL} for a job of this pairing as before.` },
    ],
  }
}

/** The question that asks Dan whether a pairing he stopped the picker for gets it back, with the jobs built as asked since the day he decided. */
export const switchBackParts = (p: Pairing, jobs: number): Parts => ({
  header: 'Pairing',
  about: { kind: 'happened', what: jobsOf(p), day: p.decided },
  facts: [`Since you stopped it on ${p.decided}, ${jobs === 0 ? 'none of these jobs was' : jobs === 1 ? '1 of these jobs was' : `${jobs} of these jobs were`} built as asked.`],
  question: 'Ask you to pick a version for them again?',
  answers: [
    {
      chose: 'switch-back',
      label: 'Ask again each time',
      does: 'these jobs get the picker again, once installed',
      tells: `open a pull request in claude-config that takes the entry for ${pairingName(p)} out of the "pairings" list in ${PAIRINGS_IN_REPO}. A job being built under the exemption stops passing on a Mac once that change is installed there, and gets an offer with ${OFFER_TOOL}.`,
    },
    { chose: 'keep-exempt', label: 'Keep building as asked', does: 'nothing changes', tells: 'nothing changes. The pairing stays exempt.' },
  ],
})

// ---- The question a pairing has open ----

/** The format the pointer to a pairing's open question is stored under. It names the format that wrote it (`v`) and is read by that format's reader and no other. */
export const ASK_FORMAT = 1
const ASK_PREFIX = 'pairing-ask:'
export const askKey = (ask: Ask, p: { kindOfWork: string; whatItIsFor: string }): string => `${ASK_PREFIX}${ask}:${p.kindOfWork}/${p.whatItIsFor}`

type AskReader = (x: Record<string, unknown>) => string | undefined
const readAsk1: AskReader = x => (typeof x.question === 'string' && x.question !== '' ? x.question : undefined)
// One reader a format, so a rule a later format adds cannot unread a pointer already written.
const ASK_READERS: ReadonlyMap<number, AskReader> = new Map([[1, readAsk1]])

/** The id of the question a stored pointer names, or undefined where what is stored does not read as one. */
export const askedIn = (kept: unknown): string | undefined => {
  if (!isFields(kept)) return undefined
  return typeof kept.v === 'number' ? ASK_READERS.get(kept.v)?.(kept) : undefined
}

reads('pairingAsk', (_pairing, kept) => {
  const question = askedIn(kept)
  return question === undefined ? undefined : { question }
})

const SUBJECT_PREFIX = 'pairing:'

// What follows the guard's own failure line in a refusal. `unkept` leaves it off on a Claude Code
// too old, which no second send can mend.
const AGAIN = 'Send it again, and if it fails again tell Dan.'

// The question a pairing's pointer names, where Dan has not answered it yet.
async function openQuestion($: EngineInterface, kept: unknown): Promise<Owed | undefined> {
  const id = askedIn(kept)
  if (id === undefined) return undefined
  const q = await questionAt($, id)
  return q !== undefined && q.answer === undefined ? q : undefined
}

// The parts of the question `ask` puts about a pairing as the list and the record of his picks stand
// now, with the counts they were made from, or undefined where the pairing does not stand as `ask`
// has it: one already in the list has no picker to stop, and one not in it none to give back.
async function partsNow($: EngineInterface, p: Paired, ask: Ask, list: readonly Pairing[]): Promise<{ parts: Parts; picks: number; jobs: number } | undefined> {
  const entry = list.find(e => samePairing(e, p))
  if ((ask === 'exempt') !== (entry === undefined)) return undefined
  const now = await $.clock.now()
  const counted = tally({ decisions: { state: 'read', texts: [await readRecords($, DECISIONS)] }, events: { state: 'missing' }, errors: { state: 'missing' } }, { pairings: [...list] }, { now })
  const picks = counted.pairs.find(t => samePairing(t, p)) ?? { asked: 0, bigger: 0, noneBigger: 0 }
  const jobs = counted.through.find(t => samePairing(t.pairing, p))?.jobs ?? 0
  return { parts: entry !== undefined ? switchBackParts(entry, jobs) : exemptParts(p, picks, dayOf(now)), picks: picks.asked + picks.bigger + picks.noneBigger, jobs }
}

// The pairing and the ask of a question kept under the older format, read from its subject and the
// choices its answers record, or undefined for any other question.
const askedOlder = (q: Owed): { p: Paired; ask: Ask } | undefined => {
  if (q.parts !== undefined || q.answer !== undefined || q.kind !== 'worded' || !q.subject.startsWith(SUBJECT_PREFIX)) return undefined
  const named = q.subject.slice(SUBJECT_PREFIX.length)
  const p = KINDS_OF_WORK.flatMap(kindOfWork => WHAT_IT_IS_FOR.map(whatItIsFor => ({ kindOfWork, whatItIsFor }))).find(x => `${x.kindOfWork}/${x.whatItIsFor}` === named)
  const chose = (q.worded?.options ?? []).map(o => o.chose)
  const ask: Ask | undefined = chose.includes('exempt') ? 'exempt' : chose.includes('switch-back') ? 'switch back' : undefined
  return p === undefined || ask === undefined ? undefined : { p, ask }
}

/**
 * A pairing's question kept under an older format, rewritten in place as one built from parts,
 * under the same id. Does nothing for any other question. One whose pairing no longer stands as it
 * asks, or whose parts make no question, is left as it is stored, where it can still be asked and
 * answered. Throws where the store or the list cannot be read or the write is refused.
 */
export async function pairingConverted($: EngineInterface, id: string, list?: readonly Pairing[]): Promise<void> {
  const q = await questionAt($, id)
  const older = q === undefined ? undefined : askedOlder(q)
  if (older === undefined) return
  const now = await partsNow($, older.p, older.ask, list ?? (await exemptPairings($)))
  if (now === undefined) return
  let unworded: unknown
  try {
    await converted($, id, CALLED[older.ask](older.p), now.parts)
  } catch (err) {
    if (!(err instanceof QuestionUnworded)) throw err
    unworded = err
  }
  if (unworded !== undefined) await fault($, `word the question on ${id} from its parts`, 'it is asked as it is stored', unworded)
}

async function takeAsk($: EngineInterface, p: Paired, ask: Ask, list: readonly Pairing[], callId: unknown): Promise<Answer> {
  const name = pairingName(p)
  const entry = list.find(e => samePairing(e, p))
  if (ask === 'exempt' && entry !== undefined)
    return refused($, 'pairing', 'already-exempt', `${name} jobs are already exempt (Dan decided on ${entry.decided}, issue #${entry.issue}). To have him asked whether to switch it back, send "asking": "switch back".`, p)
  if (ask === 'switch back' && entry === undefined) return refused($, 'pairing', 'not-exempt', `${name} jobs are not exempt, so there is nothing to switch back: ${PAIRINGS_FILE} holds no entry for the pairing.`, p)
  const s = await step($, 'keep its question about this pairing', 'Dan was not asked, and no pairing changed', async (): Promise<Answer> => {
    const key = askKey(ask, p)
    const held = await storeRead($, key)
    const waiting = async (kept: unknown): Promise<Answer | undefined> => {
      const open = await openQuestion($, kept)
      if (open === undefined) return undefined
      await pairingConverted($, open.id, list)
      return { result: `Dan already has this question waiting, and nothing new was kept. ${askSaid((await questionAt($, open.id)) ?? open)}` }
    }
    const already = await waiting(held.value)
    if (already !== undefined) return already
    if (held.value !== undefined && held.value !== null && askedIn(held.value) === undefined) await event($, 'pairing-ask-unread', { asking: ask, ...p })
    const now = await partsNow($, p, ask, list)
    if (now === undefined) throw new Error('the pairing no longer stands as the call has it')
    const cwd = await $.session.cwd()
    const main = (await subjectAt($, cwd))?.main ?? cwd
    const called = CALLED[ask](p)
    const asked = await oweAsked($, { id: typeof callId === 'string' ? callId : '', subject: `${SUBJECT_PREFIX}${p.kindOfWork}/${p.whatItIsFor}`, main, branch: null, lasting: true, shown: `${name} jobs`, called, parts: now.parts })
    // Never throws: the failure the removal follows is the one the call is refused for, and a
    // question left with no pointer is asked beside the one a later call keeps.
    const takenBack = () => step($, `take back question ${asked.id}, kept with no pointer to it`, 'that question still stands, and Dan may be asked it a second time', () => withdrawn($, asked.id))
    // Written over the version the pointer was read at, so of two asks at once one question stands.
    let pointed: boolean
    try {
      pointed = await storeWrite($, key, { v: ASK_FORMAT, question: asked.id }, held.version)
    } catch (err) {
      await takenBack()
      throw err
    }
    if (!pointed) {
      await takenBack()
      const other = await waiting((await storeRead($, key)).value)
      if (other !== undefined) return other
      return refused($, 'pairing', 'raced', `Another call changed the question about ${name} jobs while this one was being kept, and this one was taken back. Send it again.`, p)
    }
    await event($, 'pairing-asked', { asking: ask, ...p, owed: asked.id, picks: now.picks, jobs: now.jobs })
    return { result: `Kept as a question for Dan: ${called}. The list changes only by a pull request after his answer. ${askSaid(asked)}` }
  })
  return 'said' in s ? unkept(s, AGAIN) : s.value
}

/** That a pairing is not in the committed list, the first words of a refusal under such a pairing. */
export const notExemptFact = (p: { kindOfWork: string; whatItIsFor: string }): string => `${pairingName(p)} jobs are not exempt: ${PAIRINGS_FILE} holds no entry for the pairing.`
/** Why a job of a pairing the committed list does not hold is built under no pairing, and what the main session does instead. */
export const notExemptSaid = (p: { kindOfWork: string; whatItIsFor: string }): string => `${notExemptFact(p)} Make the offer with ${OFFER_TOOL} and ask Dan.`
/** Why a branch already built under Dan's pick is not moved onto a pairing. */
export const underPickSaid = (shown: string, standing: { offer?: string }): string =>
  `${shown} is already being built under ${standing.offer !== undefined ? `Dan's pick (offer ${standing.offer})` : "a pass from Dan's own answer"}, and an exempt pairing never replaces his answer. Carry on under that pass.`
/** What the guard could not do, and what that leaves, when the list of exempt pairings does not read. */
export const LIST_UNREAD = { what: 'read its list of exempt pairings', then: 'no pairing is exempt until the list reads, and nothing was recorded' } as const

async function takeBuild($: EngineInterface, p: { kindOfWork: KindOfWork; whatItIsFor: WhatItIsFor }, path: string, list: readonly Pairing[]): Promise<Answer> {
  const name = pairingName(p)
  const entry = list.find(e => samePairing(e, p))
  if (entry === undefined) return refused($, 'pairing', 'not-exempt', notExemptSaid(p), p)
  const at = await placedThere($, path, 'pairing', 'exempt pairing')
  if (!('subject' in at)) return at
  const { subject } = at
  const now = await $.clock.now()
  const session = await $.session.id()
  const headless = await headlessOf($)
  const keptStep = await step($, 'keep the pass for this exempt pairing', 'nothing was recorded', async () =>
    keepPass($, await passKey(subject.key, subject.lasting, session), () => ({
      v: PASS_FORMAT,
      subject: subject.key,
      kind: 'pairing',
      from: 'tool',
      at: iso(now),
      session,
      headless,
      agent: null,
      lasting: subject.lasting,
      used: iso(now),
      kindOfWork: p.kindOfWork,
      whatItIsFor: p.whatItIsFor,
    })),
  )
  if ('said' in keptStep) return unkept(keptStep, AGAIN)
  const kept = keptStep.value
  if ('standing' in kept) return refused($, 'pairing', 'claimed', underPickSaid(subject.shown, kept.standing), { subject: subject.key })
  await $.ui.log(pairingLine(entry, subject.shown, subject.lasting))
  await logged(
    $,
    DECISIONS,
    'paired',
    { ...p, decided: entry.decided, issue: entry.issue, subject: subject.key, lasting: subject.lasting, ...replacedSaid(replacedBy(kept)) },
    'write the decisions line for this exempt pairing',
    `the pass stands in the guard's store and is missing from ${DECISIONS}`,
  )
  return {
    result: `Recorded for ${subject.shown}, and Dan was shown a line. ${name} jobs are exempt (he decided on ${entry.decided}, issue #${entry.issue}), so build this one as asked with no picker. The pass stops passing once the pairing is taken out of ${PAIRINGS_FILE}.`,
  }
}

async function takePairing($: EngineInterface, input: Record<string, unknown>, callId: unknown, agent: string | null): Promise<Answer> {
  if (agent !== null) return refused($, 'pairing', 'subagent', `Only the main session builds under an exempt pairing or has Dan asked about one. ${SUBAGENT}`, { agent })
  const read = pairingInput(input)
  if ('problem' in read) return refused($, 'pairing', 'input', read.problem)
  const listStep = await step($, LIST_UNREAD.what, LIST_UNREAD.then, () => exemptPairings($))
  if ('said' in listStep) return unkept(listStep, `Make the offer with ${OFFER_TOOL} for this job, and tell Dan.`)
  const list: Pairing[] = listStep.value
  const p = { kindOfWork: read.kindOfWork, whatItIsFor: read.whatItIsFor }
  return 'path' in read ? takeBuild($, p, read.path, list) : takeAsk($, p, read.asking, list, callId)
}

const agentOf = (x: Record<string, unknown>): string | null => (typeof x.agentId === 'string' ? x.agentId : null)

const owedIn = (e: unknown): string | undefined => biggerOwed((e as { metadata?: { source?: unknown } } | undefined)?.metadata?.source)

/** The exempt pairings feature: the pairing tool, the hook that answers it, and the hook that words an older question about a pairing from parts before it is asked. */
export const pairings = (on: On, tool: OffersTool) => {
  tool({ name: 'pairing', description: PAIRING_DESCRIPTION, inputSchema: PAIRING_SCHEMA })

  // Registered ahead of the hook that asks a question the guard owes, so this one is asked first
  // and that hook reads the question as rewritten. It asks nothing, and refuses the call only where
  // the question cannot be read or rewritten, when nothing is asked.
  on('tool.call', { tool: 'AskUserQuestion' }, async ($, e, next) => {
    const id = owedIn(e)
    if (id === undefined || e.agentId !== undefined || !OFFER_ID.test(id)) return next(e)
    const worded = await step($, `read the question on ${clip(id, 80)}`, 'nothing was asked and nothing is recorded', () => pairingConverted($, id))
    if ('said' in worded) return unkept(worded, AGAIN)
    return next(e)
  }).catch(($, e, next) => cutCall(GUARD, e, next, { mine: () => owedIn(e) !== undefined }))

  on('tool.call', { tool: PAIRING_TOOL }, async ($, e) => {
    const refusedBeneath = await $.modkit.screen(e)
    if (refusedBeneath) return refusedBeneath
    const x = e as unknown as Record<string, unknown>
    return takePairing($, toolArgs(x), x.tool_use_id, agentOf(x))
  }).catch(($, e, next) => cutOwn(GUARD, next))
}
