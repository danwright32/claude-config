// The page check: whichever tool publishes it, the page that explains an offer is the page the
// guard drew from the offer on record, or nothing, and once it is published nothing changes it.
//
// The page is written by the guard alone (offer.ts, through records.ts) and published by the
// session, with the tool that session has. Between the two it can be changed, and what Dan then
// reads is not the offer he chooses on. So every call of a publishing tool (publishing.ts, the one
// list the shape log reads too) is read ahead of the tool, for three things:
//
//   A page the guard let through. Each such page is recorded under every address the tool's
//   answer gave it, its slug and the id in each link to it (page-state.ts). A call that can change
//   an artifact and names any of them anywhere in its input (as the artifact it edits, publishes
//   over, copies into or out of, or adds an asset to or takes one from) is refused, whichever tool
//   it is. A call that only reads, lists, opens or pins goes ahead, and so does one that deletes
//   the artifact whole: Dan confirms each delete himself, and what he chose from is on record in
//   the decisions file.
//
//   The page sent as text. Text that carries an offer's mark (page.ts) is held to the page drawn
//   from that offer as one whole document: the same text, under the page's own name, as a new
//   artifact, is passed on; anything else is refused and said as what differs. The mark in any
//   other text of a call (an edit, a name) is refused: a page of an offer is published whole.
//
//   The page sent as a file. Each file a call names is judged where it really is, with a path
//   from the home folder read as a shell reads it and every link followed, so the file read here
//   is the one the tool will open. A file in the folder the guard keeps its pages in is held to
//   the page of the offer it is named for, in the form the tool takes: a changed one, one of more
//   bytes than that page can be, or one that is not there, is refused and written from the offer,
//   so the same call then publishes the right page. A file anywhere else that is published as a
//   page is searched for the mark, read as it is read in text, and one that carries it is held to
//   the page the same way and left as it is. The page is published by itself, by either route:
//   never beside another file, and never as a file of another artifact.
//
// Every refusal is said in a `publish-refused` events line naming the offer, the tool and which
// of these it was. A page let through is followed to what the tool answered: a publish that came
// back with no error is recorded with its address and version, and a decisions line says the page
// was shown; one refused beneath the guard, or answered with an error, is recorded as a page not
// shown, and the session is handed the picker that says so.
//
// What it does not see, and so does not hold: a page the session words itself with no mark on it, a
// file changed after this check and before the tool reads it, a change made to a page by anything
// but these tools, and a page whose address the tool's answer did not give, which is said when it
// happens. A record of a page is kept on the Mac that let it through and is not known to another.
// Where the check itself cannot be made, that is said as the guard's own failure and the call goes
// ahead, told to the session as not checked whatever the call then came to. A call that names more
// than MAX_SEARCHED pages outside the pages folder is one such: it is not searched, and says so.

import type { EngineInterface, On, ToolCallResult } from 'claude-code'
import { GUARD, GUARD_SAID, type OffersTool } from './feature.ts'
import { cutCall } from './mod-kit/hold.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
import { OFFER_ID } from './offer-format-4.ts'
import { SHOWN_PAGE, askCallFor, pageFor, pageNameFor, pageUnshown, storedOffer, type Stored } from './offer.ts'
import { OFFER_MARK, markedFor } from './page.ts'
import { ADDRESS, keepPageState, keepPublished, pageState, publishedAt } from './page-state.ts'
import { ARTIFACT, PUBLISHING_TOOLS, PUBLISH_FILES, PUBLISH_VERSION, artifactPublishes, changes, deletes, formFor, type Hooked, type PageForm } from './publishing.ts'
import { DECISIONS, DIR_SHOWN, PAGES, event, logged, marksIn, pagesFolder, plain, readCopy, readPage, realPaths, writePage, type PageOver } from './records.ts'
import { fault, step, unkept } from './step.ts'

export const REFUSED_KIND = 'publish-refused'
/** The kind of the decisions line written each time a publish of an offer's page came back with no error. */
export const PAGE_SHOWN = 'page-shown'

