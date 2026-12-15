// Offers as format 2 of the store wrote them, answered, written out here value by value and
// taken from no other fixture. Invented: a slow report page in a made up internal tool, and a retry
// in a made up nightly job. A stored offer outlives the version of the guard that wrote it, so
// these must go on reading, with Dan's answer and the paths of the files each version deletes,
// whatever a later format asks of an offer: a later rule belongs in a new format's reader, and this file stays as it
// is.

const AT = '2026-12-05T15:00:00.000Z'

/** Two versions, the bigger one recommended and deleting two files it lists by path, and Dan chose the bigger. */
export const FORMAT_2_PICKED = {
  v: 2,
  id: 'f2picked',
  state: 'picked',
  at: AT,
  session: 's1',
  headless: false,
  agent: null,
  offer: {
    kindOfWork: 'number goal',
    whatItIsFor: 'internal tool screen',
    asked: {
      what: 'Cache the report query for ten minutes.',
      size: { files: 2, lines: 40 },
      risk: 'a stale figure for up to ten minutes',
      removes: [],
      removesPaths: [],
      recurringCost: 'none',
      safetyControls: 'none touched',
    },
    bigger: {
      what: 'Precompute the report nightly and serve it from a table.',
      size: { files: 7, lines: 420 },
      risk: "a failed nightly run leaves yesterday's figures",
      removes: ['the live query path', 'the date range filter beyond 90 days'],
      removesPaths: ['src/legacy/query.ts', 'src/legacy/range.ts'],
      recurringCost: 'one scheduled job a night',
      safetyControls: 'none touched',
      ceilingBasis: 'the page spends 3.1 of its 3.4 seconds in the query, timed over 20 loads',
      ceilingLabel: 'measured',
      promises: { text: 'the page loads in 0.4 seconds', number: 0.4, unit: 'seconds', direction: 'lower' },
    },
    reason: 'The cache only hides the slow query, and the nightly table removes it.',
    recommended: 'bigger',
  },
  picked: { picked: 'bigger', recommended: 'bigger', at: AT, session: 's1' },
}

/** No bigger version, and Dan refused that there is none. */
export const FORMAT_2_DECLINED = {
  v: 2,
  id: 'f2declined',
  state: 'declined',
  at: AT,
  session: 's1',
  headless: null,
  agent: 'a1',
  offer: {
    kindOfWork: 'bug fix',
    whatItIsFor: 'background job',
    asked: {
      what: 'Retry the nightly export once when the file server refuses it.',
      size: { files: 1, lines: 12 },
      risk: 'a second failure still leaves the export missing',
      removes: [],
      removesPaths: [],
      recurringCost: 'none',
      safetyControls: 'none touched',
    },
    noBigger: { basis: 'one retry covers every refusal in 90 days of the export log, all of which cleared within a minute' },
  },
  declined: { at: AT, session: 's1' },
}

/** What Dan chose on each, as the label he read. */
export const FORMAT_2_CHOSE = { f2picked: 'Bigger (Recommended)', f2declined: 'Look for a bigger version' }
