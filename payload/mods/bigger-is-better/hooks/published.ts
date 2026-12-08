// The page check: a publish from the folder the guard keeps its pages in sends the page the guard
// wrote from the offer on record, or nothing.
//
// The page that explains an offer is written by the guard alone (offer.ts, through records.ts), and
// the session publishes that file. Between the write and the publish the file can be changed, and
// what Dan then reads is not the offer he chooses on. So each Artifact call that publishes is read
// for the files it names (the page, a list of files, the files beside the page). One in the pages
// folder is held to the page pageFor draws from the stored offer it is named for: the same text is
// passed on; a changed one, one of more bytes than that page can be, or one that is not there, is
// refused, said in a `publish-refused` events line as which of the three, and written from the
// offer, so the same call then publishes the right page; one named for no offer on record, or for
// an offer with no plan to explain, is refused and left as it is. The file is read no further than
// the page can be long, so no file put in a page's place is too large for the check to be made.
//
// What it does not see, and so does not hold: a copy of the page kept anywhere else, a page the
// session words itself, and a file changed after this check and before the Artifact tool reads it.
// A call that publishes nothing (a read, a list, an open) and one naming no file in that folder are
// passed on with nothing read. Where the check itself cannot be made, that is said as the guard's
// own failure and the publish goes ahead, told to the session as not checked.

import type { EngineInterface, On } from 'claude-code'
import { GUARD, type OffersTool } from './feature.ts'
import { cutCall } from './mod-kit/hold.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
import { OFFER_ID } from './offer-format-4.ts'
import { pageFor, storedOffer } from './offer.ts'
import { PAGES, event, pagesFolder, readPage, writePage } from './records.ts'
import { step } from './step.ts'

const ARTIFACT = 'Artifact'
export const REFUSED_KIND = 'publish-refused'

const isObject = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v)
const named = (v: unknown): string[] => (typeof v === 'string' && v !== '' ? [v] : [])

/** Whether an Artifact call publishes: the tool reads a call with no action as a publish. */
const publishes = (input: Record<string, unknown>): boolean => input.action === undefined || input.action === 'publish'

/**
 * Each local file a publish names, as the call wrote it: the page or the file uploaded, each of a
 * list of files, and each file published beside the page. A file copied from another artifact is
 * no local file and is not among them.
 */
export const sourcesOf = (input: Record<string, unknown>): string[] => {
  const files = input.files
  const beside = Array.isArray(files) ? files.flatMap(f => (isObject(f) ? named(f.path) : [])) : isObject(files) ? Object.values(files).flatMap(f => (isObject(f) ? named(f.from) : named(f))) : []
  return [...named(input.file_path), ...(Array.isArray(input.file_paths) ? input.file_paths.flatMap(named) : []), ...beside]
}

/** A full path with its empty parts, its dots and its steps back taken out. */
export const plain = (path: string): string => {
  const parts: string[] = []
  for (const part of path.split('/')) {
    if (part === '' || part === '.') continue
    if (part === '..') parts.pop()
    else parts.push(part)
  }
  return `/${parts.join('/')}`
}

type Refusal = { deny: string; offer: string | null; why: 'changed' | 'too-large' | 'missing' | 'no-offer' | 'no-page' }

const NOTHING = 'Nothing was published.'
const ONLY = 'Publish no file from that folder but a page the guard hands you, as it is.'
const KEPT = 'is in the folder the guard keeps its own pages in'