const isObject = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v)
const named = (v: unknown): string[] => (typeof v === 'string' && v !== '' ? [v] : [])

// ---- What a call names ----

/**
 * One local file a call hands a publishing tool. `main` says it is the page of the artifact the
 * call makes, `page` that it is published as a page (it is the main one, or it or the name it is
 * served under ends as a page's does), and `rooted` that the Artifact tool reads its path from the
 * call's `root`.
 */
export type Source = { path: string; main: boolean; page: boolean; rooted: boolean }

const asPage = (name: unknown): boolean => typeof name === 'string' && /\.html?$/i.test(name)

/**
 * Each local file a call names, as the call wrote it: the page or the file uploaded, each of a list
 * of files, and each file published beside the page. A file copied from another artifact is no
 * local file and is not among them.
 */
export const sourcesOf = (tool: string, input: Record<string, unknown>): Source[] => {
  const one = (path: unknown, main: boolean, rooted: boolean, ...served: unknown[]): Source[] => named(path).map(p => ({ path: p, main, page: main || asPage(p) || served.some(asPage), rooted }))
  const files = input.files
  const beside = Array.isArray(files)
    ? files.flatMap(f => (isObject(f) ? one(f.path, tool === PUBLISH_FILES && f.as === 'index.html', tool === ARTIFACT, f.as, f.name) : []))
    : isObject(files)
      ? Object.entries(files).flatMap(([served, f]) => one(isObject(f) ? f.from : f, false, tool === ARTIFACT, served))
      : []
  return [...one(input.file_path, tool === ARTIFACT && input.asset !== true, false), ...(Array.isArray(input.file_paths) ? input.file_paths.flatMap(p => one(p, false, false)) : []), ...beside]
}

// Keys whose value is words for a person, never the address of an artifact.
const WORDS: ReadonlySet<string> = new Set(['title', 'artifact_title', 'icon', 'favicon', 'label', 'description'])
// A value longer than this is text, and is read for the mark and never for an address.
const ADDRESS_CHARS = 300
const LINKED = /\/artifact\/([A-Za-z0-9_-]{1,80})/g
// How far into a call or an answer the walk goes, and how much of it it visits.
const MAX_DEPTH = 6
const MAX_NODES = 5000

// Every string of a value, with the key it stands under at the top of the call.
const stringsIn = (v: unknown): { top: string; at: string; text: string }[] => {
  const found: { top: string; at: string; text: string }[] = []
  let visited = 0
  const walk = (inner: unknown, top: string, at: string, depth: number): void => {
    if (visited++ >= MAX_NODES || depth > MAX_DEPTH) throw new Error('the call holds more than the guard reads of one')
    if (typeof inner === 'string') found.push({ top, at, text: inner })
    else if (Array.isArray(inner)) for (const item of inner) walk(item, top, `${at}[]`, depth + 1)
    else if (isObject(inner)) for (const [k, item] of Object.entries(inner)) walk(item, depth === 0 ? k : top, depth === 0 ? k : `${at}.${k}`, depth + 1)
  }
  walk(v, '', '', 0)
  return found
}

/**
 * Each thing in a call that may be the address of an artifact: a value that reads as a slug, and
 * the id in each artifact link, wherever in the call it stands. Words for a person (a title, an
 * icon) and long text are not read for one.
 */
export const addressesIn = (input: Record<string, unknown>): string[] => {
  const found = new Set<string>()
  for (const { top, text } of stringsIn(input)) {
    if (WORDS.has(top) || text.length > ADDRESS_CHARS) continue
    if (ADDRESS.test(text)) found.add(text)
    for (const m of text.matchAll(LINKED)) if (m[1] !== undefined) found.add(m[1])
  }
  return [...found]
}

const VERSION_KEY = /^version(?:[_-]?id)?$/i
/** The most addresses of one page the guard records. An answer that gives more is said. */
export const MAX_ADDRESSES = 8

