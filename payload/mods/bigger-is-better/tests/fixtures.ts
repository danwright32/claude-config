// The offers every test of this mod starts from. Invented: a slow report page in a made up
// internal tool, and a retry in a made up nightly job. Each test changes a copy.

/** The version asked for as format 1 took it: the facts every format holds. */
export const ASKED_1 = {
  what: 'Cache the report query for ten minutes.',
  size: { files: 2, lines: 40 },
  risk: 'a stale figure for up to ten minutes',
  removes: [] as string[],
  recurringCost: 'none',
  safetyControls: 'none touched',
}

/** The bigger version as format 1 took it. */
export const BIGGER_1 = {
  what: 'Precompute the report nightly and serve it from a table.',
  size: { files: 7, lines: 420 },
  risk: "a failed nightly run leaves yesterday's figures",
  removes: ['the live query path'],
  recurringCost: 'one scheduled job a night',
  safetyControls: 'none touched',
  ceilingBasis: 'the page spends 3.1 of its 3.4 seconds in the query, timed over 20 loads',
  ceilingLabel: 'measured',
  promises: { text: 'the page loads in 0.4 seconds', number: 0.4, unit: 'seconds', direction: 'lower' },
}

/** Two versions as format 1 took them, which the offer tool no longer takes. */
export const TWO_1 = {
  kindOfWork: 'number goal',
  whatItIsFor: 'internal tool screen',
  asked: ASKED_1,
  bigger: BIGGER_1,
  reason: 'The cache only hides the slow query, and the nightly table removes it.',
  recommended: 'bigger',
}

/** The version asked for, in an offer of two versions: what it gets, its change, its plan and what could break. */
export const ASKED = {
  ...ASKED_1,
  gets: { text: 'Loads in 3.1 s', number: 3.1 },
  change: '9% faster',
  plan: 'The page asks the database for the whole report every time it opens. This keeps the answer for ten minutes, so most opens skip the wait.',
  breaks: 'A figure up to ten minutes old',
  noticedBy: 'someone who just changed that record',
}

/** The bigger version. What it gets is its promise. */
export const BIGGER = {
  ...BIGGER_1,
  change: '88% faster',
  plan: 'This works the report out once a night and keeps the result in a table, so the page reads a finished answer.',
  breaks: "Yesterday's figures, on a night the job fails",
  noticedBy: 'whoever reads the report that morning',
}

/** Two versions, the bigger one recommended. */
export const TWO = {
  ...TWO_1,
  subject: 'making the report page faster',
  now: { text: '3.4 s', number: 3.4 },
  asked: ASKED,
  bigger: BIGGER,
}

/** Two versions whose bigger one promises a number where higher is better: a made up export of 100 rows a second. */
export const HUNDRED = {
  ...TWO,
  bigger: { ...BIGGER, promises: { text: 'the export writes 100 rows a second', number: 100, unit: 'rows a second', direction: 'higher' } },
}

