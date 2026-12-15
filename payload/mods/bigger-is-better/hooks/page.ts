// The page that explains an offer of two versions: each plan in plain words, the three figures as
// bars on one scale, what could break with who would notice, every file a version deletes, and the
// recommendation. Its look is the settled design docs/design/bigger-is-better-explainer.html.
//
// Pure. The page is drawn from the offer, the id it is stored under and the time it was stored at,
// and from nothing else, so the same stored offer always makes the same text, to the character.
//
// It has two forms that show the same thing. pageOf is the page as the Artifact tool takes a file:
// its name and styles first and no document tags of its own. documentOf is one whole document,
// which a tool that publishes a page as text or from files takes. Which tool a session has differs
// by Mac and account (publishing.ts).
//
// A caller can rely on: every word of the offer reaching the page as text, never as markup; the
// text holding no character past ASCII, so it reads the same whatever a browser takes the file
// for; the page holding no control, link or script; each form carrying the offer's mark, read back
// by markedFor; and the part both forms show being the same text.

import { ASKED_NAME, BIGGER_NAME } from './feature.ts'
import { recommendLine } from './mod-kit/questionlayout.ts'
import type { TwoVersions } from './offer-format-4.ts'

/**
 * The page's last line: it has no way to answer, and says where the answer is given. That is the
 * session, on whichever surface Dan is reading it: the terminal or the phone app.
 */
export const PAGE_WAITING = 'The question is waiting in the Claude session that asked it.'

const PARTS = { plans: 'The plans', picture: 'Before and after', risks: 'What could go wrong', files: 'Files deleted' } as const
// What stands under a version that deletes no file, where the other version deletes one.
const NO_FILE = 'No file'
const NOW_NAME = 'Now'
const NAMES = { asked: ASKED_NAME, bigger: BIGGER_NAME } as const
const VERSIONS = ['asked', 'bigger'] as const

// Black and gray only. Each color is a token, named once for the light scheme and renamed for the
// dark one, which a viewer reaches by the system's setting or by claude.ai's own switch.
const LIGHT = '--ink: #111111; --ink-2: #444444; --ink-3: #6b6b6b; --line: #d6d6d6; --paper: #ffffff; --track: #f1f1f1; --bar-now: #b8b8b8; --bar-asked: #6b6b6b; --bar-bigger: #111111;'
const DARK = '--ink: #f2f2f2; --ink-2: #c4c4c4; --ink-3: #9a9a9a; --line: #3a3a3a; --paper: #111111; --track: #242424; --bar-now: #5c5c5c; --bar-asked: #9a9a9a; --bar-bigger: #f2f2f2; color-scheme: dark;'
const gutter = (px: number): string => `padding-left: max(${px}px, env(safe-area-inset-left, 0px)); padding-right: max(${px}px, env(safe-area-inset-right, 0px));`

const STYLE = [
  `:root { ${LIGHT} }`,
  `@media (prefers-color-scheme: dark) { :root:not([data-theme="light"]) { ${DARK} } }`,
  `:root[data-theme="dark"] { ${DARK} }`,
  'body { margin: 0; background: var(--paper); color: var(--ink); }',
  `.p-page { box-sizing: border-box; width: 100%; max-width: 1040px; margin: 0 auto; padding-block: 48px 56px; ${gutter(32)}`,
  '  color: var(--ink); background: var(--paper); font: 16px/1.55 -apple-system, BlinkMacSystemFont, "Helvetica Neue", Arial, sans-serif; }',
  '.p-head { margin-bottom: 28px; }',
  '.p-title { font-size: 28px; line-height: 1.2; margin: 0 0 6px; font-weight: 650; letter-spacing: -0.01em; text-wrap: balance; }',
  '.p-date { margin: 0; color: var(--ink-3); font-size: 14px; }',
  '.p-rec { margin: 28px 0; padding: 16px 20px; border: 1px solid var(--ink); border-radius: 8px; font-weight: 600; }',
  '.p-foot { margin: 36px 0 0; padding-top: 16px; border-top: 1px solid var(--line); color: var(--ink-3); font-size: 14px; }',
  '.p-section { padding: 24px 0; border-top: 1px solid var(--line); }',
  '.p-part { font-size: 13px; text-transform: uppercase; letter-spacing: .06em; color: var(--ink-3); margin: 0 0 12px; font-weight: 600; }',
  '.p-version { font-size: 20px; margin: 0 0 8px; font-weight: 650; }',
  '.p-text { margin: 0 0 10px; max-width: 62ch; }',
  '.p-pair { display: grid; grid-template-columns: 1fr 1fr; gap: 48px; }',
  '.p-cell { min-width: 0; overflow-wrap: anywhere; }',
  // One grid for the whole chart, so a long unit widens the value column of every row alike.
  '.p-chart { display: grid; grid-template-columns: minmax(88px, max-content) minmax(0, 1fr) minmax(56px, max-content); gap: 10px 12px; align-items: center; margin: 4px 0 18px; max-width: 720px; }',
  '.p-chart-words { grid-template-columns: minmax(88px, max-content) minmax(0, 1fr); }',
  '.p-bar-row { display: contents; }',
  '.p-bar-name { font-size: 15px; color: var(--ink-2); }',
  '.p-bar-track { height: 22px; background: var(--track); border-radius: 4px; overflow: hidden; }',
  '.p-bar { display: block; height: 100%; border-radius: 4px; }',
  '.p-bar-now { background: var(--bar-now); }',
  '.p-bar-asked { background: var(--bar-asked); }',
  '.p-bar-bigger { background: var(--bar-bigger); }',
  '.p-bar-value { font-variant-numeric: tabular-nums; font-weight: 600; text-align: right; }',
  '.p-bar-words { font-weight: 600; overflow-wrap: anywhere; }',
  '.r-line { margin: 0; font-size: 16px; }',
  '.r-breaks { font-weight: 600; }',
  '.r-sep { color: var(--ink-3); }',
  '.r-notices { color: var(--ink-2); }',
  // A path that wraps hangs under an indent, so its second row is not read as another file.
  '.f-path { margin: 0; padding-left: 2ch; text-indent: -2ch; font: 14px/1.7 ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; }',
  '.f-none { margin: 0; color: var(--ink-3); }',
  '@media (max-width: 640px) {',
  `  .p-page { padding-block: 28px 40px; ${gutter(16)} }`,
  '  .p-title { font-size: 22px; }',
  '  .p-pair { grid-template-columns: 1fr; gap: 20px; }',
  '  .p-chart { grid-template-columns: minmax(68px, max-content) minmax(0, 1fr) minmax(48px, max-content); column-gap: 8px; }',
  '  .p-chart-words { grid-template-columns: minmax(68px, max-content) minmax(0, 1fr); }',
  '}',
].join('\n')

