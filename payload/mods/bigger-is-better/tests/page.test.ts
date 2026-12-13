import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { OFFER_MARK, PAGE_SEARCH, PAGE_WAITING, documentOf, markedFor, pageDay, pageOf, pageTitle } from '../hooks/page.ts'
import { readOffer3, type TwoVersions } from '../hooks/offer-format-3.ts'
import sample from './bigger-is-better-offer.fixture.ts'
import { settledOffer } from './fixtures.ts'

// The page that explains an offer of two versions is drawn from the stored offer alone, and is
// proved here against its settled design (docs/design/bigger-is-better-explainer.html), one test a
// decision of that design. The offer is the design's own sample, invented: a slow report page.

const SAMPLE = settledOffer(sample)
// Dan settled the design at 8:52 PM Eastern on Friday, December 4, which is Saturday by the clock offers are stored by.
const AT = '2026-12-05T01:52:00.000Z'

const two = (input: unknown): TwoVersions => {
  const { offer, problems } = readOffer3(input, () => undefined)
  if (offer === undefined || !('bigger' in offer)) throw new Error(`the sample is no offer of two versions: ${problems.join('; ')}`)
  return offer
}
type Loose = Record<string, unknown> & { asked: Record<string, unknown>; bigger: Record<string, unknown> }
const withFields = (change: (o: Loose) => void): TwoVersions => {
  const copy = JSON.parse(JSON.stringify(SAMPLE)) as Loose
  change(copy)
  return two(copy)
}
const ID = 'o1'
const page = (offer: TwoVersions = two(SAMPLE)) => pageOf(offer, AT, ID)
const whole = (offer: TwoVersions = two(SAMPLE)) => documentOf(offer, AT, ID)
/** The text of every element of a class, in the order the page holds them. */
const texts = (html: string, cls: string): string[] => [...html.matchAll(new RegExp(`<(\\w+) class="${cls}"[^>]*>([^<]*)</\\1>`, 'g'))].map(m => m[2] as string)
/** One part of the page: from its heading to the next part's, or to the recommendation. */
const part = (html: string, name: string): string => {
  const from = html.indexOf(`<h2 class="p-part">${name}</h2>`)
  if (from === -1) throw new Error(`the page has no part headed ${name}`)
  const rest = html.slice(from + 1)
  const ends = [rest.indexOf('<h2 class="p-part">'), rest.indexOf('<p class="p-rec">')].filter(n => n !== -1)
  return rest.slice(0, Math.min(...ends))
}
const css = (html: string): string => html.slice(html.indexOf('<style>'), html.indexOf('</style>'))

test('P1: the page holds, in order, the title and date, The plans, Before and after, What could go wrong, the recommendation and a closing line', () => {
  const html = page()
  expect(texts(html, 'p-title')).toEqual([sample.page.title])
  expect(texts(html, 'p-date')).toEqual([sample.page.date])
  expect(texts(html, 'p-part')).toEqual(['The plans', 'Before and after', 'What could go wrong'])
  const at = ['<header class="p-head">', '>The plans<', '>Before and after<', '>What could go wrong<', '<p class="p-rec">', '<p class="p-foot">'].map(mark => html.indexOf(mark))
  expect(at.every(n => n !== -1)).toBe(true)
  expect([...at].sort((a, b) => a - b)).toEqual(at)
})