/**
 * Where a publish put its page, read from what the tool answered: every address the answer gives
 * the page, which is the artifact's slug where it names one and the id in each artifact link in
 * it (a link's id is not the slug, and a later call may name the page by either), and the version
 * where a key named for one holds it. An answer given as text that is a record is read as that
 * record. The slug comes first, no more than MAX_ADDRESSES are answered, and `more` says the
 * answer gave more than that. No address and a null version are what an answer that gives none
 * reads as.
 */
export const whereOf = (r: { result?: unknown; text?: unknown }): { addresses: string[]; more: boolean; version: string | null } => {
  let slug: string | undefined
  const linked = new Set<string>()
  let version: string | undefined
  let visited = 0
  const walk = (v: unknown, depth: number): void => {
    if (visited++ >= MAX_NODES || depth > MAX_DEPTH) return
    if (typeof v === 'string') {
      const text = v.trim()
      if (text.startsWith('{') || text.startsWith('[')) {
        try {
          walk(JSON.parse(text), depth + 1)
          return
        } catch {
          // Text that is no record is read as text.
        }
      }
      for (const m of v.matchAll(LINKED)) {
        if (linked.size > MAX_ADDRESSES) break
        if (m[1] !== undefined) linked.add(m[1])
      }
      return
    }
    if (Array.isArray(v)) {
      for (const item of v) walk(item, depth + 1)
      return
    }
    if (!isObject(v)) return
    for (const [k, inner] of Object.entries(v)) {
      if (k === 'slug' && typeof inner === 'string' && ADDRESS.test(inner)) slug ??= inner
      if (VERSION_KEY.test(k) && ((typeof inner === 'string' && inner.trim() !== '') || (typeof inner === 'number' && Number.isFinite(inner)))) version ??= String(inner).trim()
      walk(inner, depth + 1)
    }
  }
  walk(r.result, 0)
  walk(r.text, 0)
  const all = [...new Set([...(slug === undefined ? [] : [slug]), ...linked])]
  return { addresses: all.slice(0, MAX_ADDRESSES), more: all.length > MAX_ADDRESSES, version: version ?? null }
}

// ---- What is refused ----

type Why = 'published-page' | 'not-whole' | 'changed' | 'too-large' | 'missing' | 'no-offer' | 'no-page' | 'changed-copy' | 'not-alone' | 'other-title' | 'onto-another'
type Refusal = { deny: string; offer: string | null; why: Why }
// What a call was found to be: one refused, one that publishes the page of an offer as the guard
// drew it, or (undefined) one that is nothing of the guard's.
type Judged = { refusal: Refusal } | { page: Stored } | undefined

const NOTHING = 'Nothing was published.'
const UNCHANGED = 'Nothing was changed.'
const ONLY = 'Publish no file from that folder but a page the guard hands you, as it is.'
const KEPT = 'is in the folder the guard keeps its own pages in'
const INSTEAD = 'so publish nothing for this offer: tell Dan in one line, and explain the two versions to him in your own words.'
const AS_IT_IS = 'from the offer on record. Publish that file as it is and change nothing in it: what Dan reads there is the offer he chooses on.'

const otherForm = (form: PageForm): PageForm => (form === 'artifact' ? 'document' : 'artifact')

// A page of the guard's that some artifact already is: no call changes it. Each address the call
// names is read by its own key, so the read costs what the call names and never what the store holds.
async function recordedRefusal($: EngineInterface, input: Record<string, unknown>): Promise<Refusal | undefined> {
  for (const address of addressesIn(input)) {
    const page = await publishedAt($, address)
    if (page === undefined) continue
    return {
      offer: page.offer,
      why: 'published-page',
      deny: `${address} is the page the guard published for offer ${page.offer}: it shows that offer as it is on record, so no call edits it, publishes over it, copies into or out of it, or adds an asset to it or takes one from it. ${UNCHANGED} A page that should say something else is the page of a new offer. A delete of the whole artifact is not refused: Dan confirms each one himself.`,
    }
  }
  return undefined
}

