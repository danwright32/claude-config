// A world for the board helper's figures run in which every collaborator is a fake: gh answers from
// an invented readings repository, the disk is a map, and the clock moves only when told. Nothing
// here can reach GitHub or touch a real file. Used by tests/board-helper.test.ts, and by
// tools/account-limits-board.ts to write the board fixtures. Every account is invented.

import type { BoardFiles, Helper, LoginAccount } from '../bin/board-core.ts'
import { fromBase64, toBase64 } from '../hooks/github.ts'
import type { ReadingsIo, Run } from '../hooks/readings-io.ts'
import type { MacFile } from '../hooks/store.ts'

export const REPO = 'test-owner/readings'
export const LIST = `repos/${REPO}/contents/readings`
export const HOME = '/test-home'
export const OUT = '/boards/board.json'
export const MIN = 60_000
export const HOUR = 60 * MIN
export const DAY = 24 * HOUR
export const T0 = 1_796_000_000_000

export const OFFLINE: Run = { exitCode: 1, stdout: '', stderr: 'error connecting to api.github.com\ncheck your internet connection or https://githubstatus.com\n' }
export const LOGGED_OUT: Run = { exitCode: 4, stdout: '', stderr: 'To get started with GitHub CLI, please run:  gh auth login\n' }

const hash = (s: string) => {
  let h = 5381
  for (let i = 0; i < s.length; i++) h = ((h * 33) ^ s.charCodeAt(i)) >>> 0
  return h.toString(16)
}

/**
 * A readings repository behind a fake gh: a listing answers 304 when asked with its current ETag,
 * and each file comes with a sha of its text. `fault` answers every call while it is set.
 */
export const repo = (files: Record<string, string>) => {
  const state = { files: { ...files }, fault: undefined as Run | undefined, writeFault: undefined as Run | undefined, calls: [] as string[], timeouts: [] as number[] }
  const listing = () => JSON.stringify(Object.keys(state.files).sort().map(name => ({ name, type: 'file', sha: hash(state.files[name] as string) })))
  const run = async (argv: readonly string[], init: { timeoutMs: number; stdin?: string }): Promise<Run> => {
    if (argv[0] !== 'gh' || argv[1] !== 'api') throw new Error(`not a gh api call: ${argv.join(' ')}`)
    const isPut = argv[2] === '-X' && argv[3] === 'PUT'
    const path = String(isPut ? argv[4] : argv[2])
    state.calls.push(argv.slice(2).join(' '))
    state.timeouts.push(init.timeoutMs)
    if (state.fault) return state.fault
    if (path === LIST) {
      const etag = `"${hash(listing())}"`
      const asked = argv.indexOf('-H') >= 0 ? String(argv[argv.indexOf('-H') + 1]) : ''
      if (asked === `If-None-Match: ${etag}`) return { exitCode: 1, stdout: `HTTP/2.0 304 Not Modified\nEtag: ${etag}\r\n\r\n`, stderr: 'gh: HTTP 304\n' }
      return { exitCode: 0, stdout: `HTTP/2.0 200 OK\nEtag: ${etag}\r\n\r\n${listing()}`, stderr: '' }
    }
    const name = decodeURIComponent(path.slice(LIST.length + 1))
    const text = state.files[name]
    if (isPut) {
      if (state.writeFault) return state.writeFault
      const body = JSON.parse(init.stdin ?? '{}') as { content: string; sha?: string }
      if (body.sha !== (text === undefined ? undefined : hash(text))) return { exitCode: 1, stdout: '', stderr: `gh: ${name} does not match (HTTP 409)\n` }
      const next = fromBase64(body.content)
      state.files[name] = next
      return { exitCode: 0, stdout: JSON.stringify({ content: { sha: hash(next) } }), stderr: '' }
    }
    if (text === undefined) return { exitCode: 1, stdout: '{"message":"Not Found","status":"404"}', stderr: 'gh: Not Found (HTTP 404)\n' }
    return { exitCode: 0, stdout: JSON.stringify({ type: 'file', name, path: `readings/${name}`, encoding: 'base64', content: toBase64(text), sha: hash(text) }), stderr: '' }
  }
  return { state, run }
}

