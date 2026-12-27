// The readings repository's calls: listing, reading and writing the Macs' readings files and their
// notes of deleted accounts through `gh api`, for the account room mod and the board helper alike, so both read and write the
// repository one way. Requests and answers are built and read in github.ts.
//
// Every call goes through the runner the caller passes, with the sleep and clock it passes, and
// none has a default: the mod passes the engine's, the helper its own, and a test a fake that
// cannot reach GitHub. So this file starts no program itself and imports nothing from the engine.
//
// Every failure comes back as its own kind (github.ts), never as an empty result: a folder that
// cannot be listed is not a repository with no readings, so a caller keeps what it last had.

import { WRITE_RETRY_MAX_MS } from './board.ts'
import { answerOf, contentsPath, entriesOf, fileOf, headedOf, putBody, shaAfterPut, unseenWhy } from './github.ts'
import type { Answer, Entry, Failure, RepoFile } from './github.ts'
import { deleteNoteFiles, deleteNotePath, macFiles, parseDeleteNote, parseMacFile, serialize, serializeDeleteNote, withDeletion } from './store.ts'
import type { DeleteNote, MacFile } from './store.ts'

/** One program's run as the runner reports it, whatever its exit code. */
export type Run = { exitCode: number; stdout: string; stderr: string }
/** Runs a program by its argument vector; rejects when it cannot start or is still running at timeoutMs. */
export type Runner = (argv: readonly string[], init: { timeoutMs: number; stdin?: string }) => Promise<Run>
/** What every call here runs through. */
export type ReadingsIo = { run: Runner; sleep: (ms: number) => Promise<void>; now: () => number | Promise<number> }

const GH_TIMEOUT_MS = 20_000
// How many times a write GitHub refuses as stale is read again and tried.
export const WRITE_TRIES = 3

const message = (err: unknown) => String((err as Error)?.message ?? err)

/**
 * One `gh api` call. With a deadline (a time on the clock passed), the call is given no longer than
 * what is left of it, none is started once it has passed, and a call that failed once it had
 * passed is named `out-of-time`, since the deadline cut it off whatever it says.
 */
const ghRun = async (io: ReadingsIo, args: string[], stdin?: string, deadline?: number): Promise<Run | Failure> => {
  const left = deadline === undefined ? GH_TIMEOUT_MS : Math.min(GH_TIMEOUT_MS, deadline - (await io.now()))
  if (left <= 0) return { ok: false, kind: 'out-of-time', why: 'the time allowed ran out before gh was run' }
  try {
    return await io.run(['gh', 'api', ...args], { timeoutMs: left, ...(stdin === undefined ? {} : { stdin }) })
  } catch (err) {
    const r = answerOf({ thrown: message(err) })
    if (r.ok) return { ok: false, kind: 'not-run', why: message(err) }
    return deadline !== undefined && (await io.now()) >= deadline ? { ...r, kind: 'out-of-time' } : r
  }
}

const ghApi = async (io: ReadingsIo, args: string[], stdin?: string, deadline?: number): Promise<Answer<unknown>> => {
  const r = await ghRun(io, args, stdin, deadline)
  return 'exitCode' in r ? answerOf(r) : r
}

/** Why a 404 came back for the repository, naming the account gh used. */
const unseen = async (io: ReadingsIo, repo: string, deadline?: number): Promise<Failure> => ({ ok: false, kind: 'not-found', status: 404, why: unseenWhy(repo, await ghApi(io, ['user'], undefined, deadline)) })

/** Every entry in the readings folder: none when the repository holds no readings yet. */
export const listReadings = async (io: ReadingsIo, repo: string): Promise<Answer<Entry[]>> => {
  const r = await ghApi(io, [contentsPath(repo, 'readings')])
  if (r.ok) return entriesOf(r.value)
  if (r.status !== 404) return r
  return noFolder(io, repo)
}

// No readings folder yet, and no repository this account can see, are both 404: the repository
// itself tells them apart, so an empty one is never reported as a fault, nor a fault as empty (L215).
const noFolder = async (io: ReadingsIo, repo: string, deadline?: number): Promise<Answer<Entry[]>> => {
  const there = await ghApi(io, [`repos/${repo}`], undefined, deadline)
  if (there.ok) return { ok: true, value: [] }
  return there.status === 404 ? unseen(io, repo, deadline) : there
}

