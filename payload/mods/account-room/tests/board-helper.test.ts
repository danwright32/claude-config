import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { BOARD_VERSIONS, figuresRun, signInIn, withoutSignIn, writeWhole } from '../bin/board-core.ts'
import type { BoardFileV1, Helper } from '../bin/board-core.ts'
import { FRESH_MS, OTHER_MAC_RUN_MAX_MS } from '../hooks/board.ts'
import { accountKey, nicknamesPath } from '../hooks/store.ts'
import type { MacFile } from '../hooks/store.ts'
import { HOME, HOUR, LIST, LOGGED_OUT, LOGIN, makeWorld, MIN, OFFLINE, OUT, REPO, T0 } from './board-fakes.ts'
import type { World } from './board-fakes.ts'
import type { Run } from '../hooks/readings-io.ts'

// The board helper's figures run, with every collaborator a fake (tests/board-fakes.ts). The entry
// point passes mod-kit's real readAccount; tests/test-account-limits-board.sh runs it against a login
// file. Every account is invented.

const ask = { out: OUT, version: 1, repo: REPO }
const NICKNAMES = nicknamesPath(HOME)
const boardOf = (w: World): BoardFileV1 => JSON.parse(w.d.files[OUT] as string) as BoardFileV1
const rowsOf = (w: World) => boardOf(w).entries[0]?.rows ?? []

let keyA = ''
let keyB = ''
let keyC = ''
const keys = async () => {
  keyA = await accountKey('uuid-a', 'org-uuid-a')
  keyB = await accountKey('uuid-b', 'org-uuid-b')
  keyC = await accountKey('uuid-c', '')
}

const reading = (five: number, week: number, takenAt = T0 - 5 * MIN) => ({
  takenAt,
  five: { used: five, resetsAt: T0 + 3 * HOUR },
  week: { used: week, resetsAt: T0 + 4 * 24 * HOUR },
  fable: { used: 15, resetsAt: T0 + 5 * 24 * HOUR },
})
const macs = (): Record<string, MacFile> => ({
  'mac-one': { v: 2, mac: 'mac-one', accounts: { [keyA]: { email: 'user1@example.com', org: 'Org A', seenAt: T0 - MIN, reading: reading(20, 40) } } },
  'mac-two': {
    v: 2,
    mac: 'mac-two',
    accounts: {
      [keyB]: { email: 'user2@example.com', org: 'Org B', seenAt: T0 - MIN, reading: reading(10, 30) },
      [keyC]: { email: 'user3@example.com', org: '', seenAt: T0 - MIN },
    },
  },
})

test('a first run reads every Mac file and writes a board of every account the readings hold, the one in use first', async () => {
  await keys()
  const w = makeWorld(macs())
  const out = await figuresRun(w.helper(), ask)
  expect(out).toEqual({ wrote: true, problems: [] })
  const b = boardOf(w)
  expect(b).toMatchObject({ v: 1, builtAt: T0, lastGoodReadAt: T0, inUse: keyA, problems: [] })
  expect(rowsOf(w).map(r => r.key)).toEqual([keyA, keyB, keyC])
  expect(rowsOf(w).map(r => r.cells.map(c => c.used))).toEqual([[20, 40, 15], [10, 30, 15], [null, null, null]])
  expect(rowsOf(w)[2]).toMatchObject({ neverRead: true, name: 'user3@example.com' })
  expect(b.entries[b.entries.length - 1]?.notUpdating).toBe(true)
  expect(w.r.state.calls).toEqual([`${LIST} --include`, `${LIST}/mac-one.json`, `${LIST}/mac-two.json`])
})

test('the account in use is on the board even before any Mac has recorded it', async () => {
  await keys()
  const w = makeWorld({}, { ...LOGIN, accountUuid: 'uuid-new', emailAddress: 'user4@example.com' })
  await figuresRun(w.helper(), ask)
  const newKey = await accountKey('uuid-new', 'org-uuid-a')
  expect(rowsOf(w)).toHaveLength(1)
  expect(rowsOf(w)[0]).toMatchObject({ key: newKey, inUse: true, neverRead: true, name: 'user4@example.com (Org A)' })
})

