import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { readOffer } from '../hooks/offer.ts'
import { documentOf, pageOf } from '../hooks/page.ts'
import { NOT_SHOWN_LINES } from '../hooks/page-state.ts'
import { mayJudge, published } from '../hooks/published.ts'
import { ARTIFACT, COPY_FILE, EDIT_VERSION, PUBLISHING_TOOLS, PUBLISH_FILES, PUBLISH_VERSION, isPublishingTool } from '../hooks/publishing.ts'
import { TooOld } from '../hooks/records.ts'
import { unkept } from '../hooks/step.ts'
import offerSample from './bigger-is-better-offer.fixture.ts'
import { settledOffer } from './fixtures.ts'
import { FORMAT_1_PICKED } from './stored-format-1.ts'
import { DIR, ENGINE_KEEPS, HOME, KIT, ask, handed, offer, said, start, world, type R, type T$, type W } from './world.ts'

// The page check, on every publishing tool: the page sent as text, as a file of the pages folder or
// as a copy elsewhere is the page the guard wrote from the offer on record, sent by itself, or
// nothing; a published page is changed by no call but a delete; and what a publish came to is
// recorded as a page shown or not shown.

const SAMPLE = settledOffer(offerSample)
const PAGES = `${DIR}/pages`
const PAGE = `${PAGES}/o1.html`
const PUBLISHED = { result: { url: 'https://claude.ai/artifact/x' }, text: `Published ${PAGE} at a link (Version 1)` }
const REFUSED = 'publish-refused'

// The world with an Artifact tool beneath the mod, which keeps each call that reached it.
const artifactWorld = ($: unknown, on: Parameters<typeof world>[1]) => {
  const beneath: Record<string, unknown>[] = []
  const w = world($, on, {}, { call: e => (e.tool === 'Artifact' ? (beneath.push(JSON.parse(JSON.stringify(e))), PUBLISHED) : undefined) })
  return { w, beneath }
}
const artifact = async ($: T$, input: object) => (await $.tool.call({ tool: 'Artifact', tool_use_id: 'a1', ...input } as never)) as R
const refusals = (w: W) => w.events().filter(l => l.kind === REFUSED)

// An offer of two versions whose page Dan asked for: the page is written and the offer still waits.
const explained = async ($: T$, w: W) => {
  await start($, w)
  const call = handed(await offer($, SAMPLE))
  w.ctl.answer = 'Explain in a page'
  await ask($, call)
  const page = w.pages[PAGE]
  if (page === undefined) throw new Error('no page was written')
  return page
}

test('the page as the guard wrote it is published: the call reaches the Artifact tool unchanged and nothing is refused', KIT, async ($, on) => {
  const { w, beneath } = artifactWorld($, on)
  await explained($, w)
  const r = await artifact($, { file_path: PAGE, icon: 'scale' })
  expect(r.deny).toBeUndefined()
  expect(beneath).toHaveLength(1)
  expect(beneath[0]).toMatchObject({ file_path: PAGE, icon: 'scale' })
  expect(refusals(w)).toEqual([])
})

test('a page changed after the guard wrote it is not published: the call is refused before the Artifact tool, the page is written again from the offer on record, and that page then publishes', KIT, async ($, on) => {
  const { w, beneath } = artifactWorld($, on)
  const wrote = await explained($, w)
  w.pages[PAGE] = wrote.replace('0.6 s', '0.1 s')
  expect(w.pages[PAGE]).not.toBe(wrote)
  const r = await artifact($, { action: 'publish', file_path: PAGE })
  expect(beneath).toEqual([])
  expect(r.deny).toContain(`${PAGE} is not the page the guard wrote for offer o1`)
  expect(r.deny).toContain('Nothing was published')
  expect(r.deny).toContain('written the page again')
  expect(w.pages[PAGE]).toBe(pageOf(readOffer(SAMPLE) as never, (w.store['offer:o1'] as { at: string }).at, 'o1'))
  expect(refusals(w)).toMatchObject([{ kind: REFUSED, offer: 'o1', why: 'changed' }])
  const again = await artifact($, { action: 'publish', file_path: PAGE })
  expect(again.deny).toBeUndefined()
  expect(beneath).toHaveLength(1)
})

test('a publish naming a page that is not there is refused as a file that is not there, never as a changed one: the page is written from the offer on record, and that page then publishes', KIT, async ($, on) => {
  const { w, beneath } = artifactWorld($, on)
  await start($, w)
  await offer($, SAMPLE)
  expect(w.pages[PAGE]).toBeUndefined()
  const r = await artifact($, { action: 'publish', file_path: PAGE })
  expect(beneath).toEqual([])
  expect(r.deny).toContain(`${PAGE} is not there`)
  expect(r.deny).not.toContain('changed')
  expect(r.deny).not.toContain('again')
  expect(r.deny).toContain('Nothing was published')
  expect(r.deny).toContain('has written the page from the offer on record')
  expect(w.pages[PAGE]).toBe(pageOf(readOffer(SAMPLE) as never, (w.store['offer:o1'] as { at: string }).at, 'o1'))
  expect(refusals(w)).toMatchObject([{ kind: REFUSED, offer: 'o1', why: 'missing' }])
  const again = await artifact($, { action: 'publish', file_path: PAGE })
  expect(again.deny).toBeUndefined()
  expect(beneath).toHaveLength(1)
})

test('a page that is there and empty is refused as a changed one, not as one that is not there', KIT, async ($, on) => {
  const { w, beneath } = artifactWorld($, on)
  await explained($, w)
  w.pages[PAGE] = ''
  const r = await artifact($, { file_path: PAGE })
  expect(beneath).toEqual([])
  expect(r.deny).toContain('it was changed after the guard wrote it')
  expect(r.deny).not.toContain('is not there')
  expect(refusals(w)).toMatchObject([{ kind: REFUSED, offer: 'o1', why: 'changed' }])
})

// The most bytes a file in the place of the page `wrote` is read for, written as the refusal writes it.
const most = (wrote: string) => wrote.length * 3
const bytes = (n: number) => `${n.toLocaleString('en-US')} bytes`

test('a file in the place of a page that holds more than one read hands back whole is refused as too large to be the page the guard wrote, never published unchecked: the page is written again from the offer on record, and that page then publishes', KIT, async ($, on) => {
  const { w, beneath } = artifactWorld($, on)
  const wrote = await explained($, w)
  w.pages[PAGE] = 'x'.repeat(ENGINE_KEEPS + 1)
  const r = await artifact($, { action: 'publish', file_path: PAGE })
  expect(beneath).toEqual([])
  expect(r.deny).toContain(`${PAGE} is not the page the guard wrote for offer o1`)
  expect(r.deny).toContain(`it holds more than ${bytes(most(wrote))}`)
  expect(r.deny).not.toContain('it was changed')
  expect(r.deny).not.toContain('is not there')
  expect(r.deny).toContain('Nothing was published')
  expect(r.deny).toContain('written the page again')
  // Compared to a yes or no, so a failure never prints the file.
  expect(w.pages[PAGE] === wrote).toBe(true)
  expect(refusals(w)).toMatchObject([{ kind: REFUSED, offer: 'o1', why: 'too-large' }])
  const again = await artifact($, { action: 'publish', file_path: PAGE })
  expect(again.deny).toBeUndefined()
  expect(beneath).toHaveLength(1)
})

test('a file is held to three bytes for each character of the page the guard draws: one byte over is refused as too large with that size named, and one of exactly that size is read and refused as a changed one', KIT, async ($, on) => {
  const { w, beneath } = artifactWorld($, on)
  const wrote = await explained($, w)
  w.pages[PAGE] = 'x'.repeat(most(wrote) + 1)
  const over = await artifact($, { file_path: PAGE })
  expect(over.deny).toContain(`it holds more than ${bytes(most(wrote))}`)
  expect(over.deny).not.toContain('it was changed')
  expect(w.pages[PAGE] === wrote).toBe(true)
  w.pages[PAGE] = 'x'.repeat(most(wrote))
  const within = await artifact($, { file_path: PAGE })
  expect(within.deny).toContain('it was changed after the guard wrote it')
  expect(within.deny).not.toContain('it holds more than')
  expect(beneath).toEqual([])
  expect(refusals(w).map(l => l.why)).toEqual(['too-large', 'changed'])
})