/** A listing asked with the ETag last given: unchanged, or every entry with the new ETag. */
export type Listing = { changed: false } | { changed: true; etag: string | undefined; entries: Entry[] }

/**
 * The readings folder listed only if it changed since the listing that gave `etag`. GitHub answers
 * an unchanged folder 304 with no body, which does not count against the hourly allowance (measured
 * 2026-11-30), so a reader asking every minute pays only for the minutes something was written.
 */
export const listReadingsIfChanged = async (io: ReadingsIo, repo: string, etag: string | undefined, deadline?: number): Promise<Answer<Listing>> => {
  const r = await ghRun(io, [contentsPath(repo, 'readings'), '--include', ...(etag === undefined ? [] : ['-H', `If-None-Match: ${etag}`])], undefined, deadline)
  if (!('exitCode' in r)) return r
  const h = headedOf(r.stdout)
  if (h?.status === 304) return { ok: true, value: { changed: false } }
  if (r.exitCode === 0) {
    if (!h) return { ok: false, kind: 'not-json', why: 'GitHub answered with no status line, so the listing cannot be read' }
    const body = answerOf({ exitCode: 0, stdout: h.body, stderr: '' })
    if (!body.ok) return body
    const entries = entriesOf(body.value)
    return entries.ok ? { ok: true, value: { changed: true, etag: h.etag, entries: entries.value } } : entries
  }
  const failed = answerOf(r)
  if (failed.ok || failed.status !== 404) return failed.ok ? { ok: false, kind: 'gh-failed', why: `gh api exited ${r.exitCode}` } : failed
  const none = await noFolder(io, repo, deadline)
  return none.ok ? { ok: true, value: { changed: true, etag: undefined, entries: none.value } } : none
}

/** One file's text and sha; undefined when GitHub has no such file (404). */
export const readFile = async (io: ReadingsIo, repo: string, path: string, deadline?: number): Promise<Answer<RepoFile | undefined>> => {
  const r = await ghApi(io, [contentsPath(repo, path)], undefined, deadline)
  if (!r.ok) return r.status === 404 ? { ok: true, value: undefined } : r
  return fileOf(r.value, path)
}

/**
 * A file written whole over the sha it was read at (none for a new file), so a write made since is
 * refused as `stale` (409, or 422 for a file that appeared) rather than overwritten. The file's new sha.
 */
export const putFile = async (io: ReadingsIo, repo: string, path: string, text: string, sha: string | undefined, commit: string, deadline?: number): Promise<Answer<string | undefined>> => {
  const r = await ghApi(io, ['-X', 'PUT', contentsPath(repo, path), '--input', '-'], putBody(text, sha, commit), deadline)
  if (r.ok) return { ok: true, value: shaAfterPut(r.value) }
  if (r.status === 409 || r.status === 422) return { ...r, kind: 'stale' }
  return r.status === 404 ? unseen(io, repo, deadline) : r
}

/** A Mac whose readings GitHub could not give, with why. */
export type MacUnavailable = { mac: string; kind: Failure['kind']; why: string }

export const deleteNoteUnread = (why: string) => `its note of deleted accounts could not be read: ${why}`

export type EveryMac = { files: MacFile[]; notes: DeleteNote[]; unavailable: MacUnavailable[] }

export const readEveryMac = async (io: ReadingsIo, repo: string): Promise<Answer<EveryMac>> => {
  const listed = await listReadings(io, repo)
  if (!listed.ok) return listed
  const unavailable: MacUnavailable[] = []
  const readAll = async <T extends object>(named: { mac: string; file: string }[], parse: (text: string) => T | string, saying: (why: string) => string): Promise<T[]> => {
    const read = await Promise.all(named.map(async m => ({ mac: m.mac, f: await readFile(io, repo, `readings/${m.file}`) })))
    return read.flatMap(({ mac, f }) => {
      const lost = (kind: Failure['kind'], why: string): T[] => {
        unavailable.push({ mac, kind, why: saying(why) })
        return []
      }
      if (!f.ok) return lost(f.kind, f.why)
      if (f.value === undefined) return lost('not-found', 'gone from the repository')
      const parsed = parse(f.value.text)
      return typeof parsed === 'string' ? lost('unparseable', parsed) : [parsed]
    })
  }
  const [files, notes] = await Promise.all([
    readAll(macFiles(listed.value), parseMacFile, why => why),
    readAll(deleteNoteFiles(listed.value), parseDeleteNote, deleteNoteUnread),
  ])
  return { ok: true, value: { files, notes, unavailable } }
}

