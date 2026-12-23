// What names a stored offer, and the bigger picks of this session that nothing names.
//
// An offer whose bigger version Dan or his standing answer picked owes a result, and a result is recorded only for a job
// claimed under the pick. A pick nothing names is one whose job was never tied to it, so its result
// would be refused. Three conditions make a pick one of those:
//
//   1. the stored offer reads, its state is picked, its pick is the bigger version, and the
//      pick was made in this session, the only one that can claim it;
//   2. nothing names the offer: no pass claimed under it (live or ended, on any branch or issue,
//      written by any session, so a claim, a cover, a settled design and a dispatched agent's
//      claim each count), no job kept as claimed under it, and no dispatch still kept for it;
//   3. its job was not offered again: no later offer of this session was made in its place and
//      answered by Dan. An offer made in its place that still waits on him retires nothing.
//
// The result tool's refusal and the merge hold both read condition 2 through `namedBy`, so a merge
// is held for a pick exactly where a result for it would be refused for that reason. Condition 3
// is read through `offeredAgain` wherever a pick is said to be replaced.
//
// A caller can rely on: `namedBy` and `unclaimedPicks` throwing where the store fails, never
// reading a failed read as nothing found; a record of an offer's claimed jobs that does not read
// counting as naming that offer in `unclaimedPicks`, since a claim was once kept under it; and a
// stored offer that does not read holding nothing, counted in `unread` with the first reason
// where nothing names it and its value does not say another session answered it.

import type { EngineInterface } from 'claude-code'
import { dispatchedFor, dispatchedUnder, dispatchesKept, type DispatchKept } from './agents.ts'
import type { ClaimedJob } from './claimed.ts'
import { isFields } from './offer-format-4.ts'
import { OFFER_PREFIX, OfferUnread, offersKept, storedOffer, type Stored } from './offer.ts'
import { ago, bare, claimedUnder, clip, type Broken, type Pass } from './passes.ts'
import { replacedAt } from './replaced.ts'
import { standingSince, type PickedBy } from './standing-answers.ts'

/** What names one offer: each dispatch still kept for it, each job kept as claimed under it, and each pass claimed under it. */
export type Named = { dispatches: { subject: string; issue: number }[]; jobs: ClaimedJob[]; passes: Pass[] }

/**
 * What the store holds that names `offer`, among the passes in `kept` and the records read here.
 * The dispatches are those in `kept.dispatches` where it holds every dispatch the store keeps, and
 * are read from the store otherwise. Throws when the store fails, or when the record of the jobs
 * claimed under the offer does not read.
 */
export async function namedBy($: EngineInterface, offer: string, kept: { passes: readonly Pass[]; dispatches?: readonly DispatchKept[] }): Promise<Named> {
  return {
    dispatches: kept.dispatches !== undefined ? dispatchedFor(kept.dispatches, offer) : await dispatchedUnder($, offer),
    jobs: (await claimedUnder($, offer)).jobs,
    passes: kept.passes.filter(p => p.kind === 'claimed' && p.offer === offer),
  }
}

/** A bigger pick of this session that nothing names: its offer, what the job is where the offer says, and when the pick was made, with the date of his standing answer where that made it. */
export type Unclaimed = { offer: string; subject?: string; at: string; since?: string }

export const pickKept = (s: Stored): Unclaimed | undefined => {
  if (s.picked === undefined) return undefined
  const subject = 'subject' in s.offer && typeof s.offer.subject === 'string' && s.offer.subject.trim() !== '' ? s.offer.subject : undefined
  const since = standingSince(s.picked)
  return { offer: s.id, at: s.picked.at, ...(subject !== undefined ? { subject } : {}), ...(since !== undefined ? { since } : {}) }
}

/** Several picks as what is held, said of Dan and said to him. */
export const picksBy = (picks: readonly Unclaimed[]): PickedBy =>
  picks.every(p => p.since === undefined) ? { his: `${picks.length} of Dan's picks`, yours: `${picks.length} of your picks` } : { his: `${picks.length} picks, by Dan or his standing answer,`, yours: `${picks.length} picks, by you or your standing answer,` }