test('a Mac file still at version 1 puts its accounts on the board with none of its figures, beside another Mac figures (#3979)', async () => {
  await keys()
  const w = makeWorld(macs())
  w.r.state.files['mac-two.json'] = JSON.stringify({ ...macs()['mac-two'], v: 1 })
  expect(await figuresRun(w.helper(), ask)).toEqual({ wrote: true, problems: [] })
  expect(rowsOf(w).map(r => r.key)).toEqual([keyA, keyB, keyC])
  expect(rowsOf(w).map(r => r.cells.map(c => c.used))).toEqual([[20, 40, 15], [null, null, null], [null, null, null]])
  expect(rowsOf(w)[1]).toMatchObject({ neverRead: true })
})

test('a run whose listing is unchanged reads no file, keeps every figure, and vouches for them anew', async () => {
  await keys()
  const w = makeWorld(macs())
  await figuresRun(w.helper(), ask)
  w.advance(MIN)
  w.r.state.calls.length = 0
  expect(await figuresRun(w.helper(), ask)).toEqual({ wrote: true, problems: [] })
  expect(w.r.state.calls).toHaveLength(1)
  expect(w.r.state.calls[0]).toMatch(/^repos\/test-owner\/readings\/contents\/readings --include -H If-None-Match: "/)
  expect(boardOf(w)).toMatchObject({ builtAt: T0 + MIN, lastGoodReadAt: T0 + MIN })
  expect(rowsOf(w).map(r => r.cells.map(c => c.used))).toEqual([[20, 40, 15], [10, 30, 15], [null, null, null]])
})

test('a reading written to one Mac file reaches the board on the next run, and only that file is read again', async () => {
  await keys()
  const w = makeWorld(macs())
  await figuresRun(w.helper(), ask)
  w.advance(MIN)
  const two = macs()['mac-two'] as MacFile
  w.r.state.files['mac-two.json'] = JSON.stringify({ ...two, accounts: { ...two.accounts, [keyC]: { email: 'user3@example.com', org: '', seenAt: T0, reading: reading(55, 66, T0) } } })
  w.r.state.calls.length = 0
  await figuresRun(w.helper(), ask)
  expect(w.r.state.calls.slice(1)).toEqual([`${LIST}/mac-two.json`])
  expect(rowsOf(w).find(r => r.key === keyC)?.cells.map(c => c.used)).toEqual([55, 66, 15])
})

const failsKeepingTheBoard = async (fault: Run, kind: string) => {
  await keys()
  const w = makeWorld(macs())
  await figuresRun(w.helper(), ask)
  const before = rowsOf(w)
  w.advance(2 * HOUR)
  w.r.state.fault = fault
  const out = await figuresRun(w.helper(), ask)
  expect(out.wrote).toBe(true)
  expect(out.problems.map(p => p.kind)).toEqual([kind])
  const b = boardOf(w)
  expect(b).toMatchObject({ builtAt: T0 + 2 * HOUR, lastGoodReadAt: T0, problems: [{ kind, mac: null }] })
  // Every row stays, with its figures and the time they were read, never 0% and never emptied.
  expect(rowsOf(w).map(r => r.key)).toEqual(before.map(r => r.key))
  expect(rowsOf(w).map(r => r.cells.map(c => c.used))).toEqual([[20, 40, 15], [10, 30, 15], [null, null, null]])
  expect(rowsOf(w)[1]?.cells[1]).toMatchObject({ used: 30, readAt: T0 - 5 * MIN })
}

test('R2: GitHub unreachable keeps every row with its figures and their times, and records the problem', async () => {
  await failsKeepingTheBoard(OFFLINE, 'unreachable')
})

test('R2: gh not logged in keeps every row with its figures and their times, and records the problem', async () => {
  await failsKeepingTheBoard(LOGGED_OUT, 'not-logged-in')
})

test('R2: a Mac file that does not parse keeps its last good figures, records the problem by Mac, and is read again next run', async () => {
  await keys()
  const w = makeWorld(macs())
  await figuresRun(w.helper(), ask)
  w.advance(MIN)
  w.r.state.files['mac-two.json'] = '{ not json'
  const out = await figuresRun(w.helper(), ask)
  expect(out.problems).toEqual([{ kind: 'unparseable', mac: 'mac-two', why: expect.stringMatching(/^not readable JSON/) }])
  expect(boardOf(w)).toMatchObject({ lastGoodReadAt: T0 })
  expect(rowsOf(w).find(r => r.key === keyB)?.cells.map(c => c.used)).toEqual([10, 30, 15])
  // The listing's ETag was not kept, so the next run does not take a 304 as the fault being fixed.
  w.advance(MIN)
  w.r.state.calls.length = 0
  await figuresRun(w.helper(), ask)
  expect(w.r.state.calls).toEqual([`${LIST} --include`, `${LIST}/mac-two.json`])
  expect(boardOf(w).problems).toHaveLength(1)
  w.r.state.files['mac-two.json'] = JSON.stringify(macs()['mac-two'])
  w.advance(MIN)
  expect((await figuresRun(w.helper(), ask)).problems).toEqual([])
  expect(boardOf(w)).toMatchObject({ lastGoodReadAt: T0 + 3 * MIN, problems: [] })
})

test('R2: the login file unreadable keeps the account last known in use, and records the problem', async () => {
  await keys()
  const w = makeWorld(macs())
  await figuresRun(w.helper(), ask)
  w.who.account = null
  w.advance(MIN)
  const out = await figuresRun(w.helper(), ask)
  expect(out.problems.map(p => p.kind)).toEqual(['login-unreadable'])
  expect(boardOf(w)).toMatchObject({ inUse: keyA, lastGoodReadAt: T0 + MIN })
  expect(rowsOf(w)[0]).toMatchObject({ key: keyA, inUse: true })
})

test('a login whose organization id is empty is the account in use, keyed as the account room keys it', async () => {
  await keys()
  const w = makeWorld(macs(), { accountUuid: 'uuid-c', organizationUuid: '', emailAddress: 'user3@example.com', organizationName: '' })
  expect((await figuresRun(w.helper(), ask)).problems).toEqual([])
  expect(boardOf(w).inUse).toBe(keyC)
  expect(rowsOf(w)[0]).toMatchObject({ key: keyC, inUse: true })
})

test('no login at all is no account in use, not a problem', async () => {
  await keys()
  const w = makeWorld(macs(), {})
  expect((await figuresRun(w.helper(), ask)).problems).toEqual([])
  expect(boardOf(w).inUse).toBeNull()
})

test('R2: a run killed mid write leaves the last board whole, and the next run clears what it left', async () => {
  await keys()
  const w = makeWorld(macs())
  await figuresRun(w.helper(), ask)
  const before = w.d.files[OUT]
  w.advance(MIN)
  // A write that stops half way never reaches the board: only the run's own copy is half written.
  w.d.state.failWrite = p => p !== OUT
  const out = await figuresRun(w.helper(200), ask)
  expect(out).toMatchObject({ wrote: false, problems: [{ kind: 'write-failed', mac: null }] })
  expect(w.d.files[OUT]).toBe(before)
  expect(Object.keys(w.d.files).filter(p => p.endsWith('.writing'))).toEqual([])
  // A run killed there leaves its half copy behind; the next run clears it once that run is gone,
  // and leaves alone the copy of a run still going.
  w.d.state.failWrite = () => false
  w.d.files['/boards/board.json.200.writing'] = (before as string).slice(0, 40)
  w.alive.add(300)
  w.d.files['/boards/board.json.300.writing'] = 'a live run'
  w.advance(MIN)
  expect((await figuresRun(w.helper(400), ask)).wrote).toBe(true)
  expect(Object.keys(w.d.files).filter(p => p.endsWith('.writing'))).toEqual(['/boards/board.json.300.writing'])
  expect(boardOf(w)).toMatchObject({ builtAt: T0 + 2 * MIN })
})

test('a board version this helper does not write is refused by name, and the board there is left as it was', async () => {
  await keys()
  const w = makeWorld(macs())
  await figuresRun(w.helper(), ask)
  const before = w.d.files[OUT]
  for (const version of [0, 2, 1.5, Number.NaN]) {
    const out = await figuresRun(w.helper(), { ...ask, version })
    expect(out).toEqual({ wrote: false, problems: [], refused: `board version ${version} was asked for, and this helper writes only version ${BOARD_VERSIONS.join(', ')}` })
  }
  expect(w.d.files[OUT]).toBe(before)
  expect(BOARD_VERSIONS).toEqual([1])
})

test('R10: a board that would carry a sign in is never written; the last board stands and the problem is recorded', async () => {
  await keys()
  const w = makeWorld(macs())
  await figuresRun(w.helper(), ask)
  const token = `${'sk-'}ant-oat01-${'Q'.repeat(40)}`
  w.d.files[`${NICKNAMES}`] = JSON.stringify({ v: 2, names: { [keyB]: { name: token, at: T0 } } })
  w.advance(MIN)
  const out = await figuresRun(w.helper(), ask)
  expect(out.problems.map(p => p.kind)).toEqual(['would-write-a-sign-in'])
  const text = w.d.files[OUT] as string
  expect(text.includes(token)).toBe(false)
  expect(signInIn(text)).toBeUndefined()
  expect(boardOf(w)).toMatchObject({ builtAt: T0 + MIN, lastGoodReadAt: T0 })
  expect(rowsOf(w).map(r => r.name)).toEqual(['user1@example.com (Org A)', 'user2@example.com (Org B)', 'user3@example.com'])
})

// An invented token, put together here so this file holds no token shape for a scanner to refuse.
const TOKEN = `${'sk-'}ant-oat01-${'Q'.repeat(40)}`

test("R10: a sign in in a problem's own text never reaches the board or the caller: the board is still written, and the problem says its reason was withheld and what it held", async () => {
  await keys()
  const w = makeWorld(macs())
  await figuresRun(w.helper(), ask)
  const before = rowsOf(w)
  w.advance(2 * HOUR)
  // gh echoing the token it was given, as a failing call can.
  w.r.state.fault = { exitCode: 1, stdout: '', stderr: `gh: could not use the token ${TOKEN}\nfor this call (HTTP 401)\n` }
  const out = await figuresRun(w.helper(), ask)
  const text = w.d.files[OUT] as string
  expect(text.includes(TOKEN)).toBe(false)
  expect(signInIn(text)).toBeUndefined()
  expect(JSON.stringify(out.problems).includes(TOKEN)).toBe(false)
  // The failure is still a recorded problem of its own kind, and the rows keep their figures (R2).
  expect(out.wrote).toBe(true)
  expect(out.problems).toHaveLength(1)
  expect(out.problems[0]?.why).toBe('the reason was withheld because it held a sign in (an Anthropic key or token)')
  expect(out.problems[0]?.kind).not.toBe('would-write-a-sign-in')
  expect(boardOf(w).problems).toEqual(out.problems)
  expect(boardOf(w)).toMatchObject({ builtAt: T0 + 2 * HOUR, lastGoodReadAt: T0 })
  expect(rowsOf(w).map(r => r.cells.map(c => c.used))).toEqual(before.map(r => r.cells.map(c => c.used)))
})

test('R10: a problem is recorded without a sign in wherever it held one: its reason names the shape, a Mac named by a token is no Mac, and a problem that held none is unchanged', () => {
  const github = `${'gh'}o_${'a'.repeat(36)}`
  const clean = { kind: 'unreachable', why: 'GitHub could not be reached', mac: 'mac-one' }
  expect(withoutSignIn(clean)).toBe(clean)
  expect(withoutSignIn({ kind: 'failed', why: `gh said ${TOKEN}`, mac: 'mac-one' })).toEqual({ kind: 'failed', why: 'the reason was withheld because it held a sign in (an Anthropic key or token)', mac: 'mac-one' })
  // A token field quoted from a file, where the value beside it has no shape of its own.
  expect(withoutSignIn({ kind: 'unparseable', why: 'not readable JSON near {"accessToken": "x"', mac: null }).why).toBe('the reason was withheld because it held a sign in (a token field)')
  expect(withoutSignIn({ kind: 'unparseable', why: 'not readable JSON', mac: github })).toEqual({ kind: 'unparseable', why: 'the reason was withheld because it held a sign in (a GitHub token)', mac: null })
  expect(JSON.stringify(withoutSignIn({ kind: github, why: 'x', mac: null })).includes(github)).toBe(false)
})

test('R10: the write itself refuses a text that carries a sign in, whoever put it together: nothing is written and the board there stands', async () => {
  await keys()
  const w = makeWorld(macs())
  await figuresRun(w.helper(), ask)
  const before = w.d.files[OUT] as string
  await expect(writeWhole(w.helper(), OUT, `{"v":1,"problems":[{"kind":"x","why":"gh said ${TOKEN}","mac":null}]}\n`)).rejects.toThrow('it would have carried an Anthropic key or token')
  expect(w.d.files[OUT]).toBe(before)
  expect(Object.keys(w.d.files).filter(p => p.endsWith('.writing'))).toEqual([])
  // A text that carries none is written whole.
  await writeWhole(w.helper(), OUT, '{"v":1}\n')
  expect(w.d.files[OUT]).toBe('{"v":1}\n')
})

test('R10: the sign in scan finds each shape of credential, and passes the shapes a board holds', () => {
  expect(signInIn(`{"name":"${'sk-'}ant-oat01-${'a'.repeat(30)}"}`)).toBe('an Anthropic key or token')
  expect(signInIn('{"accessToken":"x"}')).toBe('a token field')
  expect(signInIn(`{"x":"${'gh'}o_${'a'.repeat(36)}"}`)).toBe('a GitHub token')
  expect(signInIn('{"name":"user1@example.com (Org A)","key":"2e13c07d5af753a3","etag":"\\"993a62a5\\""}')).toBeUndefined()
})

test('a first run that fails has no figures to keep, and says so rather than showing no accounts', async () => {
  await keys()
  const w = makeWorld(macs())
  w.r.state.fault = OFFLINE
  const out = await figuresRun(w.helper(), ask)
  expect(out).toMatchObject({ wrote: true, problems: [{ kind: 'unreachable' }] })
  expect(boardOf(w)).toMatchObject({ lastGoodReadAt: null, problems: [{ kind: 'unreachable' }] })
  expect(rowsOf(w).map(r => r.key)).toEqual([keyA])
})

test('a last board that cannot be read is recorded as a problem and the readings are listed afresh', async () => {
  await keys()
  const w = makeWorld(macs())
  w.d.files[OUT] = '{ truncated'
  const out = await figuresRun(w.helper(), ask)
  expect(out.problems.map(p => p.kind)).toEqual(['last-board-unreadable'])
  expect(w.r.state.calls[0]).toBe(`${LIST} --include`)
  expect(rowsOf(w)).toHaveLength(3)
})

test('the nicknames file names the rows, and one that cannot be read keeps the names last read', async () => {
  await keys()
  const w = makeWorld(macs())
  w.d.files[`${NICKNAMES}`] = JSON.stringify({ v: 2, names: { [keyB]: { name: 'account B', at: T0 } } })
  await figuresRun(w.helper(), ask)
  expect(rowsOf(w).find(r => r.key === keyB)?.name).toBe('account B')
  w.d.files[`${NICKNAMES}`] = '{ half'
  w.advance(MIN)
  expect((await figuresRun(w.helper(), ask)).problems.map(p => p.kind)).toEqual(['nicknames-unreadable'])
  expect(rowsOf(w).find(r => r.key === keyB)?.name).toBe('account B')
})

test('every GitHub call of a run is held inside the run time the freshness window allows', async () => {
  await keys()
  const w = makeWorld(macs())
  await figuresRun(w.helper(), ask)
  expect(Math.max(...w.r.state.timeouts)).toBeLessThanOrEqual(OTHER_MAC_RUN_MAX_MS)
  expect(FRESH_MS).toBeGreaterThan(OTHER_MAC_RUN_MAX_MS)
})

test('every collaborator is required: a helper given none of one is refused by its name', async () => {
  await keys()
  const w = makeWorld(macs())
  const full = w.helper()
  for (const k of Object.keys(full) as (keyof Helper)[]) {
    const partial = { ...full } as Partial<Helper>
    delete partial[k]
    await expect(figuresRun(partial as Helper, ask)).rejects.toThrow(`the board helper was not given ${k}`)
  }
  expect(w.d.files[OUT]).toBeUndefined()
})