// Where text sent as the page first leaves the page, in words.
const whereDiffers = (sent: string, page: string): string => {
  if (page.startsWith(sent)) return `it stops at character ${sent.length}, and the page is ${page.length} long`
  if (sent.startsWith(page)) return `it runs on past the page's end, at character ${page.length}`
  let i = 0
  while (sent[i] === page[i]) i++
  return `it first differs at character ${i + 1}, where the page reads ${JSON.stringify(page.slice(i, i + 24))}`
}

// The offer a mark names, as the store holds it with its page in `form`, or the refusal for a mark
// that names no offer with a page. `what` begins the refusal: the thing that carries the mark.
async function markedOffer($: EngineInterface, what: string, id: string | null, form: PageForm, nothing: string): Promise<{ refusal: Refusal } | { stored: Stored; page: string }> {
  if (id === null || !OFFER_ID.test(id)) return { refusal: { offer: null, why: 'no-offer', deny: `${what} carries the mark of a page of the guard's and names no offer the guard can read by it. ${nothing} A page of an offer is published as the guard wrote it, mark included.` } }
  const stored = await storedOffer($, id)
  if (stored === undefined) return { refusal: { offer: id, why: 'no-offer', deny: `${what} carries the mark of the guard's page for offer ${id}, and there is no offer on record under ${id}. ${nothing}` } }
  const page = pageFor(stored, form)
  if (page === undefined) return { refusal: { offer: id, why: 'no-page', deny: `${what} carries the mark of the guard's page for offer ${id}, and offer ${id} holds no plan to explain, so the guard wrote no page for it. ${nothing}` } }
  return { stored, page }
}

// Text sent as a page: the page of the offer its mark names as one whole document, or a refusal.
// Space after the page's last line is nothing a reader sees, and is not held against it.
async function textJudged($: EngineInterface, text: string): Promise<{ refusal: Refusal } | { page: Stored }> {
  const found = await markedOffer($, 'The text this call publishes', markedFor(text) ?? null, 'document', NOTHING)
  if ('refusal' in found) return found
  const { stored, page } = found
  if (text.trimEnd() === page.trimEnd()) return { page: stored }
  const id = stored.id
  const not = `The text this call publishes is not the page the guard wrote for offer ${id}: ${whereDiffers(text, page)}. ${NOTHING}`
  const again = await step($, `write the page that explains offer ${id} again`, 'the page file is as it was', () => writePage($, id, page))
  return {
    refusal: {
      offer: id,
      why: 'changed',
      deny:
        'said' in again
          ? `${not} The guard could not write the page again, ${INSTEAD}`
          : `${not} The guard has written the page to ${again.value}, from the offer on record. Send that file's text as it is, to the character, which is the text the guard handed you when Dan asked for the page: what he reads there is the offer he chooses on.`,
    },
  }
}

