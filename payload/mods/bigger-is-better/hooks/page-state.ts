// What became of the page that explains an offer, and each page the guard let through.
//
// Two records, both in the guard's store, both written here and nowhere else:
//
//   page:<offer id>        where the page of that offer stands: asked for and no publish of it
//                          seen yet, shown (a publish of it came back with no error), or not shown,
//                          with why. The offer's picker is worded from it (offer.ts), so a page
//                          that was not shown is said in the picker Dan answers.
//   published:<address>    one page the guard let through, under an address claude.ai gave it,
//                          with the offer it explains. A page has more than one address (its
//                          slug, and the id in its link, which is another word), and it is kept
//                          once under each, so a later call is known by whichever it names. The
//                          page check (published.ts) refuses any later change to an artifact at
//                          one of them.
//
// A caller can rely on: a record that does not read as one throwing, never read as no record; and
// nothing here removing a record. Each is a few words, and how long they are kept is not decided
// here.

import type { EngineInterface } from 'claude-code'
import { isTime, isWords, among } from './kept-values.ts'
import { reads } from './settled.ts'
import { put } from './versions.ts'

/** Why a page Dan asked for was not shown to him. */
export const NOT_SHOWN_WHYS = ['no-publish', 'no-tool', 'unwritten', 'failed', 'refused'] as const
export type NotShownWhy = (typeof NOT_SHOWN_WHYS)[number]

/**
 * The line the picker ends on for each reason a page was not shown, which is what was measured and
 * no more: no publish of the page reached the guard; the session's tools hold none that publishes
 * one; the guard could not write the page; the publishing tool answered an error; the publish was
 * refused before the tool ran. Each fits one row of the picker.
 */
export const NOT_SHOWN_LINES: Record<NotShownWhy, string> = {
  'no-publish': 'Page not shown: no publish of it reached the guard.',
  'no-tool': 'Page not shown: this session has no tool that publishes a page.',
  unwritten: 'Page not shown: the guard could not write it.',
  failed: 'Page not shown: the publishing tool answered with an error.',
  refused: 'Page not shown: the publish was refused before it ran.',
}

export const PAGE_PREFIX = 'page:'
export const PUBLISHED_PREFIX = 'published:'
const FORMAT = 1

/** Where the page of one offer stands. `address`, `version` and `tool` are those of the publish that showed it. */
export type PageState = { v: 1; offer: string; at: string; session: string } & (
  | { state: 'asked' }
  | { state: 'shown'; tool: string; address: string | null; version: string | null }
  | { state: 'unshown'; why: NotShownWhy }
)
/** One page the guard let through. */
export type Published = { v: 1; address: string; offer: string; version: string | null; tool: string; at: string; session: string }

/** What an address claude.ai gives a page reads as: its slug, or the id in its link. */
export const ADDRESS = /^[A-Za-z0-9_-]{1,80}$/

const isFields = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v)
const orNull = (v: unknown): v is string | null => v === null || isWords(v)

const readState = (offer: string, kept: unknown): PageState => {
  const bad = (what: string): never => {
    throw new Error(`what the store holds under ${PAGE_PREFIX}${offer} does not read as the record of a page: ${what}`)
  }
  if (!isFields(kept)) return bad('it is no record')
  if (kept.v !== FORMAT) return bad(`it names format ${String(kept.v)}, and this version of the guard reads format ${FORMAT}`)
  if (kept.offer !== offer || !isTime(kept.at) || !isWords(kept.session)) return bad('its offer, its time or its session')
  const base = { v: 1 as const, offer, at: kept.at, session: kept.session }
  if (kept.state === 'asked') return { ...base, state: 'asked' }
  if (kept.state === 'shown') return isWords(kept.tool) && orNull(kept.address) && orNull(kept.version) ? { ...base, state: 'shown', tool: kept.tool, address: kept.address, version: kept.version } : bad('the publish that showed it')
  if (kept.state === 'unshown') return among(NOT_SHOWN_WHYS, kept.why) ? { ...base, state: 'unshown', why: kept.why } : bad('why it was not shown')
  return bad('where it stands')
}

reads('page', (offer, kept) => {
  try {
    const page = readState(offer, kept)
    return { at: Date.parse(page.at), session: page.session }
  } catch {
    return undefined
  }
})

/** Where the page of offer `id` stands, or undefined where no page of it was ever asked for. Throws on a record that does not read as one. */
export async function pageState($: EngineInterface, id: string): Promise<PageState | undefined> {
  const kept: unknown = await $.store.get(`${PAGE_PREFIX}${id}`)
  return kept === undefined || kept === null ? undefined : readState(id, kept)
}

type Stood = { state: 'asked' } | { state: 'shown'; tool: string; address: string | null; version: string | null } | { state: 'unshown'; why: NotShownWhy }

/** Writes where the page of offer `id` stands now, over wherever it stood, and reads it back. Throws where the store did not keep it. */
export async function keepPageState($: EngineInterface, id: string, stood: Stood): Promise<PageState> {
  const next = { v: FORMAT, offer: id, at: new Date(await $.clock.now()).toISOString(), session: await $.session.id(), ...stood }
  await put($, `${PAGE_PREFIX}${id}`, next)
  const back = await pageState($, id)
  if (back === undefined || back.state !== stood.state || back.at !== next.at) throw new Error('the store did not keep where the page stands')
  return back
}

/**
 * Why the page of an offer was not shown, as the picker must say it, or undefined where no page
 * was asked for or the page was shown. A page asked for with no publish of it seen since was not
 * shown either, and is said so.
 */
export const notShown = (s: PageState | undefined): NotShownWhy | undefined => (s === undefined || s.state === 'shown' ? undefined : s.state === 'asked' ? 'no-publish' : s.why)

/** The page the guard let through under `address`, or undefined where it let none through there. Throws on a record that does not read as one. */
export async function publishedAt($: EngineInterface, address: string): Promise<Published | undefined> {
  const kept: unknown = await $.store.get(`${PUBLISHED_PREFIX}${address}`)
  if (kept === undefined || kept === null) return undefined
  if (!isFields(kept) || kept.v !== FORMAT || kept.address !== address || !isWords(kept.offer) || !orNull(kept.version) || !isWords(kept.tool) || !isTime(kept.at) || !isWords(kept.session))
    throw new Error(`what the store holds under ${PUBLISHED_PREFIX}${address} does not read as the record of a published page`)
  return { v: 1, address, offer: kept.offer, version: kept.version, tool: kept.tool, at: kept.at, session: kept.session }
}

/** Records one page the guard let through, and reads it back. Throws where the store did not keep it. */
export async function keepPublished($: EngineInterface, page: { address: string; offer: string; version: string | null; tool: string }): Promise<Published> {
  if (!ADDRESS.test(page.address)) throw new Error('the address does not read as one')
  const next: Published = { v: FORMAT, ...page, at: new Date(await $.clock.now()).toISOString(), session: await $.session.id() }
  await put($, `${PUBLISHED_PREFIX}${page.address}`, next)
  const back = await publishedAt($, page.address)
  if (back === undefined || back.offer !== page.offer) throw new Error('the store did not keep the published page')
  return back
}
