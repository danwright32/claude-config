// Text a person approves in a picker (#3321): the one check of whether Dan would read what an
// AskUserQuestion call hands the dialog as it is written. His answer covers text because he read
// it, so a guard that records his answer first puts the whole call through askFault and refuses a
// picker that fails, before he is asked anything. Built for the lesson picker in #3295 and moved
// here unchanged, so every guard is held to the same character classes, the same length and height
// limits and the same hidden markup: the dialog cuts every question at the same place whichever
// guard asks it, so there is one set of limits and no looser one for a guard whose text is long.
// Pure. Kept here once and copied byte for byte into each mod that asks it
// (hooks/mod-kit/shown.ts, which tools/check-mod-shared-parts.sh holds to this one, and which
// fails a mod that reads a picker's answer without calling askFault), since a mod cannot import
// another mod's files. The words "rule", "check line" and "lessons file" below are the lesson
// picker's, whose measurements these comments record.

/**
 * A line of the lessons file without its indentation: the spaces and tabs at its two ends, and
 * nothing else. The language's own trim also takes a byte order mark, a no break space and the line
 * and paragraph separators, so a check line carrying one of those at an end compared equal to the
 * line Dan read (security review of #3245).
 */
export const unindented = (s: string): string => s.replace(/^[ \t]+/, '').replace(/[ \t]+$/, '')

// What Dan cannot see (#3295). His answer in a picker covers text because he read it, so the text a
// picker shows him, and the entry written under his answer, hold no character that is drawn as
// nothing, that moves or hides the text around it, or that reads as a plain space and is not one.
// A rule is prose and quotes real text, so unlike a check line it is not held to ASCII: every
// letter, mark and symbol of any alphabet stands. What is refused is a class, by Unicode's own
// properties, so a character nobody listed is still in it:
// - every control but the newline (Cc: the tab, the carriage return, the escape that starts a
//   terminal sequence, the C1 controls),
// - every format character (Cf: the zero width ones, the bidirectional controls, the tag block, the
//   soft hyphen, the byte order mark),
// - private use, surrogate halves and code points no character is assigned to (Co, Cs, Cn; a
//   character newer than the engine's Unicode tables reads as unassigned, and is refused),
// - every space but the plain one, and the line and paragraph separators (Zs, Zl, Zp),
// - whatever else is drawn as nothing by default (Default_Ignorable_Code_Point: the variation
//   selectors, the Hangul fillers, the combining grapheme joiner), and the blank braille pattern,
//   which no property covers.
// Claude Code's own dialog puts a replacement mark over most of the same class (read in 2.1.328 on
// 2026-11-19), which shows Dan that something is there and not what, while the text written is the
// character itself. The class is written as property escapes and one code point by number, so the
// source holds none of the characters it refuses.
const UNSEEN = new RegExp(String.raw`[^\P{C}\n]|[^\P{Z} ]|\p{Default_Ignorable_Code_Point}|` + String.fromCodePoint(0x2800), 'u')

const within = (p: number, ...ranges: [number, number][]) => ranges.some(([from, to]) => p >= from && p <= to)

/** A refused character in words, for the session that must find it and reword: the commonest by name, the rest by kind. */
const unseenName = (c: string): string => {
  const p = c.codePointAt(0) ?? 0
  const named: Record<number, string> = {
    0x09: 'a tab',
    0x0d: 'a carriage return',
    0x1b: 'the escape character, which starts a terminal escape sequence',
    0xa0: 'a no break space',
    0xad: 'a soft hyphen',
    0x200b: 'a zero width space',
    0x200c: 'a zero width non joiner',
    0x200d: 'a zero width joiner',
    0x2028: 'a line separator',
    0x2029: 'a paragraph separator',
    0xfeff: 'a byte order mark',
  }
  const name = named[p]
  if (name !== undefined) return name
  if (p === 0x61c || within(p, [0x200e, 0x200f], [0x202a, 0x202e], [0x2066, 0x2069])) return 'a bidirectional control'
  if (within(p, [0xe0000, 0xe007f])) return 'a tag character'
  if (within(p, [0xfe00, 0xfe0f], [0xe0100, 0xe01ef])) return 'a variation selector'
  if (/\p{Cc}/u.test(c)) return 'a control character'
  if (/\p{Cf}/u.test(c)) return 'a format character, which is drawn as nothing'
  if (/\p{Co}/u.test(c)) return 'a private use character'
  if (/\p{Cs}/u.test(c)) return 'half of a surrogate pair'
  if (/\p{Cn}/u.test(c)) return 'a code point no character is assigned to'
  if (/\p{Zs}/u.test(c)) return 'a space that is not the plain one'
  return 'a character drawn as nothing'
}

