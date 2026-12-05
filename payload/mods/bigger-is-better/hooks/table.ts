// How the text of a question the guard asks Dan is drawn: a fact with its label in a column of its
// own, the table that sets the version asked for beside the bigger one, the rule between facts,
// the recommendation under them, and the answers' labels. A question drawn from these lays a fact
// out the one way, whichever caller draws it; a caller that words a line itself is not held to it.
//
// Pure, and it words nothing: a caller hands it the label and the value, and it places them.
//
// A caller can rely on: no row it draws being wider than the dialog gives a question
// (QUESTION_COLUMNS), whatever the words; widths being counted as mod-kit's rowsAt counts them, so
// the rows drawn are the rows counted; a line break inside a label or a value being drawn as a
// space; and a fact handed over as rows standing exactly as it was handed.

import { REASON_LINE } from './mod-kit/biggerisbetter.ts'
import { QUESTION_COLUMNS, columnsIn } from './mod-kit/shown.ts'

/** The column a fact's label stands in, the gap after it included. */
export const LABEL_COLUMNS = 16
/** The column of the version Dan asked for, in the table of two versions. */
export const ASKED_COLUMNS = 26
const GAP_COLUMNS = 2
/** The column of the bigger version: what the dialog's width leaves. */
export const BIGGER_COLUMNS = QUESTION_COLUMNS - LABEL_COLUMNS - ASKED_COLUMNS - GAP_COLUMNS
const VALUE_COLUMNS = QUESTION_COLUMNS - LABEL_COLUMNS
const BOX_DRAWING_HORIZONTAL = '─'
/** The line between two facts, and above the recommendation: box drawing across the question's width. */
export const RULE = BOX_DRAWING_HORIZONTAL.repeat(QUESTION_COLUMNS)
/** What the label of the recommended answer ends with, so a pick of it is recognized by its label. */
export const RECOMMENDED_MARK = ' (Recommended)'
/** The names the two versions are shown under. */
export const ASKED_NAME = 'As asked'
export const BIGGER_NAME = 'Bigger'
// What follows a value that is the same in both versions, shown once across both columns.
const FOR_BOTH = ' for both'

/** One fact of a question: its rows, as the dialog shows them. A rule stands between two facts. */
export type Fact = readonly string[]
/** What one cell holds: words, wrapped to the cell's width, or a list whose entries each start a row. */
export type Cell = string | readonly string[]
/** One row of the table of two versions. */
export type VersionRow = { label: string; asked: Cell; bigger: Cell }

const flat = (s: string): string => s.replace(/\s+/g, ' ').trim()
const pad = (s: string, columns: number): string => `${s}${' '.repeat(Math.max(0, columns - columnsIn(s)))}`

// Words as rows of at most `columns` columns: a word kept whole where it fits beside what the row
// holds, and one wider than a row split across rows.
const wrapped = (text: string, columns: number): string[] => {
  const rows = ['']
  let col = 0
  const next = () => {
    rows.push('')
    col = 0
  }
  for (const piece of flat(text).split(/( +)/)) {
    if (piece === '') continue
    if (col > 0 && col + columnsIn(piece) > columns && !piece.startsWith(' ')) next()
    for (const c of piece) {
      const width = columnsIn(c)
      if (col + width > columns) next()
      rows[rows.length - 1] += c
      col += width
    }
  }
  return rows.map(r => r.trim())
}

const cellRows = (cell: Cell, columns: number): string[] => (typeof cell === 'string' ? wrapped(cell, columns) : cell.flatMap(entry => wrapped(entry, columns)))
const cellText = (cell: Cell): string => flat(typeof cell === 'string' ? cell : cell.join(' '))

// A label too long for its column breaks before its parenthesis, so a figure both versions share
// stands under the label and out of the cells.
const labelRows = (label: string): string[] => {
  const text = flat(label)
  const columns = LABEL_COLUMNS - GAP_COLUMNS
  const paren = text.indexOf(' (')
  return columnsIn(text) > columns && paren > 0 ? [...wrapped(text.slice(0, paren), columns), ...wrapped(text.slice(paren + 1), columns)] : wrapped(text, columns)
}

