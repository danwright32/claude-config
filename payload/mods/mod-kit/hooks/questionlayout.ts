// How the text above a picker's answers is laid out, for every guard that asks Dan a question: a
// fact with its label, two versions of a fact each on a line of its own under the fact's label,
// the parts of a question with a blank line between them, the recommendation last, and the
// answers' labels.
//
// A question is read in the terminal, in a fixed width font, and in the phone app, which shows the
// same text in a proportional font about NARROW_COLUMNS letters wide. Text placed by counting
// spaces lines up only in the first, and a rule drawn across the terminal wraps into several rows
// in the second (#4501). So a line here is a label alone, or a name, a colon and a value, and each
// surface wraps it for itself. A question too tall for the terminal's rows drawn that way joins
// each label to its lines, then closes its facts up (questionText).
//
// Pure, and it words nothing but the names below: a caller hands it each label and value.
//
// A caller can rely on: no line of a fact, a lead or a sentence it hands back holding a run of
// spaces, or a space at its start or end, whatever it was handed; no line drawn only to separate; one blank line, never two, between
// two parts of a question, and none between two facts where the question closed up to fit its
// rows; and a line break inside a label, a value or a line handed over being drawn as a space.
// The reason for the recommendation is drawn as it is handed over.
//
// Kept here once and copied byte for byte into each mod that asks
// (hooks/mod-kit/questionlayout.ts, which tools/check-mod-shared-parts.sh holds to this one),
// since a mod cannot import another mod's files. tools/check-mod-question-layout.sh fails a mod
// that pads text into columns or draws a rule wider than NARROW_RULE itself, and a question that
// reaches a picker laid out that way is redrawn into these lines when it is asked (relaid in
// shown.ts, which holds the one reading of what a column and a rule are).

import { NARROW_RULE, labeled, rowsAt } from './shown.ts'

/**
 * The letters a row of the narrowest surface shows, which every word the layout adds must fit: the
 * phone app drew 31 to 32 letters a row (measured on 2026-12-05 from a screenshot of the phone app,
 * #4501), and 30 leaves room for a wider letter.
 */
export const NARROW_COLUMNS = 30

/**
 * The most characters a line drawn only to separate may hold on that surface, kept in shown.ts
 * beside the reading of a rule and handed on here for the layout's callers. The layout draws none.
 */
export { NARROW_RULE }

/** What the label of the recommended answer ends with, so a pick of it is recognized by its label. */
export const RECOMMENDED_MARK = ' (Recommended)'
/** How the line for the recommendation begins: this, the answer recommended, a full stop and the reason. */
export const RECOMMEND_LINE = 'Recommended: '
/** The name a fact is said under once, where it reads the same in both versions. */
export const BOTH_NAME = 'Both'

/** A fact of one or more lines, drawn as they are handed over. */
export type Lines = readonly string[]
/**
 * A fact two versions each say, at the two ways it is drawn: `apart`, its label on a line of its
 * own and a line for each version under it, and `joined`, the label at the start of each version's
 * line. Made by comparedFact.
 */
export type Compared = { apart: Lines; joined: Lines }
/** One fact of a question. A blank line stands between two facts, where the question's rows allow it. */
export type Fact = Lines | Compared
/** What a fact says: words, or a list, whose entries are set on one line with LIST_GAP between them. */
export type Value = string | readonly string[]
/** One version of a fact: the name its line starts with, and what it says. */
export type Side = { name: string; value: Value }

const LIST_GAP = '; '
const flat = (s: string): string => s.replace(/\s+/g, ' ').trim()
const said = (value: Value): string =>
  typeof value === 'string'
    ? flat(value)
    : value
        .map(flat)
        .filter(entry => entry !== '')
        .join(LIST_GAP)
const named = (name: string, value: string): string => labeled(flat(name), value)

/** A fact with one value: its label, a colon and the value, on one line. */
export const labeledFact = (label: string, value: Value): Lines => [named(label, said(value))]

