import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { WRITE_RETRY_MAX_MS } from '../hooks/board.ts'
import { toBase64 } from '../hooks/github.ts'
import { listReadings, listReadingsIfChanged, putFile, readEveryMac, readFile, WRITE_TRIES, writeMacFile } from '../hooks/readings-io.ts'
import type { ReadingsIo, Run } from '../hooks/readings-io.ts'
import { serialize } from '../hooks/store.ts'
import type { MacFile } from '../hooks/store.ts'

// The readings repository's calls, each answered by a fake runner on a fake clock, so nothing here
// can reach GitHub and nothing waits for real. The answers are gh's own, as github.test.ts holds them
// against the real repository.

const REPO = 'test-owner/readings'
const BASE = `repos/${REPO}`
const MIN = 60_000
const T0 = 1_790_000_000_000

const ok = (value: unknown): Run => ({ exitCode: 0, stdout: JSON.stringify(value), stderr: '' })
const refused = (status: number, text: string): Run => ({ exitCode: 1, stdout: JSON.stringify({ message: text, status: String(status) }), stderr: `gh: ${text} (HTTP ${status})\n` })
const OFFLINE: Run = { exitCode: 1, stdout: '', stderr: 'error connecting to api.github.com\ncheck your internet connection or https://githubstatus.com\n' }
const LOGGED_OUT: Run = { exitCode: 4, stdout: '', stderr: 'To get started with GitHub CLI, please run:  gh auth login\nAlternatively, populate the GH_TOKEN environment variable with a GitHub API authentication token.\n' }

const mac = (name: string): MacFile => ({ v: 2, mac: name, accounts: {} })
const fileAnswer = (path: string, text: string, sha: string) => ok({ type: 'file', name: path.split('/').pop(), path, encoding: 'base64', content: toBase64(text), sha })

type Call = { method: string; path: string; timeoutMs: number; at: number; sha?: string }
type Answer = Run | 'throws'

/**
 * A runner answering `gh api` calls by method and path, on a clock that moves only when a call takes
 * time or the code sleeps. A call that takes longer than the timeout it was given rejects at that
 * timeout, as the engine's runner does.
 */
const world = (answer: (method: string, path: string) => Answer, takesMs = 0) => {
  let t = T0
  const calls: Call[] = []
  const slept: number[] = []
  const io: ReadingsIo = {
    now: () => t,
    sleep: async ms => {
      slept.push(ms)
      t += ms
    },
    run: async (argv, init) => {
      const args = argv.slice(2)
      const method = args[0] === '-X' ? String(args[1]) : 'GET'
      const path = String(args[0] === '-X' ? args[2] : args[0])
      const sha = init.stdin === undefined ? undefined : (JSON.parse(init.stdin) as { sha?: string }).sha
      calls.push({ method, path, timeoutMs: init.timeoutMs, at: t, ...(sha ? { sha } : {}) })
      if (argv[0] !== 'gh' || argv[1] !== 'api') throw new Error(`not a gh api call: ${argv.join(' ')}`)
      if (takesMs > init.timeoutMs) {
        t += init.timeoutMs
        throw new Error(`timed out after ${init.timeoutMs} ms`)
      }
      t += takesMs
      const a = answer(method, path)
      if (a === 'throws') throw new Error('spawn gh ENOENT')
      return a
    },
  }
  return { io, calls, slept, now: () => t }
}

const everyCall = (a: Answer) => () => a
const worth = (file: MacFile | undefined) => ({ ...(file ?? mac('mac-a')), accounts: { ...(file?.accounts ?? {}) } })

test('GitHub unreachable is its own named failure from every call, never an empty list of readings', async () => {
  const { io } = world(everyCall(OFFLINE))
  for (const r of [await listReadings(io, REPO), await readFile(io, REPO, 'readings/mac-a.json'), await putFile(io, REPO, 'readings/mac-a.json', '{}', 'sha1', 'c'), await readEveryMac(io, REPO)]) {
    expect(r).toMatchObject({ ok: false, kind: 'unreachable' })
  }
})

