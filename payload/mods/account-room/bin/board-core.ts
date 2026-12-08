// The board helper's figures run: the shared readings turned into the board.json a Mac app draws.
// Every collaborator (gh, the clock, the disk, the login file, the time zone, which processes are
// alive) is passed in and none has a default, so only bin/board.ts, the entry point, builds the real
// ones and a test cannot reach GitHub or a real file by leaving one out.
//
// What callers can rely on:
// - The board is written whole or not at all: a copy is written beside it and renamed over it.
// - A failed run keeps every row with its figures and the times they were read, records why in
//   `problems`, and leaves `lastGoodReadAt` at the last run that read every reading.
// - The file is written in the board version the caller asks for, and a version this helper does not
//   write is refused with nothing written.
// - Nothing shaped like a sign in is ever written.

import { board, OTHER_MAC_RUN_MAX_MS, timeline } from '../hooks/board.ts'
import type { Board, BoardInput } from '../hooks/board.ts'
import type { Failure } from '../hooks/github.ts'
import { listReadingsIfChanged, readFile } from '../hooks/readings-io.ts'
import type { ReadingsIo } from '../hooks/readings-io.ts'
import type { Offset } from '../hooks/room.ts'
import { accountKey, macFiles, merge, nicknamesPath, parseMacFile, parseNicknames, withAccount } from '../hooks/store.ts'
import type { MacFile, Nicknames } from '../hooks/store.ts'

/**
 * The login file's account as mod-kit's readAccount gives it, which the entry point passes: its
 * fields, `{}` for no login, null for a file that cannot be read. Written out here rather than
 * imported, since nothing outside this mod's folder may be imported where its tests load.
 */
export type LoginAccount = { accountUuid?: string; organizationUuid?: string; emailAddress?: string; organizationName?: string }

/** The board versions this helper writes, oldest first. */
export const BOARD_VERSIONS: readonly number[] = [1]

/** The disk as the run uses it. `read` gives undefined for a file that is not there, and throws when one cannot be read. */
export type BoardFiles = {
  read: (path: string) => Promise<string | undefined>
  write: (path: string, text: string) => Promise<void>
  rename: (from: string, to: string) => Promise<void>
  remove: (path: string) => Promise<void>
  /** The names in a folder. */
  list: (dir: string) => Promise<string[]>
}

/** Everything a run works through. Each is required. */
export type Helper = {
  io: ReadingsIo
  files: BoardFiles
  /** The account the login file names, read through mod-kit's readAccount. */
  account: () => Promise<LoginAccount | null>
  /** The home folder, which holds the nicknames file. */
  home: string
  offset: Offset
  /** This run's process id, which names its own copy of the board while it is written. */
  pid: number
  /** Whether a process id is still running, so a copy a killed run left is cleared and a live one's is not. */
  alive: (pid: number) => boolean
}
const COLLABORATORS: readonly (keyof Helper)[] = ['io', 'files', 'account', 'home', 'offset', 'pid', 'alive']

/** What the app asked for: where the board goes, in which version, from which readings repository. */
export type Ask = { out: string; version: number; repo: string }

/** Something this run could not do, named by kind, and by Mac when it was one Mac's readings. */
export type Problem = { kind: string; why: string; mac: string | null }

type HeldFile = { sha: string | null; text: string }
/** What the next run starts from: the listing's ETag, each Mac's file as last read whole, the nicknames last read. */
type Held = { etag: string | null; files: Record<string, HeldFile>; nicknames: Nicknames | null }

/**
 * Version 1 of board.json. `builtAt` is when this file was written; `lastGoodReadAt` when a run last
 * read every reading (null when none has); `entries` the board now and at each later instant it
 * changes by time alone, the last saying the tile is not updating. `held` is the helper's own.
 */
export type BoardFileV1 = { v: 1; builtAt: number; lastGoodReadAt: number | null; inUse: string | null; problems: Problem[]; entries: Board[]; held: Held }

type Outcome = { wrote: boolean; problems: Problem[]; refused?: string }

const message = (err: unknown) => String((err as Error)?.message ?? err)
const isObject = (v: unknown): v is Record<string, unknown> => !!v && typeof v === 'object' && !Array.isArray(v)

const SIGN_IN_SHAPES: readonly [RegExp, string][] = [
  [/sk-ant-[a-z0-9]+-[A-Za-z0-9_-]{16,}/, 'an Anthropic key or token'],
  [/"(?:accessToken|refreshToken|access_token|refresh_token|oauthToken|oauth_token|apiKey|api_key)"\s*:/, 'a token field'],
  [/\bgh[opsur]_[A-Za-z0-9]{30,}/, 'a GitHub token'],
]

/** Which shape of sign in a text carries, or undefined when it carries none. */
export const signInIn = (text: string): string | undefined => SIGN_IN_SHAPES.find(([re]) => re.test(text))?.[1]

