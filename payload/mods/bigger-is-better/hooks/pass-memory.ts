import type { EngineInterface } from 'claude-code'
import type { BiggerIsBetterPassSubjects } from '../types/index.d.ts'
import { MOD } from './feature.ts'
import { errorText } from './mod-kit/skew.ts'
import { isFields } from './offer-format-4.ts'
import { TRIES, readAt } from './versions.ts'

const memoryRef = { plugin: 'bigger-is-better', key: 'passSubjects' } as const

export type KeptPass = { key: string; value: unknown; version: number }

const subjectsIn = (value: unknown): BiggerIsBetterPassSubjects => (isFields(value) ? Object.fromEntries(Object.entries(value).flatMap(([key, subject]) => (typeof subject === 'string' ? [[key, subject]] : []))) : {})

function notRemembered($: EngineInterface, err: unknown): void {
  $.ui.log(`${MOD}: could not use its memory of which branch each pass belongs to, so the next search reads every pass: ${errorText(err, MOD)}`, { to: 'debug' })
}

async function remembered($: EngineInterface): Promise<BiggerIsBetterPassSubjects> {
  try {
    return subjectsIn((await $.state.get(memoryRef)).value)
  } catch (err) {
    notRemembered($, err)
    return {}
  }
}

async function remember($: EngineInterface, read: ReadonlyMap<string, string | undefined>, stillKept: ReadonlySet<string>): Promise<void> {
  try {
    for (let i = 0; i < TRIES; i++) {
      const held = await $.state.get(memoryRef)
      const before = subjectsIn(held.value)
      const next = Object.fromEntries(Object.entries(before).filter(([key]) => stillKept.has(key) && !read.has(key)))
      for (const [key, subject] of read) if (subject !== undefined) next[key] = subject
      const isUnchanged = Object.keys(next).length === Object.keys(before).length && Object.entries(next).every(([key, subject]) => before[key] === subject)
      if (isUnchanged || (await $.state.set(memoryRef, next, { ifVersion: held.version })).isSet) return
    }
    throw new Error('it kept changing as it was written')
  } catch (err) {
    notRemembered($, err)
  }
}

export async function eachPassOf(
  $: EngineInterface,
  prefix: string,
  isWanted: (subject: string) => boolean,
  subjectFixedByKey: (pass: KeptPass) => Promise<string | undefined>,
  take: (pass: KeptPass) => void,
): Promise<void> {
  const known = await remembered($)
  const keys = (await $.store.keys()).filter(key => key.startsWith(prefix))
  const read = new Map<string, string | undefined>()
  try {
    for (const key of keys) {
      const subject = known[key]
      if (subject !== undefined && !isWanted(subject)) continue
      const pass = { key, ...(await readAt($, key)) }
      read.set(key, await subjectFixedByKey(pass))
      take(pass)
    }
  } finally {
    await remember($, read, new Set(keys))
  }
}
