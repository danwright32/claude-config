import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { figuresRun } from '../bin/board-core.ts'
import type { BoardFileV1, Edit } from '../bin/board-core.ts'
import { writeNickname } from '../hooks/nicknames-io.ts'
import { accountKey, deleteNotePath, nicknamesPath, parseDeleteNote, parseNicknames } from '../hooks/store.ts'
import type { MacFile } from '../hooks/store.ts'
import { HOME, HOUR, LIST, LOGIN, makeWorld, MIN, OFFLINE, OUT, REPO, T0 } from './board-fakes.ts'
import type { World } from './board-fakes.ts'

const NICKNAMES = nicknamesPath(HOME)
const NOTE = deleteNotePath('mac-one').slice('readings/'.length)
const ask = (edit?: Edit) => ({ out: OUT, version: 1, repo: REPO, ...(edit ? { edit } : {}) })
const boardOf = (w: World): BoardFileV1 => JSON.parse(w.d.files[OUT] as string) as BoardFileV1
const names = (w: World) => (boardOf(w).entries[0]?.rows ?? []).map(r => r.name)

let keyA = ''
let keyB = ''
const macs = async (): Promise<Record<string, MacFile>> => {
  keyA = await accountKey('uuid-a', 'org-uuid-a')
  keyB = await accountKey('uuid-b', 'org-uuid-b')
  const reading = { takenAt: T0 - 5 * MIN, five: { used: 10, resetsAt: T0 + 3 * HOUR } }
  return {
    'mac-one': { v: 2, mac: 'mac-one', accounts: { [keyA]: { email: 'user1@example.com', org: 'Org A', seenAt: T0 - MIN, reading } } },
    'mac-two': { v: 2, mac: 'mac-two', accounts: { [keyB]: { email: 'user2@example.com', org: 'Org B', seenAt: T0 - MIN, reading } } },
  }
}
const seenOn = (w: World, mac: string, key: string, seenAt: number) => {
  const f = JSON.parse(w.r.state.files[`${mac}.json`] as string) as MacFile
  const e = f.accounts[key] as MacFile['accounts'][string]
  w.r.state.files[`${mac}.json`] = JSON.stringify({ ...f, accounts: { ...f.accounts, [key]: { ...e, seenAt } } })
}

test('R80: a delete is saved as a note in the shared repository, and the board written by the same run no longer holds the account', async () => {
  const w = makeWorld(await macs())
  await figuresRun(w.helper(), ask())
  expect(names(w)).toHaveLength(2)
  expect(await figuresRun(w.helper(), ask({ kind: 'delete', key: keyB }))).toEqual({ wrote: true, problems: [], edit: { saved: true } })
  expect(names(w)).toEqual(['user1@example.com (Org A)'])
  expect(parseDeleteNote(w.r.state.files[NOTE] as string)).toEqual({ v: 1, mac: 'mac-one', deleted: { [keyB]: T0 } })
  expect(w.r.state.files['mac-two.json']).toBe(JSON.stringify((await macs())['mac-two']))
})

test("R80: the other Mac's board drops the account at its next run, and later runs that find nothing changed keep it dropped", async () => {
  const one = makeWorld(await macs())
  await figuresRun(one.helper(), ask({ kind: 'delete', key: keyB }))
  const two = makeWorld({}, LOGIN)
  two.r.state.files = one.r.state.files
  for (let i = 0; i < 3; i++) {
    expect(await figuresRun(two.helper(), ask())).toEqual({ wrote: true, problems: [] })
    expect(names(two)).toEqual(['user1@example.com (Org A)'])
    two.advance(MIN)
  }
})

test('R80: a delete note that cannot be read keeps the last one read, and says so by Mac, so nothing deleted comes back', async () => {
  const w = makeWorld(await macs())
  await figuresRun(w.helper(), ask({ kind: 'delete', key: keyB }))
  w.advance(MIN)
  w.r.state.files[NOTE] = '{ not json'
  const out = await figuresRun(w.helper(), ask())
  expect(out.problems).toEqual([{ kind: 'unparseable', mac: 'mac-one', why: expect.stringMatching(/^its note of deleted accounts could not be read: not readable JSON/) }])
  expect(names(w)).toEqual(['user1@example.com (Org A)'])
})