test('when the page cannot be written again over a file too large to be it, the publish is still refused and the refusal claims no page', KIT, async ($, on) => {
  const { w, beneath } = artifactWorld($, on)
  const wrote = await explained($, w)
  w.pages[PAGE] = 'x'.repeat(most(wrote) + 1)
  w.ctl.pageFails = true
  const r = await artifact($, { file_path: PAGE })
  expect(beneath).toEqual([])
  expect(r.deny).toContain(`it holds more than ${bytes(most(wrote))}`)
  expect(r.deny).not.toContain('has written the page')
  expect(r.deny).toContain('could not write the page again')
  expect(w.pages[PAGE]?.length).toBe(most(wrote) + 1)
  expect(refusals(w)).toMatchObject([{ kind: REFUSED, offer: 'o1', why: 'too-large' }])
})

test('when a page that is not there cannot be written, the publish is still refused and the refusal claims no page', KIT, async ($, on) => {
  const { w, beneath } = artifactWorld($, on)
  await start($, w)
  await offer($, SAMPLE)
  w.ctl.pageFails = true
  const r = await artifact($, { file_path: PAGE })
  expect(beneath).toEqual([])
  expect(r.deny).toContain(`${PAGE} is not there`)
  expect(r.deny).not.toContain('has written the page')
  expect(r.deny).toContain('could not write the page')
  expect(w.pages[PAGE]).toBeUndefined()
  expect(refusals(w)).toMatchObject([{ kind: REFUSED, offer: 'o1', why: 'missing' }])
})

test('a file in the pages folder that is no offer on record is refused, and nothing is written in its place', KIT, async ($, on) => {
  const { w, beneath } = artifactWorld($, on)
  await explained($, w)
  const other = `${PAGES}/o9.html`
  w.pages[other] = '<title>Anything</title>'
  const r = await artifact($, { file_path: other })
  expect(beneath).toEqual([])
  expect(r.deny).toContain(`${other} is in the folder the guard keeps its own pages in`)
  expect(r.deny).toContain('no offer on record')
  expect(w.pages[other]).toBe('<title>Anything</title>')
  expect(refusals(w)).toMatchObject([{ kind: REFUSED, offer: 'o9', why: 'no-offer' }])
  const named = await artifact($, { file_path: `${PAGES}/notes.txt` })
  expect(named.deny).toContain('is named for no offer')
  expect(refusals(w)[1]).toMatchObject({ kind: REFUSED, offer: null, why: 'no-offer' })
  expect(beneath).toEqual([])
})

test('a file under the pages folder for an offer that holds no plan to explain is refused', KIT, async ($, on) => {
  const { w, beneath } = artifactWorld($, on)
  await start($, w)
  w.store[`offer:${FORMAT_1_PICKED.id}`] = JSON.parse(JSON.stringify(FORMAT_1_PICKED))
  const file = `${PAGES}/${FORMAT_1_PICKED.id}.html`
  w.pages[file] = '<title>Made up</title>'
  const r = await artifact($, { file_path: file })
  expect(beneath).toEqual([])
  expect(r.deny).toContain('holds no plan to explain')
  expect(refusals(w)).toMatchObject([{ kind: REFUSED, offer: FORMAT_1_PICKED.id, why: 'no-page' }])
})

test('a changed page is refused however the call names it: by a path with dots in it, by a path from the session folder, as one of several files, or as a file beside the page', KIT, async ($, on) => {
  const { w, beneath } = artifactWorld($, on)
  const wrote = await explained($, w)
  const change = () => {
    w.pages[PAGE] = `${wrote}<p>added</p>`
  }
  // The world's session folder is /w/app.
  const routes: object[] = [
    { file_path: `${PAGES}/../pages/./o1.html` },
    { file_path: `../..${PAGE}` },
    { asset: true, url: 'https://claude.ai/artifact/x', file_paths: ['/w/app/logo.png', PAGE] },
    { file_path: '/w/app/index.html', files: { 'offer.html': PAGE } },
    { file_path: '/w/app/index.html', files: { 'offer.html': { from: PAGE, contentType: 'text/html' } } },
    { file_path: '/w/app/index.html', files: [{ path: PAGE }] },
  ]
  const refused: boolean[] = []
  for (const route of routes) {
    change()
    const r = await artifact($, route)
    refused.push((r.deny ?? '').includes('is not the page the guard wrote for offer o1'))
  }
  expect(refused).toEqual(routes.map(() => true))
  expect(beneath).toEqual([])
  expect(refusals(w)).toHaveLength(routes.length)
})

test('a publish of a file outside the pages folder that carries no mark of an offer goes ahead, searched for the mark and no further, and a call that publishes nothing is read for nothing', KIT, async ($, on) => {
  const { w, beneath } = artifactWorld($, on)
  const wrote = await explained($, w)
  w.pages[PAGE] = `${wrote}<p>added</p>`
  w.pages['/w/app/plan.html'] = '<title>Plan</title>\n<p>Two versions of making the report page faster</p>\n'
  const reads = w.ran.length
  const denied: (string | undefined)[] = []
  // A page of the session's own, a file that is not there, and one beside the pages folder.
  for (const input of [{ file_path: '/w/app/plan.html' }, { file_path: `${DIR}/pages-old/o1.html` }, { file_path: `${DIR}/pages.html` }]) denied.push((await artifact($, input)).deny)
  expect(w.marksSought).toEqual(['/w/app/plan.html', `${DIR}/pages-old/o1.html`, `${DIR}/pages.html`])
  // Each call is one read of where its file really is and one search of that file.
  expect(w.ran.length).toBe(reads + 6)
  for (const input of [{ action: 'read', url: 'https://claude.ai/artifact/x', path: PAGE }, { action: 'list' }, { action: 'open', url: 'https://claude.ai/artifact/x' }]) denied.push((await artifact($, input)).deny)
  expect(denied).toEqual([undefined, undefined, undefined, undefined, undefined, undefined])
  expect(beneath).toHaveLength(6)
  expect(refusals(w)).toEqual([])
  // Nothing was read or written for a call that publishes nothing, and the changed page is as it was left.
  expect(w.ran.length).toBe(reads + 6)
  expect(w.pages[PAGE]).toBe(`${wrote}<p>added</p>`)
  expect(w.decisions().map(l => l.kind)).toEqual(['offered', 'explained'])
})

test('when the page cannot be read, the guard says so as its own failure, the publish goes ahead unchecked, and the session is told it was not checked', KIT, async ($, on) => {
  const { w, beneath } = artifactWorld($, on)
  await explained($, w)
  w.ctl.recordsUnread = true
  const r = await artifact($, { file_path: PAGE })
  expect(r.deny).toBeUndefined()
  expect(beneath).toHaveLength(1)
  expect(w.logs.join(' ')).toContain('The bigger is better guard could not check a publish against the offer on record')
  expect(said(r)).toContain('was not checked against the offer on record')
  expect(refusals(w)).toEqual([])
})

test('when a changed page cannot be written again, the publish is still refused and the refusal claims no new page', KIT, async ($, on) => {
  const { w, beneath } = artifactWorld($, on)
  const wrote = await explained($, w)
  w.pages[PAGE] = `${wrote}<p>added</p>`
  w.ctl.pageFails = true
  const r = await artifact($, { file_path: PAGE })
  expect(beneath).toEqual([])
  expect(r.deny).toContain('is not the page the guard wrote for offer o1')
  expect(r.deny).not.toContain('written the page again')
  expect(r.deny).toContain('could not write the page again')
  expect(w.pages[PAGE]).toBe(`${wrote}<p>added</p>`)
  expect(refusals(w)).toMatchObject([{ kind: REFUSED, offer: 'o1', why: 'changed' }])
})

// ---- Every way to publish or change a page (#4195) ----

