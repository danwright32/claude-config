// Dan's own choice to leave a pull request as it is (#917, #1033), read one way (#4197): which
// choice is about a pull request, and whether that pull request, in the state and on the commit it
// is at now, is left as it is by it. scope modes records the choice and winding down counts the
// pull request settled by it; the Goal accomplished box asks the same of the same record, and
// refused over a pull request Dan had left open because it asked nothing. Pure. Kept here once and
// copied byte for byte into each mod that asks it (hooks/mod-kit/leftasis.ts, which
// tools/check-mod-shared-parts.sh holds to this one), since a mod cannot import another mod's files.

/** Dan's choice about this pull request, by repository (in any case) and number, or undefined when he made none. */
export const choiceFor = <T extends { repo: string; number: number }>(all: readonly T[], repo: string, number: number): T | undefined =>
  all.find(d => d.number === number && d.repo.toLowerCase() === repo.toLowerCase())

/**
 * A choice as far as this rule reads it: one to leave a pull request closed carries `closed`, and
 * one to leave it open carries the commit it was on when he chose.
 */
export type LeftChoice = { closed?: true; head?: string; unless?: readonly unknown[]; notKept?: string }

/**
 * The one rule for whether a pull request, in the state and on the commit it was read at, is left as
 * it is on Dan's choice `d`: still open on the commit he chose at, or closed without merging while
 * his choice to close it stands (no other number of its picker still to place, and kept as his choice).
 */
export const leftByChoice = (pr: { state: string; head?: string }, d: LeftChoice | undefined): boolean => {
  if (!d) return false
  if (d.closed === true) return pr.state === 'CLOSED' && !d.unless?.length && !d.notKept
  return pr.state === 'OPEN' && !!pr.head && pr.head === d.head
}