// One file of the pages folder: the page of the offer it is named for in the form the tool takes,
// or a refusal.
async function keptJudged($: EngineInterface, at: string, name: string, form: PageForm): Promise<{ refusal: Refusal } | { page: Stored }> {
  const refused = (offer: string | null, why: Why, deny: string) => ({ refusal: { offer, why, deny } })
  const id = /^(.+)\.html$/.exec(name)?.[1]
  if (id === undefined || !OFFER_ID.test(id)) return refused(null, 'no-offer', `${at} ${KEPT}, and it is named for no offer. ${NOTHING} ${ONLY}`)
  const stored = await storedOffer($, id)
  if (stored === undefined) return refused(id, 'no-offer', `${at} ${KEPT}, and there is no offer on record under ${id}. ${NOTHING} ${ONLY}`)
  const page = pageFor(stored, form)
  if (page === undefined) return refused(id, 'no-page', `${at} ${KEPT}, and offer ${id} holds no plan to explain, so the guard wrote no page for it. ${NOTHING} ${ONLY}`)
  const there = await readPage($, id, page)
  if (there === page) return { page: stored }
  if (there === undefined) {
    // A file that is not there was changed by nobody, so it is said as what was found: no file. The
    // page it is named for is the one the guard draws from the stored offer, so it is written as a
    // changed one is, and the same call then publishes it.
    const missing = `${at} is not there: the guard keeps the page that explains offer ${id} at that path, and found no file. ${NOTHING}`
    const made = await step($, `write the page that explains offer ${id}`, 'there is still no file where the page goes', () => writePage($, id, page))
    return refused(id, 'missing', 'said' in made ? `${missing} The guard could not write the page, ${INSTEAD}` : `${missing} The guard has written the page ${AS_IT_IS}`)
  }
  // A file larger than the page can be was read no further than that, so it is said by its size,
  // which is what was found, and never as changed, which was not compared. The page in the form
  // another tool takes is said as that. Each is written over as a changed one is.
  const found =
    typeof there !== 'string'
      ? ({ why: 'too-large', is: `it holds more than ${there.over.toLocaleString('en-US')} bytes, and the guard's page for that offer can be no larger than that`, left: 'the file too large to be the page is still where the page was' } as const)
      : there === pageFor(stored, otherForm(form))
        ? ({ why: 'changed', is: 'it is that page in the form another publishing tool takes, and not the one this tool does', left: 'the page in the other form is still where the page was' } as const)
        : ({ why: 'changed', is: 'it was changed after the guard wrote it', left: 'the changed file is still where the page was' } as const)
  const not = `${at} is not the page the guard wrote for offer ${id}: ${found.is}. ${NOTHING}`
  const again = await step($, `write the page that explains offer ${id} again`, found.left, () => writePage($, id, page))
  return refused(id, found.why, 'said' in again ? `${not} The guard could not write the page again, ${INSTEAD}` : `${not} The guard has written the page again ${AS_IT_IS}`)
}

const overSaid = (over: PageOver): string => `it holds more than ${over.over.toLocaleString('en-US')} bytes, and the guard's page for that offer can be no larger than that`

// One file outside the pages folder that is published as a page: the page of the offer its mark
// names, a refusal, or (undefined) a file with no mark, which is nothing of the guard's. A copy is
// left as it is: it is the session's file.
async function copyJudged($: EngineInterface, at: string, form: PageForm, pages: string): Promise<{ refusal: Refusal } | { page: Stored } | undefined> {
  const marks = await marksIn($, at, OFFER_MARK)
  const id = marks === undefined ? undefined : markedFor(marks)
  if (id === undefined) return undefined
  const found = await markedOffer($, at, id, form, NOTHING)
  if ('refusal' in found) return found
  const { stored, page } = found
  const there = await readCopy($, at, page)
  if (there === page) return { page: stored }
  const is = there === undefined ? 'no file was there when the guard read it' : typeof there !== 'string' ? overSaid(there) : there === pageFor(stored, otherForm(form)) ? 'it is that page in the form another publishing tool takes' : 'it differs from the page the guard drew'
  const not = `${at} carries the mark of the guard's page for offer ${stored.id} and is not that page: ${is}. ${NOTHING}`
  const again = await step($, `write the page that explains offer ${stored.id} again`, 'the page file is as it was', () => writePage($, stored.id, page))
  return {
    refusal: {
      offer: stored.id,
      why: 'changed-copy',
      deny: 'said' in again ? `${not} The guard could not write the page again, ${INSTEAD}` : `${not} The guard has written the page to ${pages}/${stored.id}.html, from the offer on record. Copy that file again, unchanged, and publish the copy as it is.`,
    },
  }
}

// The most files of one call the guard searches for the mark: each is one program run.
const MAX_SEARCHED = 32
// A path a shell reads from the home folder.
const fromHome = (path: string): boolean => path === '~' || path.startsWith('~/')

