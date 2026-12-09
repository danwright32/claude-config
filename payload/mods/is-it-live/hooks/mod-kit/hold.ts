// A guard's catch that can never throw (#2039, #2026).
//
// A guard registers its hook with `.catch(($, e, next) => ...)`, and the engine runs that catch when
// the hook itself failed (a throw, or Claude Code's hooks worker missing a heartbeat under load). The
// catch is the guard's last word on the call. If the catch throws as well, nothing of the guard's is
// left to answer, and the call is not held by it: the guard has failed open. So every guard's catch
// goes through this one function, which tries the work (most often the hook judged once more), then a
// fallback (a refusal naming the failure), then a last answer built before anything could fail, and
// never throws.
//
// The engine gives a catch 1,000 ms of its own time (`next.budget`; none of its $ calls count). A
// catch that runs past it is cut, and the call it was guarding RUNS: measured 2026-11-02 with a catch
// awaiting a timer, and again 2026-11-05 end to end (tests/test-catch-grace.sh). A catch that judges
// the call once more (ask-before-saving's, #2026) does the hook's whole judgement in that grace, so it
// starts the rerun through withinGrace, which holds the call when less than CATCH_RESERVE_MS is left.
// Measured unloaded (2026-11-04, 68 samples) and at load 78 to 118 (2026-11-02): every catch started
// with 999 to 1,000 ms left and used 0 to 2 ms, a 97 KB command included, so the check holds a call
// only when the catch started late or its own work was slow, never on an ordinary day. A synchronous
// overrun cannot be preempted by any timer; the check can only refuse before the slow part starts.
//
// Each guard keeps a copy at hooks/mod-kit/hold.ts, byte for byte, which
// tools/check-mod-shared-parts.sh holds to this one. The same tool fails a registration catch that
// answers through anything but neverThrows or one of the three catches below built on it (cutCall,
// cutCheck, cutOwn), and one that reruns its hook without withinGrace. Which catch each tool hook
// must end in, watchesOnly included, is tools/check-mod-guard-catch.sh's rule, further down.

/**
 * How much of a catch's 1,000 ms grace must be left for its slow part to start: half of it, against
 * the 0 to 2 ms of its own time a catch was measured to use (#2039).
 */
export const CATCH_RESERVE_MS = 500

/**
 * Run `work` only while at least `reserveMs` of `budget` is left; otherwise answer `outOfTime`, and
 * the work never starts. `budget` is the catch's `next.budget`, whose `remainingMs` counts the catch's
 * own time and none of its $ calls; a test hands in its own (L524). A budget that reads as no number
 * holds the call too, since how much is left cannot be known.
 */
export const withinGrace = <R>(
  budget: { readonly remainingMs: number },
  work: () => R | Promise<R>,
  outOfTime: () => R | Promise<R>,
  reserveMs: number = CATCH_RESERVE_MS,
): R | Promise<R> => (budget.remainingMs >= reserveMs ? work() : outOfTime())

/**
 * Run `work`; if it throws or rejects, run `fallback`; if that throws or rejects too, answer `last`.
 * Never throws. `last` is a value, built by the caller before the hook ran, so nothing can fail in it.
 */
export const neverThrows = async <R>(work: () => R | Promise<R>, fallback: () => R | Promise<R>, last: R): Promise<R> => {
  try {
    return await work()
  } catch {
    try {
      return await fallback()
    } catch {
      return last
    }
  }
}

