// A read asked of another mod's noun that Claude Code left unanswered, asked once more (#3673).
//
// Claude Code gives a call to another mod's noun 10 seconds (docs/mods-design.md, standing rule 4)
// and fails it in the words "<noun>: <mod> did not answer within 10000ms" when no answer came. A
// guard whose judgement needs such a read then held the call, though nothing was wrong with the
// call or with the guard's reading of it: the session was busy, and the same call sent again went
// through. So a read left unanswered is asked once more, and the caller judges on the second
// answer exactly as it would have on the first.
//
// Only for a read, which changes nothing however often it is asked, and only for that failure: any
// other failure is thrown at once, as it came. A second silence is thrown in the same words with
// ASKED_TWICE added, so a count of refusals can tell it from a refusal after one ask. Nothing here
// lets a call through: whatever is thrown, the caller still fails closed on it.
//
// Kept here once and copied byte for byte into each guard that asks (hooks/mod-kit/reask.ts, beside
// its copy of skew.ts, which tools/check-mod-shared-parts.sh holds to these and which fails a mod
// that reads the failure's words itself), since a mod cannot import another mod's files. The engine
// requires $ spelled in place at every call, so the caller hands the read as a closure over its own $.

import { errorText } from './skew.ts'

const UNANSWERED = /\bdid not answer within \d+ ?ms\b/

/** What a second silence adds to the failure's words. */
export const ASKED_TWICE = 'and again when asked a second time'

/**
 * `ask`'s answer, asked once more where the first ask was left unanswered. `mod` is the asking mod's
 * folder name, for the words a failure is read in.
 */
export const askedTwice = async <T>(ask: () => Promise<T>, mod: string): Promise<T> => {
  try {
    return await ask()
  } catch (err) {
    if (!UNANSWERED.test(errorText(err, mod))) throw err
  }
  try {
    return await ask()
  } catch (err) {
    const why = errorText(err, mod)
    throw UNANSWERED.test(why) ? new Error(`${why}, ${ASKED_TWICE}`) : err
  }
}