const NAMED: Record<string, string> = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }
// Text as the page holds it: the four characters markup is made of by name, and every character
// past ASCII by its number, since the file may be opened with no charset said.
const esc = (text: string): string => [...text].map(c => NAMED[c] ?? ((c.codePointAt(0) ?? 0) > 0x7e ? `&#${c.codePointAt(0)};` : c)).join('')
const el = (tag: string, cls: string, inner: string): string => `<${tag} class="${cls}">${inner}</${tag}>`
const text = (tag: string, cls: string, words: string): string => el(tag, cls, esc(words))

/** The page's name, in the browser's tab and as its heading. */
export const pageTitle = (offer: TwoVersions): string => `Two versions of ${offer.subject}`

const DAY = new Intl.DateTimeFormat('en-US', { timeZone: 'America/New_York', weekday: 'long', month: 'long', day: 'numeric', year: 'numeric' })

/** The day an offer was stored, in Eastern time, as the page says it. Throws on a time that is none. */
export const pageDay = (at: string): string => {
  const ms = Date.parse(at)
  if (Number.isNaN(ms)) throw new Error(`"${at}" is no time an offer was stored at`)
  return DAY.format(new Date(ms))
}

// As asked beside Bigger, each under its name.
const pair = (draw: (which: (typeof VERSIONS)[number]) => string): string =>
  el('div', 'p-pair', `\n${VERSIONS.map(which => el('div', 'p-cell', `${text('h3', 'p-version', NAMES[which])}${draw(which)}`)).join('\n')}\n`)

const section = (name: string, body: string): string => el('section', 'p-section', `\n${text('h2', 'p-part', name)}\n${body}\n`)

type Bar = { key: 'now' | 'asked' | 'bigger'; name: string; words: string; number?: number }

// The three figures on one scale, the largest filling its track. Where the offer holds no numbers
// the same rows stand in words with no bar, and an offer whose `now` is absent has no Now row.
const chart = (offer: TwoVersions): string => {
  const bars: Bar[] = [
    ...(offer.now !== undefined ? [{ key: 'now' as const, name: NOW_NAME, words: offer.now.text, number: offer.now.number }] : []),
    { key: 'asked', name: NAMES.asked, words: offer.asked.gets.text, number: offer.asked.gets.number },
    { key: 'bigger', name: NAMES.bigger, words: offer.bigger.promises.text, number: offer.bigger.promises.number },
  ]
  const numbers = bars.map(b => b.number)
  const row = (inner: string): string => el('div', 'p-bar-row', inner)
  if (numbers.some(n => n === undefined))
    return el('div', 'p-chart p-chart-words', `\n${bars.map(b => row(`${text('span', 'p-bar-name', b.name)}${text('span', 'p-bar-words', b.words)}`)).join('\n')}\n`)
  const scale = Math.max(...numbers.map(n => n ?? 0))
  const unit = offer.bigger.promises.unit ?? ''
  const width = (n: number): string => `${(scale > 0 ? (Math.max(0, n) / scale) * 100 : 0).toFixed(1)}%`
  return el(
    'div',
    'p-chart',
    `\n${bars
      .map(b =>
        row(
          `${text('span', 'p-bar-name', b.name)}${el('span', 'p-bar-track', `<span class="p-bar p-bar-${b.key}" style="width: ${width(b.number ?? 0)}"></span>`)}${text('span', 'p-bar-value', `${b.number} ${unit}`.trim())}`,
        ),
      )
      .join('\n')}\n`,
  )
}