test('an offer whose version deletes files has a part, Files deleted, after What could go wrong, with every file of each version under its name and no file left out', () => {
  const paths = ['query', 'range', 'cache', 'export', 'retry'].map(n => `src/legacy/${n}.ts`)
  const html = page(withFields(o => (o.bigger.removesPaths = paths)))
  expect(texts(html, 'p-part')).toEqual(['The plans', 'Before and after', 'What could go wrong', 'Files deleted'])
  const files = part(html, 'Files deleted')
  expect(texts(files, 'p-version')).toEqual(['As asked', 'Bigger'])
  expect(texts(files, 'f-path')).toEqual(paths)
  expect(texts(files, 'f-none')).toEqual(['No file'])
  // Each version's files stand under its own name.
  const both = part(page(withFields(o => ((o.asked.removesPaths = ['src/report/cache.ts']), (o.bigger.removesPaths = paths)))), 'Files deleted')
  expect(texts(both, 'f-path')).toEqual(['src/report/cache.ts', ...paths])
  expect(both.indexOf('src/report/cache.ts')).toBeLessThan(both.indexOf('>Bigger<'))
  expect(texts(both, 'f-none')).toEqual([])
  // A path too long for its column wraps under an indent, so its second row is not read as another file.
  expect(css(html)).toContain('.f-path { margin: 0; padding-left: 2ch; text-indent: -2ch;')
  // A path reaches the page as text, never as markup.
  expect(page(withFields(o => (o.bigger.removesPaths = ['src/a<b>&c.ts'])))).toContain('<p class="f-path">src/a&lt;b&gt;&amp;c.ts</p>')
})

test('an offer whose versions delete no file has no Files deleted part', () => {
  expect(page()).not.toContain('Files deleted')
  expect(page(withFields(o => ((o.asked.removesPaths = []), (o.bigger.removesPaths = []))))).not.toContain('Files deleted')
})

test('P2, P4: The plans and What could go wrong each set As asked beside Bigger, and each plan is one paragraph under its version', () => {
  for (const name of ['The plans', 'What could go wrong']) {
    const html = part(page(), name)
    expect(html.split('<div class="p-pair">').length - 1).toBe(1)
    expect(html.split('<div class="p-cell">').length - 1).toBe(2)
    expect(texts(html, 'p-version')).toEqual(['As asked', 'Bigger'])
  }
  expect(texts(part(page(), 'The plans'), 'p-text')).toEqual([sample.asked.plan, sample.bigger.plan])
  expect(css(page())).toContain('.p-pair { display: grid; grid-template-columns: 1fr 1fr;')
})

test('P3, P9: no part says how the figures were found, and the page has no box to ask in and no Comment control', () => {
  const html = page()
  for (const words of ['How the figures were found', 'Ask about these two versions', 'Comment']) expect(html).not.toContain(words)
})

test('P5: Before and after is one chart of three bars on one scale, each as long as its value is of the largest', () => {
  const html = part(page(), 'Before and after')
  expect(texts(html, 'p-bar-name')).toEqual(['Now', 'As asked', 'Bigger'])
  expect(texts(html, 'p-bar-value')).toEqual(['4.1 s', '3.7 s', '0.6 s'])
  expect([...html.matchAll(/<span class="p-bar p-bar-(\w+)" style="width: ([\d.]+%)"><\/span>/g)].map(m => [m[1], m[2]])).toEqual([
    ['now', '100.0%'],
    ['asked', '90.2%'],
    ['bigger', '14.6%'],
  ])
})

test('P5: where a higher number is better the scale is still the largest of the three, so no bar runs past its track', () => {
  const faster = withFields(o => {
    o.now = { text: '40 rows a second', number: 40 }
    o.asked.gets = { text: 'Writes 55 rows a second', number: 55 }
    o.bigger.promises = { text: 'Writes 100 rows a second', number: 100, unit: 'rows a second', direction: 'higher' }
  })
  const html = part(page(faster), 'Before and after')
  expect([...html.matchAll(/style="width: ([\d.]+%)"/g)].map(m => m[1])).toEqual(['40.0%', '55.0%', '100.0%'])
  expect(texts(html, 'p-bar-value')).toEqual(['40 rows a second', '55 rows a second', '100 rows a second'])
})