// The registration catch itself (#3655).
//
// Claude Code cuts a hook at 10 s of its own time (its `next` and `$` calls are not counted), and a
// tool.call or tool.check hook with no catch is then skipped, so the call it was judging RUNS: 6 of 6
// headless runs on 2026-11-25, Claude Code 2.1.332, where a catch that refuses held in 9 of 9. A hook
// that throws is skipped the same way. So no mod writes that catch by hand, and none leaves it out:
// every hook a mod registers at tool.call or tool.check ends in one of the four below, and
// tests/test-mod-guard-catch.sh fails any that does not.
//
//   on('tool.call', ...).catch(($, e, next) => cutCall(MOD, e, next))   a hook that can refuse or ask
//   on('tool.check', ...).catch(($, e, next) => cutCheck(MOD, next))     the same at the permission check
//   on('tool.call', { tool: OWN }, ...).catch(($, e, next) => cutOwn(MOD, next))   it answers the mod's own tool
//   on('tool.call', ...).catch(watchesOnly)   a hook that never refuses: it only watches the call
//
// Each of the first three refuses, in words that name the mod, say why (out of time, the hooks
// worker restarted, or that it failed), that the call was refused and that it can be sent again. A
// guard whose catch does more (judges the call once more, or refuses in its own words) hands that in
// as `own`, and it is run inside neverThrows here, so a mod's own catch code can still never be the
// reason a call ran.
// The handler is written out at the registration because Claude Code's validator takes only a
// function literal there, or the name of a function (read 2026-11-25, 2.1.332).
//
// Which catches are asked. Of a mod's hooks on one event, those whose tool filter MATCHES the call
// fail as one (read in the test engine the same day, 12 cases, and live, 3 of 3): whichever of them
// failed, the engine asks the catches of those hooks in the order they were registered, the first
// that answers anything is the answer, and `next.called` says whether the call beneath the mod ran.
// A hook registered for other tools is no part of it: the catch of a `{ tool: 'Read' }` hook is never
// asked about a Bash call, however early it was registered (3 of 3 live the same day, a refusing
// catch on a Read hook registered ahead of a slow Bash hook; mod-kit's tests/hold.test.ts pins both).
// So a catch can answer for another hook's failure only where both hooks match the call, in two
// cases. One: a hook with NO tool filter matches every call, so where it is registered first its
// refusing catch answers for every later hook of the mod. One that judges only some calls says
// which with `mine`: for any other call it answers nothing and the next matching catch is asked.
// Two: a hook filtered to the mod's own tool shares that tool's calls with the mod's unfiltered
// hooks alone. Where one of those is a watcher and it is the one that failed, watchesOnly answers
// nothing and the tool's cutOwn answers "could not finish answering this call to its own tool".
// The catch cannot tell which of the two failed, which is why those words claim neither that
// nothing was done nor that all of it was. An ordinary call (a Read, a Bash) never reaches a
// cutOwn, whose hook does not match it.
// Where no matching catch answers, Claude Code reads the hooks as absent and the call goes on. That
// is what watchesOnly is for, on a hook that judges nothing. On a hook that can refuse (cutCall,
// cutCheck, cutOwn) a `mine` that says no is the one way its catch lets a cut call go on, and each
// use says why beside it.
//
// A hook that computes without yielding is stopped by the hooks worker's heartbeat at about 6 s.
// With no catch its mod is then UNLOADED and the call runs (3 of 3 runs, same day); with one of
// these the mod stays loaded and the call does not run (6 of 6: refused at tool.call, failed as an
// error at tool.check, where the engine no longer asks the catch).

/** Why a hook failed, as the engine hands it to a catch on `next.error`. */
export type Cut = { readonly kind?: string; readonly message?: string } | undefined

/** What every catch's `next` carries: whether the hook had called it, and why the hook failed. */
export type Caught = { readonly called: boolean; readonly error?: Cut }

/** What a guard's catch does of its own, each part optional, none of it able to make the catch throw. */
export type Own<A, N = unknown> = {
  /** Tried first: the guard's own judgement of the failed call (a rerun starts through withinGrace). */
  readonly work?: () => A | Promise<A>
  /** The guard's own refusal, in its own words, where `work` is absent or failed. */
  readonly held?: () => A | Promise<A>
  /** The answer when both failed: a value built before the hook ran. */
  readonly last?: A
  /**
   * For a tool.call hook that judges the call's RESULT: what it answers when it was cut after the
   * call ran, in place of the bare replay (the result with a note that it went unjudged, say). Where
   * this fails too, the replay stands. It reads the result through the `next` it is handed, never
   * the catch's own: that one answers every read with the single replay the catch makes, and carries
   * every other field of the engine's. A call Claude Code stopped with its hooks worker is refused
   * in words that say so (stoppedRefusal) ahead of both this answer and the replay.
   */
  readonly after?: (next: N) => A | Promise<A>
  /**
   * Whether the failed call is one this hook judges, for a hook that passes the rest straight on.
   * Where it is not, this catch answers nothing and the mod's next catch is asked. Where this throws,
   * the call is taken as the hook's own, so it is refused rather than handed on.
   */
  readonly mine?: () => boolean
}