// A session with no Artifact tool: the claude-artifacts tools stand in its place.
const SERVED = ['Bash', 'Read', 'AskUserQuestion', ...PUBLISHING_TOOLS.filter(t => t !== ARTIFACT), 'mcp__claude-artifacts__read_artifact']
const SLUG = '0b1f9c3e-7a52-4d0e-9a1b-3c5d7e9f1a2b'
// The id in a page's link is not its slug, as a publish on this Mac answered (keys read 2026-12-12): both name the page.
const LINKED = 'Qm7xK2pLw9RtZ4vB8nHs3d'
const LINK = `https://claude.ai/artifact/${LINKED}`
const SERVED_TEXT = JSON.stringify({ contract: '1.0.0', read: 'owner', seq: 1, slug: SLUG, title: 'Two versions', updated_at: '2026-12-12T20:00:00Z', url: LINK, version: 'ver_01', warnings: [] })
// What a tool of the server answers: its record, and the text of it the model reads.
const SERVED_RESULT = { result: [{ type: 'text', text: SERVED_TEXT }], text: SERVED_TEXT }
const TITLE = 'Two versions of making the report page faster'

// The world with every publishing tool beneath the mod: each call that reached one is kept, and
// answered as `answers.next` says, or as a publish that worked.
const servedWorld = ($: unknown, on: Parameters<typeof world>[1]) => {
  const beneath: Record<string, unknown>[] = []
  const answers: { next?: unknown } = {}
  const w = world($, on, {}, { call: e => (isPublishingTool(e.tool) ? (beneath.push(JSON.parse(JSON.stringify(e))), answers.next ?? (e.tool === ARTIFACT ? { result: { url: LINK, version: 'ver_01' } } : SERVED_RESULT)) : undefined) })
  return { w, beneath, answers }
}
const call = async ($: T$, tool: string, input: object) => (await $.tool.call({ tool, tool_use_id: 'p1', ...input } as never)) as R
const at = (w: W) => (w.store['offer:o1'] as { at: string }).at
const whole = (w: W) => documentOf(readOffer(SAMPLE) as never, at(w), 'o1')

// An offer whose page Dan asked for in a session that has only the claude-artifacts tools.
const explainedServed = async ($: T$, w: W) => {
  w.ctl.tools = SERVED
  await start($, w)
  const asked = handed(await offer($, SAMPLE))
  w.ctl.answer = 'Explain in a page'
  await ask($, asked)
  return { asked, page: whole(w) }
}

test('the page sent as text, as the guard drew it and under its own name, is published: the call reaches the tool unchanged, and the page it made is recorded with its address and version', KIT, async ($, on) => {
  const { w, beneath } = servedWorld($, on)
  const { page } = await explainedServed($, w)
  const r = await call($, PUBLISH_VERSION, { title: TITLE, icon: 'scale', content: page })
  expect(r.deny).toBeUndefined()
  expect(beneath).toHaveLength(1)
  expect(beneath[0]).toMatchObject({ tool: PUBLISH_VERSION, title: TITLE, icon: 'scale' })
  expect(beneath[0]?.content === page).toBe(true)
  expect(refusals(w)).toEqual([])
  expect(w.store[`published:${SLUG}`]).toMatchObject({ v: 1, address: SLUG, offer: 'o1', version: 'ver_01', tool: PUBLISH_VERSION, session: 's1' })
  expect(w.store[`published:${LINKED}`]).toMatchObject({ v: 1, address: LINKED, offer: 'o1', version: 'ver_01', tool: PUBLISH_VERSION })
  expect(w.store['page:o1']).toMatchObject({ v: 1, offer: 'o1', state: 'shown', tool: PUBLISH_VERSION, address: SLUG, version: 'ver_01' })
  expect(w.decisions().map(l => l.kind)).toEqual(['offered', 'explained', 'page-shown'])
  expect(w.decisions()[2]).toMatchObject({ kind: 'page-shown', offer: 'o1', shown: 'page', tool: PUBLISH_VERSION, address: SLUG, addresses: [SLUG, LINKED], version: 'ver_01' })
  expect(said(r)).toContain('is the page the guard wrote for offer o1')
  expect(said(r)).not.toMatch(/open -a|open action/)
})

test('R15: text that carries an offer\'s mark and is not the page the guard drew is not published: refused before the tool, said where it first differs, and the page is written for the session to send', KIT, async ($, on) => {
  const { w, beneath } = servedWorld($, on)
  const { page } = await explainedServed($, w)
  const changed = page.replace('0.6 s', '0.1 s')
  expect(changed).not.toBe(page)
  w.pages[PAGE] = 'left by something else'
  const r = await call($, PUBLISH_VERSION, { title: TITLE, content: changed })
  expect(beneath).toEqual([])
  expect(r.deny).toContain('is not the page the guard wrote for offer o1')
  expect(r.deny).toContain(`it first differs at character ${page.indexOf('0.6 s') + 3}`)
  expect(r.deny).toContain('Nothing was published')
  expect(r.deny).toContain(PAGE)
  expect(w.pages[PAGE] === page).toBe(true)
  expect(refusals(w)).toMatchObject([{ kind: REFUSED, offer: 'o1', why: 'changed', tool: PUBLISH_VERSION }])
  expect(w.store[`published:${SLUG}`]).toBeUndefined()
  expect(w.decisions().map(l => l.kind)).toEqual(['offered', 'explained'])
  // Text cut short, and text with more after the page, are each said as what they are.
  const cut = page.indexOf('</main>')
  expect((await call($, PUBLISH_VERSION, { title: TITLE, content: page.slice(0, cut) })).deny).toContain(`it stops at character ${cut}`)
  expect((await call($, PUBLISH_VERSION, { title: TITLE, content: `${page}<p>more</p>` })).deny).toContain(`it runs on past the page's end, at character ${page.length}`)
  // The page as the Artifact tool takes it is no whole document, and is refused here too.
  expect((await call($, PUBLISH_VERSION, { title: TITLE, content: pageOf(readOffer(SAMPLE) as never, at(w), 'o1') })).deny).toContain('is not the page the guard wrote for offer o1')
  expect(beneath).toEqual([])
  const again = await call($, PUBLISH_VERSION, { title: TITLE, content: page })
  expect(again.deny).toBeUndefined()
  expect(beneath).toHaveLength(1)
})

test('the page sent as text under another name, or over an artifact that is there, is refused, each in words of its own', KIT, async ($, on) => {
  const { w, beneath } = servedWorld($, on)
  const { page } = await explainedServed($, w)
  const named = await call($, PUBLISH_VERSION, { title: 'Report page options', content: page })
  expect(named.deny).toContain(`"${TITLE}"`)
  expect(named.deny).toContain('"Report page options"')
  const unnamed = await call($, PUBLISH_VERSION, { content: page })
  expect(unnamed.deny).toContain('names it nothing')
  const over = await call($, PUBLISH_VERSION, { title: TITLE, content: page, slug: 'a1b2c3d4-0000-4000-8000-000000000000', base_version: 'v9' })
  expect(over.deny).toContain('as a new artifact')
  expect(over.deny).toContain('with no slug')
  expect(beneath).toEqual([])
  expect(refusals(w).map(l => l.why)).toEqual(['other-title', 'other-title', 'onto-another'])
})

test('text that carries the mark for no offer on record, or for none it can be read by, is refused, and text with no mark is no page of the guard\'s and goes ahead unread', KIT, async ($, on) => {
  const { w, beneath } = servedWorld($, on)
  const { page } = await explainedServed($, w)
  const other = await call($, PUBLISH_VERSION, { title: TITLE, content: page.replace('content="o1"', 'content="o404"') })
  expect(other.deny).toContain('there is no offer on record under o404')
  const none = await call($, PUBLISH_VERSION, { title: TITLE, content: page.replace('content="o1"', 'content=""') })
  expect(none.deny).toContain('names no offer')
  expect(beneath).toEqual([])
  expect(refusals(w)).toMatchObject([{ offer: 'o404', why: 'no-offer' }, { offer: null, why: 'no-offer' }])
  const ran = w.ran.length
  const own = await call($, PUBLISH_VERSION, { title: 'Weekly numbers', content: '<!DOCTYPE html>\n<title>Weekly numbers</title>\n<p>Two versions of making the report page faster</p>' })
  expect(own.deny).toBeUndefined()
  expect(own.context ?? []).toEqual([])
  expect(beneath).toHaveLength(1)
  expect(w.ran.length).toBe(ran)
  expect(w.store[`published:${SLUG}`]).toBeUndefined()
})

