import type { ModKitGh } from '../.claude-plugin/types/mod-kit/index.d.ts'
import { gitEnvNamed, type ReadCmd } from './gitplace.ts'
import { MODE_DEF } from './modes.ts'
import { mergeRunOf } from './winddown.ts'
import { PRIVATE_PAGE } from './mod-kit/deliver.ts'
import { overnightData } from './overnightdata.ts'

// #1284: while asleep, nothing is handed to Dan, in any session. Dan, 2026-10-17: "some sessions
// give me something to do immediately (like this image popped up within minutes of me entering
// sleep mode) and some wait until the morning." Every prompt used to tell a sleeping session to
// deliver as when he is away, a private claude.ai page at once, and only the Artifact tool's open
// action was held, so any session whose turn ended overnight published there and then.
//
// Now a call that hands him a result is held in every session while asleep (a rule only in the
// prompt is a hope, L27), kept in that session, and when sleep mode ends, however it ends, the
// session is asked to deliver it, where he is then: every session reports at the same moment.
// Only the decisions live here; register.ts holds the calls and asks for them at wake.

const base = (p: string) => p.replace(/\/+$/, '').split('/').pop() || p
// A link is named by where it goes, never by its query or fragment, which can carry a token (L741).
const shown = (url: string) => url.replace(/[?#].*$/, '')
// The Claude Docs connector's tools that make or change a doc Dan reads (its name carries the
// connector's prefix, which differs by how it is attached).
const DOC_WRITE = /Claude_Docs__(?:create|batch|update)$/

/** What a call hands Dan, as its held row reads, or undefined when it hands him nothing. */
export const deliveryOf = (tool: string, input: Record<string, unknown>): string | undefined => {
  if (tool === 'Artifact') {
    const action = input.action ?? 'publish'
    if (action === 'open') return `Open ${typeof input.url === 'string' ? shown(input.url) : 'the page'}`
    // An asset upload stores a file the page refers to; it shows Dan nothing by itself.
    if (action !== 'publish' || input.asset === true) return undefined
    return `Publish ${typeof input.file_path === 'string' ? base(input.file_path) : 'a page'}`
  }
  if (DOC_WRITE.test(tool)) return 'Publish a Claude doc'
  return undefined
}

/** How a held delivery is refused: the grey card and the reason Claude reads. */
export const heldUntilWake = (label: string): { card: { guard: string; reason: string; safeWay: string }; deny: string } => ({
  card: { guard: 'Asleep', reason: `Held for the morning: ${label}.`, safeWay: 'Claude delivers it when you wake.' },
  deny: `Held until Dan wakes: sleep mode is on, so nothing is published or opened for him tonight, and "${label}" did not run. Keep what it would have shown as it is and carry on; when sleep mode ends this session is asked to deliver it, where Dan is then. Do not publish it another way.`,
})

/**
 * How what needs Dan at the Mac (a dialog, typing into an app) is refused while he sleeps: it waits
 * in the held card for the morning, as away holds it, but Claude is never told to publish a page in
 * its place, which away's refusal says and which would hand him a result overnight.
 */
export const heldAsleep = (label: string): { card: { guard: string; reason: string; safeWay: string }; deny: string } => ({
  card: { guard: 'Asleep', reason: `Held for the morning: ${label}.`, safeWay: 'It waits in the held card until you are up.' },
  deny: `Held: Dan is asleep, so "${label}" waits in the held card for the morning. Leave it, say in your final message what is waiting on him, and carry on; publish nothing in its place.`,
})

/** What every prompt says about delivering while asleep, in place of away's "deliver as a page now". */
export const ASLEEP_DELIVERY = `Dan is asleep, so hand him nothing tonight: publish no page and open nothing for him to read. Keep what you would deliver in a file, say in your final message where it is, and carry on; when sleep mode ends, this session is asked to deliver what it held, where he is then. Do not ${MODE_DEF.away.willNot}.`

/** One call held while asleep: its row, and the call as it was made, to be made again at wake. */
export type HeldDelivery = { label: string; call: string }
export type HeldMerge = HeldDelivery & { why: string }

/** A morning this session put to Dan (#1383): its night's generation (null when not known) and the held calls it carried. */
export type PutMorning = { generation: string | null; calls: string[] }

/**
 * Whether the morning about to be put is one this session already put (#1383): the same night, or
 * with the night already cleared, carrying no call the put one did not. A copy of the mod with fresh
 * memory reads the night and the held calls from $.state, where a mark that failed can leave them.
 */
export const alreadyPut = (put: PutMorning | null, night: { generation: string | null } | null, held: readonly HeldDelivery[]): boolean => {
  if (!put || !held.every(h => put.calls.includes(h.call))) return false
  return night === null || night.generation === put.generation
}

/** What a session is told at wake about what it held: empty when it held nothing. */
export const heldAtWake = (held: readonly HeldDelivery[]): string => {
  if (!held.length) return ''
  const n = held.length === 1 ? 'one thing' : `${held.length} things`
  return [
    `While Dan slept, this session held ${n} it would have handed him: ${held.map(h => h.label).join('; ')}. Deliver each now, where he is now (at home on the Mac as CLAUDE.md says, away as ${PRIVATE_PAGE}), making again the call held, as the block below gives it; anything since replaced by a newer copy is delivered once, as the newer copy.`,
    overnightData({ holds: 'the calls this session made overnight that were held until Dan woke', offer: 'delivered to Dan as each call was made; none is offered through a picker', lines: held.map(h => h.call) }),
  ].join('\n')
}

export type HeldDatabase = { deletes: boolean; why: string; unjudged?: true }
export type HeldRefused = HeldDelivery & { why?: string; database?: HeldDatabase }
type StoredHeld = { label: string; call: string; why?: unknown; banned?: unknown; database?: unknown }

const MARK_UNREAD = 'the reason it was held could not be read from what this session kept'

export const heldDatabaseOf = (stored: unknown): HeldDatabase | undefined => {
  if (stored === undefined) return undefined
  const mark = stored !== null && typeof stored === 'object' ? (stored as { deletes?: unknown; why?: unknown; unjudged?: unknown }) : {}
  const why = typeof mark.why === 'string' ? mark.why.trim() : ''
  if (typeof mark.deletes !== 'boolean' || !why) return { deletes: mark.deletes === true, why: MARK_UNREAD }
  return { deletes: mark.deletes, why, ...(mark.unjudged === true && !mark.deletes && why !== MARK_UNREAD ? { unjudged: true as const } : {}) }
}

export const neverJudged = (stored: unknown): boolean => heldDatabaseOf(stored)?.unjudged === true

const weight = (mark: HeldDatabase): number => (mark.deletes ? 3 : mark.why === MARK_UNREAD ? 2 : mark.unjudged ? 0 : 1)

export const outweighs = (kept: HeldDatabase, newer: HeldDatabase): boolean => weight(kept) > weight(newer)

export type HeldBranch = string | null

const branchKept = (stored: unknown): HeldBranch | undefined => (stored === null || (typeof stored === 'string' && stored !== '') ? stored : undefined)

export const branchOfReading = (reading: unknown): HeldBranch | undefined =>
  reading === null ? null : typeof reading === 'object' ? branchKept((reading as { branch?: unknown }).branch ?? undefined) : undefined

export const comesOffOnceRun = (row: { banned?: unknown; database?: unknown; folder?: unknown; branch?: unknown }, sentFrom: { folder: string; branch: HeldBranch | undefined }): boolean => {
  const heldOn = branchKept(row.branch)
  return (
    !row.banned &&
    (row.database === undefined || neverJudged(row.database)) &&
    typeof row.folder === 'string' &&
    row.folder !== '' &&
    row.folder === sentFrom.folder &&
    heldOn !== undefined &&
    heldOn === sentFrom.branch
  )
}

type Returned = { deny?: unknown; isError?: unknown; result?: unknown; text?: unknown }

const MOVED_TO_BACKGROUND = /^Command (?:running in background with ID|was manually backgrounded by user with ID|did not complete within its \S+ timeout and was moved to the background|was moved to the background)/

const resultOf = (r: Returned): { backgroundTaskId?: unknown; interrupted?: unknown; stdout?: unknown } => (typeof r.result === 'object' && r.result !== null ? r.result : {})

export const wentToBackground = (tool: string, input: Record<string, unknown>, r: Returned): boolean =>
  tool === 'Monitor' || input.run_in_background === true || typeof resultOf(r).backgroundTaskId === 'string' || MOVED_TO_BACKGROUND.test(String(r.text ?? '').trimStart())

const endedUninterrupted = (tool: string, r: Returned): boolean => {
  const result = resultOf(r)
  return tool === 'Bash' ? result.interrupted === false && typeof result.stdout === 'string' : result.interrupted !== true
}

export const ranToItsEnd = (tool: string, input: Record<string, unknown>, r: Returned): boolean =>
  !r.deny && !r.isError && endedUninterrupted(tool, r) && !wentToBackground(tool, input, r)

const HANDS_THE_WORK_ON: ReadonlySet<string> = new Set(['tmux', 'screen', 'coproc', 'launchctl', 'at', 'open', 'osascript'])
const programName = (word: string | undefined): string => (word ?? '').split('/').pop() ?? ''

export const oneCommandAlone = (raw: string, commands: readonly { words: string[]; behind?: string[] }[]): boolean => {
  const [only, ...more] = commands
  if (only === undefined || more.length > 0) return false
  const behind = only.behind ?? []
  if ([...behind, only.words[0]].some(word => HANDS_THE_WORK_ON.has(programName(word)))) return false
  return raw.trim().split(/\s+/).join(' ') === [...behind, ...only.words].join(' ')
}

const COULD_NAME_A_FOLDER: readonly RegExp[] = [
  /^--?[^=]*(?:dir|cwd|prefix|root|tree|folder|path|config)/i,
  /^-[A-Za-z0-9]*C/,
  /(?:^|=)(?:\/|~|\.\.)/,
  /\/\.\.(?:\/|$)/,
  /\$/,
]
type MayMerge = ReadCmd & { gh?: ModKitGh; mergeHelper?: ModKitGh }
const mergeNamedWhole = (c: MayMerge): boolean => mergeRunOf(c.mergeHelper ?? (c.gh?.sub === 'pr' && c.gh.act === 'merge' ? c.gh : undefined))?.repo !== undefined

export const namesItsFolder = (raw: string, commands: readonly MayMerge[]): boolean =>
  gitEnvNamed(raw, commands) ||
  commands.some(c => !mergeNamedWhole(c) && [...(c.behind ?? []), ...c.words.slice(1)].some(word => COULD_NAME_A_FOLDER.some(names => names.test(word))))

export const isRefused = (h: { banned?: unknown; database?: unknown }): boolean => Boolean(h.banned) || h.database !== undefined

export const bannedRows = (held: readonly StoredHeld[]): HeldRefused[] =>
  held.filter(isRefused).map(h => {
    const database = heldDatabaseOf(h.database)
    const why = typeof h.why === 'string' ? h.why.trim() : ''
    return { label: h.label, call: h.call, ...(why ? { why } : {}), ...(database ? { database } : {}) }
  })

export const NOT_TOLD = 'it could not be told to delete nothing'

export const KEPT_AND_ASKED = ' This session keeps it and asks Dan about it when sleep mode ends, whatever it would recommend, so there is no need to note it or keep it anywhere else.'

export const heldKind = (d: HeldDatabase): string => (d.deletes ? 'it deletes data' : NOT_TOLD)

export const heldBecause = (d: HeldDatabase): string => `${heldKind(d)}: ${d.why.replace(/\s+/g, ' ').trim().replace(/[.\s]+$/, '')}`

export const mustAskOf = (banned: readonly HeldRefused[]): [string, string][] =>
  banned.flatMap((b, k): [string, string][] => (b.database ? [[`9.${k + 1}`, heldKind(b.database)]] : []))