// A hook cut at its own limit reaches a catch as kind 'timeout', or as a throw saying it timed out:
// the guard ran out of time. The hooks worker missing a heartbeat reaches it as a throw whose words
// say so (#2727). Claude Code then restarts the one worker every mod shares and fails every hook in
// flight, whichever mod's hook held it, so the guard answering did not run out of its own time and
// is never said to have (#4591).
const OUT_OF_TIME = /\btimed out after \d+ ?m?s\b/i
const WORKER_RESTARTED = /\bno answer to a heartbeat within \d+ ?ms\b/i

/**
 * Why the hook could not answer, by the failure's kind only: never throws, and never the error's own
 * words, which can quote the very input the guard could not read, a secret included (lessons review
 * of #1298). The words themselves are in the debug log, where Claude Code puts every failed hook.
 */
export const cutWhy = (cut: Cut): string => {
  const said = typeof cut?.message === 'string' ? cut.message : ''
  if (cut?.kind === 'timeout') return 'it ran out of time'
  if (WORKER_RESTARTED.test(said)) return 'Claude Code restarted the hooks worker every mod shares, which a slow hook in any mod can cause'
  return OUT_OF_TIME.test(said) ? 'it ran out of time' : 'it failed'
}

/** What Claude reads when a guard was cut before it judged a call. `mod` is the guard as it names itself. */
export const cutRefusal = (mod: string, cut: Cut): string =>
  `Blocked: ${mod} could not check this call (${cutWhy(cut)}), so the call was refused and did not run. This is not a judgement of what the call does: send the same call again. If it keeps happening, tell Dan.`

/** The same for a mod's own tool, whose hook IS the call: part of it may have been done by the cut. */
export const ownRefusal = (mod: string, cut: Cut): string =>
  `Blocked: ${mod} could not finish answering this call to its own tool (${cutWhy(cut)}), so the call was refused. What it had done by then stands, so check before sending the call again. If it keeps happening, tell Dan.`

// A call Claude Code stopped with its hooks worker (#4044).
//
// Replacing the hooks worker, Claude Code also stops every call still waiting beneath a mod's
// tool.call hook (in its settings hooks, or at its permission check), in every agent at once, and
// the call settles in the words of a person declining it, though no prompt was shown. The hook had
// passed the call on, so its catch replays that settlement, and handed on it tells Claude a person
// refused. A { deny } from the catch reaches Claude in place of those words, so cutCall answers one.
//
// Told by all three of: the hook failed because the worker was lost (the failure's words name the
// hooks worker), it had passed the call on, and the replay is an error in one of the sentences
// below. A hook cut for its own time has a worker that is alive and a call nothing stopped, so
// such words under it are a person's and are handed on. The sentences are Claude Code's own and may
// change with it: tests/test-stopped-call-engine.sh reads them from the real engine and fails when
// they no longer match. A command that was already RUNNING is killed instead and settles as its
// exit status, which is replayed as it is.
const WORKER_LOST = /\bhooks worker\b/i
const STOPPED_AS_DECLINED =
  /^(?:Error: )?(?:The user doesn't want to take this action right now\.|The user doesn't want to proceed with this tool use\.|Permission for this tool use was denied\. The tool use was rejected\b)/

const stoppedWithWorker = (cut: Cut, settled: unknown): boolean => {
  try {
    if (typeof cut?.message !== 'string' || !WORKER_LOST.test(cut.message)) return false
    if (typeof settled !== 'object' || settled === null) return false
    const call = settled as { isError?: unknown; text?: unknown; result?: unknown }
    return call.isError === true && [call.text, call.result].some(s => typeof s === 'string' && STOPPED_AS_DECLINED.test(s))
  } catch {
    return false
  }
}

/** What Claude reads in place of a decline nobody made. `mod` is the guard as it names itself. */
export const stoppedRefusal = (mod: string, cut: Cut): string =>
  `Blocked: Claude Code replaced its hooks worker while this call was still waiting (${mod} was on it and could not finish: ${cutWhy(cut)}), and the call came back stopped in the words of a person declining it. Claude Code does that to every call still waiting when it replaces the worker, so nobody declined this one. It did not run: send the same call again. If it keeps happening, tell Dan.`

type Deny = { deny: string }
type Denied = { decision: 'deny'; reason: string }

// One body for the three: `work`, then the refusal, then `last`, never a throw.
const answer = <A, B>(own: Omit<Own<A>, 'after'>, refusal: () => B, last: A | B): Promise<A | B> => {
  const held = (): A | B | Promise<A | B> => (own.held ? own.held() : refusal())
  return neverThrows<A | B>(() => (own.work ? own.work() : held()), held, last)
}