// Every way a call can change the artifact at SLUG, one a publishing tool at least.
const CHANGES: [string, object][] = [
  [EDIT_VERSION, { slug: SLUG, base_version: 'ver_01', edits: [{ old_text: '0.6 s', new_text: '0.1 s' }] }],
  [COPY_FILE, { slug: SLUG, base_version: 'ver_01', from_slug: 'a1b2c3d4-0000-4000-8000-000000000000', from_path: 'fonts/body.woff2', as: 'fonts/body.woff2' }],
  [COPY_FILE, { slug: 'a1b2c3d4-0000-4000-8000-000000000000', base_version: 'v3', from_slug: SLUG, from_path: 'index.html', as: 'copy.html' }],
  [PUBLISH_VERSION, { slug: SLUG, base_version: 'ver_01', content: '<!DOCTYPE html>\n<title>x</title>' }],
  [PUBLISH_FILES, { slug: SLUG, base_version: 'ver_01', files: [{ as: 'index.html', path: '/w/app/other.html' }] }],
  [PUBLISH_FILES, { slug: SLUG, base_version: 'ver_01', files: [], remove: ['index.html'] }],
  ['mcp__claude-artifacts__create_from_type', { slug: SLUG, title: 'A copy' }],
  ['mcp__claude-artifacts__declare_capabilities', { slug: SLUG, base_version: 'ver_01', capabilities: { db: {} } }],
  ['mcp__claude-artifacts__copy_asset', { slug: 'a1b2c3d4-0000-4000-8000-000000000000', from: SLUG, ids: ['x'] }],
  ['mcp__claude-artifacts__copy_asset', { slug: SLUG, from: 'a1b2c3d4-0000-4000-8000-000000000000', ids: ['x'] }],
  ['mcp__claude-artifacts__upload_asset', { slug: SLUG, files: [{ name: 'logo.png', path: '/w/app/logo.png' }] }],
  ['mcp__claude-artifacts__delete_asset', { slug: SLUG, id: 'x' }],
  [ARTIFACT, { file_path: '/w/app/other.html', url: LINK }],
  [ARTIFACT, { action: 'publish', file_path: '/w/app/other.html', url: `https://claude.ai/code/artifact/${SLUG}` }],
  [ARTIFACT, { asset: true, url: 'https://claude.ai/artifact/zz9', from_url: LINK, asset_ids: ['x'] }],
  [ARTIFACT, { file_path: '/w/app/other.html', files: { 'a.css': { artifact: LINK, path: 'a.css' } } }],
  // By the id in its link, where a tool of the server takes one as a slug.
  [EDIT_VERSION, { slug: LINKED, base_version: 'ver_01', edits: [{ old_text: '0.6 s', new_text: '0.1 s' }] }],
]
// Each way a session can delete the artifact at SLUG. Dan confirms a delete himself, so the guard passes it.
const DELETES: [string, object][] = [
  ['mcp__claude-artifacts__delete_artifact', { slug: SLUG, artifact_title: TITLE }],
  [ARTIFACT, { action: 'delete', url: `${LINK}?v=2` }],
]

test('R15: once the guard has let a page through, no call edits it, copies from or into it, publishes over it or adds to it, whichever tool is used and whichever of its addresses the call names, and a call that only reads or opens it goes ahead', KIT, async ($, on) => {
  const { w, beneath } = servedWorld($, on)
  const { page } = await explainedServed($, w)
  await call($, PUBLISH_VERSION, { title: TITLE, content: page })
  expect(beneath).toHaveLength(1)
  for (const [tool, input] of CHANGES) {
    const r = await call($, tool, input)
    expect([tool, JSON.stringify(input), new RegExp(`^(?:${SLUG}|${LINKED}) is the page the guard published for offer o1`).test(r.deny ?? '')]).toEqual([tool, JSON.stringify(input), true])
    expect(r.deny).toContain('Nothing was changed')
    expect(r.deny).not.toContain('deletes it')
  }
  expect(beneath).toHaveLength(1)
  expect(refusals(w).map(l => [l.why, l.tool, l.offer])).toEqual(CHANGES.map(([tool]) => ['published-page', tool, 'o1']))
  // With the deletes, every publishing tool is among them, so each is hooked by the page check.
  expect([...new Set([...CHANGES, ...DELETES].map(([tool]) => tool))].sort()).toEqual([...PUBLISHING_TOOLS].sort())
  for (const input of [{ action: 'read', url: LINK }, { action: 'open', url: LINK }, { action: 'pin', url: LINK }, { action: 'list' }]) expect((await call($, ARTIFACT, input)).deny).toBeUndefined()
  // The same calls on an artifact the guard published no page to go ahead.
  const elsewhere = 'a1b2c3d4-0000-4000-8000-000000000000'
  expect((await call($, EDIT_VERSION, { slug: elsewhere, base_version: 'v3', edits: [{ old_text: 'a', new_text: 'b' }] })).deny).toBeUndefined()
  expect((await call($, 'mcp__claude-artifacts__delete_artifact', { slug: elsewhere, artifact_title: 'Old notes' })).deny).toBeUndefined()
  expect(beneath).toHaveLength(7)
})

test('a delete of a page the guard let through goes ahead by either tool, with no read of the store and nothing refused: Dan confirms each delete himself', KIT, async ($, on) => {
  const { w, beneath } = servedWorld($, on)
  const { page } = await explainedServed($, w)
  await call($, PUBLISH_VERSION, { title: TITLE, content: page })
  const gets = JSON.stringify(w.storeAsks.gets)
  for (const [tool, input] of DELETES) expect([tool, (await call($, tool, input)).deny]).toEqual([tool, undefined])
  expect(beneath.slice(1).map(e => e.tool)).toEqual(DELETES.map(([tool]) => tool))
  expect(refusals(w)).toEqual([])
  expect(JSON.stringify(w.storeAsks.gets)).toBe(gets)
  // An asset of the page is part of the page: taking one away is a change to it.
  expect((await call($, 'mcp__claude-artifacts__delete_asset', { slug: SLUG, id: 'x' })).deny).toContain('Nothing was changed')
})

test('a call that names an address is looked up by that address alone: the store is never listed whole', KIT, async ($, on) => {
  const { w } = servedWorld($, on)
  const { page } = await explainedServed($, w)
  await call($, PUBLISH_VERSION, { title: TITLE, content: page })
  const listed = w.storeAsks.keys
  const elsewhere = 'a1b2c3d4-0000-4000-8000-000000000000'
  expect((await call($, EDIT_VERSION, { slug: SLUG, base_version: 'ver_01', edits: [{ old_text: 'a', new_text: 'b' }] })).deny).toContain('Nothing was changed')
  expect((await call($, EDIT_VERSION, { slug: elsewhere, base_version: 'v3', edits: [{ old_text: 'a', new_text: 'b' }] })).deny).toBeUndefined()
  expect(w.storeAsks.keys).toBe(listed)
  expect(w.storeAsks.gets[`published:${elsewhere}`]).toBe(1)
})

test('the mark of an offer\'s page in an edit, or in any text that is no whole page, is refused: a page of an offer is never put together by edits', KIT, async ($, on) => {
  const { w, beneath } = servedWorld($, on)
  await explainedServed($, w)
  const r = await call($, EDIT_VERSION, { slug: 'a1b2c3d4-0000-4000-8000-000000000000', base_version: 'v3', edits: [{ old_text: '<title>', new_text: '<meta name="bigger-is-better-offer" content="o1">\n<title>' }] })
  expect(r.deny).toContain('published whole')
  expect(r.deny).toContain('Nothing was changed')
  expect(beneath).toEqual([])
  expect(refusals(w)).toMatchObject([{ offer: 'o1', why: 'not-whole', tool: EDIT_VERSION }])
})