type Told = { name: string; value: string }
// The name each of two versions is said under and what it says: the two as one, under BOTH_NAME,
// where they read the same, and a version with nothing to say left out.
const toldBy = (first: Side, second: Side): { first?: Told; second?: Told } => {
  const [a, b] = [said(first.value), said(second.value)]
  if (a !== '' && a === b) {
    const both = { name: BOTH_NAME, value: a }
    return { first: both, second: both }
  }
  return { ...(a === '' ? {} : { first: { name: first.name, value: a } }), ...(b === '' ? {} : { second: { name: second.name, value: b } }) }
}
// A version's name where it no longer starts the line: its first letter in lower case.
const within = (name: string): string => {
  const text = flat(name)
  return `${text.charAt(0).toLowerCase()}${text.slice(1)}`
}
const joinedLine = (label: string, told: Told): string => named(`${flat(label)}, ${within(told.name)}`, told.value)

/**
 * The line each of two versions of a fact is said on where the label is joined to it: the label, a
 * comma, the version's name, a colon and what the version says. Where the two read the same they
 * share one line, under BOTH_NAME, and a version with nothing to say has none. For a caller that
 * counts the rows a version's line takes in a question too tall to be drawn any other way.
 */
export const joinedLines = (label: string, first: Side, second: Side): { first?: string; second?: string } => {
  const told = toldBy(first, second)
  return { ...(told.first === undefined ? {} : { first: joinedLine(label, told.first) }), ...(told.second === undefined ? {} : { second: joinedLine(label, told.second) }) }
}

/**
 * A fact two versions each say, in the order handed over. Apart, it is its label on a line of its
 * own, then a line for each version that starts with the version's name. Joined, it is a line for
 * each version that starts with the label (joinedLines). Either way a line the two share is drawn
 * once, and a fact neither version says anything of has no line at all.
 */
export const comparedFact = (label: string, first: Side, second: Side): Compared => {
  const told = toldBy(first, second)
  const each = [told.first, ...(told.second === told.first ? [] : [told.second])].filter((t): t is Told => t !== undefined)
  return { apart: each.length === 0 ? [] : [flat(label), ...each.map(t => named(t.name, t.value))], joined: each.map(t => joinedLine(label, t)) }
}

/** The line a question ends on: the recommended answer's label and the reason for it. */
export const recommendLine = (label: string, why: string): string => `${RECOMMEND_LINE}${label}. ${why}`

/**
 * The parts of a question in the order handed over, one blank line between each two. Each line is
 * drawn as it was handed over, a line with nothing in it is left out, and a part left with no line
 * takes no blank line. For a question whose parts come in an order of its own; questionText draws
 * its own parts through this.
 */
export const partsText = (parts: readonly Lines[]): string =>
  parts
    .map(part => part.filter(line => line !== ''))
    .filter(part => part.length > 0)
    .map(part => part.join('\n'))
    .join('\n\n')

/**
 * The text of a question: what Dan typed and the reply to it, where there is any (`lead`); the
 * sentence that asks; each fact; and the recommendation. One blank line stands between each two of
 * them, and a part with nothing to show takes none.
 *
 * `fit` is the rows the terminal gives the question (counted by rowsAt). A question is drawn the
 * first of three ways that takes no more rows than that: each compared fact apart; each compared
 * fact joined, which saves the row its label took; then the facts closed up as well, with no blank
 * line between one fact and the next. The blank lines around the facts stay. A question taller
 * than `fit` every way is handed back the third way, for the caller to judge, and one given no
 * `fit` is drawn the first way.
 */
export const questionText = (q: { lead?: Lines; sentence?: string; facts: readonly Fact[]; recommend: { label: string; why: string }; fit?: number }): string => {
  const shown = (parts: readonly Lines[]): string[][] => parts.map(part => part.map(flat).filter(line => line !== '')).filter(part => part.length > 0)
  const factsAs = (way: keyof Compared): string[][] => shown(q.facts.map(fact => ('apart' in fact ? fact[way] : fact)))
  const drawn = (facts: readonly string[][]): string => partsText([...shown([q.lead ?? [], q.sentence === undefined ? [] : [q.sentence]]), ...facts, [recommendLine(q.recommend.label, q.recommend.why)]])
  const apart = drawn(factsAs('apart'))
  if (q.fit === undefined || rowsAt(apart) <= q.fit) return apart
  const joined = factsAs('joined')
  const open = drawn(joined)
  return rowsAt(open) <= q.fit ? open : drawn(joined.length > 0 ? [joined.flat()] : [])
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