// Columns set beside each other, each padded to its width and the last left as long as it is.
const beside = (columns: readonly { rows: readonly string[]; width: number }[]): string[] =>
  Array.from({ length: Math.max(...columns.map(c => c.rows.length)) }, (_, i) =>
    columns
      .map((c, at) => (at === columns.length - 1 ? (c.rows[i] ?? '') : pad(c.rows[i] ?? '', c.width)))
      .join('')
      .trimEnd(),
  )

/** A fact with no label: its words across the question's width, running on under themselves. */
export const plainFact = (text: string): Fact => wrapped(text, QUESTION_COLUMNS)

/** A fact with a label: the label in its column, and its value beside it, running on under itself. */
export const labeledFact = (label: string, value: Cell): Fact =>
  beside([
    { rows: labelRows(label), width: LABEL_COLUMNS },
    { rows: cellRows(value, VALUE_COLUMNS), width: VALUE_COLUMNS },
  ])

const NAMES_ROW = beside([
  { rows: [''], width: LABEL_COLUMNS },
  { rows: [ASKED_NAME], width: ASKED_COLUMNS + GAP_COLUMNS },
  { rows: [BIGGER_NAME], width: BIGGER_COLUMNS },
])

const versionRows = (r: VersionRow): Fact =>
  cellText(r.asked) === cellText(r.bigger)
    ? labeledFact(r.label, `${cellText(r.asked)}${FOR_BOTH}`)
    : beside([
        { rows: labelRows(r.label), width: LABEL_COLUMNS },
        { rows: cellRows(r.asked, ASKED_COLUMNS), width: ASKED_COLUMNS + GAP_COLUMNS },
        { rows: cellRows(r.bigger, BIGGER_COLUMNS), width: BIGGER_COLUMNS },
      ])

/**
 * The rows each part of one row of the table takes as versionsFact draws it: its label, and each
 * version's cell, which are one cell across both columns where the two read the same.
 */
export const versionRowRows = (r: VersionRow): { label: number; asked: number; bigger: number } => {
  const label = labelRows(r.label).length
  if (cellText(r.asked) !== cellText(r.bigger)) return { label, asked: cellRows(r.asked, ASKED_COLUMNS).length, bigger: cellRows(r.bigger, BIGGER_COLUMNS).length }
  const both = cellRows(`${cellText(r.asked)}${FOR_BOTH}`, VALUE_COLUMNS).length
  return { label, asked: both, bigger: both }
}

/**
 * The table of two versions, as one fact: a row naming the two columns, then a row for each fact in
 * the order handed over, with a rule between each two. A fact that reads the same in both versions
 * is shown once, across both columns.
 */
export const versionsFact = (rows: readonly VersionRow[]): Fact => [...NAMES_ROW, ...rows.flatMap((r, i) => [...(i > 0 ? [RULE] : []), ...versionRows(r)])]

/** The line a question ends on: the recommended answer's label and the reason for it. */
export const recommendLine = (label: string, why: string): string => `${REASON_LINE}${label}. ${why}`

/**
 * The text of a question: what Dan typed and the reply to it, where there is any (`lead`); the
 * sentence that asks; each fact; then a rule, a blank line and the recommendation. A rule stands
 * between each two of the parts above the recommendation.
 */
export const questionText = (q: { lead?: readonly string[]; sentence?: string; facts: readonly Fact[]; recommend: { label: string; why: string } }): string => {
  const parts = [q.lead ?? [], q.sentence === undefined ? [] : [q.sentence], ...q.facts].filter(p => p.length > 0)
  return [...parts.flatMap(p => [...p, RULE]), ...(parts.length > 0 ? [''] : []), recommendLine(q.recommend.label, q.recommend.why)].join('\n')
}

/** The answers with the recommended one first, and the others in the order handed over. */
export const recommendedFirst = <A extends { chose: string }>(answers: readonly A[], recommended?: string): A[] => [
  ...answers.filter(a => a.chose === recommended),
  ...answers.filter(a => a.chose !== recommended),
]

/** The label an answer is shown under: its own, the recommended one's with its mark. */
export const shownLabel = (a: { chose: string; label: string }, recommended?: string): string => (a.chose === recommended ? `${a.label}${RECOMMENDED_MARK}` : a.label)

/** The labels of a question's answers as the dialog lists them: the recommended one first and marked. */
export const answerLabels = (answers: readonly { chose: string; label: string }[], recommended?: string): string[] => recommendedFirst(answers, recommended).map(a => shownLabel(a, recommended))