export const macName = async (run: (argv: readonly string[]) => Promise<Run>): Promise<string | null> => {
  const r = await run(['scutil', '--get', 'LocalHostName']).catch(() => undefined)
  return (r?.exitCode === 0 && r.stdout.trim()) || null
}

export type HeldFile<T> = { file: T | undefined; sha: string | undefined }
export type Held = HeldFile<MacFile>

type OwnWrite<T> = {
  path: string
  held: HeldFile<T> | undefined
  next: (file: T | undefined, now: number) => T | undefined
  commit: string
  pauseMs: number
}
export type MacWrite = OwnWrite<MacFile>
type Format<T> = { what: string; parse: (text: string) => T | string; serialize: (file: T) => string }

const MIN = 60_000
const stale = (n: number) => `GitHub refused the write ${n === 1 ? 'once' : `${n} times`} as stale`

const writeOwnFile = async <T extends object>(io: ReadingsIo, repo: string, w: OwnWrite<T>, format: Format<T>): Promise<Answer<{ held: HeldFile<T> | undefined; wrote: boolean }>> => {
  const deadline = (await io.now()) + WRITE_RETRY_MAX_MS
  let refusals = 0
  let refused = ''
  const outOfTime = (last: string): Failure => ({
    ok: false,
    kind: 'out-of-time',
    why: `${refusals ? stale(refusals) : 'GitHub did not take the write'} and the ${WRITE_RETRY_MAX_MS / MIN} minutes allowed for it ran out, the last time with: ${last}`,
  })
  const failed = (r: Failure) => (r.kind === 'out-of-time' ? outOfTime(r.why) : r)
  let copy = w.held
  for (let i = 0; i < WRITE_TRIES; i++) {
    if (!copy) {
      const got = await readFile(io, repo, w.path, deadline)
      if (!got.ok) return failed(got)
      const parsed = got.value === undefined ? undefined : format.parse(got.value.text)
      if (typeof parsed === 'string') return { ok: false, kind: 'unparseable', why: `this Mac's ${format.what} on GitHub could not be read (${parsed}), so nothing is written over it until it is repaired or removed` }
      copy = { file: parsed, sha: got.value?.sha }
    }
    const file = w.next(copy.file, await io.now())
    if (!file) return { ok: true, value: { held: copy, wrote: false } }
    const put = await putFile(io, repo, w.path, format.serialize(file), copy.sha, w.commit, deadline)
    if (put.ok) return { ok: true, value: { held: put.value === undefined ? undefined : { file, sha: put.value }, wrote: true } }
    copy = undefined
    if (put.kind !== 'stale') return failed(put)
    refusals++
    refused = put.why
    if (refusals < WRITE_TRIES && w.pauseMs > 0) {
      if ((await io.now()) + w.pauseMs >= deadline) return outOfTime(refused)
      await io.sleep(w.pauseMs)
    }
  }
  return { ok: false, kind: 'stale', why: `${stale(WRITE_TRIES)}, the last time with: ${refused}` }
}

export const writeMacFile = (io: ReadingsIo, repo: string, w: MacWrite) => writeOwnFile(io, repo, w, { what: 'readings file', parse: parseMacFile, serialize })

export const writeDeletion = (io: ReadingsIo, repo: string, d: { mac: string; id: string; seenAt: number }) =>
  writeOwnFile<DeleteNote>(
    io,
    repo,
    { path: deleteNotePath(d.mac), held: undefined, next: (note, now) => withDeletion(note, d.mac, d.id, d.seenAt, now), commit: `Accounts deleted on ${d.mac}`, pauseMs: 0 },
    { what: 'note of deleted accounts', parse: parseDeleteNote, serialize: serializeDeleteNote },
  )
