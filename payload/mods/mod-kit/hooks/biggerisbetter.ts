// The bigger is better guard's picker (claude-config#4178) and how another mod tells it apart: by
// the metadata source it is asked under, read here, and by how the lines its spare rows are for
// begin, held here. A mod that judges or records this picker and the guard that words it both
// read this file, so they cannot come to differ about which picker it is or how tall it may be.
// Pure. Kept here once and copied byte for byte into each mod that asks it
// (hooks/mod-kit/biggerisbetter.ts, which tools/check-mod-shared-parts.sh holds to this one),
// since a mod cannot import another mod's files.
import { RECOMMEND_LINE } from './questionlayout.ts'
import { rowsAt } from './shown.ts'

/** `metadata.source` of the guard's picker, followed by `:<the offer's id>`. */
export const BIGGER_IS_BETTER_SOURCE = 'bigger-is-better'

/**
 * The offer a picker's `metadata.source` names, or undefined for a picker that is not the guard's.
 * Whatever follows the colon is the id, an empty one included: a source that names no offer is
 * still the guard's picker to answer for, never a picker of no guard.
 */
export const biggerOffer = (source: unknown): string | undefined =>
  typeof source === 'string' && source.startsWith(`${BIGGER_IS_BETTER_SOURCE}:`) ? source.slice(BIGGER_IS_BETTER_SOURCE.length + 1) : undefined

/** `metadata.source` of a question the guard owes Dan, followed by `:<the question's id>`. The offer's own picker has the source above. */
export const BIGGER_IS_BETTER_OWED_SOURCE = 'bigger-is-better-owed'

/**
 * The question a picker's `metadata.source` names as one the guard owes Dan, or undefined for any
 * other picker, the guard's offer of two versions included. Whatever follows the colon is the id,
 * an empty one included, as biggerOffer reads its own. The guard records his answer to such a
 * question itself, so a mod that records pickers reads this to leave it alone.
 */
export const biggerOwed = (source: unknown): string | undefined =>
  typeof source === 'string' && source.startsWith(`${BIGGER_IS_BETTER_OWED_SOURCE}:`) ? source.slice(BIGGER_IS_BETTER_OWED_SOURCE.length + 1) : undefined

// How the lines of the guard's picker that the spare rows are for begin. Held here for the guard
// to word its picker with, so the reader below and the picker cannot come to differ.
/** The line for what the bigger version's ceiling rests on: this, the ceiling's label, a colon and the basis. */
export const CEILING_LINE = '  Ceiling, '
/** The same line in an offer of no bigger version: this and the basis. */
export const AT_CEILING_LINE = 'Already at its ceiling: '
/** The line for the recommendation, as the shared layout that draws it begins one. */
export const REASON_LINE = RECOMMEND_LINE

/**
 * The rows past the limit every picker is held to that this picker's question may take, to hand to
 * askFault as its `spare`: none for a picker that is not the guard's; for the guard's, one where
 * the line for what the ceiling rests on runs past a row and one where the line for the reason
 * does, so the second row of each is not counted against the limit and no other line's is.
 *
 * The lines are told by how they begin, the first of each kind and no other. That is exact while
 * no field of the picker holds a line break, since no other fact can then begin a line. For any
 * other words sent under the guard's source it is still at most one row for each kind of line.
 */
export const biggerSpareRows = (source: unknown, question: string): number => {
  if (biggerOffer(source) === undefined) return 0
  const lines = question.split('\n')
  const second = (starts: readonly string[]): number => {
    const line = lines.find(l => starts.some(s => l.startsWith(s)))
    return line !== undefined && rowsAt(line) > 1 ? 1 : 0
  }
  return second([CEILING_LINE, AT_CEILING_LINE]) + second([REASON_LINE])
}
