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
