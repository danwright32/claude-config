// The committed exempt pairings file, read from inside the mod. It is one file in the mod's own
// folder, read each time it is asked of and never kept, so a pairing taken out of the file stops
// passing at the next change made on a Mac that holds the new file.
//
// Apart from pairings.ts so that the pass code can ask whether a pairing pass still stands without
// importing the pairing tool, which itself imports the pass code.

import type { EngineInterface } from 'claude-code'
import { PAIRINGS_FILE, readPairings, samePairing, type Pairing } from './pairings-format-1.ts'

/** Where the file is: beside the mod's hooks/ folder. */
export const pairingsPath = (root: string): string => `${root.replace(/\/+$/, '')}/${PAIRINGS_FILE}`

/**
 * The exempt pairings as the committed file holds them now. Throws when the file cannot be read or
 * does not read as one: a list that cannot be read exempts nothing, and the caller says so.
 */
export async function exemptPairings($: EngineInterface): Promise<Pairing[]> {
  const read = readPairings(await $.fs.read(pairingsPath($.plugin.root)))
  if ('unread' in read) throw new Error(`${PAIRINGS_FILE} does not read as the list of exempt pairings: ${read.unread}`)
  return read.pairings
}

/**
 * Whether a pass still passes as far as the pairings file goes. A pass of any other kind always
 * does, with no read of the file. A pairing pass does only while its pairing is in the file, so one
 * Dan switched back ends with the change that takes its entry out. Throws when the file cannot be
 * read.
 */
export async function pairingStands($: EngineInterface, pass: { kind: string; kindOfWork?: string; whatItIsFor?: string }): Promise<boolean> {
  if (pass.kind !== 'pairing') return true
  if (pass.kindOfWork === undefined || pass.whatItIsFor === undefined) return false
  const { kindOfWork, whatItIsFor } = pass
  return (await exemptPairings($)).some(p => samePairing(p, { kindOfWork, whatItIsFor }))
}