test('an offer with no numbers has the same rows in words and no bar, and one whose now is absent has no Now row', () => {
  const worded = withFields(o => {
    o.now = { text: 'slow enough to notice' }
    o.asked.gets = { text: 'a shorter wait' }
    o.bigger.promises = { text: 'the report opens without a visible wait' }
  })
  const html = part(page(worded), 'Before and after')
  expect(html).not.toContain('p-bar-track')
  expect(html).not.toContain('style=')
  expect(texts(html, 'p-bar-name')).toEqual(['Now', 'As asked', 'Bigger'])
  expect(texts(html, 'p-bar-words')).toEqual(['slow enough to notice', 'a shorter wait', 'the report opens without a visible wait'])
  const noNow = withFields(o => {
    delete o.now
    o.asked.gets = { text: 'a shorter wait' }
    o.bigger.promises = { text: 'the report opens without a visible wait' }
  })
  expect(texts(part(page(noNow), 'Before and after'), 'p-bar-name')).toEqual(['As asked', 'Bigger'])
})

test('P6: what could go wrong is one line a version: what breaks in bold, a gray slash, then who would notice', () => {
  const html = part(page(), 'What could go wrong')
  expect(html.split('<p class="r-line">').length - 1).toBe(2)
  expect(texts(html, 'r-breaks')).toEqual([sample.asked.riskLine.breaks, sample.bigger.riskLine.breaks])
  expect(texts(html, 'r-sep')).toEqual([' / ', ' / '])
  expect(texts(html, 'r-notices')).toEqual([`noticed by ${sample.asked.riskLine.notices}`, `noticed by ${sample.bigger.riskLine.notices}`])
  expect(css(page())).toContain('.r-breaks { font-weight: 600; }')
})

test('P7: the recommendation stands in a bordered box after the parts, naming the version recommended and then its reason', () => {
  expect(texts(page(), 'p-rec')).toEqual(['Recommended: Bigger. It makes the page as fast as it can go, at no new cost.'])
  expect(css(page())).toContain('.p-rec { margin: 28px 0; padding: 16px 20px; border: 1px solid var(--ink);')
  const asked = withFields(o => {
    o.recommended = 'asked'
  })
  expect(texts(page(asked), 'p-rec')).toEqual(['Recommended: As asked. It makes the page as fast as it can go, at no new cost.'])
})

test('P8: the page has no way to answer, and its last line says the question is waiting in the session that asked it, which may be on the phone', () => {
  const html = page()
  for (const tag of ['<button', '<input', '<form', '<a ', '<script', '<textarea', '<select']) expect(html).not.toContain(tag)
  expect(PAGE_WAITING).toBe('The question is waiting in the Claude session that asked it.')
  expect(PAGE_WAITING).not.toMatch(/terminal/i)
  expect(html.trimEnd().endsWith(`<p class="p-foot">${PAGE_WAITING}</p>\n</main>`)).toBe(true)
})

test('P10: at a phone width each pair stacks, the side gutter is 16 px and clears a system bar, and long words wrap inside their cell', () => {
  const style = css(page())
  const phone = style.slice(style.indexOf('@media (max-width: 640px)'))
  expect(phone).toContain('.p-pair { grid-template-columns: 1fr;')
  expect(phone).toContain('padding-left: max(16px, env(safe-area-inset-left, 0px)); padding-right: max(16px, env(safe-area-inset-right, 0px));')
  expect(style).toContain('.p-cell { min-width: 0; overflow-wrap: anywhere; }')
  expect(page()).toContain('<meta name="claude:viewport-fit-sides" content="cover">')
})

