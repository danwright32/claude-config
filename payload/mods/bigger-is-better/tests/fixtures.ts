// The offers every test of this mod starts from. Invented: a slow report page in a made up
// internal tool, and a retry in a made up nightly job. Each test changes a copy.

export const ASKED = {
  what: 'Cache the report query for ten minutes.',
  size: { files: 2, lines: 40 },
  risk: 'a stale figure for up to ten minutes',
  removes: [] as string[],
  recurringCost: 'none',
  safetyControls: 'none touched',
}

export const BIGGER = {
  what: 'Precompute the report nightly and serve it from a table.',
  size: { files: 7, lines: 420 },
  risk: "a failed nightly run leaves yesterday's figures",
  removes: ['the live query path', 'the date range filter beyond 90 days'],
  recurringCost: 'one scheduled job a night',
  safetyControls: 'none touched',
  ceilingBasis: 'the page spends 3.1 of its 3.4 seconds in the query, timed over 20 loads',
  ceilingLabel: 'measured',
  promises: { text: 'the page loads in 0.4 seconds', number: 0.4, unit: 'seconds', direction: 'lower' },
}

/** Two versions, the bigger one recommended. */
export const TWO = {
  kindOfWork: 'number goal',
  whatItIsFor: 'internal tool screen',
  asked: ASKED,
  bigger: BIGGER,
  reason: 'The cache only hides the slow query, and the nightly table removes it.',
  recommended: 'bigger',
}

/** Two versions whose bigger one promises a number where higher is better: a made up export of 100 rows a second. */
export const HUNDRED = {
  ...TWO,
  bigger: { ...BIGGER, promises: { text: 'the export writes 100 rows a second', number: 100, unit: 'rows a second', direction: 'higher' } },
}

/** Two versions whose bigger one promises in words alone, with no number to compare. */
export const WORDS_ONLY = {
  ...TWO,
  bigger: { ...BIGGER, promises: { text: 'the report opens without a visible wait' } },
}

/** The third shape: no bigger version, with why the asked one is already at its ceiling. */
export const NONE = {
  kindOfWork: 'bug fix',
  whatItIsFor: 'background job',
  asked: {
    what: 'Retry the nightly export once when the file server refuses it.',
    size: { files: 1, lines: 12 },
    risk: 'a second failure still leaves the export missing',
    removes: [] as string[],
    recurringCost: 'none',
    safetyControls: 'none touched',
  },
  noBigger: { basis: 'one retry covers every refusal in 90 days of the export log, all of which cleared within a minute' },
}

/** The picker the mod words for TWO, written out here as Dan reads it, never taken from the code under test. */
export const TWO_QUESTION = [
  'Which version of this job (number goal, internal tool screen)?',
  'As asked: Cache the report query for ten minutes.',
  '  Size: 2 files, about 40 lines',
  '  Risk: a stale figure for up to ten minutes',
  '  Removes: nothing',
  '  New recurring cost: none',
  '  Safety controls: none touched',
  'Bigger: Precompute the report nightly and serve it from a table.',
  '  Size: 7 files, about 420 lines',
  "  Risk: a failed nightly run leaves yesterday's figures",
  '  Removes: the live query path; the date range filter beyond 90 days',
  '  New recurring cost: one scheduled job a night',
  '  Safety controls: none touched',
  '  Ceiling, measured: the page spends 3.1 of its 3.4 seconds in the query, timed over 20 loads',
  '  Promises: the page loads in 0.4 seconds (target 0.4 seconds, lower is better)',
  'Recommended: Bigger. The cache only hides the slow query, and the nightly table removes it.',
].join('\n')

export const NONE_QUESTION = [
  'No bigger version (bug fix, background job). Go ahead?',
  'As asked: Retry the nightly export once when the file server refuses it.',
  '  Size: 1 file, about 12 lines',
  '  Risk: a second failure still leaves the export missing',
  '  Removes: nothing',
  '  New recurring cost: none',
  '  Safety controls: none touched',
  'Already at its ceiling: one retry covers every refusal in 90 days of the export log, all of which cleared within a minute',
].join('\n')

/** Two versions whose bigger one deletes two files and lists each by its path. */
export const TWO_DELETES = {
  ...TWO,
  bigger: { ...BIGGER, removesPaths: ['src/legacy/query.ts', 'src/legacy/range.ts'] },
}

/** The picker the mod words for TWO_DELETES, written out here as Dan reads it, never taken from the code under test. */
export const TWO_DELETES_QUESTION = [
  'Which version of this job (number goal, internal tool screen)?',
  'As asked: Cache the report query for ten minutes.',
  '  Size: 2 files, about 40 lines',
  '  Risk: a stale figure for up to ten minutes',
  '  Removes: nothing',
  '  New recurring cost: none',
  '  Safety controls: none touched',
  'Bigger: Precompute the report nightly and serve it from a table.',
  '  Size: 7 files, about 420 lines',
  "  Risk: a failed nightly run leaves yesterday's figures",
  '  Removes: the live query path; the date range filter beyond 90 days',
  '  Deletes files: src/legacy/query.ts; src/legacy/range.ts',
  '  New recurring cost: one scheduled job a night',
  '  Safety controls: none touched',
  '  Ceiling, measured: the page spends 3.1 of its 3.4 seconds in the query, timed over 20 loads',
  '  Promises: the page loads in 0.4 seconds (target 0.4 seconds, lower is better)',
  'Recommended: Bigger. The cache only hides the slow query, and the nightly table removes it.',
].join('\n')

/** A deep copy with one path changed (`undefined` deletes it), so a test names the one thing it moved. */
export const withPath = (offer: unknown, path: string, value: unknown): Record<string, unknown> => {
  const copy = JSON.parse(JSON.stringify(offer)) as Record<string, unknown>
  const keys = path.split('.')
  let at = copy
  for (const k of keys.slice(0, -1)) at = at[k] as Record<string, unknown>
  const last = keys[keys.length - 1] as string
  if (value === undefined) delete at[last]
  else at[last] = value
  return copy
}

// What the design rounds skill's reader prints for a settled design's how far record, one line
// each. tests/test-bigger-is-better-design-rounds.sh fails when the real reader prints another line
// for the same record, so each stays written out here whole.
export const HOW_FAR_AMBITIOUS = '{"chose": "ambitious", "offer": "o1"}\n'
export const HOW_FAR_EXPECTED = '{"chose": "expected", "offer": "o1"}\n'
export const HOW_FAR_NONE = '{"none": "One confirmation line, with no further direction to take it in"}\n'
