// A question as format 4 of the store holds it, and the record kept beside a result, written out
// here value by value and taken from no other fixture or helper. Invented: a faster report page in
// a made up app. Format 4 is read by this version of the guard and written by a later one, so
// these are what that later version must write: a field it adds belongs in a new format's reader,
// and this file stays as it is.

const AT = '2026-12-02T15:00:00.000Z'
const LATER = '2026-12-03T15:00:00.000Z'

/** The judge step of a result the guard could not judge: typed at once, replied to, recommended, and asked again at wording 2. */
export const FORMAT_4_JUDGE = {
  v: 4,
  id: 'r4',
  kind: 'worded',
  subject: '/w/app@12-faster-report',
  main: '/w/app',
  branch: '12-faster-report',
  lasting: true,
  shown: '12-faster-report in app',
  at: AT,
  session: 's1',
  headless: false,
  offer: 'o1',
  due: { at: AT, by: 'asked' },
  called: 'the result for 12-faster-report in app',
  parts: {
    header: 'Result',
    about: { kind: 'picked', sentence: 'Precompute the report nightly and serve it from a table.', label: 'Bigger (Recommended)', day: '2026-12-01' },
    facts: ['Promised: the page loads in under 1 second (lower is better).', 'Measured: 1.4 seconds on the staging copy.', 'Basis, measured: ten loads of the page, the slowest dropped.'],
    question: 'Did it meet what was promised?',
    answers: [
      { chose: 'met', label: 'Yes, it met it', does: 'recorded as met, and nothing more is asked', tells: 'he judged it met, and it is recorded.' },
      { chose: 'not-met', label: 'Partly or no', does: 'recorded as not met, and you are asked what happens next', tells: 'he judged it partly or not met.' },
    ],
    step: 'judge',
    recommend: { chose: 'not-met', why: 'It loads in 1.4 seconds, over the 1 second promised.', at: LATER, session: 's2' },
    typed: [{ at: LATER, day: '2026-12-03', words: 'is the staging copy the same size as the real one', wording: 1, reply: { at: LATER, text: 'It holds a tenth of the rows, so the real page is likely slower.' } }],
    wording: 2,
    lastAsked: { at: LATER, wording: 1, session: 's2' },
  },
}

/** The record beside the result of offer o1: what its questions open with, the judge step answered, and the words typed at it. */
export const FORMAT_1_RESULT_ASKED = {
  v: 1,
  offer: 'o1',
  about: { kind: 'picked', sentence: 'Precompute the report nightly and serve it from a table.', label: 'Bigger (Recommended)', day: '2026-12-01' },
  judge: { question: 'r4', answer: { at: LATER, session: 's2', chose: 'not-met', wording: 2, recommended: 'not-met' } },
  typed: [{ step: 'judge', at: LATER, day: '2026-12-03', words: 'is the staging copy the same size as the real one', wording: 1, reply: { at: LATER, text: 'It holds a tenth of the rows, so the real page is likely slower.' } }],
}
