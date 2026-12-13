// What the two programs the page check reads a file through must print, as cases both the real
// programs and the test world's stand ins are held to: tests/test-bigger-is-better-records.sh runs
// each case on this machine's own grep and shell, and tests/world.test.ts runs the same cases on
// the stand ins. It imports nothing, so node reads it as it is.

export const MARK = 'bigger-is-better-offer'
const line = (id: string): string => `<meta name="${MARK}" content="${id}">`

/**
 * The search of a file for the mark: the file's text, and each stretch the search prints, in
 * order. A line end in the file reads as a space in what is printed.
 */
export const MARK_CASES: { name: string; text: string; prints: string[] }[] = [
  { name: 'a page marked on a line of its own', text: `<!DOCTYPE html>\n<head>\n${line('o1')}\n</head>\n<p>x</p>\n`, prints: [line('o1')] },
  { name: 'a file with no mark', text: '<p>no mark here</p>\n', prints: [] },
  { name: "the mark's name in words a reader sees", text: `<p>the ${MARK} line names the offer</p>\n`, prints: [] },
  { name: 'a tag closed before the name', text: `<meta charset="utf-8"><p>${MARK}</p>\n`, prints: [] },
  { name: 'a tag named for more than meta', text: `<metadata name="${MARK}" content="o1">\n`, prints: [] },
  { name: 'a mark split after the tag name', text: `<head>\n<meta\n name="${MARK}" content="o1">\n</head>\n`, prints: [`<meta  name="${MARK}" content="o1">`] },
  { name: 'a mark split before its offer', text: `<meta name="${MARK}"\ncontent="o1">\n`, prints: [line('o1')] },
  { name: 'a mark in capitals', text: `<META NAME="${MARK.toUpperCase()}" CONTENT="o1">\n`, prints: [`<META NAME="${MARK.toUpperCase()}" CONTENT="o1">`] },
  { name: 'a mark after a tab', text: `<meta\tname="${MARK}" content="o1">\n`, prints: [`<meta\tname="${MARK}" content="o1">`] },
  { name: 'a mark far into its tag', text: `<meta data-note="${'n'.repeat(150)}" name="${MARK}" content="o1">\n`, prints: [`<meta data-note="${'n'.repeat(150)}" name="${MARK}" content="o1">`] },
  {
    name: 'a mark written as text inside an embedded frame',
    text: `<iframe srcdoc="<meta name=&quot;${MARK}&quot; content=&quot;o1&quot;>"></iframe>\n`,
    prints: [`<meta name=&quot;${MARK}&quot; content=&quot;o1&quot;>`],
  },
  { name: 'a tag that runs on long past the name', text: `<meta name="${MARK}" content="${'o'.repeat(300)}">\n`, prints: [`<meta name="${MARK}" content="${'o'.repeat(189)}`] },
  { name: 'two marks on one line', text: `${line('o1')}${line('o2')}\n`, prints: [line('o1'), line('o2')] },
  { name: 'a mark on each of fifty lines', text: `${line('o1')}\n`.repeat(50), prints: Array.from({ length: 50 }, () => line('o1')) },
]

/**
 * The read of where paths really are. `links` are made under a base folder (a name, and what it
 * points at: a path from the base where it begins with one, else from the link's own folder),
 * `folders` and `files` are made there too, and each case is a path under the base with the path
 * under the base it really is.
 */
export const REAL_CASES: { folders: string[]; files: string[]; links: [string, { fromBase: string } | { beside: string }][]; cases: [string, string][] } = {
  folders: ['guard/pages', 'other/pages', 'other/deep'],
  files: ['guard/pages/o1.html', 'other/pages/o1.html'],
  links: [
    ['guard/sym', { fromBase: 'other/deep' }],
    ['guard/rel', { beside: '../other/deep' }],
    ['guard/linked.html', { fromBase: 'other/pages/o1.html' }],
    ['guard/twice.html', { beside: 'linked.html' }],
    ['round', { beside: 'round' }],
  ],
  cases: [
    ['guard/pages/o1.html', 'guard/pages/o1.html'],
    ['guard/pages/../pages/o1.html', 'guard/pages/o1.html'],
    ['guard/sym/../pages/o1.html', 'other/pages/o1.html'],
    ['guard/rel/../pages/o1.html', 'other/pages/o1.html'],
    ['guard/linked.html', 'other/pages/o1.html'],
    ['guard/twice.html', 'other/pages/o1.html'],
    ['guard/sym', 'other/deep'],
    ['guard/pages/absent.html', 'guard/pages/absent.html'],
    ['nowhere/at/all.html', 'nowhere/at/all.html'],
    ['round', 'round'],
  ],
}