/** A disk as a map. While `failWrite` answers true for a path, a write to it writes half and throws. */
export const disk = (now: () => number, initial: Record<string, string> = {}) => {
  const files: Record<string, string> = { ...initial }
  const folders = new Map<string, number>()
  const state = { failWrite: (_: string) => false, unreadable: new Set<string>() }
  let lockHeld = false
  const said = (exitCode: number, stderr = ''): Run => ({ exitCode, stdout: '', stderr })
  const run = async (argv: readonly string[]): Promise<Run> => {
    const [program, ...rest] = argv
    const flags = rest.filter(a => a.startsWith('-'))
    const [from = '', to = ''] = rest.filter(a => !a.startsWith('-'))
    if (program === 'mkdir') {
      if (!flags.includes('-p') && (folders.has(from) || lockHeld)) return said(1, 'File exists')
      folders.set(from, now())
      return said(0)
    }
    if (program === 'mv') {
      if (!(from in files)) return said(1, 'No such file or directory')
      files[to] = files[from] as string
      delete files[from]
      return said(0)
    }
    if (program === 'rm') {
      if (!(from in files) && !flags.length) return said(1, 'No such file or directory')
      delete files[from]
      return said(0)
    }
    if (program === 'rmdir') return said(folders.delete(from) ? 0 : 1)
    throw new Error(`not a program this disk runs: ${argv.join(' ')}`)
  }
  const io: BoardFiles = {
    read: async path => {
      if (state.unreadable.has(path)) throw new Error(`EACCES: permission denied, open '${path}'`)
      return files[path]
    },
    write: async (path, text) => {
      if (state.failWrite(path)) {
        files[path] = text.slice(0, Math.floor(text.length / 2))
        throw new Error('killed')
      }
      files[path] = text
    },
    rename: async (from, to) => {
      const text = files[from]
      if (text === undefined) throw new Error(`ENOENT: no such file, rename '${from}'`)
      files[to] = text
      delete files[from]
    },
    remove: async path => {
      delete files[path]
    },
    modifiedAt: async path => (path.endsWith('/write.lock') && lockHeld ? now() : folders.get(path)),
    list: async dir => Object.keys(files).filter(p => p.startsWith(`${dir}/`) && !p.slice(dir.length + 1).includes('/')).map(p => p.slice(dir.length + 1)),
  }
  return { files, state, io, run, holdLock: () => void (lockHeld = true) }
}

/** The login file's account as mod-kit's readAccount gives it: its fields, {} for no login, null for a file that cannot be read. */
export const LOGIN: LoginAccount = { accountUuid: 'uuid-a', organizationUuid: 'org-uuid-a', emailAddress: 'user1@example.com', organizationName: 'Org A' }

export type World = ReturnType<typeof makeWorld>
export const makeWorld = (macs: Record<string, MacFile>, login: LoginAccount | null = LOGIN, start = T0) => {
  let t = start
  const r = repo(Object.fromEntries(Object.entries(macs).map(([k, v]) => [`${k}.json`, JSON.stringify(v)])))
  const d = disk(() => t)
  const run: ReadingsIo['run'] = (argv, init) => (argv[0] === 'gh' ? r.run(argv, init) : argv[0] === 'scutil' ? Promise.resolve({ exitCode: 0, stdout: 'mac-one\n', stderr: '' }) : d.run(argv))
  const io: ReadingsIo = { run, sleep: async ms => void (t += ms), now: () => t }
  const alive = new Set<number>()
  const who = { account: login }
  const helper = (pid = 100): Helper => ({
    io,
    files: d.io,
    account: async () => who.account,
    home: HOME,
    offset: () => 0,
    pid,
    alive: p => alive.has(p),
  })
  return { r, d, who, helper, alive, at: () => t, advance: (ms: number) => void (t += ms) }
}