/**
 * The first character of `s` Dan cannot see (the class above), or undefined when he can read all of
 * it: `at` is its place counted in characters from 1, `code` its code point, `what` its name or
 * kind, and `after` the visible text of its own line just before it, at most 24 characters, empty
 * at the start of a line.
 *
 * The spaces and tabs at the two ends of a line are the text's indentation and are not judged, as
 * around a check line (unindented): a wrapped rule is indented in the lessons file, by either. A tab
 * anywhere else is refused, since the dialog draws it as a space and the file would hold the tab.
 */
export const unseenIn = (s: string): { at: number; code: string; what: string; after: string } | undefined => {
  let start = 0
  for (const line of s.split('\n')) {
    const lead = /^[ \t]*/.exec(line)?.[0].length ?? 0
    const m = UNSEEN.exec(unindented(line))
    if (m) {
      const index = start + lead + m.index
      const code = (m[0].codePointAt(0) ?? 0).toString(16).toUpperCase().padStart(4, '0')
      return { at: Array.from(s.slice(0, index)).length + 1, code: `U+${code}`, what: unseenName(m[0]), after: Array.from(line.slice(0, lead + m.index).replace(/^[ \t]+/, '')).slice(-24).join('') }
    }
    start += line.length + 1
  }
  return undefined
}