test('P11: black and gray only, in the light scheme and in the dark one', () => {
  const style = css(page())
  const colors = [...style.matchAll(/#([0-9a-fA-F]{6})\b/g)].map(m => m[1] as string)
  expect(colors.length).toBeGreaterThan(15)
  for (const c of colors) expect([c, c.slice(0, 2) === c.slice(2, 4) && c.slice(2, 4) === c.slice(4, 6)]).toEqual([c, true])
  expect(style).not.toMatch(/rgb|hsl|#[0-9a-fA-F]{3}\b(?![0-9a-fA-F])/)
})

test('a color is named once as a token, the dark scheme only renames tokens, and the page paints its own ground', () => {
  const style = css(page())
  const light = style.slice(style.indexOf(':root {'), style.indexOf('@media (prefers-color-scheme: dark)'))
  const tokens = [...light.matchAll(/(--[a-z0-9-]+):/g)].map(m => m[1] as string)
  expect(tokens).toEqual(['--ink', '--ink-2', '--ink-3', '--line', '--paper', '--track', '--bar-now', '--bar-asked', '--bar-bigger'])
  const system = style.slice(style.indexOf('@media (prefers-color-scheme: dark) { :root:not([data-theme="light"]) {'), style.indexOf(':root[data-theme="dark"] {'))
  const chosen = style.slice(style.indexOf(':root[data-theme="dark"] {'), style.indexOf('body {'))
  for (const dark of [system, chosen]) {
    expect([...dark.matchAll(/(--[a-z0-9-]+):/g)].map(m => m[1])).toEqual(tokens)
    expect(dark).toContain('color-scheme: dark')
  }
  expect([...system.matchAll(/#[0-9a-f]{6}/g)].map(m => m[0])).toEqual([...chosen.matchAll(/#[0-9a-f]{6}/g)].map(m => m[0]))
  expect(style).toContain('body { margin: 0; background: var(--paper); color: var(--ink); }')
  // Past the tokens no rule names a color of its own.
  expect(style.slice(style.indexOf('body {'))).not.toMatch(/#[0-9a-fA-F]{3,6}\b/)
})

test('the page is written as an artifact takes it: its name and its styles first, and no document tags of its own', () => {
  const html = page()
  expect(pageTitle(two(SAMPLE))).toBe('Two versions of making the report page faster')
  expect(html.startsWith('<title>Two versions of making the report page faster</title>\n')).toBe(true)
  expect(html).not.toMatch(/<!doctype|<(html|head|body)[\s>]/i)
})

test('every word of the offer reaches the page as text, never as markup, and reads the same whatever the file is opened as', () => {
  const marked = withFields(o => {
    o.subject = 'making <b>the</b> report & "export" pages faster'
    o.asked.plan = 'Keep the answer for ten minutes <script>alert(1)</script> so most opens skip the wait.'
    o.bigger.breaks = 'Yesterday’s figures, on a night the job fails'
  })
  const html = page(marked)
  expect(html).toContain('<h1 class="p-title">Two versions of making &lt;b&gt;the&lt;/b&gt; report &amp; &quot;export&quot; pages faster</h1>')
  expect(html).toContain('Keep the answer for ten minutes &lt;script&gt;alert(1)&lt;/script&gt; so most opens skip the wait.')
  expect(html).toContain('Yesterday&#8217;s figures, on a night the job fails')
  expect(html).not.toContain('<script')
  expect(html).not.toMatch(/[^\x00-\x7f]/)
})

test('the day on the page is the day in Eastern time the offer was made, and the same offer always makes the same page', () => {
  expect(pageDay(AT)).toBe('Friday, December 4, 2026')
  expect(pageDay('2026-12-05T05:00:00.000Z')).toBe('Saturday, December 5, 2026')
  expect(pageDay('2026-07-04T03:59:59.000Z')).toBe('Friday, July 3, 2026')
  expect(() => pageDay('yesterday')).toThrow('"yesterday" is no time an offer was stored at')
  expect(pageOf(two(SAMPLE), AT, ID)).toBe(pageOf(two(JSON.parse(JSON.stringify(SAMPLE))), AT, ID))
  expect(documentOf(two(SAMPLE), AT, ID)).toBe(documentOf(two(JSON.parse(JSON.stringify(SAMPLE))), AT, ID))
})

// ---- The page as each way of publishing takes it (#4195) ----

/** What a page shows: everything from its main part on, which both forms of it hold. */
const shownPart = (html: string): string => html.slice(html.indexOf('<main class="p-page">'), html.indexOf('</main>') + '</main>'.length)

test('the page as one whole document begins with the doctype a page published as text must begin with, holds its name where a document keeps it, and ends closed', () => {
  const html = whole()
  expect(html.startsWith('<!DOCTYPE html>\n<html lang="en">\n<head>\n<meta charset="utf-8">\n<title>Two versions of making the report page faster</title>\n')).toBe(true)
  expect(html.endsWith('</main>\n</body>\n</html>\n')).toBe(true)
  expect(html.indexOf('</head>\n<body>\n<main class="p-page">')).toBeGreaterThan(html.indexOf('</style>'))
  for (const tag of ['<!DOCTYPE html>', '<html lang="en">', '<head>', '</head>', '<body>', '</body>', '</html>', '<title>']) expect(html.split(tag)).toHaveLength(2)
  // What claude.ai asks of a page published as a document: a line for its search, straight after the name.
  expect(html).toContain(`</title>\n<meta name="claude:search" content="${PAGE_SEARCH}">\n`)
  expect(PAGE_SEARCH.length).toBeLessThan(600)
  expect(PAGE_SEARCH).not.toMatch(/[<>&"]|[^\x20-\x7e]/)
  expect(html).toContain('<meta name="viewport" content="width=device-width, initial-scale=1">')
  expect(html).not.toMatch(/[^\x00-\x7f]/)
})

test('both forms of the page show the same thing to the character: the whole document adds only what stands around the page, and the same styles dress it', () => {
  for (const offer of [two(SAMPLE), withFields(o => void (o.bigger.removesPaths = ['app/reports/live-query.ts', 'app/reports/live-query.test.ts'])), withFields(o => void (o.bigger.removes = ['the per user report cache']))]) {
    expect(shownPart(whole(offer))).toBe(shownPart(page(offer)))
    expect(shownPart(page(offer)).length).toBeGreaterThan(500)
    expect(css(whole(offer))).toBe(css(page(offer)))
    expect(css(page(offer)).length).toBeGreaterThan(1000)
  }
})

test('each form of the page carries the offer it was drawn for, which is how a publish of it is told from any other page', () => {
  expect(OFFER_MARK).toBe('bigger-is-better-offer')
  expect(page()).toContain('<meta name="bigger-is-better-offer" content="o1">\n')
  expect(whole()).toContain('<meta name="bigger-is-better-offer" content="o1">\n')
  expect(markedFor(page())).toBe('o1')
  expect(markedFor(whole())).toBe('o1')
  expect(markedFor(pageOf(two(SAMPLE), AT, 'toolu_01AbC'))).toBe('toolu_01AbC')
  // The mark shows nothing: it stands above the page, in neither form's shown part.
  expect(shownPart(whole())).not.toContain(OFFER_MARK)
  // The same offer under another id is another page.
  expect(pageOf(two(SAMPLE), AT, 'o2')).not.toBe(page())
})

test('text that carries no mark is no page of an offer, and text that names the mark without an id it can be read by is marked for none', () => {
  expect(markedFor('<!DOCTYPE html>\n<title>Notes</title>\n<p>Two versions of making the report page faster</p>')).toBeUndefined()
  expect(markedFor('')).toBeUndefined()
  expect(markedFor(page().replace('content="o1"', 'content=""'))).toBeNull()
  // The mark's name in words a reader sees is no mark, and a mark written any other way than the guard's names no offer.
  expect(markedFor('<p>the bigger-is-better-offer mark, talked about</p>')).toBeUndefined()
  expect(markedFor('<meta name="bigger-is-better-offer">')).toBeNull()
  expect(markedFor("<meta content='o1' name='bigger-is-better-offer'>")).toBeNull()
  // A page changed in what it shows still carries its mark, so it is still held to its offer.
  expect(markedFor(whole().replace('0.6 s', '0.1 s'))).toBe('o1')
  // Two marks that differ name no one offer.
  expect(markedFor(whole().replace('<body>', '<meta name="bigger-is-better-offer" content="o2">\n<body>'))).toBeNull()
})

test('an offer id is written into the mark as text, never as markup', () => {
  const html = pageOf(two(SAMPLE), AT, 'o"><script>x')
  expect(html).not.toContain('<script')
  expect(html).toContain('content="o&quot;&gt;&lt;script&gt;x">')
})