/** Two versions whose bigger one promises in words alone, with no number to compare. */
export const WORDS_ONLY = {
  ...TWO,
  now: { text: 'a long wait' },
  asked: { ...ASKED, gets: { text: 'a shorter wait' } },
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

/**
 * The picker the mod words for TWO, written out here as Dan reads it, never taken from the code
 * under test. Four facts with each label on a line of its own would take 18 rows, so each label is
 * joined to its lines.
 */
export const TWO_QUESTION = [
  'Takes away, as asked: nothing',
  'Takes away, bigger: the live query path',
  '',
  'Risk, as asked: a stale figure for up to ten minutes',
  "Risk, bigger: a failed nightly run leaves yesterday's figures",
  '',
  'Recurring cost, as asked: none',
  'Recurring cost, bigger: one scheduled job a night',
  '',
  'You get (now 3.4 s), as asked: Loads in 3.1 s (9% faster)',
  'You get (now 3.4 s), bigger: the page loads in 0.4 seconds (88% faster)',
  '',
  'Recommended: Bigger. The cache only hides the slow query, and the nightly table removes it.',
].join('\n')

/**
 * Two versions that take nothing away, so the picker has three facts, each with its label on a
 * line of its own.
 */
export const TWO_APART = { ...TWO, bigger: { ...BIGGER, removes: [] as string[] }, reason: 'The nightly table removes the slow query.' }

/** The picker the mod words for TWO_APART, written out here as Dan reads it. */
export const TWO_APART_QUESTION = [
  'Risk',
  'As asked: a stale figure for up to ten minutes',
  "Bigger: a failed nightly run leaves yesterday's figures",
  '',
  'Recurring cost',
  'As asked: none',
  'Bigger: one scheduled job a night',
  '',
  'You get (now 3.4 s)',
  'As asked: Loads in 3.1 s (9% faster)',
  'Bigger: the page loads in 0.4 seconds (88% faster)',
  '',
  'Recommended: Bigger. The nightly table removes the slow query.',
].join('\n')

/** The answers of that picker, in the order the dialog lists them. */
export const TWO_ANSWERS = ['Bigger (Recommended)', 'As asked', 'Explain in a page']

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

/** Two versions whose bigger one deletes two files and lists each by its path: five facts. */
export const TWO_DELETES = {
  ...TWO,
  asked: { ...ASKED, risk: 'a stale figure' },
  bigger: { ...BIGGER, risk: 'a failed nightly run', removesPaths: ['src/legacy/query.ts', 'src/legacy/range.ts'] },
  reason: 'The nightly table removes the slow query.',
}

/**
 * The picker the mod words for TWO_DELETES, written out here as Dan reads it, never taken from the
 * code under test. Five facts fit the rows of two versions only joined and closed up.
 */
export const TWO_DELETES_QUESTION = [
  'Takes away, as asked: nothing',
  'Takes away, bigger: the live query path',
  'Deletes, as asked: no file',
  'Deletes, bigger: 2 files: src/legacy/query.ts, src/legacy/range.ts',
  'Risk, as asked: a stale figure',
  'Risk, bigger: a failed nightly run',
  'Recurring cost, as asked: none',
  'Recurring cost, bigger: one scheduled job a night',
  'You get (now 3.4 s), as asked: Loads in 3.1 s (9% faster)',
  'You get (now 3.4 s), bigger: the page loads in 0.4 seconds (88% faster)',
  '',
  'Recommended: Bigger. The nightly table removes the slow query.',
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

export const TWO_AS_SENT = withPath(withPath(TWO, 'asked.recurringCostKind', 'none'), 'bigger.recurringCostKind', 'new spending')

// What the design rounds skill's reader prints for a settled design's how far record, one line
// each. tests/test-bigger-is-better-design-rounds.sh fails when the real reader prints another line
// for the same record, so each stays written out here whole.
export const HOW_FAR_AMBITIOUS = '{"chose": "ambitious", "offer": "o1"}\n'
export const HOW_FAR_EXPECTED = '{"chose": "expected", "offer": "o1"}\n'
export const HOW_FAR_NONE = '{"none": "One confirmation line, with no further direction to take it in"}\n'

// ---- The settled design's sample ----

/**
 * The sample offer the two settled designs of the two version picker and its page are drawn from,
 * as format 3 takes an offer: the design's own fixture, with the fields no design draws (size, safety
 * controls, the ceiling) invented beside it.
 */
export const settledOffer = (sample: typeof import('./bigger-is-better-offer.fixture.ts').default) => ({
  kindOfWork: 'number goal',
  whatItIsFor: 'internal tool screen',
  subject: 'making the report page faster',
  now: { text: `${sample.now.seconds} s`, number: sample.now.seconds },
  asked: {
    what: sample.asked.what,
    size: { files: 1, lines: 30 },
    risk: sample.asked.risk,
    removes: sample.asked.removes as string[],
    recurringCost: sample.asked.recurringCost,
    safetyControls: 'none touched',
    gets: { text: `Loads in ${sample.asked.gets.seconds} s`, number: sample.asked.gets.seconds },
    change: sample.asked.gets.change,
    plan: sample.asked.plan,
    breaks: sample.asked.riskLine.breaks,
    noticedBy: sample.asked.riskLine.notices,
  },
  bigger: {
    what: sample.bigger.what,
    size: { files: 4, lines: 160 },
    risk: sample.bigger.risk,
    removes: sample.bigger.removes as string[],
    recurringCost: sample.bigger.recurringCost,
    safetyControls: 'none touched',
    ceilingBasis: 'one query is the fewest the page can make, timed at 0.6 s over 20 loads',
    ceilingLabel: 'measured',
    promises: { text: `Loads in ${sample.bigger.gets.seconds} s`, number: sample.bigger.gets.seconds, unit: 's', direction: 'lower' },
    change: sample.bigger.gets.change,
    plan: sample.bigger.plan,
    breaks: sample.bigger.riskLine.breaks,
    noticedBy: sample.bigger.riskLine.notices,
  },
  reason: sample.reason,
  recommended: sample.recommended,
})