// What a call that publishes the guard's page must also be: the page by itself, under its own name,
// as a new artifact. `others` is how many files the call names besides the page.
function alsoRefused(tool: string, input: Record<string, unknown>, stored: Stored, others: number, main: boolean): Refusal | undefined {
  const id = stored.id
  const the = `The page the guard wrote for offer ${id}`
  if (!main || others > 0)
    return {
      offer: id,
      why: 'not-alone',
      deny: `${the} is published by itself, as the page of an artifact of its own, and this call publishes it ${main ? `with ${others} other ${others === 1 ? 'file' : 'files'}` : 'as a file that is not the page of the artifact'}. ${NOTHING} Publish that page alone.`,
    }
  if (tool !== ARTIFACT) {
    const name = pageNameFor(stored)
    if (input.title !== name)
      return {
        offer: id,
        why: 'other-title',
        deny: `${the} is published under its own name, "${name ?? ''}", and this call ${typeof input.title === 'string' && input.title !== '' ? `names it "${input.title.slice(0, 200)}"` : 'names it nothing'}. ${NOTHING} Send the same page with title exactly "${name ?? ''}".`,
      }
  }
  const onto = tool === ARTIFACT ? ['url', 'type_url', 'from_url'] : ['slug', 'base_version']
  if (onto.some(k => input[k] !== undefined && input[k] !== null && input[k] !== ''))
    return {
      offer: id,
      why: 'onto-another',
      deny: `${the} is published as a new artifact, with no ${onto.join(tool === ARTIFACT ? ', ' : ' and no ').replace(/, ([^,]*)$/, ' or $1')}, and this call publishes it onto an artifact that is already there. ${NOTHING} Send the same page as a new artifact.`,
    }
  return undefined
}

// What one call of a publishing tool is found to be, before the tool runs.
async function judged($: EngineInterface, tool: string, input: Record<string, unknown>): Promise<Judged> {
  // A delete of an artifact whole is Dan's to confirm, in the client, and is read for nothing here.
  if (!changes(tool, input) || deletes(tool, input)) return undefined
  const recorded = await recordedRefusal($, input)
  if (recorded !== undefined) return { refusal: recorded }
  if (tool === ARTIFACT && !artifactPublishes(input)) return undefined

  // The mark in text the call sends. `files` is how many of the call's files the page itself is.
  let carried: { page: Stored; main: boolean; files: 0 | 1 } | undefined
  for (const { at, text } of stringsIn(input)) {
    const id = markedFor(text)
    if (id === undefined) continue
    if (tool === PUBLISH_VERSION && at === 'content') {
      const sent = await textJudged($, text)
      if ('refusal' in sent) return sent
      carried = { page: sent.page, main: true, files: 0 }
      continue
    }
    const offer = id !== null && OFFER_ID.test(id) ? id : null
    return {
      refusal: {
        offer,
        why: 'not-whole',
        deny: `This call sends the mark of ${offer === null ? "a page of the guard's" : `the guard's page for offer ${offer}`} in text that is no whole page. A page of an offer is published whole, as the guard wrote it, and never put together or changed by an edit. ${UNCHANGED}`,
      },
    }
  }

  // The files the call names, each judged where it really is.
  const sources = sourcesOf(tool, input)
  if (sources.length > 0) {
    const form = formFor(tool)
    const sentRoot = typeof input.root === 'string' ? input.root : ''
    const home = [sentRoot, ...sources.map(s => s.path)].some(fromHome) ? ((await $.env.get('HOME')) ?? '') : ''
    const placed = (path: string): string => {
      if (!fromHome(path)) return path
      if (!home.startsWith('/')) throw new Error('HOME is not set, so a path from the home folder could not be placed')
      return `${home}${path.slice(1)}`
    }
    const paths = sources.map(s => placed(s.path))
    const rootSent = placed(sentRoot)
    const cwd = paths.some(p => !p.startsWith('/')) || (rootSent !== '' && !rootSent.startsWith('/')) ? await $.session.cwd() : ''
    const root = rootSent === '' ? cwd : rootSent.startsWith('/') ? rootSent : `${cwd}/${rootSent}`
    const [folder = '', ...real] = await realPaths($, [await pagesFolder($), ...sources.map((s, i) => ((paths[i] as string).startsWith('/') ? (paths[i] as string) : `${s.rooted ? root : cwd}/${paths[i] as string}`))])
    let searched = 0
    for (const [i, source] of sources.entries()) {
      const at = real[i] as string
      let found: { refusal: Refusal } | { page: Stored } | undefined
      if (at.startsWith(`${folder}/`)) found = await keptJudged($, at, at.slice(folder.length + 1), form)
      else if (source.page) {
        if (++searched > MAX_SEARCHED) throw new Error(`the call publishes more than ${MAX_SEARCHED} pages, and the guard searches no more than that for its mark in one call`)
        found = await copyJudged($, at, form, folder)
      }
      if (found === undefined) continue
      if ('refusal' in found) return found
      carried ??= { page: found.page, main: source.main, files: 1 }
    }
  }
  if (carried === undefined) return undefined
  const also = alsoRefused(tool, input, carried.page, sources.length - carried.files, carried.main)
  return also === undefined ? { page: carried.page } : { refusal: also }
}