/** The last board's times and held state, or why it could not be read; undefined when there is none. */
const lastBoard = (text: string | undefined): { lastGoodReadAt: number | null; inUse: string | null; held: Held; entries: Board[] } | string | undefined => {
  if (text === undefined) return undefined
  let o: unknown
  try {
    o = JSON.parse(text)
  } catch (err) {
    return `it is not readable JSON (${message(err)})`
  }
  if (!isObject(o) || !isObject(o.held) || !isObject(o.held.files) || !Array.isArray(o.entries)) return 'it is not a board this helper wrote'
  const files: Record<string, HeldFile> = {}
  for (const [name, f] of Object.entries(o.held.files)) {
    if (isObject(f) && typeof f.text === 'string' && (f.sha === null || typeof f.sha === 'string')) files[name] = { sha: f.sha, text: f.text }
  }
  const nick = o.held.nicknames
  const nicknames = isObject(nick) ? parseNicknames(JSON.stringify({ v: 2, ...nick })) : null
  return {
    lastGoodReadAt: typeof o.lastGoodReadAt === 'number' ? o.lastGoodReadAt : null,
    inUse: typeof o.inUse === 'string' ? o.inUse : null,
    held: { etag: typeof o.held.etag === 'string' ? o.held.etag : null, files, nicknames: typeof nicknames === 'object' ? nicknames : null },
    entries: o.entries as Board[],
  }
}

const problemOf = (f: Failure, mac: string | null = null): Problem => ({ kind: f.kind, why: f.why, mac })

/**
 * A problem as it may be written or said. A problem's text can quote what failed (gh's own error,
 * a file that would not parse), and that can hold a sign in: one that does has its reason replaced
 * by a sentence naming the shape it held, never the value, and names no Mac whose name held one.
 */
export const withoutSignIn = (p: Problem): Problem => {
  const inMac = p.mac === null ? undefined : signInIn(p.mac)
  const inKind = signInIn(p.kind)
  const shape = signInIn(p.why) ?? inMac ?? inKind
  if (!shape) return p
  return { kind: inKind ? 'withheld' : p.kind, why: `the reason was withheld because it held a sign in (${shape})`, mac: inMac ? null : p.mac }
}

/** Where a run records its problems. Every problem goes in through `push`, so none is kept with a sign in. */
type Problems = { push: (p: Problem) => void }

/** The account in use, by its key; `known` when the login file could not be read. */
const accountInUse = async (h: Helper, known: string | null, problems: Problems) => {
  const a = await h.account()
  if (a === null) {
    problems.push({ kind: 'login-unreadable', why: 'the login file could not be read, so the account in use is the one last known', mac: null })
    return { key: known, who: undefined }
  }
  // The same test the account room applies: an id that is a string, even an empty organization's.
  if (typeof a.accountUuid !== 'string' || typeof a.organizationUuid !== 'string') return { key: null, who: undefined }
  const key = await accountKey(a.accountUuid, a.organizationUuid)
  return { key, who: { id: key, email: a.emailAddress ?? '', org: a.organizationName ?? '' } }
}

const nicknamesOf = async (h: Helper, held: Nicknames | null, problems: Problems): Promise<Nicknames> => {
  const fall = (why: string) => {
    problems.push({ kind: 'nicknames-unreadable', why: `the nicknames file ${why}, so the names last read are used`, mac: null })
    return held ?? { names: {} }
  }
  let text: string | undefined
  try {
    text = await h.files.read(nicknamesPath(h.home))
  } catch (err) {
    return fall(`could not be read (${message(err)})`)
  }
  if (text === undefined) return { names: {} }
  const parsed = parseNicknames(text)
  return typeof parsed === 'string' ? fall(`could not be read (${parsed})`) : parsed
}

/**
 * Each Mac's readings file: listed only if the folder changed, and a file read only when its sha
 * did. A file that cannot be read or parsed keeps its last good copy. `good` is whether every
 * reading was read; only then is the listing's ETag kept, so a later 304 never hides a failure.
 */
const readings = async (h: Helper, repo: string, held: Held, deadline: number, problems: Problems) => {
  const listed = await listReadingsIfChanged(h.io, repo, held.etag ?? undefined, deadline)
  if (!listed.ok) {
    problems.push(problemOf(listed))
    return { files: held.files, etag: held.etag, good: false }
  }
  if (!listed.value.changed) return { files: held.files, etag: held.etag, good: true }
  const entries = listed.value.entries
  const files: Record<string, HeldFile> = {}
  let good = true
  await Promise.all(
    macFiles(entries).map(async m => {
      const sha = entries.find(e => e.name === m.file)?.sha ?? null
      const was = held.files[m.file]
      if (was && sha !== null && was.sha === sha) {
        files[m.file] = was
        return
      }
      const keep = () => {
        good = false
        if (was) files[m.file] = was
      }
      const got = await readFile(h.io, repo, `readings/${m.file}`, deadline)
      if (!got.ok) {
        problems.push(problemOf(got, m.mac))
        return keep()
      }
      if (got.value === undefined) return
      const parsed = parseMacFile(got.value.text)
      if (typeof parsed === 'string') {
        problems.push({ kind: 'unparseable', why: parsed, mac: m.mac })
        return keep()
      }
      files[m.file] = { sha: got.value.sha, text: got.value.text }
    }),
  )
  return { files, etag: good ? (listed.value.etag ?? null) : null, good }
}