/**
 * The name of the line each form of the page carries above what it shows: the offer it was drawn
 * for. A publish is known as a page of that offer by it, whatever file or text the page is sent as.
 */
export const OFFER_MARK = 'bigger-is-better-offer'
const mark = (id: string): string => `<meta name="${OFFER_MARK}" content="${esc(id)}">`
const MARKED = new RegExp(`<meta name="${OFFER_MARK}" content="([^"]*)">`, 'g')
// Any meta tag that carries the mark's name, however it is written: in capitals, far into its
// attributes, or split over lines. records.ts's MARKS_SCRIPT finds the same tags in a file.
const MARK_SEEN = new RegExp(`<meta\\b[^>]*${OFFER_MARK}`, 'i')

/**
 * The offer a text is marked as a page of: its id as the mark holds it, undefined for a text with
 * no mark, and null for one that carries the mark and names no one offer by it (an empty id, two
 * that differ, or a mark written any other way than the guard writes it). The mark's name in
 * words a reader sees, as in a page about the guard, is no mark. The id is not yet known to be an
 * offer's: the caller reads the store.
 *
 * A line end reads as a space, which is how the search of a file prints what it finds, so the text
 * of a page and the tags found in a file of the same bytes are read alike.
 */
export const markedFor = (sent: string): string | null | undefined => {
  if (!MARK_SEEN.test(sent)) return undefined
  const text = sent.replace(/\n/g, ' ')
  const ids = new Set([...text.matchAll(MARKED)].map(m => m[1] ?? ''))
  const [id] = [...ids]
  return ids.size === 1 && id !== undefined && id !== '' ? id : null
}

/**
 * What claude.ai is told a page published as a document is, for its search. It names nothing of
 * any offer, since everyone who can open the page can read it.
 */
export const PAGE_SEARCH =
  'A page that explains two versions of one job before a choice is made between them. It sets out each plan, the result of each beside where things stand now, what could go wrong and the files each version would delete. It is read only, one column in black and gray, like a short comparison sheet.'

// What stands above the page in both forms, and what the page shows.
const parts = (offer: TwoVersions, at: string, id: string): { name: string; above: string[]; shown: string[] } => {
  const title = pageTitle(offer)
  const risk = (which: (typeof VERSIONS)[number]): string =>
    el('p', 'r-line', `${text('span', 'r-breaks', offer[which].breaks)}${text('span', 'r-sep', ' / ')}${text('span', 'r-notices', `noticed by ${offer[which].noticedBy}`)}`)
  // Every path, one a line: of a long list the picker names only the first paths (DELETES_NAMED in
  // offer.ts) and counts the rest.
  const files = (which: (typeof VERSIONS)[number]): string => {
    const paths = offer[which].removesPaths
    return paths.length ? paths.map(path => text('p', 'f-path', path)).join('') : text('p', 'f-none', NO_FILE)
  }
  const deletes = VERSIONS.some(which => offer[which].removesPaths.length > 0)
  return {
    name: `<title>${esc(title)}</title>`,
    above: [mark(id), '<meta name="claude:viewport-fit-sides" content="cover">', `<style>\n${STYLE}\n</style>`],
    shown: [
      '<main class="p-page">',
      el('header', 'p-head', `${text('h1', 'p-title', title)}${text('p', 'p-date', pageDay(at))}`),
      section(
        PARTS.plans,
        pair(which => text('p', 'p-text', offer[which].plan)),
      ),
      section(PARTS.picture, chart(offer)),
      section(PARTS.risks, pair(risk)),
      ...(deletes ? [section(PARTS.files, pair(files))] : []),
      text('p', 'p-rec', recommendLine(NAMES[offer.recommended], offer.reason)),
      text('p', 'p-foot', PAGE_WAITING),
      '</main>',
    ],
  }
}

/**
 * The page for the offer of two versions stored under `id` at `at`, as the Artifact tool takes a
 * file to publish: its name, the offer's mark, its styles, then the title and day, the plans, the
 * figures, what could go wrong, every file a version deletes where either deletes one, the
 * recommendation and the closing line.
 */
export const pageOf = (offer: TwoVersions, at: string, id: string): string => {
  const { name, above, shown } = parts(offer, at, id)
  return [name, ...above, ...shown, ''].join('\n')
}

/**
 * The same page as one whole document, which is what a tool that publishes a page as text, or from
 * a file, takes: it begins with the doctype, keeps its name, the line for claude.ai's search, the
 * offer's mark and its styles in a head, and shows what pageOf shows, to the character.
 */
export const documentOf = (offer: TwoVersions, at: string, id: string): string => {
  const { name, above, shown } = parts(offer, at, id)
  return [
    '<!DOCTYPE html>',
    '<html lang="en">',
    '<head>',
    '<meta charset="utf-8">',
    name,
    `<meta name="claude:search" content="${PAGE_SEARCH}">`,
    '<meta name="viewport" content="width=device-width, initial-scale=1">',
    ...above,
    '</head>',
    '<body>',
    ...shown,
    '</body>',
    '</html>',
    '',
  ].join('\n')
}