// ---- What a publish of the page came to ----

type Result = ToolCallResult
const told = <R extends { readonly context?: readonly string[] }>(r: R, text: string): R => ({ ...r, context: [...(r.context ?? []), text] })

// A publish of the guard's page, followed to what the tool answered. Never throws: each record it
// could not keep is said as the guard's own failure.
async function settled($: EngineInterface, tool: string, stored: Stored, r: Result): Promise<Result> {
  const id = stored.id
  if (r.deny !== undefined || r.isError) {
    const why = r.deny !== undefined ? 'refused' : 'failed'
    const said = `The page that explains offer ${id} was not published: ${why === 'refused' ? 'the publish was refused before it ran' : 'the publishing tool answered with an error'}.`
    // What Dan was already shown, and an offer he already answered, are not unsaid by a later publish that failed.
    const stood = await step($, `read where offer ${id} and its page stand`, 'the picker he is asked in next may not say the page was not shown', async () => ({ now: await storedOffer($, id), page: await pageState($, id) }))
    if ('said' in stood) return r.deny !== undefined ? { ...r, ...unkept(stood, '', `${r.deny} ${GUARD_SAID} adds: ${said}`) } : told(r, `${said} ${stood.said}`)
    if (stood.value.now?.state !== 'pending' || stood.value.page?.state === 'shown') return r.deny !== undefined ? r : told(r, said)
    const call = await pageUnshown($, stood.value.now, why, tool)
    const next = `${said} Publish it again where that can work, as the guard handed it over; otherwise tell Dan in one line and ask him with the picker that says the page was not shown: AskUserQuestion with ${call}`
    return r.deny !== undefined ? { ...r, deny: `${r.deny} ${GUARD_SAID} adds: ${next}` } : told(r, next)
  }
  // The page is kept under each address the answer gave it, so a later call is refused by whichever it names.
  const { addresses, more, version } = whereOf(r)
  const address = addresses[0] ?? null
  const said: string[] = [`What this call published is the page the guard wrote for offer ${id}.`]
  if (address === null)
    said.push(await fault($, `read where the page that explains offer ${id} was published`, 'a later change to it is not refused', new Error('what the tool answered names no slug and no artifact link the guard can read')), 'Tell Dan so in one line.')
  else {
    const kept = await step($, `record the page published for offer ${id}`, 'a later change to it is not refused', async () => {
      for (const each of addresses) await keepPublished($, { address: each, offer: id, version, tool })
    })
    said.push('said' in kept ? `${kept.said} Tell Dan so in one line.` : 'The guard refuses any later change to that artifact.')
    if (more)
      said.push(
        await fault($, `record every address of the page published for offer ${id}`, `a later change that names it by an address past its first ${MAX_ADDRESSES} is not refused`, new Error(`what the tool answered gives it more than ${MAX_ADDRESSES}`)),
        'Tell Dan so in one line.',
      )
  }
  const shown = await step($, `record that the page that explains offer ${id} was shown`, 'the picker he is asked in next says the page was not shown', () => keepPageState($, id, { state: 'shown', tool, address, version }))
  if ('said' in shown) said.push(shown.said)
  await logged($, DECISIONS, PAGE_SHOWN, { offer: id, shown: SHOWN_PAGE, tool, address, addresses, version }, `write the decisions line for the published page of offer ${id}`, `the page is published and its line is missing from ${DECISIONS}`)
  said.push('Open nothing and run no command on its link: where the publish did not show him the page by itself, its link in your reply is how he opens it.')
  const now = await step($, `read offer ${id}`, 'the session is not handed the call to ask him with', () => storedOffer($, id))
  if (!('said' in now) && now.value?.state === 'pending') said.push(`Offer ${id} still waits on his choice. Ask him again now: AskUserQuestion with ${await askCallFor($, now.value)}`)
  return told(r, said.join(' '))
}