const WRITERS: Readonly<Record<number, (b: BoardFileV1) => object>> = { 1: b => b }

/**
 * The board written whole to `out`, or nothing: a text that carries a sign in is refused here,
 * whoever put it together, and the board there is left as it was.
 */
export const writeWhole = async (h: Helper, out: string, text: string) => {
  const carried = signInIn(text)
  if (carried) throw new Error(`it would have carried ${carried}`)
  const slash = out.lastIndexOf('/')
  const dir = slash > 0 ? out.slice(0, slash) : slash === 0 ? '/' : '.'
  const base = out.slice(slash + 1)
  const mine = `${out}.${h.pid}.writing`
  // A copy left by a run that was killed is cleared; one whose run is still going is left to it.
  for (const name of await h.files.list(dir)) {
    const pid = name.startsWith(`${base}.`) && name.endsWith('.writing') ? Number(name.slice(base.length + 1, -'.writing'.length)) : Number.NaN
    if (Number.isInteger(pid) && pid !== h.pid && !h.alive(pid)) await h.files.remove(`${dir === '/' ? '' : dir}/${name}`)
  }
  try {
    await h.files.write(mine, text)
    await h.files.rename(mine, out)
  } catch (err) {
    await h.files.remove(mine).catch(() => {})
    throw err
  }
}

/** One figures run: reads the readings and writes the board the app asked for. */
export const figuresRun = async (h: Helper, ask: Ask): Promise<Outcome> => {
  for (const k of COLLABORATORS) if (h?.[k] === undefined) throw new Error(`the board helper was not given ${k}`)
  if (!Number.isInteger(ask.version) || !BOARD_VERSIONS.includes(ask.version)) {
    return { wrote: false, problems: [], refused: `board version ${ask.version} was asked for, and this helper writes only version ${BOARD_VERSIONS.join(', ')}` }
  }
  const now = await h.io.now()
  const deadline = now + OTHER_MAC_RUN_MAX_MS
  // `recorded` is what the board and the caller are given, and only `problems.push` adds to it.
  const recorded: Problem[] = []
  const problems: Problems = { push: p => void recorded.push(withoutSignIn(p)) }

  let lastText: string | undefined
  try {
    lastText = await h.files.read(ask.out)
  } catch (err) {
    problems.push({ kind: 'last-board-unreadable', why: `the last board could not be read (${message(err)}), so the readings are read afresh`, mac: null })
  }
  const parsedLast = lastBoard(lastText)
  if (typeof parsedLast === 'string') problems.push({ kind: 'last-board-unreadable', why: `the last board could not be used: ${parsedLast}, so the readings are read afresh`, mac: null })
  const last = typeof parsedLast === 'object' ? parsedLast : undefined
  const held: Held = last?.held ?? { etag: null, files: {}, nicknames: null }

  const inUse = await accountInUse(h, last?.inUse ?? null, problems)
  const nicknames = await nicknamesOf(h, held.nicknames, problems)
  const read = await readings(h, ask.repo, held, deadline, problems)

  const files: MacFile[] = []
  for (const [name, f] of Object.entries(read.files)) {
    const parsed = parseMacFile(f.text)
    if (typeof parsed === 'string') problems.push({ kind: 'unparseable', why: parsed, mac: name.replace(/\.json$/, '') })
    else files.push(parsed)
  }
  let accounts = merge(files)
  if (inUse.who && !accounts.has(inUse.who.id)) accounts = withAccount(accounts, inUse.who)
  const input: BoardInput = { accounts, nicknames, inUse: inUse.key, offset: h.offset }

  const next: BoardFileV1 = {
    v: 1,
    builtAt: now,
    lastGoodReadAt: read.good ? now : (last?.lastGoodReadAt ?? null),
    inUse: inUse.key,
    problems: recorded,
    entries: timeline(input, now),
    held: { etag: read.etag, files: read.files, nicknames },
  }
  let text = `${JSON.stringify(WRITERS[ask.version]?.(next))}\n`
  const carried = signInIn(text)
  if (carried) {
    // The last board stands, with the time it was last read; only the problem is new.
    problems.push({ kind: 'would-write-a-sign-in', why: `the board would have carried ${carried}, so it was not written`, mac: null })
    const kept = last && !signInIn(JSON.stringify(last)) ? last : undefined
    const safe: BoardFileV1 = {
      v: 1,
      builtAt: now,
      lastGoodReadAt: kept?.lastGoodReadAt ?? null,
      inUse: kept?.inUse ?? null,
      problems: recorded,
      entries: kept?.entries ?? [{ ...board({ ...input, accounts: new Map() }, now), notUpdating: true }],
      held: kept?.held ?? { etag: null, files: {}, nicknames: null },
    }
    text = `${JSON.stringify(WRITERS[ask.version]?.(safe))}\n`
  }
  try {
    await writeWhole(h, ask.out, text)
  } catch (err) {
    problems.push({ kind: 'write-failed', why: `the board could not be written to ${ask.out} (${message(err)}), so the last one stands`, mac: null })
    return { wrote: false, problems: recorded }
  }
  return { wrote: true, problems: recorded }
}