test('gh not logged in is its own named failure from every call, never an empty list of readings', async () => {
  const { io } = world(everyCall(LOGGED_OUT))
  for (const r of [await listReadings(io, REPO), await readFile(io, REPO, 'readings/mac-a.json'), await putFile(io, REPO, 'readings/mac-a.json', '{}', 'sha1', 'c'), await readEveryMac(io, REPO)]) {
    expect(r).toEqual({ ok: false, kind: 'not-logged-in', why: 'gh is not logged in to GitHub (gh auth login)' })
  }
})

test('gh that cannot be run is its own named failure, apart from GitHub being unreachable', async () => {
  const { io } = world(everyCall('throws'))
  expect(await readEveryMac(io, REPO)).toEqual({ ok: false, kind: 'not-run', why: 'gh could not be run: spawn gh ENOENT' })
})

test('a repository this account cannot see is named as not found, and an empty one as no readings', async () => {
  const unseen = world((_, path) => (path === 'user' ? ok({ login: 'someone' }) : refused(404, 'Not Found')))
  expect(await readEveryMac(unseen.io, REPO)).toMatchObject({ ok: false, kind: 'not-found', status: 404 })
  const empty = world((_, path) => (path === BASE ? ok({ full_name: REPO }) : refused(404, 'This repository is empty.')))
  expect(await readEveryMac(empty.io, REPO)).toEqual({ ok: true, value: { files: [], notes: [], unavailable: [] } })
})

test('a readings file that does not parse is named for its Mac, and the other Macs are still read', async () => {
  const { io } = world((_, path) => {
    if (path === `${BASE}/contents/readings`) return ok([{ name: 'mac-a.json', type: 'file' }, { name: 'mac-b.json', type: 'file' }])
    if (path.endsWith('mac-a.json')) return fileAnswer('readings/mac-a.json', '{ not json', 'sha-a')
    return fileAnswer('readings/mac-b.json', serialize(mac('mac-b')), 'sha-b')
  })
  const r = await readEveryMac(io, REPO)
  expect(r.ok).toBe(true)
  if (!r.ok) return
  expect(r.value.files.map(f => f.mac)).toEqual(['mac-b'])
  expect(r.value.unavailable).toHaveLength(1)
  expect(r.value.unavailable[0]).toMatchObject({ mac: 'mac-a', kind: 'unparseable' })
  expect(r.value.unavailable[0]?.why).toMatch(/^not readable JSON/)
})

test("a Mac's own file that does not parse is a named failure, and nothing is written over it", async () => {
  const { io, calls } = world((method, path) => (method === 'GET' ? fileAnswer(path, '{ not json', 'sha-a') : ok({ content: { sha: 'never' } })))
  const r = await writeMacFile(io, REPO, { path: 'readings/mac-a.json', held: undefined, next: worth, commit: 'c', pauseMs: 0 })
  expect(r).toMatchObject({ ok: false, kind: 'unparseable' })
  expect(calls.filter(c => c.method === 'PUT')).toHaveLength(0)
})

test('a write refused because the file changed underneath is named stale, for a stale sha and for a file that appeared', async () => {
  const stale = world(everyCall(refused(409, 'readings/mac-a.json does not match sha1')))
  expect(await putFile(stale.io, REPO, 'readings/mac-a.json', '{}', 'sha1', 'c')).toMatchObject({ ok: false, kind: 'stale', status: 409 })
  const appeared = world(everyCall(refused(422, 'Invalid request.\n\n"sha" wasn\'t supplied.')))
  expect(await putFile(appeared.io, REPO, 'readings/mac-a.json', '{}', undefined, 'c')).toMatchObject({ ok: false, kind: 'stale', status: 422 })
})

test('a stale write is read again and tried over the new sha, and gives up named stale after WRITE_TRIES refusals', async () => {
  let sha = 0
  const { io, calls } = world(method => (method === 'GET' ? fileAnswer('readings/mac-a.json', serialize(mac('mac-a')), `sha${++sha}`) : refused(409, 'readings/mac-a.json does not match')))
  const r = await writeMacFile(io, REPO, { path: 'readings/mac-a.json', held: undefined, next: worth, commit: 'c', pauseMs: 0 })
  expect(r).toMatchObject({ ok: false, kind: 'stale' })
  if (r.ok) return
  expect(r.why).toBe(`GitHub refused the write ${WRITE_TRIES} times as stale, the last time with: gh api failed: readings/mac-a.json does not match (HTTP 409)`)
  const puts = calls.filter(c => c.method === 'PUT')
  expect(puts.map(p => p.sha)).toEqual(['sha1', 'sha2', 'sha3'])
})

