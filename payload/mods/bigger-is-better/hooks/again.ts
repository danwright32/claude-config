// A job offered again: the hook on the offer tool, and what an offer says of an earlier pick.
//
// A session that offers a job a second time, after Dan picked its bigger version and before
// anything was built under that pick, leaves the first pick on record as one nothing was built
// under. An offer holds no repository, branch or job, so the guard cannot tell that two offers
// are one job: only the session can say so, with `replaces`, and the guard checks what it can.
//
// An offer with `replaces` is refused, and nothing is stored, unless the offer named is stored and
// reads, Dan picked its bigger version in this session, nothing names it, and no offer he has
// answered already took its place. One that passes is handed to offer.ts's takeOffer, which keeps
// the record of the replacement once the offer is stored; Dan is shown a line, and the answer says
// what was replaced in the words every replacing answer of the guard uses (passes.ts).
//
// An offer the main session makes with no `replaces`, while the session holds bigger picks that
// nothing names, is told which they are and how to say this offer replaces one, ahead of the call
// that asks Dan. A failure to read them is said as the guard's own and never fails the offer.
//
// A caller can rely on: `replaces` never reaching the stored offer or its decisions line's
// fields; a pick being retired only where it is read (unclaimed.ts), once Dan has answered the
// offer made in its place; and the call that asks Dan ending the answer, whatever is said first.

import type { EngineInterface, On } from 'claude-code'
import { GUARD, GUARD_SAID, type OffersTool } from './feature.ts'
import { cutOwn } from './mod-kit/hold.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
import { OFFER_ID } from './offer-format-4.ts'
import { OFFER_TOOL, OfferUnread, offerId, offerProblem, storedOffer, takeOffer, type Stored } from './offer.ts'
import { replacedTold, toolParts, unkept } from './passes.ts'
import { event } from './records.ts'
import { picksUnnamed } from './results.ts'
import { step } from './step.ts'
import { readSentTo, whosePick, standingSince } from './standing-answers.ts'
import { offeredAgain, pickKept, pickListed, picksBy, type Unclaimed } from './unclaimed.ts'

const capital = (s: string): string => s.charAt(0).toUpperCase() + s.slice(1)

// How many picks an offer's answer names before it counts the rest.
const LISTED_MAX = 5

const AGAIN_HOW =
  "do not ask him with the call below: send the whole offer again with replaces set to that offer's id, and ask him with the call that answer hands you. The offer stored here then stays unanswered and holds nothing."

// What an offer made while the session holds `picks` is told of them, starting with a space, and nothing where it holds none.
const unbuiltSaid = (picks: readonly Unclaimed[], now: number): string => {
  const first = picks[0]
  if (first === undefined) return ''
  if (picks.length === 1) return ` This session holds ${whosePick(first.since).his} of ${pickListed(first, now)} with no claim and no dispatch under it. If this offer is that job offered again, ${AGAIN_HOW}`
  const more = picks.length > LISTED_MAX ? [`and ${picks.length - LISTED_MAX} more`] : []
  const listed = [...picks.slice(0, LISTED_MAX).map(p => pickListed(p, now)), ...more].join('; ')
  return ` This session holds ${picksBy(picks).his} of a bigger version with no claim and no dispatch under them: ${listed}. If this offer is one of those jobs offered again, ${AGAIN_HOW}`
}

type Old = { pick: Unclaimed } | { why: string; said: string }

// The pick under the offer `old` that an offer may be made in place of, or why it holds none: the
// first reason that applies, so each refusal names one cause. Throws when the store fails.
async function oldPick($: EngineInterface, old: string): Promise<Old> {
  let s: Stored | undefined
  try {
    s = await storedOffer($, old)
  } catch (err) {
    if (!(err instanceof OfferUnread)) throw err
    return { why: 'unread', said: `offer ${old} is stored and does not read as an offer` }
  }
  if (s === undefined) return { why: 'not-stored', said: `no offer is stored under ${old}` }
  if (s.state === 'pending') return { why: 'pending', said: `offer ${old} still waits on Dan's choice, so it holds no pick` }
  if (s.state === 'declined' || s.picked === undefined) return { why: 'no-pick', said: `offer ${old} was closed with no pick` }
  const settled = standingSince(s.picked) !== undefined
  if (!settled && s.picked.picked !== 'bigger') return { why: 'not-bigger', said: `Dan did not pick the bigger version of offer ${old}, so nothing waits to be built under it` }
  const session = await $.session.id()
  if (s.picked.session !== session) return { why: 'another-session', said: `Dan answered offer ${old} in another session, and only that session can say its job is offered again` }
  const by = await offeredAgain($, old, session)
  if (by !== undefined) return { why: 'replaced', said: `offer ${by} already took the place of that pick, and Dan has answered it` }
  const pick = settled ? pickKept(s) : (await picksUnnamed($)).picks.find(p => p.offer === old)
  // What is left of a bigger pick of this session once none has replaced it is one something names.
  if (pick === undefined) return { why: 'named', said: `a claim or a dispatch is on record under offer ${old}, or a record of its claims the guard cannot read, so its pick is not one nothing was built under` }
  return { pick }
}

