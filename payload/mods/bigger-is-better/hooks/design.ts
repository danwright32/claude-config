// The settled design step: the design tool, which binds the pick Dan made in a design's how far to
// go round to the branch the design is built on, so the job is not asked for two versions twice.
//
// The round is asked through the offer tool, the expected direction as the version asked for and
// the ambitious one as the bigger version, so his answer is the one the offer's own dialog
// recorded. The settled design names that offer and the direction he chose. This tool reads the
// record out of the sealed file with the design rounds skill's own reader, checks it against the
// pick the offer holds, and writes the pass with the claim tool's code.
//
// A caller can rely on: nothing bound unless the file is sealed, its record reads, the offer it
// names holds a pick Dan made in this session, and the record and that pick say the same thing; a
// pass that is the one a claim writes, with the line a claim shows him; and every refusal logged
// with a reason of its own.

import type { EngineInterface, On } from 'claude-code'
import { GUARD, MOD, loadFirst, type OffersTool } from './feature.ts'
import { cutOwn } from './mod-kit/hold.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
import { OFFER_ID, isFields, type StoredPick } from './offer-format-4.ts'
import { OFFER_TOOL, storedOffer, type Stored } from './offer.ts'
import { EXEMPT_TOOL, claimFor, toolParts } from './passes.ts'
import { DECISIONS, event, logged } from './records.ts'
import { ran, step } from './step.ts'

const { agentOf, clip, refusal, strangers, SUBAGENT } = toolParts

export const DESIGN_TOOL = `mcp__${MOD}__design`

const text = (description: string) => ({ type: 'string', description })
export const DESIGN_SCHEMA = {
  type: 'object',
  properties: {
    design: text('The absolute path of the settled design file make-settled.py wrote, as it wrote it.'),
    path: text('The absolute path of a file or folder this job is about to change. It says which checkout and branch the pass is for.'),
  },
  required: ['design', 'path'],
}
export const DESIGN_DESCRIPTION =
  "Bind the pick Dan made in a settled design's how far to go round to the branch the design is built on, before the first change there. " +
  'The round is asked with the offer tool, and the settled design records that offer and the direction he chose. ' +
  'The guard reads the record from the sealed file, checks it against the pick the offer holds, and binds it as a claim does, showing Dan the same line. ' +
  'Only the main session binds one. A design with no such round binds nothing: that job gets an offer or an exemption of its own.'

// ---- The record ----

const DIRECTIONS = ['expected', 'ambitious'] as const
type Direction = (typeof DIRECTIONS)[number]
export type HowFar = { offer: string; chose: Direction } | { none: string }

// The pick each direction is, in the offer the round was asked through.
const PICK_OF: Record<Direction, StoredPick> = { expected: 'asked', ambitious: 'bigger' }
const KEYS = ['offer', 'chose', 'none']

/**
 * The how far record as the skill's reader prints it, or why it does not read. A record is a round
 * (the offer and the direction) or the reason the design had none, never both and never part of one.
 */
export const readHowFar = (printed: string): HowFar | { unread: string } => {
  let v: unknown
  try {
    v = JSON.parse(printed)
  } catch {
    return { unread: 'it is not JSON' }
  }
  if (!isFields(v)) return { unread: 'it is not a record' }
  const stranger = Object.keys(v).find(k => !KEYS.includes(k))
  if (stranger !== undefined) return { unread: `it has no place for "${clip(stranger, 40)}"` }
  if ('none' in v) {
    if ('offer' in v || 'chose' in v) return { unread: 'it holds both a round and a reason there was none' }
    return typeof v.none === 'string' && v.none.trim() !== '' ? { none: v.none } : { unread: 'it gives no reason the design had no such round' }
  }
  const { offer, chose } = v
  if (typeof offer !== 'string' || !OFFER_ID.test(offer)) return { unread: 'it names no offer the guard could have stored' }
  const direction = DIRECTIONS.find(d => d === chose)
  if (direction === undefined) return { unread: 'it does not say which direction Dan chose' }
  return { offer, chose: direction }
}