test('a board left by the build before this one, which kept no delete notes, is read afresh rather than trusted as nothing deleted', async () => {
  const w = makeWorld(await macs())
  await figuresRun(w.helper(), ask({ kind: 'delete', key: keyB }))
  const b = boardOf(w)
  const { notes: _none, ...held } = b.held
  w.d.files[OUT] = JSON.stringify({ ...b, held })
  await figuresRun(w.helper(), ask())
  expect(names(w)).toEqual(['user1@example.com (Org A)'])
})

test('R81: a deleted account is back, with its figures, once either Mac has seen it signed in again', async () => {
  const w = makeWorld(await macs())
  await figuresRun(w.helper(), ask({ kind: 'delete', key: keyB }))
  w.advance(HOUR)
  seenOn(w, 'mac-two', keyB, w.at())
  await figuresRun(w.helper(), ask())
  expect(boardOf(w).entries[0]?.rows.find(r => r.key === keyB)?.cells[0]?.used).toBe(10)
})

test('R82: the account in use on this Mac is not deleted, whatever asked for it', async () => {
  const w = makeWorld(await macs())
  const out = await figuresRun(w.helper(), ask({ kind: 'delete', key: keyA }))
  expect(out.edit).toEqual({ saved: false, refused: 'not-saved', why: 'it is the account in use on this Mac' })
  expect(w.r.state.files[NOTE]).toBeUndefined()
})

test('R82: with the login file unreadable nothing is deleted, since which account is in use cannot be told', async () => {
  const w = makeWorld(await macs())
  w.who.account = null
  const out = await figuresRun(w.helper(), ask({ kind: 'delete', key: keyB }))
  expect(out.edit).toEqual({ saved: false, refused: 'not-saved', why: 'the login file could not be read, so which account is in use here is not known' })
  expect(w.r.state.files[NOTE]).toBeUndefined()
})

test('R86: a delete GitHub does not take says why and leaves the board and the note as they were', async () => {
  const w = makeWorld(await macs())
  await figuresRun(w.helper(), ask())
  const before = w.d.files[OUT]
  w.r.state.fault = OFFLINE
  const listing = await figuresRun(w.helper(), ask({ kind: 'delete', key: keyB }))
  expect(listing).toMatchObject({ wrote: false, edit: { saved: false, refused: 'not-saved' } })
  w.r.state.fault = undefined
  w.r.state.writeFault = OFFLINE
  const write = await figuresRun(w.helper(), ask({ kind: 'delete', key: keyB }))
  expect(write).toMatchObject({ wrote: false, edit: { saved: false, refused: 'not-saved' } })
  expect(w.d.files[OUT]).toBe(before)
  expect(w.r.state.files[NOTE]).toBeUndefined()
})

test('deleting an account no Mac has recorded is refused, and deleting one twice is saved both times with one note written', async () => {
  const w = makeWorld(await macs())
  expect((await figuresRun(w.helper(), ask({ kind: 'delete', key: '0123456789abcdef' }))).edit).toEqual({ saved: false, refused: 'not-saved', why: 'no Mac has recorded that account' })
  await figuresRun(w.helper(), ask({ kind: 'delete', key: keyB }))
  const note = w.r.state.files[NOTE]
  w.advance(MIN)
  expect((await figuresRun(w.helper(), ask({ kind: 'delete', key: keyB }))).edit).toEqual({ saved: true })
  expect(w.r.state.files[NOTE]).toBe(note)
})

test('two accounts deleted one after the other are both in the note', async () => {
  const w = makeWorld({ ...(await macs()), 'mac-three': { v: 2, mac: 'mac-three', accounts: { feedfacefeedface: { email: 'user3@example.com', org: '', seenAt: T0 - MIN } } } })
  await figuresRun(w.helper(), ask({ kind: 'delete', key: keyB }))
  await figuresRun(w.helper(), ask({ kind: 'delete', key: 'feedfacefeedface' }))
  expect(names(w)).toEqual(['user1@example.com (Org A)'])
})

test('R84: a rename is saved in the shared names file, and the board written by the same run shows it', async () => {
  const w = makeWorld(await macs())
  expect(await figuresRun(w.helper(), ask({ kind: 'rename', key: keyB, name: '  Side project ' }))).toEqual({ wrote: true, problems: [], edit: { saved: true } })
  expect(parseNicknames(w.d.files[NICKNAMES] as string)).toEqual({ names: { [keyB]: { name: 'Side project', at: T0 } } })
  expect(names(w)).toContain('Side project')
})