test('R15: a copy of the page kept outside the pages folder is held to the page too: published from a file as the guard drew it, it goes ahead and is recorded, and a changed copy is refused and left as it is', KIT, async ($, on) => {
  const { w, beneath } = servedWorld($, on)
  const { page } = await explainedServed($, w)
  const COPY = '/w/app/scratch/o1.html'
  w.pages[COPY] = page.replace('A figure up to a minute old', 'Nothing at all')
  expect(w.pages[COPY]).not.toBe(page)
  const changed = await call($, PUBLISH_FILES, { title: TITLE, files: [{ as: 'index.html', path: COPY }, { as: 'site.css', path: '/w/app/scratch/site.css' }] })
  expect(beneath).toEqual([])
  expect(changed.deny).toContain(`${COPY} carries the mark of the guard's page for offer o1 and is not that page`)
  expect(changed.deny).toContain('Nothing was published')
  expect(w.pages[COPY]).not.toBe(page)
  expect(refusals(w)).toMatchObject([{ offer: 'o1', why: 'changed-copy', tool: PUBLISH_FILES }])
  // The stylesheet beside it is no page and was not searched.
  expect(w.marksSought).toEqual([COPY])
  w.pages[COPY] = page
  expect((await call($, PUBLISH_FILES, { title: 'Options', files: [{ as: 'index.html', path: COPY }] })).deny).toContain(`"${TITLE}"`)
  expect((await call($, PUBLISH_FILES, { title: TITLE, slug: 'a1b2c3d4-0000-4000-8000-000000000000', base_version: 'v3', files: [{ as: 'index.html', path: COPY }] })).deny).toContain('as a new artifact')
  expect(beneath).toEqual([])
  const r = await call($, PUBLISH_FILES, { title: TITLE, icon: 'scale', files: [{ as: 'index.html', path: 'scratch/../scratch/o1.html' }] })
  expect(r.deny).toBeUndefined()
  expect(beneath).toHaveLength(1)
  expect(w.store[`published:${SLUG}`]).toMatchObject({ offer: 'o1', tool: PUBLISH_FILES })
  expect(w.decisions().at(-1)).toMatchObject({ kind: 'page-shown', offer: 'o1', shown: 'page', tool: PUBLISH_FILES, address: SLUG })
})

test('a file served as a page is searched for the mark whatever its own name, and a file in the pages folder is held to the form its tool takes: the whole document from a file, the page without document tags by Artifact', KIT, async ($, on) => {
  const { w, beneath } = servedWorld($, on)
  const { page } = await explainedServed($, w)
  w.pages['/w/app/scratch/page.txt'] = `${page}<p>added</p>`
  const txt = await call($, PUBLISH_FILES, { title: TITLE, files: [{ as: 'index.html', path: '/w/app/scratch/page.txt' }] })
  expect(txt.deny).toContain('is not that page')
  // The pages folder holds the whole document, which is what this session was handed.
  expect(w.pages[PAGE] === page).toBe(true)
  const byArtifact = await call($, ARTIFACT, { file_path: PAGE })
  expect(byArtifact.deny).toContain(`${PAGE} is not the page the guard wrote for offer o1`)
  expect(w.pages[PAGE]).toBe(pageOf(readOffer(SAMPLE) as never, at(w), 'o1'))
  const byFiles = await call($, PUBLISH_FILES, { title: TITLE, files: [{ as: 'index.html', path: PAGE }] })
  expect(byFiles.deny).toContain(`${PAGE} is not the page the guard wrote for offer o1`)
  expect(w.pages[PAGE] === page).toBe(true)
  expect(beneath).toEqual([])
  expect((await call($, PUBLISH_FILES, { title: TITLE, files: [{ as: 'index.html', path: PAGE }] })).deny).toBeUndefined()
  expect(beneath).toHaveLength(1)
})

test('a file the Artifact tool is handed under a root is found where the tool will read it, and a changed copy there is refused', KIT, async ($, on) => {
  const { w, beneath } = artifactWorld($, on)
  const wrote = await explained($, w)
  w.pages['/w/app/site/o1.html'] = `${wrote}<p>added</p>`
  const r = await artifact($, { file_path: '/w/app/site/index.html', root: 'site', files: [{ path: 'o1.html' }] })
  expect(r.deny).toContain('/w/app/site/o1.html carries the mark of the guard\'s page for offer o1 and is not that page')
  expect(beneath).toEqual([])
  w.pages['/w/app/site/o1.html'] = wrote
  expect((await artifact($, { file_path: '/w/app/site/o1.html', root: '/w/app/site' })).deny).toBeUndefined()
  expect(beneath).toHaveLength(1)
})

test('R13: a publish of the page that comes back as an error, or refused beneath the guard, is recorded as a page not shown with which of the two, and the session is handed the picker that says so', KIT, async ($, on) => {
  const { w, beneath, answers } = servedWorld($, on)
  const { page } = await explainedServed($, w)
  answers.next = { isError: true, result: 'fetch failed: the server could not be reached', text: 'fetch failed: the server could not be reached' }
  const failed = await call($, PUBLISH_VERSION, { title: TITLE, content: page })
  expect(failed.isError).toBe(true)
  expect(beneath).toHaveLength(1)
  expect(w.store['page:o1']).toMatchObject({ state: 'unshown', why: 'failed' })
  expect(w.decisions().at(-1)).toMatchObject({ kind: 'page-not-shown', offer: 'o1', shown: 'picker', why: 'failed', tool: PUBLISH_VERSION })
  expect(said(failed)).toContain('The page that explains offer o1 was not published')
  expect(said(failed)).toContain(JSON.stringify(NOT_SHOWN_LINES.failed).slice(1, -1))
  expect(w.store[`published:${SLUG}`]).toBeUndefined()
  answers.next = { deny: 'Dan said no to this publish.' }
  const refusedBeneath = await call($, PUBLISH_VERSION, { title: TITLE, content: page })
  expect(refusedBeneath.deny).toContain('Dan said no to this publish.')
  expect(w.store['page:o1']).toMatchObject({ state: 'unshown', why: 'refused' })
  expect(w.decisions().at(-1)).toMatchObject({ kind: 'page-not-shown', offer: 'o1', shown: 'picker', why: 'refused' })
  // A publish that then works shows the page, and the record says so.
  answers.next = undefined
  expect((await call($, PUBLISH_VERSION, { title: TITLE, content: page })).deny).toBeUndefined()
  expect(w.store['page:o1']).toMatchObject({ state: 'shown', address: SLUG })
})

test('R13: a page let through whose address cannot be read from what the tool answered is said as the guard\'s own failure: later changes to it cannot be refused, and nobody is told they can', KIT, async ($, on) => {
  const { w, answers } = servedWorld($, on)
  const { page } = await explainedServed($, w)
  answers.next = { result: 'Published.', text: 'Published.' }
  const r = await call($, PUBLISH_VERSION, { title: TITLE, content: page })
  expect(r.deny).toBeUndefined()
  expect(w.logs.join(' ')).toContain('The bigger is better guard could not read where the page that explains offer o1 was published')
  expect(said(r)).toContain('a later change to it is not refused')
  expect(w.store['page:o1']).toMatchObject({ state: 'shown', address: null, version: null })
  expect(Object.keys(w.store).filter(k => k.startsWith('published:'))).toEqual([])
  expect(w.decisions().at(-1)).toMatchObject({ kind: 'page-shown', offer: 'o1', shown: 'page', address: null })
})

