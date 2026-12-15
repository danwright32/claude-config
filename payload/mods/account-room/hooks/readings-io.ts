// The readings repository's calls: listing, reading and writing the Macs' readings files through
// `gh api`, for the account room mod and the board helper alike, so both read and write the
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
import { macFiles, parseMacFile, serialize } from './store.ts'
import type { MacFile } from './store.ts'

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

/**
 * Every Mac's readings file, read and parsed, and the Macs whose file could not be, each with its
 * kind and why. A folder GitHub cannot list is a failure, never read as no readings.
 */
export const readEveryMac = async (io: ReadingsIo, repo: string): Promise<Answer<{ files: MacFile[]; unavailable: MacUnavailable[] }>> => {
  const listed = await listReadings(io, repo)
  if (!listed.ok) return listed
  const read = await Promise.all(macFiles(listed.value).map(async m => ({ m, f: await readFile(io, repo, `readings/${m.file}`) })))
  const files: MacFile[] = []
  const unavailable: MacUnavailable[] = []
  for (const { m, f } of read) {
    if (!f.ok) unavailable.push({ mac: m.mac, kind: f.kind, why: f.why })
    else if (f.value === undefined) unavailable.push({ mac: m.mac, kind: 'not-found', why: 'gone from the repository' })
    else {
      const parsed = parseMacFile(f.value.text)
      if (typeof parsed === 'string') unavailable.push({ mac: m.mac, kind: 'unparseable', why: parsed })
      else files.push(parsed)
    }
  }
  return { ok: true, value: { files, unavailable } }
}

/** A Mac's readings file as last read or written, with the sha GitHub holds it at. */
export type Held = { file: MacFile | undefined; sha: string | undefined }

export type MacWrite = {
  path: string
  /** The copy last read or written, tried first without a read. */
  held: Held | undefined
  /** The file to write over what GitHub holds, or undefined when it is not worth a write. */
  next: (file: MacFile | undefined, now: number) => MacFile | undefined
  commit: string
  /** How long to wait after a stale refusal before reading again; 0 reads again at once. */
  pauseMs: number
}

const MIN = 60_000
const stale = (n: number) => `GitHub refused the write ${n === 1 ? 'once' : `${n} times`} as stale`

/**
 * A Mac's readings file written over the sha it was read at, so GitHub refuses a write made over a
 * newer file; a refused write reads the file again and merges, up to WRITE_TRIES times, never
 * forcing. A file that cannot be parsed is never written over. The whole of it, retries and
 * pauses included, ends within WRITE_RETRY_MAX_MS on the clock passed: no call is given longer than
 * what is left, and work cut off there is named `out-of-time`. On success, the copy GitHub now
 * holds, or undefined when it cannot be told; on failure the caller drops its copy.
 */
export const writeMacFile = async (io: ReadingsIo, repo: string, w: MacWrite): Promise<Answer<{ held: Held | undefined; wrote: boolean }>> => {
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
      const parsed = got.value === undefined ? undefined : parseMacFile(got.value.text)
      // Never rewritten from one sighting: that would erase every other account's readings it
      // holds (L105). It is left for repair, and the card names it as unavailable.
      if (typeof parsed === 'string') return { ok: false, kind: 'unparseable', why: `this Mac's readings file on GitHub could not be read (${parsed}), so nothing is written over it until it is repaired or removed` }
      copy = { file: parsed, sha: got.value?.sha }
    }
    const file = w.next(copy.file, await io.now())
    if (!file) return { ok: true, value: { held: copy, wrote: false } }
    const put = await putFile(io, repo, w.path, serialize(file), copy.sha, w.commit, deadline)
    if (put.ok) return { ok: true, value: { held: put.value === undefined ? undefined : { file, sha: put.value }, wrote: true } }
    copy = undefined
    if (put.kind !== 'stale') return failed(put)
    refusals++
    refused = put.why
    if (refusals < WRITE_TRIES && w.pauseMs > 0) {
      // A pause that would end past the deadline leaves no time to read and write again.
      if ((await io.now()) + w.pauseMs >= deadline) return outOfTime(refused)
      await io.sleep(w.pauseMs)
    }
  }
  return { ok: false, kind: 'stale', why: `${stale(WRITE_TRIES)}, the last time with: ${refused}` }
}