// The folder the guard keeps its pages in, as any path into it reads wherever the home folder is.
const KEPT_PAGES = `/${DIR_SHOWN.slice(2)}/${PAGES}/`
const inKeptPages = (path: string): boolean => `${plain(`/${path}`)}/`.includes(KEPT_PAGES)

/**
 * Whether a cut hook's call is one its catch refuses, read with no engine: one whose text carries
 * the mark, or that names a file or a root in the folder the guard keeps its pages in, by its
 * path as written. A cut hook cannot read the store, so it cannot tell an artifact that is a
 * recorded page from any other, and every other call goes on: one that names an address, one that
 * publishes a page from anywhere else, and one too large to read. Where the records folder was
 * moved by its variable, or is reached through a link, a file in it is not known for one here.
 */
export const mayJudge = (tool: string, e: unknown): boolean => {
  try {
    const input = toolArgs(e as Record<string, unknown>)
    if (!changes(tool, input) || deletes(tool, input)) return false
    if (stringsIn(input).some(s => markedFor(s.text) !== undefined)) return true
    if (tool === ARTIFACT && !artifactPublishes(input)) return false
    return (typeof input.root === 'string' && inKeptPages(input.root)) || sourcesOf(tool, input).some(s => inKeptPages(s.path))
  } catch {
    return false
  }
}

/** The page check feature: one hook on each call of each publishing tool, ahead of the tool. */
export const published = (on: On, _tool: OffersTool) => {
  for (const tool of PUBLISHING_TOOLS) {
    // A cut of any hook of this mod on a publishing tool reaches this catch for every call of that
    // tool. It refuses only a call mayJudge takes for one that may carry a page of the guard's, and
    // answers nothing for every other, so that call goes on. The shape log's catch on the same call
    // (artifact-shapes.ts) is the one that says the cut, the page check not finishing included.
    on('tool.call', { tool: tool as Hooked }, async ($, e, next) => {
      const checked = await step($, 'check a publish against the offer on record', 'the call went ahead unchecked', () => judged($, tool, toolArgs(e as unknown as Record<string, unknown>)))
      if ('said' in checked) {
        // The mod's own failure never holds the call: it goes ahead as it was sent, and the failure
        // is said to the session whatever the call then came to.
        const r = await next(e)
        if (r.deny !== undefined) return { ...r, ...unkept(checked, '', r.deny) }
        return told(r, r.isError ? checked.said : `${checked.said} A page published or changed by this call was not checked against the offer on record. Tell Dan so in one line.`)
      }
      const found: Judged = checked.value
      if (found === undefined) return next(e)
      if ('refusal' in found) {
        await event($, REFUSED_KIND, { offer: found.refusal.offer, why: found.refusal.why, tool })
        return { deny: found.refusal.deny }
      }
      return settled($, tool, found.page, await next(e))
    }).catch(($, e, next) => cutCall(GUARD, e, next, { mine: () => mayJudge(tool, e) }))
  }
}