async function refusedReplaces($: EngineInterface, id: string, agent: string | null, why: string, said: string): Promise<{ deny: string }> {
  const deny = `${GUARD_SAID} refused this offer: ${said}. Nothing was stored. Name a bigger pick of this session that nothing was built under, or leave replaces out, and send the whole offer again.`
  await event($, 'refused', { offer: id, agent, problem: deny, why: `replaces-${why}` })
  return { deny }
}

// What the main session is told of the bigger picks it holds that nothing names. Never throws.
async function unbuiltNow($: EngineInterface, justStored: string): Promise<string> {
  const read = await step($, "read this session's bigger picks that nothing names", 'the offer just stored says nothing of them', async () =>
    unbuiltSaid((await picksUnnamed($)).picks.filter(p => p.offer !== justStored), await $.clock.now()),
  )
  return 'said' in read ? '' : read.value
}

async function offered($: EngineInterface, input: Record<string, unknown>, callId: unknown, agent: string | null): Promise<{ deny: string } | { result: string }> {
  const { replaces, sentTo: place, ...offer } = input
  const id = await offerId($, callId)
  const read = readSentTo(offer, place)
  if ('problem' in read) {
    const others = offerProblem(offer)
    const deny = `${GUARD_SAID} refused this offer: ${read.problem}. Nothing was stored. Put it right and send the whole offer again.${others === undefined ? '' : ` ${others}`}`
    await event($, 'refused', { offer: id, agent, problem: deny, why: 'sent-to' })
    return { deny }
  }
  if (replaces === undefined) {
    const taken = await takeOffer($, offer, id, agent, undefined, read.sentTo)
    if ('deny' in taken) return taken
    // An agent cannot know which job an earlier pick of the session was, so only the main session is told.
    return { result: `${taken.stored}${agent === null ? await unbuiltNow($, id) : ''} ${taken.ask}` }
  }
  if (typeof replaces !== 'string' || !OFFER_ID.test(replaces)) return refusedReplaces($, id, agent, 'not-an-id', '"replaces" is not the id of an offer')
  const old = await step($, `read the pick offer ${id} says it replaces`, 'the offer was not stored', () => oldPick($, replaces))
  if ('said' in old) return unkept(old, 'Send the offer again, and if it fails again tell Dan.')
  const found: Old = old.value
  if (!('pick' in found)) return refusedReplaces($, id, agent, found.why, found.said)
  const taken = await takeOffer($, offer, id, agent, replaces, read.sentTo)
  if ('deny' in taken) return taken
  if (taken.unkept !== undefined) return { result: `${taken.stored} ${taken.unkept} ${capital(whosePick(found.pick.since).his)} under offer ${replaces} still counts as one nothing was built under: tell him so in one line. ${taken.ask}` }
  const by = whosePick(found.pick.since)
  if (found.pick.since !== undefined) {
    await step($, 'show Dan that an offer takes the place of a pick made for him', 'the offer and its record stand, and he was not shown the line', async () =>
      $.ui.log(`${GUARD_SAID} took offer ${id} in place of ${by.yours} on offer ${replaces}. You are asked which version to build, and your answer is the one built.`),
    )
    return { result: `${taken.stored}${replacedTold.settled(`${by.his} on offer ${replaces}`, id)} ${taken.ask}` }
  }
  const pick = pickListed(found.pick, await $.clock.now())
  await step($, 'show Dan that an offer takes the place of a pick of his', 'the offer and its record stand, and he was not shown the line', async () =>
    $.ui.log(`${GUARD_SAID} took offer ${id} as offered in place of ${by.yours} of ${pick}, which has no job claimed under it. Once you answer offer ${id}, that pick no longer counts as one nothing was built under.`),
  )
  return { result: `${taken.stored}${replacedTold.pick(`${by.his} of ${pick}`)} ${taken.ask}` }
}

/** The feature of a job offered again: the hook that takes an offer, with what it says it replaces. */
export const again = (on: On, _tool: OffersTool) => {
  on('tool.call', { tool: OFFER_TOOL }, async ($, e) => {
    const refused = await $.modkit.screen(e)
    if (refused) return refused
    const x: Record<string, unknown> = { ...e }
    return offered($, toolArgs(x), x.tool_use_id, toolParts.agentOf(x))
  }).catch(($, e, next) => cutOwn(GUARD, next))
}
