// The exempt pairings file as format 1 writes it, and its one reader. A pairing is a kind of work
// with what it is for; a job of an exempt pairing is built as asked with no picker. The file is
// payload/mods/bigger-is-better/pairings.json, committed, and changed only by a pull request made
// after Dan's answer to the guard's own question, so both Macs hold the same list and every entry
// can be seen and taken out again.
//
// Pure, and importing nothing but the two lists of labels: the mod (hooks/pairings.ts), the review
// script and the repository's suite all read the file through readPairings, so an entry one of
// them refuses is refused by all three.

import { KINDS_OF_WORK, WHAT_IT_IS_FOR } from './offer-format-1.ts'

/** The file's name, beside the mod's hooks/ folder. */
export const PAIRINGS_FILE = 'pairings.json'
/** The format the file is written in now. The file names the format that wrote it (`v`) and is read by that format's reader and no other. */
export const PAIRINGS_FORMAT = 1

export type KindOfWork = (typeof KINDS_OF_WORK)[number]
export type WhatItIsFor = (typeof WHAT_IT_IS_FOR)[number]
/** One exempt pairing: the day Dan decided it (`decided`, as YYYY-MM-DD) and the issue that records his decision. */
export type Pairing = { kindOfWork: KindOfWork; whatItIsFor: WhatItIsFor; decided: string; issue: number }
export type PairingsRead = { pairings: Pairing[] } | { unread: string }

const FAULTS_MAX = 5
const SAID_MAX = 60
const ENTRY_KEYS = ['kindOfWork', 'whatItIsFor', 'decided', 'issue']
const FILE_KEYS = ['v', 'pairings']

const isFields = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v)
const among = <T extends string>(list: readonly T[], v: unknown): v is T => list.some(x => x === v)
const clip = (v: unknown): string => {
  const s = typeof v === 'string' ? v : (JSON.stringify(v) ?? String(v))
  return s.length > SAID_MAX ? `${s.slice(0, SAID_MAX - 3)}...` : s
}
// A day that exists: the text reads back as the day it names, so 2026-02-30 is none.
const isDay = (v: unknown): v is string => {
  if (typeof v !== 'string' || !/^\d{4}-\d\d-\d\d$/.test(v)) return false
  const t = Date.parse(`${v}T00:00:00.000Z`)
  return !Number.isNaN(t) && new Date(t).toISOString().slice(0, 10) === v
}

/** How a sentence names a pairing. */
export const pairingName = (p: { kindOfWork: string; whatItIsFor: string }): string => `${p.kindOfWork}, ${p.whatItIsFor}`
/** Whether two pairings are the same one. */
export const samePairing = (a: { kindOfWork: unknown; whatItIsFor: unknown }, b: { kindOfWork: unknown; whatItIsFor: unknown }): boolean =>
  a.kindOfWork === b.kindOfWork && a.whatItIsFor === b.whatItIsFor

// What is wrong with one entry, each fault named by where the entry stands in the list.
const entryFaults = (e: unknown, n: number): string[] => {
  if (!isFields(e)) return [`entry ${n} is not an object`]
  const faults: string[] = []
  if (!among(KINDS_OF_WORK, e.kindOfWork)) faults.push(`entry ${n} has a "kindOfWork" outside the list (${clip(e.kindOfWork)})`)
  if (!among(WHAT_IT_IS_FOR, e.whatItIsFor)) faults.push(`entry ${n} has a "whatItIsFor" outside the list (${clip(e.whatItIsFor)})`)
  if (e.decided === undefined) faults.push(`entry ${n} has no "decided", the day Dan decided it`)
  else if (!isDay(e.decided)) faults.push(`entry ${n} has a "decided" that is no day written YYYY-MM-DD (${clip(e.decided)})`)
  if (e.issue === undefined) faults.push(`entry ${n} has no "issue", the number of the issue that records his decision`)
  else if (typeof e.issue !== 'number' || !Number.isInteger(e.issue) || e.issue < 1) faults.push(`entry ${n} has an "issue" that is no issue number (${clip(e.issue)})`)
  for (const k of Object.keys(e)) if (!ENTRY_KEYS.includes(k)) faults.push(`entry ${n} has a field this format does not know (${clip(k)})`)
  return faults
}

type PairingsReader = (x: Record<string, unknown>) => PairingsRead

const readPairings1: PairingsReader = x => {
  const faults: string[] = []
  for (const k of Object.keys(x)) if (!FILE_KEYS.includes(k)) faults.push(`the file has a field this format does not know (${clip(k)})`)
  if (!Array.isArray(x.pairings)) return { unread: 'it holds no "pairings" list' }
  const list: unknown[] = x.pairings
  const pairings: Pairing[] = []
  list.forEach((e, i) => {
    const found = entryFaults(e, i + 1)
    faults.push(...found)
    if (found.length || !isFields(e)) return
    const { kindOfWork, whatItIsFor, decided, issue } = e
    if (!among(KINDS_OF_WORK, kindOfWork) || !among(WHAT_IT_IS_FOR, whatItIsFor) || !isDay(decided) || typeof issue !== 'number') return
    if (pairings.some(p => samePairing(p, { kindOfWork, whatItIsFor }))) faults.push(`entry ${i + 1} names a pairing an earlier entry already names (${pairingName({ kindOfWork, whatItIsFor })})`)
    else pairings.push({ kindOfWork, whatItIsFor, decided, issue })
  })
  if (faults.length) return { unread: `${faults.slice(0, FAULTS_MAX).join('; ')}${faults.length > FAULTS_MAX ? `; and ${faults.length - FAULTS_MAX} more` : ''}` }
  return { pairings }
}

// One reader a format, so a rule a later format adds cannot unread a file already written.
const PAIRINGS_READERS: ReadonlyMap<number, PairingsReader> = new Map([[1, readPairings1]])

/**
 * The exempt pairings in the file's text, every entry checked, or why the file does not read. One
 * entry at fault unreads the whole file: a list read in part would exempt on some entries and say
 * nothing of the rest. A file naming a format with no reader here, or none, is read by no reader.
 */
export const readPairings = (text: string): PairingsRead => {
  let v: unknown
  try {
    v = JSON.parse(text)
  } catch {
    return { unread: 'it is not JSON' }
  }
  if (!isFields(v)) return { unread: 'it is not a JSON object' }
  const format: unknown = v.v
  const reader = typeof format === 'number' ? PAIRINGS_READERS.get(format) : undefined
  if (reader === undefined)
    return {
      unread: typeof format === 'number' && Number.isInteger(format) ? `it was written under format ${format}, and this version of the guard reads only format ${[...PAIRINGS_READERS.keys()].join(', ')}` : 'it names no format it was written under',
    }
  return reader(v)
}
