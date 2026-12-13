// The one way a hook of the bigger is better guard runs a step that can fail, and the way a hook
// starts a program with what the runner cannot say itself said for it. The one place a program is
// started is programs.ts's `started`; `ran` here is that runner for a hook.
//
// A step is one part of a hook's work whose failure must not stop the parts beside it: the reading
// of one checkout, the read of one merge, the turn end's reading of what is owed. `step` runs it;
// where it throws, the failure is kept in the errors file and said to Dan as the guard's own
// (records.ts `failed`), and the caller gets the line that was said in place of a value. Nothing it
// throws reaches the hook, so a step after it still runs.
//
// `ran` is programs.ts's runner with the two things it cannot write itself, since programs.ts
// imports no record file: a folder it fell back from, kept as a `folder-gone` events line once a
// session for that folder, and a failure to keep where it found a program, said as the guard's
// own. The read went ahead in both cases. A folder gone with nowhere to run instead throws
// `FolderGone`, which `failed` says once a session. A module this one is built on (records.ts,
// whose scripts are named by their path and so never looked for) or one loaded outside a hook
// (unseen.ts, for a caller that hands it no runner) calls `started` directly.

import type { EngineInterface } from 'claude-code'
import { CutOff, started, type StartInit, type Started } from './programs.ts'
import { TooOld, event, failed, newlyGone, type GoneList } from './records.ts'

/** What a step came to: its value, or the line said for its failure and the failure itself. */
export type Stepped<T> = { value: T } | { said: string; err: unknown }

/**
 * A tool's refusal where a step failed: the line the step said, then what to do about it. A Claude
 * Code too old is not mended by sending the call again, so its line stands alone. Where the call
 * was refused beneath the guard, `after` is that refusal, and it stands whole ahead of the line.
 * Every refusal that words a step's failure goes through here
 * (tests/test-bigger-is-better-refusals.sh).
 */
export function unkept(s: { said: string; err: unknown }, then: string, after?: string): { deny: string } {
  const own = s.err instanceof TooOld || then === '' ? s.said : `${s.said} ${then}`
  return { deny: after === undefined ? own : `${after} ${own}` }
}

/**
 * One step, its failure kept and said as the guard's own. `doing` completes "could not", and `so`
 * says what that means; given as a function, it is read only once the step has failed, for a step
 * whose work undoes part of itself before it throws. Never throws.
 */
export async function step<T>($: EngineInterface, doing: string, so: string | (() => string), work: () => Promise<T>): Promise<Stepped<T>> {
  try {
    return { value: await work() }
  } catch (err) {
    let meant = 'what it was for is not known'
    try {
      meant = typeof so === 'string' ? so : so()
    } catch {
      // The line still says what failed.
    }
    return { said: await failed($, doing, meant, err), err }
  }
}

/**
 * A failure found without a step throwing (a reading that came back with a part it could not read,
 * a hook cut short), said as `step` says one. Never called from a catch: a step that throws is run
 * by `step` itself. Never throws.
 */
export async function fault($: EngineInterface, doing: string, so: string, err: unknown): Promise<string> {
  const r = await step($, doing, so, () => Promise.reject(err))
  return 'said' in r ? r.said : ''
}

const goneRef = { plugin: 'bigger-is-better', key: 'foldersGone' } as const

// Whether `folder` is new this session to the folders a program fell back from, which then hold
// it. Throws where that cannot be read or kept, for the step that asks to say.
async function firstFallback($: EngineInterface, folder: string): Promise<boolean> {
  const fellBack: GoneList = { read: () => $.state.get(goneRef), write: (kept, version) => $.state.set(goneRef, kept, { ifVersion: version }) }
  return newlyGone(fellBack, await $.session.id(), folder)
}

/**
 * One program started through the runner. One cut off at `init.until` leaves a `program-cut-off`
 * events line naming the program and how long it ran (null for one never started), then `CutOff`
 * is thrown, never an answer. Throws what the runner throws, and nothing else: the
 * program has run by the time its gone folder is noted, so that note is a step of its own and its
 * failure leaves the program's answer standing. Where the list of folders cannot be kept, the line
 * is written anyway.
 */
export async function ran($: EngineInterface, argv: readonly string[], init: StartInit): Promise<Started> {
  let out: Awaited<ReturnType<typeof started>>
  try {
    out = await started($, argv, init)
  } catch (err) {
    // The line is the record of the cut; the caller's step says it, since the cut is its failure.
    if (err instanceof CutOff) await event($, 'program-cut-off', { program: err.program, ms: err.ranMs, waiting: err.what })
    throw err
  }
  const { r, gone, unkept: notKept } = out
  for (const err of notKept) await fault($, `keep where it found ${argv[0] ?? 'a program'}`, `the Bash tool's shell is asked where ${argv[0] ?? 'it'} is again the next time`, err)
  if (gone !== null) {
    const first = await step($, `keep that ${gone} is gone`, 'its folder-gone line is written again the next time a program falls back from it', () => firstFallback($, gone))
    if ('said' in first || first.value) await event($, 'folder-gone', { folder: gone, program: argv[0] ?? '', instead: init.instead ?? null })
  }
  return r
}