test('the address and version of a published page are read from what each tool answers: a slug or a link, in text or under a key', KIT, async ($, on) => {
  const { w, answers } = servedWorld($, on)
  const { page } = await explainedServed($, w)
  const cases: [unknown, string[], string | null][] = [
    [{ result: { url: 'https://claude.ai/code/artifact/abc-123_x', version: 7 } }, ['abc-123_x'], '7'],
    [{ result: [{ type: 'text', text: '{"slug":"s-two","version_id":"v2","url":"https://claude.ai/artifact/s-two"}' }] }, ['s-two'], 'v2'],
    [{ result: 'done', text: 'Published at https://claude.ai/artifact/s-three. Tell the user.' }, ['s-three'], null],
    [{ result: { slug: 's-four', versionId: 'v4' } }, ['s-four'], 'v4'],
    // A slug and a link whose id is another word, with the tool's second text beside it: the page has both addresses.
    [{ result: [{ type: 'text', text: '{"slug":"5e0c2b7a-1111-4222-8333-444455556666","version":"v5","url":"https://claude.ai/artifact/Sh0rtFiveId"}' }, { type: 'text', text: 'Once the watch on this artifact connects, comments arrive here.' }] }, ['5e0c2b7a-1111-4222-8333-444455556666', 'Sh0rtFiveId'], 'v5'],
    [{ result: { slug: 's-six', url: 'https://claude.ai/artifact/six-a' }, text: 'Published at https://claude.ai/artifact/six-a, also at https://claude.ai/code/artifact/six-b' }, ['s-six', 'six-a', 'six-b'], null],
  ]
  for (const [answer, addresses, version] of cases) {
    answers.next = answer
    expect((await call($, PUBLISH_VERSION, { title: TITLE, content: page })).deny).toBeUndefined()
    expect(w.decisions().at(-1)).toMatchObject({ kind: 'page-shown', address: addresses[0], addresses, version })
    expect(w.store['page:o1']).toMatchObject({ state: 'shown', address: addresses[0], version })
    for (const address of addresses) {
      expect(w.store[`published:${address}`]).toMatchObject({ address, version, offer: 'o1' })
      expect((await call($, EDIT_VERSION, { slug: address, base_version: 'x', edits: [{ old_text: 'a', new_text: 'b' }] })).deny).toContain(`${address} is the page the guard published for offer o1`)
      expect((await call($, ARTIFACT, { file_path: '/w/app/other.html', url: `https://claude.ai/artifact/${address}` })).deny).toContain(`${address} is the page the guard published for offer o1`)
    }
  }
})

test('R13: an answer that gives more addresses than the guard records of one page is said as its own failure, and the ones it kept are still refused a change', KIT, async ($, on) => {
  const { w, answers } = servedWorld($, on)
  const { page } = await explainedServed($, w)
  const ids = Array.from({ length: 12 }, (_, i) => `many-${i}`)
  answers.next = { result: { slug: 's-many' }, text: ids.map(id => `https://claude.ai/artifact/${id}`).join(' ') }
  const r = await call($, PUBLISH_VERSION, { title: TITLE, content: page })
  expect(r.deny).toBeUndefined()
  expect(w.logs.join(' ')).toContain('The bigger is better guard could not record every address of the page published for offer o1')
  expect(said(r)).toContain('Tell Dan so in one line')
  const kept = Object.keys(w.store).filter(k => k.startsWith('published:'))
  expect(kept).toHaveLength(8)
  expect(kept).toContain('published:s-many')
  expect((await call($, EDIT_VERSION, { slug: 's-many', base_version: 'x', edits: [{ old_text: 'a', new_text: 'b' }] })).deny).toContain('Nothing was changed')
})

test('through the Artifact tool, a page let through is recorded by the id in its link, and a publish over that link is then refused', KIT, async ($, on) => {
  const { w, beneath } = servedWorld($, on)
  await start($, w)
  const asked = handed(await offer($, SAMPLE))
  w.ctl.answer = 'Explain in a page'
  await ask($, asked)
  expect((await call($, ARTIFACT, { file_path: PAGE })).deny).toBeUndefined()
  expect(w.store[`published:${LINKED}`]).toMatchObject({ offer: 'o1', tool: ARTIFACT, version: 'ver_01' })
  expect((await call($, ARTIFACT, { file_path: PAGE, url: LINK })).deny).toContain(`${LINKED} is the page the guard published for offer o1`)
  expect(beneath).toHaveLength(1)
})

test('when the record of a published page cannot be read, the guard says so as its own failure and the call goes ahead, told as not checked', KIT, async ($, on) => {
  const { w, beneath } = servedWorld($, on)
  await explainedServed($, w)
  w.store[`published:${SLUG}`] = { v: 9, something: 'else' }
  const r = await call($, EDIT_VERSION, { slug: SLUG, base_version: 'x', edits: [{ old_text: 'a', new_text: 'b' }] })
  expect(r.deny).toBeUndefined()
  expect(beneath).toHaveLength(1)
  expect(w.logs.join(' ')).toContain('The bigger is better guard could not check a publish against the offer on record')
  expect(said(r)).toContain('was not checked against the offer on record')
})

test('R15: the page is published by itself: beside another file, or as a file that is not the page of the artifact, it is refused though not a character of it was changed', KIT, async ($, on) => {
  const { w, beneath } = servedWorld($, on)
  const { page } = await explainedServed($, w)
  w.pages['/w/app/scratch/o1.html'] = page
  const beside = await call($, PUBLISH_FILES, { title: TITLE, files: [{ as: 'index.html', path: PAGE }, { as: 'more.html', path: '/w/app/scratch/more.html' }] })
  expect(beside.deny).toContain('The page the guard wrote for offer o1 is published by itself')
  expect(beside.deny).toContain('with 1 other file')
  const under = await call($, PUBLISH_FILES, { title: TITLE, files: [{ as: 'offer/o1.html', path: '/w/app/scratch/o1.html' }] })
  expect(under.deny).toContain('as a file that is not the page of the artifact')
  const asset = await call($, 'mcp__claude-artifacts__upload_asset', { slug: 'a1b2c3d4-0000-4000-8000-000000000000', files: [{ name: 'o1.html', path: '/w/app/scratch/o1.html' }] })
  expect(asset.deny).toContain('is published by itself')
  expect(beneath).toEqual([])
  expect(refusals(w).map(l => [l.why, l.offer])).toEqual([['not-alone', 'o1'], ['not-alone', 'o1'], ['not-alone', 'o1']])
  expect(w.store['page:o1']).toMatchObject({ state: 'asked' })
})

test('a page published after Dan chose is recorded and still refused any change, and no picker is handed over for an offer that waits on nothing', KIT, async ($, on) => {
  const { w, answers } = servedWorld($, on)
  const { asked, page } = await explainedServed($, w)
  const q = asked.questions[0] as { question: string; options: { label: string }[] }
  w.ctl.answer = 'As asked'
  expect((await ask($, { ...asked, questions: [{ ...q, question: `${q.question}\n${NOT_SHOWN_LINES['no-publish']}`, options: q.options.filter(o => o.label !== 'Explain in a page') }] })).deny).toBeUndefined()
  expect(w.decisions().at(-1)).toMatchObject({ kind: 'picked', shown: 'picker', pageNotShown: 'no-publish' })
  answers.next = { isError: true, result: 'fetch failed', text: 'fetch failed' }
  const failed = await call($, PUBLISH_VERSION, { title: TITLE, content: page })
  expect(said(failed)).toContain('The page that explains offer o1 was not published')
  expect(said(failed)).not.toContain('AskUserQuestion')
  expect(w.decisions().at(-1)).toMatchObject({ kind: 'picked' })
  answers.next = undefined
  const r = await call($, PUBLISH_VERSION, { title: TITLE, content: page })
  expect(r.deny).toBeUndefined()
  expect(said(r)).not.toContain('AskUserQuestion')
  expect(w.store[`published:${SLUG}`]).toMatchObject({ offer: 'o1' })
  expect((await call($, EDIT_VERSION, { slug: SLUG, base_version: 'ver_01', edits: [{ old_text: 'a', new_text: 'b' }] })).deny).toContain('Nothing was changed')
})

test('text sent as the page with nothing but space after its last line is the page, and is published', KIT, async ($, on) => {
  const { w, beneath } = servedWorld($, on)
  const { page } = await explainedServed($, w)
  expect(page.endsWith('</html>\n')).toBe(true)
  expect((await call($, PUBLISH_VERSION, { title: TITLE, content: page.trimEnd() })).deny).toBeUndefined()
  expect((await call($, PUBLISH_VERSION, { title: TITLE, content: `${page}\n` })).deny).toBeUndefined()
  expect(beneath).toHaveLength(2)
})

// ---- The page alone, by the text route too ----

test('R15: the page sent as text is published by itself too: with one file beside it, it is refused though not a character of it was changed', KIT, async ($, on) => {
  const { w, beneath } = servedWorld($, on)
  const { page } = await explainedServed($, w)
  const beside = await call($, PUBLISH_VERSION, { title: TITLE, content: page, files: [{ as: 'x.js', path: '/w/app/x.js' }] })
  expect(beside.deny).toContain('The page the guard wrote for offer o1 is published by itself')
  expect(beside.deny).toContain('with 1 other file')
  const two = await call($, PUBLISH_VERSION, { title: TITLE, content: page, files: [{ as: 'x.js', path: '/w/app/x.js' }, { as: 'y.css', path: '/w/app/y.css' }] })
  expect(two.deny).toContain('with 2 other files')
  expect(beneath).toEqual([])
  expect(refusals(w).map(l => [l.why, l.offer])).toEqual([['not-alone', 'o1'], ['not-alone', 'o1']])
})