// ---- The reader ----

// The skill's reader takes the file on stdin. The shell answers 3 for a path holding no file, an
// exit the reader itself never gives, so a wrong path is told from a reader that broke.
export const HOW_FAR_SCRIPT = 'if [ ! -f "$2" ]; then exit 3; fi; exec python3 -I "$1" --how-far < "$2"'
const NO_FILE = 3
const READER = '.claude/skills/design-rounds/design_file.py'
const READ_MS = 10_000
// The words the reader starts its two refusals with, on stdout, at exit 1.
const NOT_SEALED = 'not sealed: '
const NO_RECORD = 'no how far record: '

/** The command that reads a settled design's how far record with the installed skill's reader. */
export const howFarArgv = (home: string, design: string): string[] => ['/bin/sh', '-c', HOW_FAR_SCRIPT, MOD, `${home}/${READER}`, design]

export type Read = { record: string } | { noFile: true } | { notSealed: string } | { noRecord: string }

const firstLine = (s: string) => s.trim().split('\n')[0] ?? ''

/** What the reader said of the file. It throws when the reader said nothing it is known to say. */
export async function recordIn($: EngineInterface, design: string): Promise<Read> {
  const home = await $.env.get('HOME')
  if (!home) throw new Error('HOME is not set, so the design rounds skill could not be found')
  const r = await ran($, howFarArgv(home, design), { timeoutMs: READ_MS })
  if (r.isStdoutTruncated) throw new Error('the reader printed more than could be read whole')
  if (r.exitCode === NO_FILE) return { noFile: true }
  const out = firstLine(r.stdout)
  if (r.exitCode === 0) return { record: out }
  if (r.exitCode === 1 && out.startsWith(NOT_SEALED)) return { notSealed: out.slice(NOT_SEALED.length) }
  if (r.exitCode === 1 && out.startsWith(NO_RECORD)) return { noRecord: out.slice(NO_RECORD.length) }
  throw new Error(`the reader exited ${r.exitCode}: ${clip(firstLine(r.stderr) || out || 'it printed nothing')}`)
}

// ---- The tool ----

type Answer = Awaited<ReturnType<typeof claimFor>>

const WHY_MAX = 160
const NOTHING = 'Nothing was bound.'
const AGAIN = 'Write the settled design again with make-settled.py and send the file it wrote.'

const designFault = (v: unknown): string[] => (typeof v === 'string' && v.startsWith('/') ? [] : ['"design" must be the absolute path of the settled design file make-settled.py wrote'])
const pathFault = (v: unknown): string[] => (typeof v === 'string' && v.startsWith('/') ? [] : ['"path" must be the absolute path of a file or folder this job is about to change'])

/** Why an input names no settled design to bind, or undefined when it does. */
export const designProblem = (input: Record<string, unknown>): string | undefined => {
  const faults = [...strangers(input, DESIGN_SCHEMA, 'design'), ...designFault(input.design), ...pathFault(input.path)]
  return faults.length ? refusal('design call', faults) : undefined
}

async function refused($: EngineInterface, why: string, deny: string, rest: Record<string, unknown> = {}): Promise<Answer> {
  await event($, 'design-refused', { why, ...rest })
  return { deny }
}

// What the offer holds where it is not what the record says, in the words Dan and the session read.
const holds = (id: string, picked: StoredPick): string =>
  picked === 'none-bigger-confirmed'
    ? `offer ${id} offered no bigger version, so it was not a how far to go round`
    : `offer ${id} holds his pick of ${picked === 'bigger' ? 'the bigger version' : 'the version he asked for'}`