test('R84: a rename keeps every other name in the file, and is saved with GitHub unreachable', async () => {
  const w = makeWorld(await macs())
  w.d.files[NICKNAMES] = JSON.stringify({ v: 2, names: { [keyA]: { name: 'Work', at: 1 }, [keyB]: { name: 'Old', at: 1 } } })
  await figuresRun(w.helper(), ask())
  w.r.state.fault = OFFLINE
  const out = await figuresRun(w.helper(), ask({ kind: 'rename', key: keyB, name: 'New' }))
  expect(out).toMatchObject({ wrote: true, edit: { saved: true } })
  expect(names(w).sort()).toEqual(['New', 'Work'])
})

test('R85: an email address is refused as a name before anything is read or written', async () => {
  const w = makeWorld(await macs())
  const out = await figuresRun(w.helper(), ask({ kind: 'rename', key: keyB, name: 'user2@example.com' }))
  expect(out).toMatchObject({ wrote: false, edit: { saved: false, refused: 'email' } })
  expect(w.d.files).toEqual({})
  expect(w.r.state.calls).toEqual([])
})

const PASTED = [`${'sk-'}ant-api03-${'a'.repeat(30)}`, `${'gh'}p_${'a'.repeat(36)}`, `my key ${'github'}_pat_${'a'.repeat(40)}`]

test('every writer of the names file refuses a key or token, since the refusal is in the write they share', async () => {
  const touched = () => {
    throw new Error('something was read or written')
  }
  const io = { run: touched, sleep: touched, now: touched, read: touched, write: touched, names: touched, modifiedAt: touched, note: touched }
  for (const pasted of PASTED) {
    const why = await writeNickname(io, '/home', keyB, pasted).then(() => 'saved', err => String(err.message))
    expect(why).toMatch(/^it holds an? .*public repository/)
    expect(why).not.toContain(pasted)
  }
})

test('a key or token pasted as a name is refused before anything is read or written, and never repeated in the reason', async () => {
  for (const pasted of PASTED) {
    const w = makeWorld(await macs())
    const out = await figuresRun(w.helper(), ask({ kind: 'rename', key: keyB, name: pasted }))
    expect(out.edit).toMatchObject({ saved: false, refused: 'not-saved', why: expect.stringMatching(/^it holds an? .*public repository/) })
    expect(JSON.stringify(out)).not.toContain(pasted)
    expect(w.d.files[NICKNAMES]).toBeUndefined()
    expect(w.r.state.calls).toEqual([])
  }
})

test('R86: a rename that cannot be saved says why and changes nothing: a names file that cannot be read, a blank name, a lock another session holds', async () => {
  const w = makeWorld(await macs())
  w.d.files[NICKNAMES] = '{ not json'
  expect((await figuresRun(w.helper(), ask({ kind: 'rename', key: keyB, name: 'New' }))).edit).toMatchObject({ saved: false, refused: 'not-saved' })
  expect(w.d.files[NICKNAMES]).toBe('{ not json')
  delete w.d.files[NICKNAMES]
  expect((await figuresRun(w.helper(), ask({ kind: 'rename', key: keyB, name: '  ' }))).edit).toEqual({ saved: false, refused: 'not-saved', why: 'no name was given' })
  w.d.holdLock()
  const held = await figuresRun(w.helper(), ask({ kind: 'rename', key: keyB, name: 'New' }))
  expect(held.edit).toMatchObject({ saved: false, refused: 'not-saved', why: expect.stringMatching(/another session has held .*write\.lock for over 5 seconds/) })
  expect(w.d.files[NICKNAMES]).toBeUndefined()
})

test('a delete note costs a run that finds nothing changed no call of its own', async () => {
  const w = makeWorld(await macs())
  await figuresRun(w.helper(), ask({ kind: 'delete', key: keyB }))
  await figuresRun(w.helper(), ask())
  w.r.state.calls.length = 0
  await figuresRun(w.helper(), ask())
  expect(w.r.state.calls).toHaveLength(1)
  expect(w.r.state.calls[0]).toContain(`${LIST} --include -H If-None-Match:`)
})