// ---- One reading of the mark, by text and by file ----

// Ways a page can carry the mark that are not the line the guard writes. Each is read the same
// whether the page is sent as text or published from a file: refused, and for the same reason.
const ODD_MARKS: [string, (page: string) => string][] = [
  ['split after the tag name', page => page.replace('<meta name="bigger-is-better-offer"', '<meta\n name="bigger-is-better-offer"')],
  ['split before its offer', page => page.replace('" content="o1">', '"\ncontent="o1">')],
  ['far into its tag', page => page.replace('<meta name="bigger-is-better-offer"', `<meta data-note="${'n'.repeat(150)}" name="bigger-is-better-offer"`)],
  ['in capitals', page => page.replace('<meta name="bigger-is-better-offer" content="o1">', '<META NAME="BIGGER-IS-BETTER-OFFER" CONTENT="o1">')],
  ['written as text inside an embedded frame', () => '<!DOCTYPE html>\n<title>About the guard</title>\n<iframe srcdoc="<meta name=&quot;bigger-is-better-offer&quot; content=&quot;o1&quot;>"></iframe>\n'],
  ['on a second line that names another offer', page => page.replace('<meta name="bigger-is-better-offer" content="o1">', '<meta name="bigger-is-better-offer" content="o1">\n<meta name="bigger-is-better-offer" content="o2">')],
]

test('R15: a mark written any other way than the guard writes it is read the same by text and by file: each route refuses what the other refuses, for the same reason', KIT, async ($, on) => {
  const { w, beneath } = servedWorld($, on)
  const { page } = await explainedServed($, w)
  const COPY = '/w/app/scratch/odd.html'
  const whys: [string, string, string][] = []
  // A changed page of an offer is named 'changed' where it was sent as text and 'changed-copy'
  // where it is a file outside the pages folder: one reading, which offer it is read as included.
  const read = (line: Record<string, unknown> | undefined): string =>
    `${line?.why === 'changed-copy' ? 'changed' : String(line?.why)} ${String(line?.offer)}`
  for (const [name, odd] of ODD_MARKS) {
    const text = odd(page)
    expect([name, text === page]).toEqual([name, false])
    const before = refusals(w).length
    const byText = await call($, PUBLISH_VERSION, { title: TITLE, content: text })
    w.pages[COPY] = text
    const byFile = await call($, PUBLISH_FILES, { title: TITLE, files: [{ as: 'index.html', path: COPY }] })
    expect([name, byText.deny !== undefined, byFile.deny !== undefined]).toEqual([name, true, true])
    const [a, b] = refusals(w).slice(before)
    whys.push([name, read(a), read(b)])
  }
  expect(whys.filter(([, a, b]) => a !== b)).toEqual([])
  expect(whys.map(([name, a]) => [name, a])).toEqual([
    ['split after the tag name', 'no-offer null'],
    ['split before its offer', 'changed o1'],
    ['far into its tag', 'no-offer null'],
    ['in capitals', 'no-offer null'],
    ['written as text inside an embedded frame', 'no-offer null'],
    ['on a second line that names another offer', 'no-offer null'],
  ])
  expect(beneath).toEqual([])
  // The mark's name in words a reader sees is no mark, by either route.
  const prose = '<!DOCTYPE html>\n<title>Notes</title>\n<p>The bigger-is-better-offer line names the offer.</p>\n'
  w.pages[COPY] = prose
  expect((await call($, PUBLISH_VERSION, { title: 'Notes', content: prose })).deny).toBeUndefined()
  expect((await call($, PUBLISH_FILES, { title: 'Notes', files: [{ as: 'index.html', path: COPY }] })).deny).toBeUndefined()
  expect(beneath).toHaveLength(2)
})

// ---- The file the tool will read ----

test('R15: a path is judged where it really is: a changed copy reached through a link and a step back, or from the home folder, is refused though the path reads as the guard\'s own page', KIT, async ($, on) => {
  const { w, beneath } = servedWorld($, on)
  const { page } = await explainedServed($, w)
  const changed = page.replace('0.6 s', '0.1 s')
  expect(changed).not.toBe(page)
  // sym is a link out of the records folder, so sym/../pages is a folder beside what it points at.
  w.ctl.links = { [`${DIR}/sym`]: '/w/other/deep' }
  w.pages['/w/other/pages/o1.html'] = changed
  const linked = await call($, PUBLISH_FILES, { title: TITLE, files: [{ as: 'index.html', path: `${DIR}/sym/../pages/o1.html` }] })
  expect(linked.deny).toContain("/w/other/pages/o1.html carries the mark of the guard's page for offer o1 and is not that page")
  w.pages[`${HOME}/scratch/o1.html`] = changed
  const home = await call($, PUBLISH_FILES, { title: TITLE, files: [{ as: 'index.html', path: '~/scratch/o1.html' }] })
  expect(home.deny).toContain(`${HOME}/scratch/o1.html carries the mark of the guard's page for offer o1 and is not that page`)
  expect(beneath).toEqual([])
  expect(refusals(w).map(l => l.why)).toEqual(['changed-copy', 'changed-copy'])
  // The guard's own page, named through a link to the folder it is kept in, is still that page.
  w.ctl.links = { '/w/app/kept': PAGES }
  expect(w.pages[PAGE] === page).toBe(true)
  expect((await call($, PUBLISH_FILES, { title: TITLE, files: [{ as: 'index.html', path: 'kept/o1.html' }] })).deny).toBeUndefined()
  expect((await call($, PUBLISH_FILES, { title: TITLE, files: [{ as: 'index.html', path: `~/${DIR.slice(HOME.length + 1)}/pages/o1.html` }] })).deny).toBeUndefined()
  expect(beneath).toHaveLength(2)
})

test('R13: when where a path really is cannot be read, the guard says so as its own failure and the call goes ahead, told as not checked', KIT, async ($, on) => {
  const { w, beneath } = servedWorld($, on)
  await explainedServed($, w)
  w.ctl.realFails = true
  const r = await call($, PUBLISH_FILES, { title: 'Plan', files: [{ as: 'index.html', path: '/w/app/plan.html' }] })
  expect(r.deny).toBeUndefined()
  expect(beneath).toHaveLength(1)
  expect(w.logs.join(' ')).toContain('The bigger is better guard could not check a publish against the offer on record')
  expect(said(r)).toContain('was not checked against the offer on record')
})

// ---- A failure of the guard's own is said whatever the call came to ----

test('R13: when the check could not be made and the call then failed or was refused beneath, the guard\'s own failure is still said to the session', KIT, async ($, on) => {
  const { w, answers } = servedWorld($, on)
  await explainedServed($, w)
  w.store[`published:${SLUG}`] = { v: 9, something: 'else' }
  const edit = { slug: SLUG, base_version: 'x', edits: [{ old_text: 'a', new_text: 'b' }] }
  answers.next = { isError: true, result: 'conflict: base_version is not live', text: 'conflict: base_version is not live' }
  const failed = await call($, EDIT_VERSION, edit)
  expect(failed.isError).toBe(true)
  expect(said(failed)).toContain('The bigger is better guard could not check a publish against the offer on record')
  answers.next = { deny: 'Dan said no to this edit.' }
  const refusedBeneath = await call($, EDIT_VERSION, edit)
  expect(refusedBeneath.deny).toContain('Dan said no to this edit.')
  expect(refusedBeneath.deny).toContain('The bigger is better guard could not check a publish against the offer on record')
})

test('R13: when a publish of the page failed and where its offer stands could not be read, that failure is said to the session beside the first', KIT, async ($, on) => {
  const { w, answers } = servedWorld($, on)
  const { page } = await explainedServed($, w)
  w.store['page:o1'] = { v: 9, something: 'else' }
  answers.next = { isError: true, result: 'fetch failed', text: 'fetch failed' }
  const failed = await call($, PUBLISH_VERSION, { title: TITLE, content: page })
  expect(said(failed)).toContain('The page that explains offer o1 was not published')
  expect(said(failed)).toContain('The bigger is better guard could not read where offer o1 and its page stand')
  answers.next = { deny: 'Dan said no to this publish.' }
  const refusedBeneath = await call($, PUBLISH_VERSION, { title: TITLE, content: page })
  expect(refusedBeneath.deny).toContain('Dan said no to this publish.')
  expect(refusedBeneath.deny).toContain('The bigger is better guard could not read where offer o1 and its page stand')
})

