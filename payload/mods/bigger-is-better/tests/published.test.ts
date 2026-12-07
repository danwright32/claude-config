import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { readOffer } from '../hooks/offer.ts'
import { pageOf } from '../hooks/page.ts'
import offerSample from './bigger-is-better-offer.fixture.ts'
import { settledOffer } from './fixtures.ts'
import { FORMAT_1_PICKED } from './stored-format-1.ts'
import { DIR, ENGINE_KEEPS, KIT, ask, handed, offer, said, start, world, type R, type T$, type W } from './world.ts'

// The page check: a publish from the folder the guard keeps its pages in sends the page the guard
// wrote from the offer on record, or nothing.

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
  expect(w.pages[PAGE]).toBe(pageOf(readOffer(SAMPLE) as never, (w.store['offer:o1'] as { at: string }).at))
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
  expect(w.pages[PAGE]).toBe(pageOf(readOffer(SAMPLE) as never, (w.store['offer:o1'] as { at: string }).at))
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

test('a publish of a file outside the pages folder is not judged, and neither is a call that publishes nothing', KIT, async ($, on) => {
  const { w, beneath } = artifactWorld($, on)
  const wrote = await explained($, w)
  w.pages[PAGE] = `${wrote}<p>added</p>`
  const reads = w.ran.length
  const denied: (string | undefined)[] = []
  for (const input of [
    { file_path: '/w/app/plan.html' },
    { file_path: `${DIR}/pages-old/o1.html` },
    { file_path: `${DIR}/pages.html` },
    { action: 'read', url: 'https://claude.ai/artifact/x', path: PAGE },
    { action: 'list' },
    { action: 'open', url: 'https://claude.ai/artifact/x' },
  ]) {
    denied.push((await artifact($, input)).deny)
  }
  expect(denied).toEqual([undefined, undefined, undefined, undefined, undefined, undefined])
  expect(beneath).toHaveLength(6)
  expect(refusals(w)).toEqual([])
  // Nothing was read or written for any of them: the changed page is as it was left.
  expect(w.ran.length).toBe(reads)
  expect(w.pages[PAGE]).toBe(`${wrote}<p>added</p>`)
})

test('when the page cannot be read, the guard says so as its own failure, the publish goes ahead unchecked, and the session is told it was not checked', KIT, async ($, on) => {
  const { w, beneath } = artifactWorld($, on)
  await explained($, w)
  w.ctl.recordsUnread = true
  const r = await artifact($, { file_path: PAGE })
  expect(r.deny).toBeUndefined()
  expect(beneath).toHaveLength(1)
  expect(w.logs.join(' ')).toContain('The bigger is better guard could not check a publish from its pages folder')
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
