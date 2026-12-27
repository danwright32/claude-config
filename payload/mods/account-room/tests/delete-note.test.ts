import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { deleteNoteFiles, deleteNotePath, isWorthWriting, macFiles, merge, parseDeleteNote, serializeDeleteNote, withDeletion, withSighting } from '../hooks/store.ts'
import type { DeleteNote, MacFile } from '../hooks/store.ts'

const H = 3_600_000
const T = 1_000 * H
const reading = (used: number, takenAt: number) => ({ takenAt, five: { used, resetsAt: null } })
const file = (mac: string, accounts: MacFile['accounts']): MacFile => ({ v: 2, mac, accounts })
const note = (mac: string, deleted: Record<string, number>): DeleteNote => ({ v: 1, mac, deleted })

const here = file('mac-one', {
  a: { email: 'user1@example.com', org: 'Org A', seenAt: T, reading: reading(10, T) },
  b: { email: 'user2@example.com', org: 'Org B', seenAt: T, reading: reading(20, T) },
})
const there = file('mac-two', { b: { email: 'user2@example.com', org: 'Org B', seenAt: T + H, reading: reading(30, T + H) } })

test('R80: an account whose delete note is as late as its last sighting on any Mac is left out, whichever Mac wrote the note', () => {
  for (const mac of ['mac-one', 'mac-two']) {
    expect([...merge([here, there], [note(mac, { b: T + H })], null).keys()]).toEqual(['a'])
  }
})

test('R81: an account seen after its delete note, on either Mac, is back with its figures', () => {
  const m = merge([here, there], [note('mac-one', { b: T + H - 1 })], null)
  expect(m.get('b')?.reading?.five?.used).toBe(30)
})

test('R81: of two delete notes for one account the later one counts', () => {
  const notes = [note('mac-one', { b: T + H }), note('mac-two', { b: T })]
  expect(merge([here, there], notes, null).has('b')).toBe(false)
  expect(merge([here, there], [...notes].reverse(), null).has('b')).toBe(false)
})

test('the account in use on this Mac keeps its row and its figures though the other Mac deleted it', () => {
  const m = merge([here, there], [note('mac-two', { a: T + H, b: T + H })], 'a')
  expect([...m.keys()]).toEqual(['a'])
  expect(m.get('a')?.reading?.five?.used).toBe(10)
})

test('a delete is dated no earlier than the last sighting, so one made on a Mac whose clock is behind still counts', () => {
  const n = withDeletion(undefined, 'mac-one', 'b', T + H, T)
  expect(n).toEqual(note('mac-one', { b: T + H }))
  expect(merge([here, there], n ? [n] : [], null).has('b')).toBe(false)
})

test('deleting again after a sign in moves the note on, and deleting what is already deleted writes nothing', () => {
  const first = note('mac-one', { a: T - H, b: T })
  expect(withDeletion(first, 'mac-one', 'b', T + H, T + 2 * H)).toEqual(note('mac-one', { a: T - H, b: T + 2 * H }))
  expect(withDeletion(first, 'mac-one', 'b', T, T + 2 * H)).toBeUndefined()
})

test('a delete note is written and read back whole, holding only hashed keys and times', () => {
  const n = note('mac-one', { b: T, a: T + H })
  expect(parseDeleteNote(serializeDeleteNote(n))).toEqual(n)
  expect(JSON.parse(serializeDeleteNote(n))).toEqual({ v: 1, mac: 'mac-one', deleted: { a: T + H, b: T } })
})

test('a delete note that cannot be read is refused with why, never read as nothing deleted (L215)', () => {
  expect(parseDeleteNote('{')).toMatch(/^not readable JSON/)
  expect(parseDeleteNote('[]')).toBe('not a note of deleted accounts')
  expect(parseDeleteNote(JSON.stringify({ v: 1, deleted: {} }))).toBe('not a note of deleted accounts')
  expect(parseDeleteNote(JSON.stringify({ v: 2, mac: 'm', deleted: {} }))).toBe('written by version 2 of the mod, which this one cannot read')
  expect(parseDeleteNote(JSON.stringify({ v: 1, mac: 'm', deleted: { a: 'yesterday' } }))).toBe('its entry for a is not a time')
})

test('a delete note sits in the readings folder under a name no build takes for a Mac readings file', () => {
  const entries = [{ name: 'mac-one.json', type: 'file' }, { name: '.deleted-mac-one.json', type: 'file' }, { name: '.deleted-.json', type: 'file' }, { name: '.deleted-x.json', type: 'dir' }]
  expect(deleteNotePath('mac-one')).toBe('readings/.deleted-mac-one.json')
  expect(macFiles(entries)).toEqual([{ mac: 'mac-one', file: 'mac-one.json' }])
  expect(deleteNoteFiles(entries)).toEqual([{ mac: 'mac-one', file: '.deleted-mac-one.json' }])
})

test('R81: signing in to another account is written at once though no figure moved, so a deleted account comes back', () => {
  const who = { id: 'b', email: 'user2@example.com', org: 'Org B' }
  const cur = file('mac-one', { ...here.accounts, a: { ...(here.accounts.a as MacFile['accounts'][string]), seenAt: T + 1 } })
  expect(isWorthWriting(cur, withSighting(cur, 'mac-one', who, undefined, T + H), T + H)).toBe(true)
  const back = withSighting(cur, 'mac-one', who, undefined, T + H)
  expect(isWorthWriting(back, withSighting(back, 'mac-one', who, undefined, T + 2 * H), T + 2 * H)).toBe(false)
})
