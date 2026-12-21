// How every feature of the guard writes to the store: a read that answers with the version a key
// is held at, and a write or a removal that lands only over the version it names. Every record of
// the guard's that two sessions can write at once is written through these, so of two writes made
// over one read only one lands.
//
// It imports no feature of the guard, so the reader and the writer of any record can import it
// without a cycle.
//
// A caller can rely on: readAt throwing TooOld on a Claude Code older than STORE_VERSIONS_SINCE,
// before the store is asked; setAt and deleteAt answering whether the write landed; each of them
// throwing where the store answers in another shape, never reading it as a write that landed; a
// write to a key with no removal rule (settled.ts) throwing before the store is asked; and a write
// the store refuses for size being tried once more after what is settled has been moved out, then
// throwing StoreFull, which says how full the store is.

import type { EngineInterface } from 'claude-code'
import { StoreFull, declared, looked, overLimit, relieved } from './settled.ts'
import { wrote, wroteAt } from './store-calls.ts'

export { STORE_VERSIONS_SINCE, TRIES, deleteAt, readAt, versioned } from './store-calls.ts'

// One write, tried once more where the store refused it for size and a clearing out could make
// room. The refusal the caller's hook then makes is the one it makes for any write that failed.
async function written<T>($: EngineInterface, key: string, write: () => Promise<T>): Promise<T> {
  declared(key)
  let kept: T
  try {
    kept = await write()
  } catch (err) {
    if (overLimit(err) === undefined) throw err
    const clearing = await relieved($)
    try {
      kept = await write()
    } catch (again) {
      const over = overLimit(again)
      if (over === undefined) throw again
      throw new StoreFull(over, clearing)
    }
  }
  await looked($)
  return kept
}

/** A write that lands only over the version it names, and whether it landed. */
export async function setAt($: EngineInterface, key: string, value: unknown, version: number): Promise<boolean> {
  return written($, key, () => wroteAt($, key, value, version))
}

/** A write over whatever the key holds, for a record no two sessions can lose a change of. */
export async function put($: EngineInterface, key: string, value: unknown): Promise<void> {
  return written($, key, () => wrote($, key, value))
}
