// A read asked of another mod's noun that Claude Code left unanswered, asked once more (#3673).
//
// Claude Code gives a call to another mod's noun 10 seconds (docs/mods-design.md, standing rule 4)
// and fails it in the words "<noun>: <mod> did not answer within 10000ms" when no answer came. That
// silence says the session was busy, and nothing about the call a guard is judging or about the
// guard's reading of it. So a read left unanswered is asked once more, and the caller judges on the
// second answer exactly as it would have on the first.
//
// Only for a read, which changes nothing however often it is asked, and only for that failure: any
// other failure is thrown at once, as it came. A second silence is thrown in the same words with
// ASKED_TWICE added, so a count of refusals can tell it from a refusal after one ask. Nothing here
// lets a call through: whatever is thrown, the caller still fails closed on it.
//
// One call a guard judges has one second ask in all (secondAsk), whichever of its reads takes it,
// because each second ask can wait as long as the first did and a call asks several reads. The
// first read of the call left unanswered is asked again. A later read of the same call left
// unanswered is thrown at once, as it would be with no second ask, with NOT_ASKED_AGAIN added. So
// every read is still asked, and each fails or answers as it would asked once, but for that one.
//
// Kept here once and copied byte for byte into each guard that asks (hooks/mod-kit/reask.ts, beside
// its copy of skew.ts, which tools/check-mod-shared-parts.sh holds to these and which fails a mod
// that reads the failure's words itself), since a mod cannot import another mod's files. The engine
// requires $ spelled in place at every call, so the caller hands the read as a closure over its own $.

import { errorText } from './skew.ts'

const UNANSWERED = /\bdid not answer within \d+ ?ms\b/

/** What a second silence adds to the failure's words. */
export const ASKED_TWICE = 'and again when asked a second time'

/** What a silence adds to the failure's words where an earlier read took the call's second ask. */
export const NOT_ASKED_AGAIN = 'and not asked again, since an earlier read in this call had already been asked twice'

/** One call's second ask, and whether one of the call's reads has taken it. */
export type SecondAsk = { taken: boolean }

/** A second ask nobody has taken: made once where a guard starts judging a call, and handed to every read of that call. */
export const secondAsk = (): SecondAsk => ({ taken: false })

/**
 * `ask`'s answer, asked once more where the first ask was left unanswered and no earlier read of
 * `call` was asked again. `mod` is the asking mod's folder name, for the words a failure is read in.
 */
export const askedTwice = async <T>(ask: () => Promise<T>, mod: string, call: SecondAsk): Promise<T> => {
  try {
    return await ask()
  } catch (err) {
    const why = errorText(err, mod)
    if (!UNANSWERED.test(why)) throw err
    if (call.taken) throw new Error(`${why}, ${NOT_ASKED_AGAIN}`)
    call.taken = true
  }
  try {
    return await ask()
  } catch (err) {
    const why = errorText(err, mod)
    throw UNANSWERED.test(why) ? new Error(`${why}, ${ASKED_TWICE}`) : err
  }
}
