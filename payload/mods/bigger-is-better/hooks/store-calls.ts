import type { EngineInterface } from 'claude-code'
import { isFields } from './offer-format-4.ts'
import { TooOld } from './records.ts'

export const STORE_VERSIONS_SINCE = '2.1.333'

const VERSIONED = [{ isVersioned: true }] as unknown as []
const ifVersion = (version: number) => [{ ifVersion: version }] as unknown as []

type Release = readonly [number, number, number]
const releaseOf =(text: unknown): Release | null => {
  const m = typeof text === 'string' ? /^(\d{1,6})\.(\d{1,6})\.(\d{1,6})(?!\d)/.exec(text) : null
  return m ? [Number(m[1]), Number(m[2]), Number(m[3])] : null
}
const older = (a: Release, b: Release): boolean => (a[0] !== b[0] ? a[0] < b[0] : a[1] !== b[1] ? a[1] < b[1] : a[2] < b[2])

let running: Release | undefined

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

export async function readAt($: EngineInterface, key: string): Promise<{ value: unknown; version: number }> {
  await versioned($)
  const r: unknown = await $.store.get(key, ...VERSIONED)
  if (!isFields(r) || typeof r.version !== 'number') throw new Error('the store gave no version with what it holds')
  return { value: r.value, version: r.version }
}
export async function wroteAt($: EngineInterface, key: string, value: unknown, version: number): Promise<boolean> {
  const r: unknown = await $.store.set(key, value, ...ifVersion(version))
  if (!isFields(r) || typeof r.isSet !== 'boolean') throw new Error('the store did not say whether it kept the write')
  return r.isSet
}
export async function wrote($: EngineInterface, key: string, value: unknown): Promise<void> {
  await $.store.set(key, value)
}
export async function deleteAt($: EngineInterface, key: string, version: number): Promise<boolean> {
  const r: unknown = await $.store.delete(key, ...ifVersion(version))
  if (!isFields(r) || typeof r.isDeleted !== 'boolean') throw new Error('the store did not say whether it removed the entry')
  return r.isDeleted
}

export const TRIES = 3