// The refusal for one file of the pages folder, or undefined where it is the page as the guard wrote it.
async function refusalOf($: EngineInterface, at: string, name: string): Promise<Refusal | undefined> {
  const id = /^(.+)\.html$/.exec(name)?.[1]
  if (id === undefined || !OFFER_ID.test(id)) return { offer: null, why: 'no-offer', deny: `${at} ${KEPT}, and it is named for no offer. ${NOTHING} ${ONLY}` }
  const stored = await storedOffer($, id)
  if (stored === undefined) return { offer: id, why: 'no-offer', deny: `${at} ${KEPT}, and there is no offer on record under ${id}. ${NOTHING} ${ONLY}` }
  const page = pageFor(stored)
  if (page === undefined) return { offer: id, why: 'no-page', deny: `${at} ${KEPT}, and offer ${id} holds no plan to explain, so the guard wrote no page for it. ${NOTHING} ${ONLY}` }
  const there = await readPage($, id, page)
  if (there === page) return undefined
  const instead = 'so publish nothing for this offer: tell Dan in one line, and explain the two versions to him in your own words.'
  const asItIs = 'from the offer on record. Publish that file as it is and change nothing in it: what Dan reads there is the offer he chooses on.'
  if (there === undefined) {
    // A file that is not there was changed by nobody, so it is said as what was found: no file. The
    // page it is named for is the one the guard draws from the stored offer, so it is written as a
    // changed one is, and the same call then publishes it.
    const missing = `${at} is not there: the guard keeps the page that explains offer ${id} at that path, and found no file. ${NOTHING}`
    const made = await step($, `write the page that explains offer ${id}`, 'there is still no file where the page goes', () => writePage($, id, page))
    return { offer: id, why: 'missing', deny: 'said' in made ? `${missing} The guard could not write the page, ${instead}` : `${missing} The guard has written the page ${asItIs}` }
  }
  // A file larger than the page can be was read no further than that, so it is said by its size,
  // which is what was found, and never as changed, which was not compared. It is written over as a
  // changed one is: no file of that size is the page.
  const found =
    typeof there === 'string'
      ? ({ why: 'changed', is: 'it was changed after the guard wrote it', left: 'the changed file is still where the page was' } as const)
      : ({ why: 'too-large', is: `it holds more than ${there.over.toLocaleString('en-US')} bytes, and the guard's page for that offer can be no larger than that`, left: 'the file too large to be the page is still where the page was' } as const)
  const not = `${at} is not the page the guard wrote for offer ${id}: ${found.is}. ${NOTHING}`
  const again = await step($, `write the page that explains offer ${id} again`, found.left, () => writePage($, id, page))
  return { offer: id, why: found.why, deny: 'said' in again ? `${not} The guard could not write the page again, ${instead}` : `${not} The guard has written the page again ${asItIs}` }
}

// The first refusal among the files a publish names, or undefined where it names none of the pages
// folder or only pages as the guard wrote them. The session's folder is asked for only where a
// file is named from it.
async function judged($: EngineInterface, input: Record<string, unknown>): Promise<Refusal | undefined> {
  if (!publishes(input)) return undefined
  const sources = sourcesOf(input)
  if (sources.length === 0) return undefined
  const folder = plain(await pagesFolder($))
  let cwd: string | undefined
  for (const source of sources) {
    if (!source.startsWith('/')) cwd ??= await $.session.cwd()
    const at = plain(source.startsWith('/') ? source : `${cwd ?? ''}/${source}`)
    if (!at.startsWith(`${folder}/`)) continue
    const refusal = await refusalOf($, at, at.slice(folder.length + 1))
    if (refusal !== undefined) return refusal
  }
  return undefined
}

// Whether a cut hook's call may be one this check judges, read without the engine: a publish that
// names a file through a folder called as the pages folder is, or from the session's folder.
const mayJudge = (e: unknown): boolean => {
  const input = toolArgs(e as Record<string, unknown>)
  return publishes(input) && sourcesOf(input).some(s => !s.startsWith('/') || plain(s).includes(`/${PAGES}/`))
}

/** The page check feature: one hook on each Artifact call, ahead of the tool. */
export const published = (on: On, _tool: OffersTool) => {
  // The catch hands on every call this check would not judge, so a cut of any hook of this mod on
  // an Artifact call refuses no publish but one that may be from the pages folder.
  on('tool.call', { tool: ARTIFACT }, async ($, e, next) => {
    const checked = await step($, 'check a publish from its pages folder', 'the publish went ahead unchecked', () => judged($, toolArgs(e as unknown as Record<string, unknown>)))
    if ('said' in checked) {
      // The mod's own failure never holds the publish: it goes ahead as it was sent, and says so.
      const r = await next(e)
      if (r.deny !== undefined || r.isError) return r
      return { ...r, context: [...(r.context ?? []), `${checked.said} A page published by this call was not checked against the offer on record. Tell Dan so in one line.`] }
    }
    const refusal: Refusal | undefined = checked.value
    if (refusal === undefined) return next(e)
    await event($, REFUSED_KIND, { offer: refusal.offer, why: refusal.why })
    return { deny: refusal.deny }
  }).catch(($, e, next) => cutCall(GUARD, e, next, { mine: () => mayJudge(e) }))
}
