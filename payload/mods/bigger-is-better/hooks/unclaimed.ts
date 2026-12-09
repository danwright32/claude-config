// What names a stored offer, and the bigger picks of this session that nothing names.
//
// An offer Dan picked the bigger version of owes a result, and a result is recorded only for a job
// claimed under the pick. A pick nothing names is one whose job was never tied to it, so its result
// would be refused. Two conditions make a pick one of those:
//
//   1. the stored offer reads, its state is picked, its pick is the bigger version, and Dan gave
//      the answer in this session, the only one that can claim it;
//   2. nothing names the offer: no pass claimed under it (live or ended, on any branch or issue,
//      written by any session, so a claim, a cover, a settled design and a dispatched agent's
//      claim each count), no job kept as claimed under it, and no dispatch still kept for it.
//
// The result tool's refusal and the merge hold both read condition 2 through `namedBy`, so a merge
// is held for a pick exactly where a result for it would be refused for that reason.
//
// A caller can rely on: `namedBy` and `unclaimedPicks` throwing where the store fails, never
// reading a failed read as nothing found; a record of an offer's claimed jobs that does not read
// counting as naming that offer in `unclaimedPicks`, since a claim was once kept under it; and a
// stored offer that does not read holding nothing, counted in `unread` with the first reason
// where nothing names it and its value does not say another session answered it.

import type { EngineInterface } from 'claude-code'
import { dispatchedUnder } from './agents.ts'
import type { ClaimedJob } from './claimed.ts'
import { isFields } from './offer-format-4.ts'
import { offersKept } from './offer.ts'
import { claimedUnder, type Broken, type Pass } from './passes.ts'

/** What names one offer: each dispatch still kept for it, each job kept as claimed under it, and each pass claimed under it. */
export type Named = { dispatches: { subject: string; issue: number }[]; jobs: ClaimedJob[]; passes: Pass[] }

/**
 * What the store holds that names `offer`, among the passes in `kept` and the records read here.
 * Throws when the store fails, or when the record of the jobs claimed under the offer does not read.
 */
export async function namedBy($: EngineInterface, offer: string, kept: { passes: readonly Pass[] }): Promise<Named> {
  return {
    dispatches: await dispatchedUnder($, offer),
    jobs: (await claimedUnder($, offer)).jobs,
    passes: kept.passes.filter(p => p.kind === 'claimed' && p.offer === offer),
  }
}

/** A bigger pick of this session that nothing names: its offer, what the job is where the offer says, and when Dan picked. */
export type Unclaimed = { offer: string; subject?: string; at: string }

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
 * This session's bigger picks that nothing names, the newest first, among the stored offers under
 * `keys`. `unread` counts each stored offer that does not read, may be this session's and is named
 * by nothing, with why the first does not. Throws when the store fails.
 */
export async function unclaimedPicks(
  $: EngineInterface,
  keys: readonly string[],
  kept: { passes: readonly Pass[]; broken: readonly Broken[] },
): Promise<{ picks: Unclaimed[]; unread: { count: number; why: string }; session: string }> {
  const session = await $.session.id()
  const picks: Unclaimed[] = []
  const unread = { count: 0, why: '' }
  const isNamed = async (offer: string): Promise<boolean> => {
    if (kept.broken.some(b => b.offer === offer)) return true
    const named = await namedBy($, offer, kept)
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
    if (await isNamed(s.id)) continue
    const subject = 'subject' in s.offer && typeof s.offer.subject === 'string' && s.offer.subject.trim() !== '' ? s.offer.subject : undefined
    picks.push({ offer: s.id, at: s.picked.at, ...(subject !== undefined ? { subject } : {}) })
  }
  picks.sort((a, b) => Date.parse(b.at) - Date.parse(a.at))
  return { picks, unread, session }
}