// Whether the catch leaves the failed call to the mod's next catch: only where `mine` says, without
// throwing, that the call is not this hook's.
const handsOn = <A>(own: Omit<Own<A>, 'after'>): boolean => {
  if (!own.mine) return false
  try {
    return own.mine() === false
  } catch {
    return false
  }
}

// A hook cut after it passed the call on: the refusal of a call Claude Code stopped with its worker,
// else a result judging hook's own answer about the result, else the replay.
//
// The replay is read once. A second read repeats the work behind it and can settle differently, so
// `after` is handed a `next` that answers every read with that one read. `after` runs first, since
// it may read state that settling the replay changes, and the stopped check reads the same result.
// A replay that rejects says nothing of how the call settled, so the hook's own answer stands where
// it gives one, and the rejection goes on otherwise, as the bare replay's would.
const replayed = async <E, N extends ((e: E) => unknown) & Caught, A>(mod: string, e: E, next: N, after: ((next: N) => A | Promise<A>) | undefined): Promise<A | Deny | Awaited<ReturnType<N>>> => {
  let read: Promise<Awaited<ReturnType<N>>> | undefined
  const replay = (): Promise<Awaited<ReturnType<N>>> => (read ??= Promise.resolve().then(() => next(e)) as Promise<Awaited<ReturnType<N>>>)
  // Only the call is replaced: every field reads through to the engine's own next, its budget, a
  // getter it serves live and any field it adds later included, so `after` reads what the hook would.
  const once = new Proxy(next, { apply: () => replay(), get: (target, key) => Reflect.get(target, key) })
  let own: { answer: A } | undefined
  if (after) {
    try {
      own = { answer: await after(once) }
    } catch {
      own = undefined
    }
  }
  let settled: Awaited<ReturnType<N>>
  try {
    settled = await replay()
  } catch (lost) {
    if (own) return own.answer
    throw lost
  }
  if (stoppedWithWorker(next.error, settled)) return { deny: stoppedRefusal(mod, next.error) }
  return own ? own.answer : settled
}

/**
 * What the catch of a tool.call hook that can refuse or ask answers. A hook cut after it passed the
 * call on replays what the call settled to (it already ran, so a refusal saying it did not would be
 * false), but for a call Claude Code stopped with its hooks worker, which did not run and is refused
 * in words that say so (stoppedRefusal); one cut before it passed the call on refuses.
 */
export const cutCall = <E, N extends ((e: E) => unknown) & Caught, A = Deny>(mod: string, e: E, next: N, own: Own<A, N> = {}): Promise<A | Deny | Awaited<ReturnType<N>>> | undefined =>
  handsOn(own)
    ? undefined
    : next.called
      ? replayed(mod, e, next, own.after)
      : answer<A, Deny>(own, () => ({ deny: cutRefusal(mod, next.error) }), own.last ?? { deny: cutRefusal(mod, undefined) })

/**
 * What the catch of a tool.check hook that can refuse or ask answers. Nothing has run at the check,
 * and its `next` only reads the verdict beneath, so the cut hook's call is refused either way.
 */
export const cutCheck = <A = Denied>(mod: string, next: Caught, own: Own<A> = {}): Promise<A | Denied> | undefined =>
  handsOn(own) ? undefined : answer<A, Denied>(own, () => ({ decision: 'deny', reason: cutRefusal(mod, next.error) }), own.last ?? { decision: 'deny', reason: cutRefusal(mod, undefined) })

/**
 * What the catch of a tool.call hook that answers the mod's own tool answers. Such a hook passes
 * nothing on, and a call no hook answers fails beneath it, so this adds no refusal: it says in the
 * mod's name what happened, and that part of the work may stand.
 */
export const cutOwn = <A = Deny>(mod: string, next: Caught, own: Own<A> = {}): Promise<A | Deny> | undefined =>
  handsOn(own) ? undefined : answer<A, Deny>(own, () => ({ deny: ownRefusal(mod, next.error) }), own.last ?? { deny: ownRefusal(mod, undefined) })

/**
 * The catch of a tool.call or tool.check hook that never refuses or asks: it only watches the call,
 * or adds to what the call answered. It answers nothing, which the engine reads as the hook absent,
 * exactly as a hook with no catch is read, so the call goes on as it would have. Writing it is the
 * mod saying so on the registration, where tests/test-mod-guard-catch.sh reads it and fails a hook
 * so declared whose own lines answer a refusal.
 */
export const watchesOnly = (): undefined => undefined