const SUBJECT_MAX = 120

/** A pick as a line names it: by its job where the offer says what the job is. */
export const pickNamed = (p: Unclaimed): string => (p.subject !== undefined ? `the bigger version of ${bare(clip(p.subject, SUBJECT_MAX))}` : 'a bigger version')

/** A pick as a list names it: its job, its offer and how long before `now` the pick was made. */
export const pickListed = (p: Unclaimed, now: number): string => `${pickNamed(p)} (offer ${p.offer}, picked ${ago(Date.parse(p.at), now)})`

/**
 * The offer that took the place of the pick under `offer`: one `session` made in its place, by the
 * record kept of that, which Dan has since answered with a pick or with none. Undefined while no
 * record reads, while it is another session's, and while the offer it names still waits, does not
 * read or is gone. Throws when the store fails.
 */
export async function offeredAgain($: EngineInterface, offer: string, session: string): Promise<string | undefined> {
  const kept = await replacedAt($, offer)
  if (kept === undefined || 'unread' in kept || kept.replaced.session !== session) return undefined
  try {
    const by = await storedOffer($, kept.replaced.by)
    return by !== undefined && by.state !== 'pending' ? by.id : undefined
  } catch (err) {
    if (err instanceof OfferUnread) return undefined
    throw err
  }
}

// Whether a value that does not read as an offer may still be one this session answered: one that
// names another session as the one Dan answered in, or as the one that made it where it holds no
// answer, is not this session's to be held for.
const maybeHere = (value: unknown, session: string): boolean => {
  if (!isFields(value)) return true
  const answered = isFields(value.picked) ? value.picked.session : undefined
  const by = typeof answered === 'string' ? answered : value.session
  return typeof by !== 'string' || by === session
}

/**
 * This session's bigger picks that nothing names and whose job was not offered again, the newest
 * first, among the stored offers under `keys`. `unread` counts each stored offer that does not
 * read, may be this session's and is named by nothing, with why the first does not. `offers` is
 * how many offer keys were read, and `looked` how many offers were looked up for what names them.
 * Throws when the store fails.
 *
 * Every offer under `keys` is read, and none is passed over for being slow to read: a pick left
 * unread would let a merge through unheld. The dispatches are read at most once, from `keys`,
 * however many picks are looked up: read once for each pick they cost a merge seconds (#4811).
 */
export async function unclaimedPicks(
  $: EngineInterface,
  keys: readonly string[],
  kept: { passes: readonly Pass[]; broken: readonly Broken[] },
): Promise<{ picks: Unclaimed[]; unread: { count: number; why: string }; session: string; offers: number; looked: number }> {
  const session = await $.session.id()
  const picks: Unclaimed[] = []
  const unread = { count: 0, why: '' }
  let dispatches: DispatchKept[] | undefined
  let looked = 0
  const isNamed = async (offer: string): Promise<boolean> => {
    looked += 1
    if (kept.broken.some(b => b.offer === offer)) return true
    dispatches ??= await dispatchesKept($, keys)
    const named = await namedBy($, offer, { passes: kept.passes, dispatches })
    return named.dispatches.length > 0 || named.jobs.length > 0 || named.passes.length > 0
  }
  for (const o of await offersKept($, keys)) {
    if ('unread' in o) {
      // One something names could hold nothing if it read, so nothing is lost with it here.
      if (!maybeHere(o.value, session) || (await isNamed(o.id))) continue
      unread.count += 1
      if (!unread.why) unread.why = o.unread
      continue
    }
    const s = o.stored
    if (s.state !== 'picked' || s.picked?.picked !== 'bigger' || s.picked.session !== session) continue
    if ((await isNamed(s.id)) || (await offeredAgain($, s.id, session)) !== undefined) continue
    const pick = pickKept(s)
    if (pick !== undefined) picks.push(pick)
  }
  picks.sort((a, b) => Date.parse(b.at) - Date.parse(a.at))
  return { picks, unread, session, offers: keys.filter(k => k.startsWith(OFFER_PREFIX)).length, looked }
}