async function takeDesign($: EngineInterface, input: Record<string, unknown>, agent: string | null): Promise<Answer> {
  if (agent !== null) return refused($, 'subagent', `Only the main session binds a settled design's pick. ${SUBAGENT}`, { agent })
  const problem = designProblem(input)
  if (problem !== undefined) return refused($, 'input', problem)
  const design = input.design as string
  const shown = clip(design)

  const readStep = await step($, 'read the settled design', 'nothing was bound', () => recordIn($, design))
  if ('said' in readStep) return { deny: `${readStep.said} Send it again, and if it fails again tell Dan.` }
  const read: Read = readStep.value
  if ('noFile' in read) return refused($, 'no-file', `${shown} holds no file. ${NOTHING} Send the path make-settled.py wrote the settled design to.`)
  if ('notSealed' in read) return refused($, 'not-sealed', `${shown} is not a settled design as make-settled.py wrote it: ${clip(read.notSealed, WHY_MAX)}. ${NOTHING} ${AGAIN}`)
  if ('noRecord' in read)
    return refused($, 'no-record', `${shown} holds no how far record the guard can bind: ${clip(read.noRecord, WHY_MAX)}. ${NOTHING} Give "howFar" in the spec, the offer the round was asked through and the direction Dan chose. ${AGAIN}`)
  const record = readHowFar(read.record)
  if ('unread' in record) return refused($, 'unread-record', `The how far record in ${shown} does not read: ${record.unread}. ${NOTHING} ${AGAIN}`)
  if ('none' in record)
    return refused(
      $,
      'no-round',
      `${shown} records that the design had no how far to go round (${clip(record.none, WHY_MAX)}), so it holds no pick of Dan's. ${NOTHING} Before the first change, make the offer with ${OFFER_TOOL} and put it to Dan, or say why the job needs none with ${loadFirst(EXEMPT_TOOL)}.`,
    )

  const id = record.offer
  const want = PICK_OF[record.chose]
  const storedStep = await step($, `read offer ${id}`, 'nothing was bound', () => storedOffer($, id))
  if ('said' in storedStep) return { deny: `${storedStep.said} Send it again, and if it fails again tell Dan.` }
  const stored: Stored | undefined = storedStep.value
  // An offer with no pick of his is refused by the claim below, in the claim's own words.
  if (stored?.state === 'picked' && stored.picked !== undefined && stored.picked.picked !== want)
    return refused(
      $,
      'disagrees',
      `${shown} records that Dan chose the ${record.chose} direction, and ${holds(id, stored.picked.picked)}. ${NOTHING} The offer holds what he answered: if the record is wrong, correct "howFar" in the spec and write the settled design again; if the round was asked another way, make the offer with ${OFFER_TOOL} and put it to him.`,
      { offer: id, chose: record.chose, picked: stored.picked.picked },
    )

  const claimed = await claimFor($, id, input.path as string, { tool: 'design', nothing: NOTHING, again: 'send the design call again' })
  if (!('result' in claimed)) return claimed
  await logged(
    $,
    DECISIONS,
    'design-settled',
    { offer: id, chose: record.chose, picked: want, design },
    `write the decisions line for the settled design bound to offer ${id}`,
    `the claim stands in the guard's store, and ${DECISIONS} does not say a settled design bound it`,
  )
  return { result: `${claimed.result} The pick was read from the settled design at ${shown}, which records that Dan chose the ${record.chose} direction.` }
}

/** The settled design feature: the design tool, and the hook that answers it. */
export const design = (on: On, tool: OffersTool) => {
  tool({ name: 'design', description: DESIGN_DESCRIPTION, inputSchema: DESIGN_SCHEMA })

  on('tool.call', { tool: DESIGN_TOOL }, async ($, e) => {
    const refusedBeneath = await $.modkit.screen(e)
    if (refusedBeneath) return refusedBeneath
    const x = e as unknown as Record<string, unknown>
    return takeDesign($, toolArgs(x), agentOf(x))
  }).catch(($, e, next) => cutOwn(GUARD, next))
}