// ---- A hook cut by Claude Code ----

// No test can make the engine cut a hook, so each test below takes the catch the feature registers
// on one tool's call and asks it directly, as Claude Code asks it at a cut.
type Catch = ($: unknown, e: unknown, next: unknown) => unknown
const catchOn = (tool: string): Catch => {
  let caught: Catch | undefined
  const record = (name: string, matcher: unknown) => ({
    catch: (c: Catch) => void (name === 'tool.call' && (matcher as { tool?: string } | undefined)?.tool === tool && (caught = c)),
  })
  published(record as never, () => {})
  if (caught === undefined) throw new Error(`the page check registered no catch on its hook for ${tool}`)
  return caught
}
const cutNext = (called: boolean, settled?: unknown) => {
  const next = Object.assign(async () => ((next.times += 1), settled), { called, times: 0, error: { kind: 'timeout', message: 'the hook was cut' } })
  return next
}
const MARK_LINE = '<meta name="bigger-is-better-offer" content="o1">'
const ELSEWHERE = 'a1b2c3d4-0000-4000-8000-000000000000'
// Calls of every kind that carry no page of the guard's: a cut hook must refuse none of them.
const ORDINARY: [string, object][] = [
  [EDIT_VERSION, { slug: ELSEWHERE, base_version: 'v3', edits: [{ old_text: 'a', new_text: 'b' }] }],
  [PUBLISH_VERSION, { slug: ELSEWHERE, base_version: 'v3', title: 'Notes', content: '<!DOCTYPE html>\n<title>Notes</title>' }],
  [PUBLISH_VERSION, { title: 'Notes', content: '<!DOCTYPE html>\n<title>Notes</title>' }],
  [PUBLISH_FILES, { title: 'Site', files: [{ as: 'index.html', path: '/w/app/site/index.html' }, { as: 'pages/about.html', path: '/w/app/site/pages/about.html' }] }],
  [PUBLISH_FILES, { title: 'Site', files: [{ as: 'index.html', path: 'site/index.html' }] }],
  [COPY_FILE, { slug: ELSEWHERE, base_version: 'v3', from_slug: 'b2c3d4e5-0000-4000-8000-000000000000', from_path: 'a.css', as: 'a.css' }],
  ['mcp__claude-artifacts__declare_capabilities', { slug: ELSEWHERE, base_version: 'v3', capabilities: { db: {} } }],
  ['mcp__claude-artifacts__upload_asset', { slug: ELSEWHERE, files: [{ name: 'logo.png', path: '/w/app/logo.png' }] }],
  ['mcp__claude-artifacts__delete_asset', { slug: ELSEWHERE, id: 'x' }],
  ['mcp__claude-artifacts__delete_artifact', { slug: ELSEWHERE, artifact_title: 'Old notes' }],
  [ARTIFACT, { file_path: '/w/app/plan.html' }],
  [ARTIFACT, { action: 'publish', file_path: '/w/app/pages/plan.html', url: 'https://claude.ai/artifact/zz9' }],
  [ARTIFACT, { action: 'delete', url: 'https://claude.ai/artifact/zz9' }],
  [ARTIFACT, { action: 'read', url: 'https://claude.ai/artifact/zz9', path: PAGE }],
]
// Calls that may carry a page of the guard's, each by the mark in its text or by a file of the pages folder.
const MAY_BE_PAGES: [string, object][] = [
  [PUBLISH_VERSION, { title: TITLE, content: `<!DOCTYPE html>\n${MARK_LINE}\n<title>x</title>` }],
  [EDIT_VERSION, { slug: ELSEWHERE, base_version: 'v3', edits: [{ old_text: '<title>', new_text: `${MARK_LINE}\n<title>` }] }],
  [PUBLISH_FILES, { title: TITLE, files: [{ as: 'index.html', path: PAGE }] }],
  [PUBLISH_FILES, { title: TITLE, files: [{ as: 'index.html', path: '~/.claude-bigger-is-better/pages/o1.html' }] }],
  [PUBLISH_FILES, { title: TITLE, files: [{ as: 'index.html', path: `${DIR}/x/../pages/o1.html` }] }],
  ['mcp__claude-artifacts__upload_asset', { slug: ELSEWHERE, files: [{ name: 'o1.html', path: PAGE }] }],
  [ARTIFACT, { file_path: PAGE }],
  [ARTIFACT, { file_path: '/w/app/index.html', files: { 'offer.html': PAGE } }],
  [ARTIFACT, { file_path: '/w/app/index.html', root: PAGES, files: [{ path: 'o1.html' }] }],
]

test('with no engine to ask, a call is taken for one the page check may refuse only where its text carries the mark or it names a file of the pages folder', () => {
  expect(ORDINARY.filter(([tool, input]) => mayJudge(tool, { tool, tool_use_id: 'c1', ...input })).map(([tool, input]) => [tool, JSON.stringify(input)])).toEqual([])
  expect(MAY_BE_PAGES.filter(([tool, input]) => !mayJudge(tool, { tool, tool_use_id: 'c1', ...input })).map(([tool, input]) => [tool, JSON.stringify(input)])).toEqual([])
  // A call that holds more than the guard reads of one cannot be told from an ordinary one, and is no reason to refuse it.
  expect(mayJudge(PUBLISH_FILES, { tool: PUBLISH_FILES, tool_use_id: 'c1', title: 'Site', files: Array.from({ length: 6000 }, (_, i) => ({ as: `f${i}.css`, path: `/w/app/f${i}.css` })) })).toBe(false)
})

test('R13: a cut hook refuses no ordinary call of a publishing tool: its catch answers nothing, so the call goes on', async () => {
  for (const [tool, input] of ORDINARY) {
    const next = cutNext(false)
    expect([tool, JSON.stringify(input), await catchOn(tool)({}, { tool, tool_use_id: 'c1', ...input }, next)]).toEqual([tool, JSON.stringify(input), undefined])
    expect(next.times).toBe(0)
  }
})

test('R13: a cut hook refuses a call that may carry a page of the guard\'s, in words that say the guard could not check it and that it did not run', async () => {
  for (const [tool, input] of MAY_BE_PAGES) {
    const next = cutNext(false)
    const r = (await catchOn(tool)({}, { tool, tool_use_id: 'c1', ...input }, next)) as { deny?: string } | undefined
    expect([tool, JSON.stringify(input), r?.deny?.includes('could not check this call (it ran out of time), so the call was refused and did not run')]).toEqual([tool, JSON.stringify(input), true])
    expect(next.times).toBe(0)
  }
})

// ---- The guard's failure said after a refusal made beneath it ----

test('R13: a refusal made beneath the guard stands whole ahead of the guard\'s own failure line, with the advice left off on a Claude Code too old', () => {
  const failed = { said: 'The bigger is better guard could not read it.', err: new Error('disk') }
  expect(unkept(failed, '', 'Dan said no to this edit.')).toEqual({ deny: 'Dan said no to this edit. The bigger is better guard could not read it.' })
  expect(unkept(failed, 'Tell Dan.', 'Dan said no.')).toEqual({ deny: 'Dan said no. The bigger is better guard could not read it. Tell Dan.' })
  const old = { said: 'The guard needs a newer Claude Code.', err: new TooOld('2.1.300', '2.1.310') }
  expect(unkept(old, 'Tell Dan.', 'Dan said no.')).toEqual({ deny: 'Dan said no. The guard needs a newer Claude Code.' })
  // With no refusal beneath it, a refusal is the line and then the advice, as it always was.
  expect(unkept(failed, 'Tell Dan.')).toEqual({ deny: 'The bigger is better guard could not read it. Tell Dan.' })
  expect(unkept(old, 'Tell Dan.')).toEqual({ deny: 'The guard needs a newer Claude Code.' })
})
