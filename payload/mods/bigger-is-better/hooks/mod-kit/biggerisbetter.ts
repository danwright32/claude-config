// The bigger is better guard's picker (claude-config#4178) and how another mod tells it apart. The
// guard words its picker itself and asks it under a metadata source no other picker carries, so
// picker manners reads the source here before deciding which issue the question is written onto,
// and both read here how many rows past the limit the picker may take.
// Pure. Kept here once and copied byte for byte into each mod that asks it
// (hooks/mod-kit/biggerisbetter.ts, which tools/check-mod-shared-parts.sh holds to this one),
// since a mod cannot import another mod's files.
import { rowsAt } from './shown.ts'

/** `metadata.source` of the guard's picker, followed by `:<the offer's id>`. */
export const BIGGER_IS_BETTER_SOURCE = 'bigger-is-better'

/**
 * The offer a picker's `metadata.source` names, or undefined for a picker that is not the guard's.
 * Whatever follows the colon is the id, an empty one included: the guard refuses a source that
 * names no offer, and it is still asked under the guard's source.
 */
export const biggerOffer = (source: unknown): string | undefined =>
  typeof source === 'string' && source.startsWith(`${BIGGER_IS_BETTER_SOURCE}:`) ? source.slice(BIGGER_IS_BETTER_SOURCE.length + 1) : undefined

// How the guard begins the three lines of its picker that the spare rows are for. The guard words
// its picker with these, so the reader below and the picker cannot come to differ.
/** The line for what the bigger version's ceiling rests on: this, the ceiling's label, a colon and the basis. */
export const CEILING_LINE = '  Ceiling, '
/** The same line in an offer of no bigger version: this and the basis. */
export const AT_CEILING_LINE = 'Already at its ceiling: '
/** The line for the recommendation: this, the version recommended, a full stop and the reason. */
export const REASON_LINE = 'Recommended: '

/**
 * The rows past the limit every picker is held to that this picker's question may take, to hand to
 * askFault as its `spare`: none for a picker that is not the guard's; for the guard's, one where
 * the line for what the ceiling rests on runs past a row and one where the line for the reason
 * does, so the second row of each is not counted against the limit and no other line's is.
 *
 * The lines are told by how they begin, the first of each kind and no other. In a picker the guard
 * worded that is exact: no field holds a line break, so no other fact can begin a line. For words
 * the guard did not write, sent under its source, it is still at most the two rows.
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