// Markup (#3295, security review). Claude Code's typings for plugins say of the AskUserQuestion
// dialog "Markdown on those three alone", the desktop, VS Code and mobile surfaces (read in 2.1.328
// on 2026-11-19, not seen drawn), and the terminal draws a model's question as plain text. So what
// a surface drawing markdown or HTML does not draw as its text is refused wherever the picker is
// drawn (L648), as a class and not by its spellings:
// - "<" before a letter, "!", "?" or "/": a tag, whose name and attribute text are not drawn, a
//   comment, a declaration, a processing instruction, a CDATA section, an autolink;
// - "]" before "(" or "[": an inline link or an image, whose address and title are not drawn, and a
//   reference link; and "]:", a link definition or a footnote, which is not drawn at all. Every
//   link, image and definition needs one of the three pairs, whatever its label, address or title holds;
// - a character reference ("&nbsp;", "&#8203;"), drawn as another character, which can be one of
//   the class unseenIn refuses.
// Not in the class, by choice: marks that restyle text and hide none of it (emphasis, a heading, a
// list, a quote, a table, a backslash before punctuation), and whatever a surface adds beyond
// markdown and HTML (mathematics between dollar signs, say), which was not read.
const HTML_TAG = /<[A-Za-z!?\/]/
const MD_LINK = /\][(\[]/
const MD_DEFINITION = /\]:/
const CHAR_REFERENCE = /&(?:#[0-9]+|#[xX][0-9A-Fa-f]+|[A-Za-z][A-Za-z0-9]+);/
// The one link Claude Code's terminal dialog draws as its label alone (read in 2.1.328: a bracket
// pair before a parenthesis pair whose address starts file:///, in its own confirmations).
const FILE_LINK = /\]\(file:/i

/**
 * `s` with the text inside each code span replaced by filler of the same length, so a place in the
 * result is the same place in `s`; or `s` itself when it holds no span every reading agrees on.
 *
 * A surface that draws markdown draws the text of a code span as written, and the terminal draws
 * it plain with its backticks, so markup inside one hides nothing, and code is how a rule names a
 * tag, a placeholder or a call on an indexed value (measured 2026-11-19: of the 895 rules in the
 * lessons file, the one holding any of the class, L731, holds it in a code span). Spans are paired
 * as CommonMark pairs them, a run of backticks closed by the next run of the same length, and read
 * strictly, toward judging the text (L648), because a span this reads and a surface does not is a
 * way to hide words:
 * - within one line only, and when any run in the whole text has no partner on its own line no
 *   span is taken anywhere: a span a surface closes on a later line pairs the runs after it another way;
 * - none anywhere when a backslash stands before a backtick, which a surface reads as a plain backtick;
 * - a span holding "|" is not taken, since a table splits its row into cells at every "|" before
 *   any code span is made out.
 * A link definition is made out before any code span too, so "]:" is judged in the text as it
 * stands (markupIn), never here.
 */
const outsideCode = (s: string): string => {
  if (!s.includes('`') || s.includes('\\`')) return s
  const out: string[] = []
  for (const line of s.split('\n')) {
    const runs = [...line.matchAll(/`+/g)]
    let masked = ''
    let done = 0
    for (let i = 0; i < runs.length; i++) {
      const open = runs[i]
      const j = runs.findIndex((r, k) => k > i && r[0].length === open?.[0].length)
      const close = runs[j]
      if (open === undefined || close === undefined) return s
      const from = (open.index ?? 0) + open[0].length
      const to = close.index ?? 0
      const inside = line.slice(from, to)
      masked += line.slice(done, from) + (inside.includes('|') ? inside : 'x'.repeat(inside.length))
      done = to
      i = j
    }
    out.push(masked + line.slice(done))
  }
  return out.join('\n')
}

const CODE_STANDS = '. Code in backticks on one line is drawn as written, so quote it that way or reword it (a span holding "|" or "]:" is still judged, since a table or a link definition is made out before any code is)'

/**
 * The first markup in `s` that a surface drawing markdown or HTML would not draw as its text (the
 * class above), in words for the session that sent it, or undefined. Text inside a code span is
 * not judged (outsideCode), but for a link definition and a link to a file.
 */
const markupIn = (s: string): string | undefined => {
  const code = outsideCode(s)
  const kinds: [RegExp, string, string][] = [
    [HTML_TAG, code, `which a surface that draws HTML takes for a tag or a comment and does not draw${CODE_STANDS}`],
    [MD_LINK, code, `which a surface that draws markdown takes for a link, an image or a link definition and draws as less than its text${CODE_STANDS}`],
    [MD_DEFINITION, s, `which a surface that draws markdown takes for a link, an image or a link definition and draws as less than its text${CODE_STANDS}`],
    [CHAR_REFERENCE, code, `which a surface that draws markdown draws as another character${CODE_STANDS}`],
    [FILE_LINK, s, 'a link to a file, which the terminal dialog can draw as its label alone'],
  ]
  let first: { index: number; shown: string; why: string } | undefined
  for (const [re, text, why] of kinds) {
    const m = re.exec(text)
    if (!m || (first !== undefined && first.index <= m.index)) continue
    // A tag and a link are shown up to the next white space, the rest as they matched.
    const shown = re === HTML_TAG || re === MD_LINK ? (/^\S{1,30}/.exec(s.slice(m.index))?.[0] ?? m[0]) : s.slice(m.index, m.index + m[0].length)
    first = { index: m.index, shown, why }
  }
  if (first === undefined) return undefined
  return `it holds ${JSON.stringify(first.shown)} at character ${Array.from(s.slice(0, first.index)).length + 1}, ${first.why}`
}

/**
 * The longest text a picker of this mod's hands the dialog, in UTF-16 code units, the unit the
 * dialog cuts in. Dan answers for text he read, and Claude Code's dialog cuts a question at 2,000
 * of these and ends it with an ellipsis (read in 2.1.328 on 2026-11-19: the question is sliced to
 * 2,000 before it is drawn), so a rule or a check line past the cut was approved unread. The cap
 * sits under the cut with room for a surface that shows less. Measured the same day: the longest
 * rule in the lessons file was 565 and a check line is at most MAX_CHECK, and of the picker calls
 * in the transcripts this Mac kept, the longest lesson question of 9 was 753 and the longest memory
 * question of 177 was 462.
 */
export const MAX_QUESTION = 1500

/**
 * The width text above a picker's answers is wrapped at when its rows are counted (rowsAt): 80
 * columns, which is what Apple Terminal opens at (its Basic profile, this Mac's default on
 * 2026-11-19, sets no size of its own), less the 4 cells Claude Code's dialog keeps back from the
 * boxes it draws (read in 2.1.328: `columns - 4`). A wider window wraps less, so rows counted here
 * are the most a window of 80 columns or more draws.
 */
export const QUESTION_COLUMNS = 76

/**
 * The most rows the text above a picker's answers may take, wrapped at QUESTION_COLUMNS (security
 * review of #3295: a question was held to MAX_QUESTION and to no number of rows, so a rule, 1,200
 * newlines and then another sentence was asked and approved with the rule 1,200 rows above the
 * answers). Claude Code's dialog neither cuts nor scrolls a tall question (read in 2.1.328: the
 * row limit it is handed locks a least height and nothing more; not seen drawn), so whatever does
 * not fit the window is above its top edge.
 *
 * 20 is what MAX_QUESTION already allows running prose at that width (1,500 / 76 rounds up to
 * 20), so this takes nothing from a question the length cap let through as prose, and stops the
 * tall and thin one. It bounds how far above the answers a word can stand. It does not put the
 * whole question in view: with the dialog's own rows (about 16 with three answers, an estimate
 * from the dialog as drawn, not read row by row) a question at the cap fills a window of 36 rows,
 * and a window of 24 shows its last 8 or so.
 */
export const MAX_QUESTION_ROWS = 20

/**
 * The most rows past MAX_QUESTION_ROWS a caller may give one question (the `spare` of shownFault
 * and askFault): the most biggerSpareRows in hooks/biggerisbetter.ts answers, one for the second
 * row of a line saying what a ceiling rests on and one for the second row of a line giving a
 * reason (#4178). It bounds what the check takes and says nothing of what a picker uses: a caller
 * may hold its own picker to fewer rows. Held here, so no caller can hand the check a larger
 * number, and anything that is no whole number above zero gives none.
 */
export const MAX_SPARE_ROWS = 2
const spareRows = (spare: unknown): number => (typeof spare === 'number' && Number.isInteger(spare) && spare > 0 ? Math.min(spare, MAX_SPARE_ROWS) : 0)

const BOX_DRAWING_FIRST = 0x2500
const BOX_DRAWING_LAST = 0x257f
const columnsOf = (code: number): number => (code <= 0x7e || (code >= BOX_DRAWING_FIRST && code <= BOX_DRAWING_LAST) ? 1 : 2)

/**
 * The columns `s` takes on one row, by the widths rowsAt counts rows with, so text laid out in
 * columns by this count is counted by rowsAt as it was laid out.
 */
export const columnsIn = (s: string): number => {
  let width = 0
  for (const c of s) width += c === '\t' ? 8 : columnsOf(c.codePointAt(0) ?? 0)
  return width
}

/**
 * The rows `s` takes in a window `columns` wide: one for each line, and one more each time a line
 * runs past the width, words kept whole where they fit. Counted toward more rows wherever a
 * terminal could differ (L648): a character outside ASCII takes two columns, as the widest do; a
 * tab takes eight; spaces are never dropped at a wrap; and a word that does not fit starts a row.
 * Box drawing (U+2500 to U+257F) is the one block past ASCII counted at one column: a terminal
 * draws it one cell wide, and a rule across the window counted at two would be counted as two rows
 * where one is drawn (#4364).
 */
export const rowsAt = (s: string, columns: number = QUESTION_COLUMNS): number => {
  let rows = 0
  for (const line of s.split('\n')) {
    rows++
    let col = 0
    for (const piece of line.split(/( +)/)) {
      const width = columnsIn(piece)
      // A word that does not fit beside what the row holds starts the next; spaces fill on.
      if (col > 0 && col + width > columns && !piece.startsWith(' ')) {
        rows++
        col = 0
      }
      const more = Math.max(0, Math.ceil((col + width) / columns) - 1)
      rows += more
      col = col + width - more * columns
    }
  }
  return rows
}

const tooTall = (rows: number, limit: number = MAX_QUESTION_ROWS): string =>
  `it takes ${rows} rows in a window ${QUESTION_COLUMNS} columns wide, and text is asked only up to ${limit} rows, so that no part of it is far above the answers`

const BLANK = /^[ \t]*$/

// Text laid out for a fixed width font (#4501, #4512). A question is read in the terminal and in
// the phone app, which shows the same text in a proportional font about 30 letters wide: text set
// in columns by runs of spaces drifts apart there, and a rule drawn across the terminal wraps
// into several rows. What counts as either is read in one place, laidOut, by the check of a
// picker here (askFault) and by tools/check-mod-question-layout.sh, which hands it each text a
// mod's source writes out (tools/lib/question-text.mjs), so the two cannot come to disagree.

/**
 * The most characters a line drawn only to separate may hold on the narrowest surface a question
 * is read on. A rule's character is drawn about twice as wide as a letter there: 15 box drawing
 * characters filled the row that held 31 letters (measured on 2026-12-05 from a screenshot of the
 * phone app, #4501), and 12 leaves room for a larger text size.
 */
export const NARROW_RULE = 12

/** A fact on one line: its name, a colon and its value. */
export const labeled = (name: string, value: string): string => `${name}: ${value}`

/** Where text is laid out for a fixed width font: the line, counted from 1, and how. */
export type LaidOut = { what: 'columns'; line: number } | { what: 'rule'; line: number; length: number }

const NO_LETTER = /^[^\p{L}\p{N}]*$/u
const ENDS_CLAUSE = /[.!?,;:]$/
const LONG_RULE = new RegExp(`([^\\p{L}\\p{N}\\s])\\1{${NARROW_RULE},}`, 'u')
// A name the caller shows is its own to show, so nothing inside one is read as layout. Each
// character of it becomes a letter, which keeps every other character of the text at its place.
const namesAside = (s: string, keep: readonly string[]): string => keep.filter(name => name !== '').reduce((t, name) => t.split(name).join(name.replace(/[^\n]/g, 'x')), s)

// One line as it is laid out: how far it is set in, the texts a run of two or more spaces sets
// apart with where each starts, the length of a rule past the limit (0 with none), and whether the
// line holds no letter or digit, which is a line drawn only to separate.
type LineRead = { indent: number; cells: { at: number; text: string }[]; rule: number; marks: boolean }
const lineRead = (line: string, aside: string): LineRead => {
  const indent = aside.length - aside.replace(/^ +/, '').length
  const end = aside.replace(/ +$/, '').length
  const cells: { at: number; text: string }[] = []
  let at = indent
  for (const gap of aside.slice(indent, end).matchAll(/ {2,}/g)) {
    const stop = indent + (gap.index ?? 0)
    cells.push({ at, text: line.slice(at, stop) })
    at = stop + gap[0].length
  }
  if (end > at) cells.push({ at, text: line.slice(at, end) })
  const rule = LONG_RULE.exec(aside)
  return { indent, cells, rule: rule === null ? 0 : [...rule[0]].length, marks: end > indent && NO_LETTER.test(aside) }
}
const linesRead = (s: string, keep: readonly string[]): LineRead[] => {
  const aside = namesAside(s, keep).split('\n')
  return s.split('\n').map((line, k) => lineRead(line, aside[k] ?? line))
}

/**
 * The first line of `s` laid out for a fixed width font, or undefined when none is: a line holding
 * one character that is no letter, digit or space more than NARROW_RULE times running (a rule), or
 * a run of two or more spaces between two characters that are not spaces (text set in columns).
 * Spaces at the start of a line set nothing in a column. `keep` are names the caller shows as they
 * are (a file's), and nothing inside one is counted.
 */
export const laidOut = (s: string, keep: readonly string[] = []): LaidOut | undefined => {
  const read = linesRead(s, keep)
  for (let k = 0; k < read.length; k++) {
    const line = read[k] as LineRead
    if (line.rule > 0) return { what: 'rule', line: k + 1, length: line.rule }
    if (line.cells.length > 1) return { what: 'columns', line: k + 1 }
  }
  return undefined
}

const CANNOT_REDRAW =
  'so it cannot be redrawn as labeled lines: write each fact as a label, a colon and its value on a line of its own, since the phone app shows a question in a font where spaces line nothing up and a long rule wraps'
// Spacing typed into prose, which sets no column: each text before the last ends a sentence or a
// clause, or is a mark alone (a list's number or bullet).
const typedSpacing = (line: LineRead): boolean => line.cells.slice(0, -1).every(cell => ENDS_CLAUSE.test(cell.text) || NO_LETTER.test(cell.text))
const isRow = (line: LineRead): boolean => line.cells.length > 1 && line.rule === 0 && !line.marks && !typedSpacing(line)
const GAP = Symbol('a blank line of the redraw')

/**
 * `s` redrawn so nothing in it is laid out for a fixed width font (laidOut), or why it cannot be.
 * Text with nothing to redraw is handed back as it is, the same string. What is redrawn:
 * - rows of two texts each, one under the other, become a label, a colon and the value;
 * - rows of three or more under a first row that names them (a name for every text, or for every
 *   text but the first where it is set in from the left) become, for each row, its first text on a
 *   line of its own and a name, a colon and the text for each of the others, with a blank line
 *   between rows, which is how questionlayout.ts draws a fact two versions each say;
 * - a line set in under a row to where one of the row's texts starts carries that text on;
 * - a line of marks alone that holds a rule past NARROW_RULE or stands between two rows is taken
 *   out, with one blank line where it stood and none at either end;
 * - a run of spaces that sets no column (after the end of a sentence or a clause, after a list's
 *   mark, or in a line no row stands beside) becomes one space, so no colon is put into prose.
 * What cannot be redrawn, each said with its line: a rule past the limit beside words, rows that
 * do not each hold as many texts as the row naming them, and a line set in under a row where none
 * of its texts starts. `keep` is as for laidOut. Redrawing a redrawn text changes nothing.
 */
export const relaid = (s: string, keep: readonly string[] = []): { text: string } | { fault: string } => {
  const lines = s.split('\n')
  const read = linesRead(s, keep)
  if (!read.some(line => line.rule > 0 || line.cells.length > 1)) return { text: s }
  const besideWords = (k: number): { fault: string } => ({ fault: `line ${k + 1} of it holds a rule of ${(read[k] as LineRead).rule} characters beside words, and a rule is at most ${NARROW_RULE}, ${CANNOT_REDRAW}` })
  // The line with one space for each run, set in as far as it was: the start of a line sets no column.
  const closedUp = (at: number): string => `${(lines[at] as string).slice(0, (read[at] as LineRead).indent)}${(read[at] as LineRead).cells.map(cell => cell.text).join(' ')}`
  const out: (string | typeof GAP)[] = []
  let k = 0
  while (k < lines.length) {
    const line = read[k] as LineRead
    if (line.rule > 0 && !line.marks) return besideWords(k)
    if (line.marks && (line.rule > 0 || line.cells.length > 1)) {
      out.push(GAP)
      k++
      continue
    }
    if (!isRow(line)) {
      out.push(line.cells.length > 1 ? closedUp(k) : (lines[k] as string))
      k++
      continue
    }
    const rows: { at: number; cells: string[]; starts: number[] }[] = []
    let carried = false
    let j = k
    while (j < lines.length) {
      const next = read[j] as LineRead
      if (next.rule > 0 && !next.marks) return besideWords(j)
      if (isRow(next)) {
        rows.push({ at: j, cells: next.cells.map(cell => cell.text), starts: next.cells.map(cell => cell.at) })
        j++
        continue
      }
      if (next.marks) {
        let after = j
        while (after < lines.length && (read[after] as LineRead).marks) after++
        if (after === lines.length || !isRow(read[after] as LineRead)) break
        j = after
        continue
      }
      const last = rows[rows.length - 1] as { cells: string[]; starts: number[] }
      if (next.cells.length !== 1 || next.indent < (last.starts[1] as number)) break
      const which = last.starts.indexOf(next.indent)
      if (which < 0) return { fault: `line ${j + 1} of it is set in under a row of columns at a place where none of the row's texts starts, so which text it carries on cannot be told, ${CANNOT_REDRAW}` }
      last.cells[which] = `${last.cells[which]} ${(next.cells[0] as { text: string }).text}`
      carried = true
      j++
    }
    const head = rows[0] as { at: number; cells: string[] }
    const body = rows.slice(1)
    if (body.length === 0 && !carried) out.push(closedUp(k))
    else if (rows.every(row => row.cells.length === 2)) out.push(...rows.map(row => labeled((row.cells[0] as string).replace(/\s*:$/, ''), row.cells[1] as string)))
    else {
      const width = body[0]?.cells.length ?? 0
      const names = head.cells.length === width ? head.cells.slice(1) : head.cells.length === width - 1 && (read[head.at] as LineRead).indent > 0 ? head.cells : undefined
      if (width < 3 || names === undefined || body.some(row => row.cells.length !== width))
        return { fault: `lines ${k + 1} to ${j} of it set text in columns by runs of spaces, and those rows do not each hold as many texts as the first, which names them, ${CANNOT_REDRAW}` }
      for (const row of body) out.push(GAP, row.cells[0] as string, ...names.map((name, n) => labeled(name.replace(/\s*:$/, ''), row.cells[n + 1] as string)))
      out.push(GAP)
    }
    k = j
  }
  // A blank line of the redraw's own never stands beside another blank line or at either end: a
  // run of blank lines pushes what stands above it away from the answers.
  const drawn: string[] = []
  for (let n = 0; n < out.length; ) {
    let end = n
    while (end < out.length && (out[end] === GAP || BLANK.test(out[end] as string))) end++
    if (end === n) {
      drawn.push(out[n++] as string)
      continue
    }
    const run = out.slice(n, end)
    const kept = run.filter((v): v is string => v !== GAP)
    if (kept.length === run.length || n === 0 || end === out.length) drawn.push(...kept)
    else drawn.push('')
    n = end
  }
  const text = drawn.join('\n')
  return { text }
}

/**
 * A question as it is asked: redrawn where it was laid out for a fixed width font (relaid), and as
 * it was handed over where there is nothing to redraw or it cannot be redrawn, which askFault then
 * refuses with why. A guard that sends a picker on puts its question through this first, so what
 * Dan answers is what the check judged. `keep` is as for laidOut.
 */
export const drawnQuestion = (s: string, keep: readonly string[] = []): string => {
  const drawn = relaid(s, keep)
  return 'fault' in drawn ? s : drawn.text
}

/**
 * Why Dan would not read text as it is written, in words for the session that sent it, or undefined
 * when he would (#3295). The one function every text a picker hands the dialog is judged by: the
 * rule, the question, and each field beside it (askFault). The first found of:
 * - a character he cannot see (unseenIn), named by its code point and its place;
 * - more than MAX_QUESTION code units, past which the dialog cuts;
 * - markup a surface other than the terminal hides or redraws (markupIn), in the text as it is
 *   sent and with its bold marks dropped, which is how a rule is stored, compared and written
 *   (ruleText): marks set inside "<!--" or between a link's two halves once let both be written whole;
 * - two blank lines one after the other, which push what stands above them away from the answers
 *   (one blank line between paragraphs is how a question is laid out);
 * - more than MAX_QUESTION_ROWS rows (rowsAt), or that many and `spare` more where a caller gives
 *   the text any (at most MAX_SPARE_ROWS).
 * A place is counted in characters, which are code points, and a length in UTF-16 code units, each
 * under its own name.
 *
 * Measured 2026-11-19 over the 895 rules of the lessons file and the 186 picker calls in the
 * transcripts this Mac kept: none is refused.
 */
export const shownFault = (s: string, spare: number = 0): string | undefined => {
  const unseen = unseenIn(s)
  if (unseen) return `character ${unseen.at} of it is ${unseen.code}, ${unseen.what}, ${unseen.after ? `right after ${JSON.stringify(unseen.after)}` : 'at the start of its line'}`
  if (s.length > MAX_QUESTION) return `it is ${s.length} UTF-16 code units, and the dialog shows text whole only up to ${MAX_QUESTION}`
  const markup = markupIn(s)
  if (markup !== undefined) return markup
  const stored = s.replace(/\*\*/g, '')
  const unmarked = stored === s ? undefined : markupIn(stored)
  if (unmarked !== undefined) return `with its bold marks dropped, as it is stored, ${unmarked}`
  const lines = s.split('\n')
  const second = lines.findIndex((l, k) => k > 0 && BLANK.test(l) && BLANK.test(lines[k - 1] ?? 'x'))
  if (second !== -1) return `lines ${second} and ${second + 1} of it are both blank, and a run of blank lines pushes what stands above it away from the answers`
  const rows = rowsAt(s)
  const limit = MAX_QUESTION_ROWS + spareRows(spare)
  return rows > limit ? tooTall(rows, limit) : undefined
}

// The fields of an AskUserQuestion call that are never drawn: the engine's own, the metadata (its
// rule, its check line and its SHORT line have their own checks, and its source is for analytics alone), and
// answers already filled in, which are refused whatever they hold.
const NOT_DRAWN = new Set(['tool', 'tool_use_id', 'agentId', 'requestMeta', 'metadata', 'answers'])
// The fields of a question that are the dialog's own rows, the chip over it and the answers under
// it: judged like any text, and not counted with the rows above the answers.
const DIALOG_ROWS = new Set(['header', 'options', 'multiSelect'])

/**
 * Why a picker's call would not reach Dan as written, as what is at fault and why (shownFault), or
 * undefined. Every text the call hands the dialog is judged, in whatever field and however deep
 * (security review of #3295: a title, a description and a placeholder beside the question went to
 * the dialog unjudged), so it is given the call as the dialog will get it, with the mod's own
 * header and answers in place. The rows of everything above the answers are counted together, so
 * a description cannot add the rows a question may not take.
 *
 * The first question is judged as it is asked, which is redrawn where it was laid out for a fixed
 * width font (drawnQuestion, which a guard that sends the call on puts the question through first):
 * its rows are the redrawn text's, and one that cannot be redrawn is refused with why (#4512; Dan,
 * 2026-12-05: "Redraw it, refuse if it can't").
 *
 * `files` are the names the save is for. A file's own name is the mod's to show, in the question
 * and in the answers, so one that would itself be refused is set aside before the text around it
 * is judged, or its save could never be asked about at all (L665).
 *
 * `spare` is the rows the question, and so the rows counted together, may take past
 * MAX_QUESTION_ROWS: none unless the caller gives some, and never more than MAX_SPARE_ROWS. Every
 * other text of the call is held to MAX_QUESTION_ROWS by itself whatever is given.
 *
 * A call of several questions is judged one question at a time. The dialog draws one question of
 * a call at a time, each above its own answers (read in Claude Code 2.1.337 on 2026-12-06: it
 * keeps a current question, moves to the next and the one before, and ends on a screen that
 * reviews the answers; not seen drawn). So each question is held to the rows of one screen with
 * the fields beside it, a later one named by its place ("Question 2"), and none adds its rows to
 * another. A field of the call itself is counted with the first question, and `spare` is the first
 * question's alone.
 */
export const askFault = (ask: Record<string, unknown>, files: readonly string[] = [], spare: number = 0): { what: string; fault: string } | undefined => {
  const odd = files.filter(f => f !== '' && shownFault(f) !== undefined)
  const aside = (text: string) => odd.reduce((t, f) => t.split(f).join('x'.repeat(f.length)), text)
  const texts = (v: unknown): string[] => (typeof v === 'string' ? [v] : Array.isArray(v) ? v.flatMap(texts) : typeof v === 'object' && v !== null ? Object.values(v).flatMap(texts) : [])
  const list: unknown[] = Array.isArray(ask.questions) ? ask.questions : []
  // A later entry that is no question is text of the call, judged with the call's own fields.
  const later = (q: unknown): q is Record<string, unknown> => typeof q === 'object' && q !== null && !Array.isArray(q)
  for (let k = 0; k < Math.max(list.length, 1); k++) {
    const entry = list[k]
    if (k > 0 && !later(entry)) continue
    const one = typeof entry === 'object' && entry !== null ? (entry as Record<string, unknown>) : {}
    const what = k === 0 ? 'The question' : `Question ${k + 1}`
    const own = k === 0 ? spare : 0
    const handed = typeof one.question === 'string' ? one.question : ''
    // A later question is judged as handed, since a guard that sends a picker on redraws only the first.
    const drawn: { text: string } | { fault: string } = k === 0 ? relaid(handed, files) : { text: handed }
    if ('fault' in drawn) return { what, fault: drawn.fault }
    const question = aside(drawn.text)
    const fault = shownFault(question, own)
    if (fault !== undefined) return { what, fault: drawn.text === handed ? fault : `once redrawn, ${fault}` }
    let rows = rowsAt(question)
    const judged = (named: string, v: unknown, counted: boolean): { what: string; fault: string } | undefined => {
      for (const text of texts(v).map(aside)) {
        const why = shownFault(text)
        if (why !== undefined) return { what: named, fault: why }
        if (counted) rows += rowsAt(text)
      }
      return undefined
    }
    for (const [f, v] of Object.entries(one)) {
      const bad = f === 'question' ? undefined : judged(`Field ${JSON.stringify(f)} of ${k === 0 ? 'the question' : `question ${k + 1}`}`, v, !DIALOG_ROWS.has(f))
      if (bad !== undefined) return bad
    }
    if (k === 0)
      for (const [f, v] of Object.entries(ask)) {
        const bad = NOT_DRAWN.has(f) ? undefined : judged(`Field ${JSON.stringify(f)}`, f === 'questions' && Array.isArray(v) ? v.slice(1).filter(q => !later(q)) : v, true)
        if (bad !== undefined) return bad
      }
    const limit = MAX_QUESTION_ROWS + spareRows(own)
    if (rows > limit) return { what, fault: `with the other text sent beside it, ${tooTall(rows, limit)}` }
  }
  return undefined
}
