// The store's versioned calls: a read that answers with the version a key is held at, and a write
// or a removal that lands only over the version it names. Every record of the guard's that two
// sessions can write at once is written through these, so of two writes made over one read only
// one lands.
//
// It imports no feature of the guard, so the reader and the writer of any record can import it
// without a cycle.
//
// A caller can rely on: readAt throwing TooOld on a Claude Code older than STORE_VERSIONS_SINCE,
// before the store is asked; setAt and deleteAt answering whether the write landed; and each of
// them throwing where the store answers in another shape, never reading it as a write that landed.

import type { EngineInterface } from 'claude-code'
import { isFields } from './offer-format-3.ts'
import { TooOld } from './records.ts'

/** The first Claude Code whose store answers a read with a version and takes a condition on a write. */
export const STORE_VERSIONS_SINCE = '2.1.333'

// The store's versioned calls are newer than the type files this repository checks its mods
// against, so each condition is handed over as a list those files read as empty, and each answer
// is taken as unknown and checked. A Claude Code older than STORE_VERSIONS_SINCE is turned away by
// `versioned` before the store is asked. An answer in another shape on any other Claude Code
// throws here and is said as the guard's own failure.
const VERSIONED = [{ isVersioned: true }] as unknown as []
const ifVersion = (version: number) => [{ ifVersion: version }] as unknown as []

type Release = readonly [number, number, number]
// A release as the three numbers its text starts with, or null where it starts with no such three.
const releaseOf =(text: unknown): Release | null => {
  const m = typeof text === 'string' ? /^(\d{1,6})\.(\d{1,6})\.(\d{1,6})(?!\d)/.exec(text) : null
  return m ? [Number(m[1]), Number(m[2]), Number(m[3])] : null
}
const older = (a: Release, b: Release): boolean => (a[0] !== b[0] ? a[0] < b[0] : a[1] !== b[1] ? a[1] < b[1] : a[2] < b[2])

// The release this load of the mod runs on, once the engine has said it: a loaded mod stays on the
// Claude Code that loaded it.
let running: Release | undefined

/**
 * Throws `TooOld` on a Claude Code older than STORE_VERSIONS_SINCE, before the store is asked:
 * such a release takes a write sent on a condition as a plain write, so none may reach it. It
 * stands on the read alone, since a write is sent on the version a read gave. A release that
 * cannot be read is let through, and the store's own answer is checked.
 */
export async function versioned($: EngineInterface): Promise<void> {
  if (running === undefined) {
    try {
      const said: unknown = await $.session.version()
      const read = releaseOf(isFields(said) ? said.version : undefined)
      if (read === null) return
      running = read
    } catch {
      return
    }
  }
  const needs = releaseOf(STORE_VERSIONS_SINCE)
  if (needs !== null && older(running, needs)) throw new TooOld(running.join('.'), STORE_VERSIONS_SINCE)
}

/** A stored value with the version it is held at, 0 for a key that holds nothing. Throws on a store without versions. */
export async function readAt($: EngineInterface, key: string): Promise<{ value: unknown; version: number }> {
  await versioned($)
  const r: unknown = await $.store.get(key, ...VERSIONED)
  if (!isFields(r) || typeof r.version !== 'number') throw new Error('the store gave no version with what it holds')
  return { value: r.value, version: r.version }
}
/** A write that lands only over the version it names, and whether it landed. */
export async function setAt($: EngineInterface, key: string, value: unknown, version: number): Promise<boolean> {
  const r: unknown = await $.store.set(key, value, ...ifVersion(version))
  if (!isFields(r) || typeof r.isSet !== 'boolean') throw new Error('the store did not say whether it kept the write')
  return r.isSet
}
/** A removal that lands only over the version it names, and whether it landed. */
export async function deleteAt($: EngineInterface, key: string, version: number): Promise<boolean> {
  const r: unknown = await $.store.delete(key, ...ifVersion(version))
  if (!isFields(r) || typeof r.isDeleted !== 'boolean') throw new Error('the store did not say whether it removed the entry')
  return r.isDeleted
}

/** How many times a change is written over a fresh read before it is given up as lost to other writes. */
export const TRIES = 3