test('a stale write that lands on a later try gives back the copy GitHub now holds', async () => {
  let refusals = 1
  const { io } = world(method => {
    if (method === 'GET') return fileAnswer('readings/mac-a.json', serialize(mac('mac-a')), 'sha-read')
    return refusals-- > 0 ? refused(409, 'does not match') : ok({ content: { sha: 'sha-new' } })
  })
  const r = await writeMacFile(io, REPO, { path: 'readings/mac-a.json', held: { file: mac('mac-a'), sha: 'sha-old' }, next: worth, commit: 'c', pauseMs: 0 })
  expect(r).toEqual({ ok: true, value: { held: { file: mac('mac-a'), sha: 'sha-new' }, wrote: true } })
})

// Every answer takes 19 seconds, just inside the 20 a call is given, and every write is refused.
const slowAndStale = () => {
  let sha = 0
  return world(method => (method === 'GET' ? fileAnswer('readings/mac-a.json', serialize(mac('mac-a')), `sha${++sha}`) : refused(409, 'does not match')), 19_000)
}

test('slow answers and a write refused every time still give up within WRITE_RETRY_MAX_MS on the injected clock', async () => {
  const { io, calls, now } = slowAndStale()
  const start = now()
  const r = await writeMacFile(io, REPO, { path: 'readings/mac-a.json', held: undefined, next: worth, commit: 'c', pauseMs: 0 })
  expect(r).toMatchObject({ ok: false, kind: 'stale' })
  expect(calls.filter(c => c.method === 'PUT')).toHaveLength(WRITE_TRIES)
  expect(now() - start).toBeLessThanOrEqual(WRITE_RETRY_MAX_MS)
})

test('a call is never given longer than what is left of WRITE_RETRY_MAX_MS, and one cut off at the deadline is named out of time', async () => {
  // A four minute pause after the first refusal leaves 22 seconds: the read takes 19, and the write
  // is given the 3 that are left, where it would otherwise be given 20.
  const { io, calls, slept, now } = slowAndStale()
  const start = now()
  const r = await writeMacFile(io, REPO, { path: 'readings/mac-a.json', held: undefined, next: worth, commit: 'c', pauseMs: 4 * MIN })
  expect(slept).toEqual([4 * MIN])
  for (const c of calls) expect(c.at + c.timeoutMs).toBeLessThanOrEqual(start + WRITE_RETRY_MAX_MS)
  expect(calls[calls.length - 1]?.timeoutMs).toBe(3_000)
  expect(now() - start).toBeLessThanOrEqual(WRITE_RETRY_MAX_MS)
  expect(r).toMatchObject({ ok: false, kind: 'out-of-time' })
  if (r.ok) return
  expect(r.why).toMatch(/^GitHub refused the write once as stale and the 5 minutes allowed for it ran out, the last time with: /)
})

test('a pause that would end past WRITE_RETRY_MAX_MS is not slept: the write gives up at once, named out of time', async () => {
  // Three minute pauses: the second try ends at 4 minutes 16 seconds, and a second pause would end
  // past the deadline.
  const { io, slept, now } = slowAndStale()
  const start = now()
  const r = await writeMacFile(io, REPO, { path: 'readings/mac-a.json', held: undefined, next: worth, commit: 'c', pauseMs: 3 * MIN })
  expect(slept).toEqual([3 * MIN])
  expect(now() - start).toBe(3 * MIN + 4 * 19_000)
  expect(r).toMatchObject({ ok: false, kind: 'out-of-time' })
  if (r.ok) return
  expect(r.why).toMatch(/^GitHub refused the write 2 times as stale and the 5 minutes allowed for it ran out/)
})

