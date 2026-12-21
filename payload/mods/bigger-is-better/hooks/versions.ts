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
import { StoreFull, charsOf, declared, looked, overLimit, relieved } from './settled.ts'
import { wrote, wroteAt } from './store-calls.ts'

export { STORE_VERSIONS_SINCE, TRIES, deleteAt, readAt, versioned } from './store-calls.ts'

async function written<T>($: EngineInterface, key: string, value: unknown, write: () => Promise<T>): Promise<T> {
  declared(key)
  let kept: T
  try {
    kept = await write()
  } catch (err) {
    const over = overLimit(err)
    if (over === undefined) throw err
    const relief = await relieved($, { ...over, writeChars: charsOf(key, value) })
    try {
      kept = await write()
    } catch (again) {
      const stillOver = overLimit(again)
      if (stillOver === undefined) throw again
      throw new StoreFull(stillOver, relief)
    }
  }
  await looked($)
  return kept
}

export async function setAt($: EngineInterface, key: string, value: unknown, version: number): Promise<boolean> {
  return written($, key, value, () => wroteAt($, key, value, version))
}

export async function put($: EngineInterface, key: string, value: unknown): Promise<void> {
  return written($, key, value, () => wrote($, key, value))
}
