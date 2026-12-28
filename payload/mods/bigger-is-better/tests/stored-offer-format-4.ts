// Offers as format 4 of the store wrote them, written out here value by value and taken from no
// other fixture. Invented: a slow report page in a made up internal tool, and a retry in a made up
// nightly job. A stored offer outlives the version of the guard that wrote it, so these must go on
// reading, with Dan's answer, or with the record of the dialog a session has open on one that
// still waits, whatever a later format asks of an offer: a later rule belongs in a new format's
// reader, and this file stays as it is.

const AT = '2026-12-07T15:00:00.000Z'

/** Two versions, still waiting on Dan, with the record of the dialog a session has open on it. */
export const FORMAT_4_ASKING = {
  v: 4,
  id: 'f4asking',
  state: 'pending',
  at: AT,
  session: 's1',
  headless: false,
  agent: null,
  offer: {
    kindOfWork: 'number goal',
    whatItIsFor: 'internal tool screen',
    subject: 'making the report page faster',
    now: { text: '3.4 seconds', number: 3.4 },
    asked: {
      what: 'Cache the report query for ten minutes.',
      size: { files: 2, lines: 40 },
      risk: 'a stale figure for up to ten minutes',
      removes: [],
      removesPaths: [],
      recurringCost: 'none',
      safetyControls: 'none touched',
      gets: { text: 'the page loads in 3.1 seconds', number: 3.1 },
      change: '9% faster',
      plan: 'The page asks the database for the whole report every time it opens. This keeps the answer for ten minutes, so most opens skip the wait.',
      breaks: 'A figure up to ten minutes old',
      noticedBy: 'someone who just changed that record',
    },
    bigger: {
      what: 'Precompute the report nightly and serve it from a table.',
      size: { files: 7, lines: 420 },
      risk: "a failed nightly run leaves yesterday's figures",
      removes: ['the live query path', 'the date range filter beyond 90 days'],
      removesPaths: ['src/legacy/query.ts', 'src/legacy/range.ts'],
      recurringCost: 'one scheduled job a night',
      safetyControls: 'none touched',
      change: '88% faster',
      plan: 'This works the report out once a night and keeps the result in a table, so the page reads a finished answer.',
      breaks: "Yesterday's figures, on a night the job fails",
      noticedBy: 'whoever reads the report that morning',
      ceilingBasis: 'the page spends 3.1 of its 3.4 seconds in the query, timed over 20 loads',
      ceilingLabel: 'measured',
      promises: { text: 'the page loads in 0.4 seconds', number: 0.4, unit: 'seconds', direction: 'lower' },
    },
    reason: 'The cache only hides the slow query, and the nightly table removes it.',
    recommended: 'bigger',
  },
  asking: { session: 's1', pid: 4100, started: 'Wed Dec 2 14:00:00 2026', cwd: '/w/app', at: '2026-12-07T15:04:00.000Z' },
}

/** The same two versions, answered: Dan chose the bigger, and the write of his answer left no record of a dialog. */
export const FORMAT_4_PICKED = {
  v: 4,
  id: 'f4picked',
  state: 'picked',
  at: AT,
  session: 's1',
  headless: false,
  agent: null,
  offer: {
    kindOfWork: 'number goal',
    whatItIsFor: 'internal tool screen',
    subject: 'making the report page faster',
    now: { text: '3.4 seconds', number: 3.4 },
    asked: {
      what: 'Cache the report query for ten minutes.',
      size: { files: 2, lines: 40 },
      risk: 'a stale figure for up to ten minutes',
      removes: [],
      removesPaths: [],
      recurringCost: 'none',
      safetyControls: 'none touched',
      gets: { text: 'the page loads in 3.1 seconds', number: 3.1 },
      change: '9% faster',
      plan: 'The page asks the database for the whole report every time it opens. This keeps the answer for ten minutes, so most opens skip the wait.',
      breaks: 'A figure up to ten minutes old',
      noticedBy: 'someone who just changed that record',
    },
    bigger: {
      what: 'Precompute the report nightly and serve it from a table.',
      size: { files: 7, lines: 420 },
      risk: "a failed nightly run leaves yesterday's figures",
      removes: ['the live query path', 'the date range filter beyond 90 days'],
      removesPaths: ['src/legacy/query.ts', 'src/legacy/range.ts'],
      recurringCost: 'one scheduled job a night',
      safetyControls: 'none touched',
      change: '88% faster',
      plan: 'This works the report out once a night and keeps the result in a table, so the page reads a finished answer.',
      breaks: "Yesterday's figures, on a night the job fails",
      noticedBy: 'whoever reads the report that morning',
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
export const FORMAT_4_DECLINED = {
  v: 4,
  id: 'f4declined',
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

/** What Dan chose on each answered one, as the label he read. */
export const FORMAT_4_CHOSE = { f4picked: 'Bigger (Recommended)', f4declined: 'Look for a bigger version' }