test('with nothing worth writing, no write is sent and the copy read is given back', async () => {
  const { io, calls } = world(() => fileAnswer('readings/mac-a.json', serialize(mac('mac-a')), 'sha-a'))
  const r = await writeMacFile(io, REPO, { path: 'readings/mac-a.json', held: undefined, next: () => undefined, commit: 'c', pauseMs: 0 })
  expect(r).toEqual({ ok: true, value: { held: { file: mac('mac-a'), sha: 'sha-a' }, wrote: false } })
  expect(calls.map(c => c.method)).toEqual(['GET'])
})

// A listing asked with an ETag, as gh answers it with --include (measured 2026-11-30).
const included = (status: number, etag: string, body: string): Run => ({ exitCode: status < 300 ? 0 : 1, stdout: `HTTP/2.0 ${status} X\nEtag: ${etag}\r\n\r\n${body}`, stderr: status < 300 ? '' : `gh: HTTP ${status}\n` })
const LISTED = JSON.stringify([{ name: 'mac-a.json', type: 'file', sha: 'sha-a' }])
const recording = (io: ReadingsIo) => {
  const argvs: string[][] = []
  const inner = io.run
  io.run = async (argv, init) => {
    argvs.push([...argv])
    return inner(argv, init)
  }
  return argvs
}

test('a listing asked with the ETag it was last given answers unchanged on a 304, and sends the ETag', async () => {
  const { io } = world(() => included(304, '"e1"', ''))
  const argvs = recording(io)
  expect(await listReadingsIfChanged(io, REPO, '"e1"')).toEqual({ ok: true, value: { changed: false } })
  expect(argvs).toEqual([['gh', 'api', `${BASE}/contents/readings`, '--include', '-H', 'If-None-Match: "e1"']])
})

test('a changed listing gives every entry with its sha and the new ETag, and a first listing sends no ETag', async () => {
  const { io } = world(() => included(200, '"e2"', LISTED))
  const argvs = recording(io)
  expect(await listReadingsIfChanged(io, REPO, undefined)).toEqual({ ok: true, value: { changed: true, etag: '"e2"', entries: [{ name: 'mac-a.json', type: 'file', sha: 'sha-a' }] } })
  expect(argvs[0]).toEqual(['gh', 'api', `${BASE}/contents/readings`, '--include'])
})

test('an asked listing names each failure as the plain one does: unreachable, not logged in, not a folder, unseen', async () => {
  expect(await listReadingsIfChanged(world(everyCall(OFFLINE)).io, REPO, '"e1"')).toMatchObject({ ok: false, kind: 'unreachable' })
  expect(await listReadingsIfChanged(world(everyCall(LOGGED_OUT)).io, REPO, '"e1"')).toMatchObject({ ok: false, kind: 'not-logged-in' })
  expect(await listReadingsIfChanged(world(() => included(200, '"e3"', '{"message":"x"}')).io, REPO, undefined)).toMatchObject({ ok: false, kind: 'not-a-folder' })
  expect(await listReadingsIfChanged(world(() => ({ exitCode: 0, stdout: LISTED, stderr: '' })).io, REPO, undefined)).toMatchObject({ ok: false, kind: 'not-json' })
  const unseen = world((_, path) => (path === 'user' ? ok({ login: 'someone' }) : refused(404, 'Not Found')))
  expect(await listReadingsIfChanged(unseen.io, REPO, undefined)).toMatchObject({ ok: false, kind: 'not-found', status: 404 })
  const empty = world((_, path) => (path === BASE ? ok({ full_name: REPO }) : refused(404, 'This repository is empty.')))
  expect(await listReadingsIfChanged(empty.io, REPO, undefined)).toEqual({ ok: true, value: { changed: true, etag: undefined, entries: [] } })
})

test('an asked listing is given no longer than what is left of its deadline, and none is started past it', async () => {
  const { io, calls, now } = world(() => included(304, '"e1"', ''))
  await listReadingsIfChanged(io, REPO, '"e1"', now() + 5_000)
  expect(calls[0]?.timeoutMs).toBe(5_000)
  expect(await listReadingsIfChanged(io, REPO, '"e1"', now() - 1)).toMatchObject({ ok: false, kind: 'out-of-time' })
})
