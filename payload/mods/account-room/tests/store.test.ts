import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { RESET_TOLERANCE_MS, accountKey, combine, hiddenPath, isWorthWriting, macFiles, merge, mergeNicknames, moved, nicknameRefusal, nicknamesPath, parseHidden, parseMacFile, parseNicknames, serialize, serializeNicknames, withAccount, withName, withSighting } from '../hooks/store.ts'
import type { Account, Reading } from '../hooks/room.ts'
import type { MacFile } from '../hooks/store.ts'

const H = 3_600_000
const T = 1_000 * H

const file = (mac: string, accounts: MacFile['accounts']): MacFile => ({ v: 2, mac, accounts })

test('the key is a hash of the account and org ids, so neither id is ever stored', async () => {
  const k = await accountKey('11111111-aaaa', '22222222-bbbb')
  expect(k).toMatch(/^[0-9a-f]{16}$/)
  expect(k).not.toContain('1111')
  expect(await accountKey('11111111-aaaa', '22222222-bbbb')).toBe(k)
  // The same account in another org is another key: limits are per account and org.
  expect(await accountKey('11111111-aaaa', '33333333-cccc')).not.toBe(k)
})

test("two Macs' files merge by the newest reading per account", () => {
  const here = file('Daniels-MacBook-Pro-2', {
    a: { email: 'a@x.com', org: 'Acme', seenAt: T, reading: { takenAt: T, five: { used: 10, resetsAt: null } } },
    b: { email: 'b@x.com', org: 'Acme', seenAt: T, reading: { takenAt: T + 2 * H, week: { used: 40, resetsAt: null } } },
  })
  const there = file('Dans-MacBook-Pro', {
    a: { email: 'a@x.com', org: 'Acme', seenAt: T + H, reading: { takenAt: T + H, five: { used: 70, resetsAt: null } } },
    b: { email: 'b@x.com', org: 'Acme', seenAt: T + H, reading: { takenAt: T + H, week: { used: 5, resetsAt: null } } },
    c: { email: 'c@x.com', org: 'Side', seenAt: T },
  })
  const m = merge([here, there], [], null)
  expect(m.get('a')?.reading?.five?.used).toBe(70)
  expect(m.get('b')?.reading?.week?.used).toBe(40)
  // Seen on the other Mac with no reading yet: known, and unread.
  expect(m.get('c')).toEqual({ id: 'c', email: 'c@x.com', org: 'Side' })
})

test("a session's sighting keeps a newer reading already in the file (two sessions, out of order)", () => {
  const f = file('m', { a: { email: 'a@x.com', org: 'Acme', seenAt: T, reading: { takenAt: T + H, five: { used: 50, resetsAt: null } } } })
  const older = withSighting(f, 'm', { id: 'a', email: 'a@x.com', org: 'Acme' }, { takenAt: T, five: { used: 1, resetsAt: null } }, T + 2 * H)
  expect(older.accounts.a?.reading?.five?.used).toBe(50)
  const newer = withSighting(f, 'm', { id: 'a', email: 'a@x.com', org: 'Acme' }, { takenAt: T + 3 * H, five: { used: 90, resetsAt: null } }, T + 3 * H)
  expect(newer.accounts.a?.reading?.five?.used).toBe(90)
  // A sighting with no reading (a session start) records the account without losing the reading.
  const seen = withSighting(f, 'm', { id: 'a', email: 'a@x.com', org: 'Acme' }, undefined, T + 4 * H)
  expect(seen.accounts.a?.reading?.five?.used).toBe(50)
  expect(seen.accounts.a?.seenAt).toBe(T + 4 * H)
})

test('a reading carrying one window keeps the other window from before, dated by the older of the two (L510)', () => {
  const f = file('m', { a: { email: 'a@x.com', org: 'Acme', seenAt: T, reading: { takenAt: T, five: { used: 10, resetsAt: null }, week: { used: 40, resetsAt: null } } } })
  const next = withSighting(f, 'm', { id: 'a', email: 'a@x.com', org: 'Acme' }, { takenAt: T + H, five: { used: 20, resetsAt: null } }, T + H)
  expect(next.accounts.a?.reading).toEqual({ takenAt: T, five: { used: 20, resetsAt: null, takenAt: T + H }, week: { used: 40, resetsAt: null } })
  expect(combine({ takenAt: T, week: { used: 40, resetsAt: null } }, { takenAt: T + H, five: { used: 20, resetsAt: null }, week: { used: 50, resetsAt: null } })).toEqual({ takenAt: T + H, five: { used: 20, resetsAt: null }, week: { used: 50, resetsAt: null } })
  expect(combine(undefined, { takenAt: T, five: { used: 1, resetsAt: null } })).toEqual({ takenAt: T, five: { used: 1, resetsAt: null } })
})

test('an entry this build cannot read is carried through a rewrite unchanged, never erased (L105)', () => {
  const p = parseMacFile(JSON.stringify({ v: 2, mac: 'm', accounts: { a: { email: 'a@x.com', org: 'Acme', seenAt: T }, z: { email: 'z@x.com', future: true } } }))
  if (typeof p === 'string') throw new Error(p)
  const next = withSighting(p, 'm', { id: 'a', email: 'a@x.com', org: 'Acme' }, undefined, T + H)
  expect(JSON.parse(serialize(next)).accounts.z).toEqual({ email: 'z@x.com', future: true })
  // Not counted as an account the card can use.
  expect(merge([next], [], null).has('z')).toBe(false)
})

test('readings are combined window by window whichever arrives first, on one Mac and across Macs (L510)', () => {
  const fiveNew = { takenAt: T + H, five: { used: 70, resetsAt: null } }
  const weekOld = { takenAt: T, week: { used: 30, resetsAt: null } }
  // Out of order on one Mac: the newer five hour reading is already there, the older weekly one arrives.
  const f = file('m', { a: { email: 'a@x.com', org: 'Acme', seenAt: T + H, reading: fiveNew } })
  expect(withSighting(f, 'm', { id: 'a', email: 'a@x.com', org: 'Acme' }, weekOld, T + 2 * H).accounts.a?.reading).toEqual({ takenAt: T, five: { used: 70, resetsAt: null, takenAt: T + H }, week: { used: 30, resetsAt: null } })
  // Across Macs: one has the newer five hour figure, the other the only weekly one.
  const m = merge([file('A', { a: { email: 'a@x.com', org: 'Acme', seenAt: T + H, reading: fiveNew } }), file('B', { a: { email: 'a@x.com', org: 'Acme', seenAt: T, reading: weekOld } })], [], null)
  expect(m.get('a')?.reading).toEqual({ takenAt: T, five: { used: 70, resetsAt: null, takenAt: T + H }, week: { used: 30, resetsAt: null } })
})

test('each window keeps its own time, so a later merge never puts an older figure over a newer one', () => {
  // Stored: five hour from T+H, weekly from T. Arriving: both windows from T+H/2.
  const stored = { takenAt: T, five: { used: 80, resetsAt: null, takenAt: T + H }, week: { used: 30, resetsAt: null } }
  const arriving = { takenAt: T + H / 2, five: { used: 60, resetsAt: null }, week: { used: 35, resetsAt: null } }
  expect(combine(stored, arriving)).toEqual({ takenAt: T + H / 2, five: { used: 80, resetsAt: null, takenAt: T + H }, week: { used: 35, resetsAt: null } })
  expect(combine(arriving, stored)).toEqual(combine(stored, arriving))
})

// R4 (#3979): a figure's time is when a reply or a lookup reported it, so the later time decides and
// the figures themselves never do: were a later reset to stand, one wrong figure with a later reset
// would hide every true reading.
const W1 = 1791316800000 // the earlier five hour window's reset
const W2 = 1791318600000 // the later one
const at = (used: number, resetsAt: number | null, takenAt: number) => ({ takenAt, five: { used, resetsAt } })
const who = { id: 'a', email: 'user1@example.com', org: 'Example Org' }
const entry = (reading: ReturnType<typeof at>) => ({ a: { email: who.email, org: who.org, seenAt: reading.takenAt, reading } })
/** One window's figure after two readings meet, by each route a figure takes: combined, saved to this Mac's file, merged across Macs. */
const settled = (first: ReturnType<typeof at>, second: ReturnType<typeof at>) => [
  combine(first, second)?.five?.used,
  withSighting(file('m', entry(first)), 'm', who, second, second.takenAt).accounts.a?.reading?.five?.used,
  merge([file('A', entry(first)), file('B', entry(second))], [], null).get('a')?.reading?.five?.used,
]

test('a later, lower reading with the same or an earlier reset time replaces the older one (R4)', () => {
  const older = at(57, W2, T)
  // The same window, read an hour later and lower: a limit raised, or an earlier figure that was wrong.
  expect(settled(older, at(17, W2, T + H))).toEqual([17, 17, 17])
  expect(settled(at(17, W2, T + H), older)).toEqual([17, 17, 17])
  // Read later with an earlier reset: the older figure belonged to a window this account never had.
  expect(settled(older, at(17, W1, T + H))).toEqual([17, 17, 17])
  expect(settled(at(17, W1, T + H), older)).toEqual([17, 17, 17])
})

test('a later reset never wins by itself: a figure read earlier is replaced whatever its reset (R4)', () => {
  // Another account's week, filed here by mistake, resets two days after this account's own.
  const wrong = at(57, W2 + 48 * H, T)
  const own = at(9, W1, T + H)
  expect(settled(wrong, own)).toEqual([9, 9, 9])
  expect(settled(own, wrong)).toEqual([9, 9, 9])
  // And an older figure never replaces a newer one, however much higher or later resetting it is.
  expect(settled(at(3, W1, T + 2 * H), at(99, W2, T + H))).toEqual([3, 3, 3])
})

test('read at the same instant, the later window stands, then the higher use inside one window', () => {
  expect(combine(at(90, W1, T), at(2, W2, T))?.five?.used).toBe(2)
  expect(combine(at(2, W2, T), at(90, W1, T))?.five?.used).toBe(2)
  expect(combine(at(5, W2, T), at(6, W2, T))?.five?.used).toBe(6)
  expect(combine(at(6, W2, T), at(5, W2, T))?.five?.used).toBe(6)
  // A window with no reset time cannot be placed, so the second of the two stands.
  expect(combine(at(50, null, T), at(10, W2, T))?.five?.used).toBe(10)
})

test('two sources give one window reset times a second apart, and they are read as one window', () => {
  // The engine said 22:30:00 and the usage report 22:29:59 for the same five hour window.
  expect(RESET_TOLERANCE_MS).toBe(60_000)
  expect(combine(at(6, W2, T), at(5, W2 - 1_000, T))?.five?.used).toBe(6)
  expect(combine(at(5, W2 - 1_000, T), at(6, W2, T))?.five?.used).toBe(6)
  // Past the tolerance they are two windows, and the later one stands.
  expect(combine(at(6, W2, T), at(5, W2 + RESET_TOLERANCE_MS + 1, T))?.five?.used).toBe(5)
})

test('windows are judged apart, each by its own time', () => {
  const a = { takenAt: T + H, five: { used: 4, resetsAt: W2 }, week: { used: 30, resetsAt: W2 + 5 * 24 * H } }
  const b = { takenAt: T, five: { used: 7, resetsAt: W2, takenAt: T + 2 * H }, week: { used: 20, resetsAt: W2 + 5 * 24 * H } }
  expect(combine(a, b)).toEqual({ takenAt: T + H, five: { used: 7, resetsAt: W2, takenAt: T + 2 * H }, week: { used: 30, resetsAt: W2 + 5 * 24 * H } })
  expect(combine(b, a)).toEqual(combine(a, b))
})

// Each case draws from its own seed, which the failure names, so one can be run again alone.
const rng = (seed: number) => {
  let s = seed >>> 0
  return () => {
    s = (Math.imul(s, 1664525) + 1013904223) >>> 0
    return s / 2 ** 32
  }
}

test('R4 property: of two figures for one window read at different times, the later stands by every route and in either order', () => {
  for (let seed = 1; seed <= 500; seed++) {
    const r = rng(seed)
    const reset = () => (r() < 0.15 ? null : W1 + Math.floor(r() * 10) * 30 * 60_000 + (r() < 0.5 ? 0 : Math.floor(r() * 2_000) - 1_000))
    const one = at(Math.floor(r() * 101), reset(), T + Math.floor(r() * 1_000) * 60_000)
    let two = at(Math.floor(r() * 101), reset(), T + Math.floor(r() * 1_000) * 60_000)
    if (two.takenAt === one.takenAt) two = { ...two, takenAt: two.takenAt + 1 }
    const later = one.takenAt > two.takenAt ? one : two
    const want = [later.five.used, later.five.used, later.five.used]
    try {
      expect(settled(one, two)).toEqual(want)
      expect(settled(two, one)).toEqual(want)
    } catch (e) {
      throw new Error(`R4 broke on seed ${seed}: ${JSON.stringify([one, two])}: ${e instanceof Error ? e.message : String(e)}`)
    }
  }
})

test('the same figures read again take the later time, and nothing the other Macs act on moved', () => {
  expect(combine(at(6, W2, T), at(6, W2, T + H))).toEqual(at(6, W2, T + H))
  expect(combine(at(6, W2, T + H), at(6, W2, T))).toEqual(at(6, W2, T + H))
  const f = file('m', entry(at(6, W2, T)))
  expect(isWorthWriting(f, withSighting(f, 'm', who, at(6, W2, T + 60_000), T + 60_000), T + 60_000)).toBe(false)
})

test('a window this build does not know is copied through a combine unchanged', () => {
  const fable = { used: 30, resetsAt: W2 + 5 * 24 * H }
  const a = { takenAt: T, five: { used: 4, resetsAt: W2 }, fable } as unknown as Reading
  const b = { takenAt: T + H, five: { used: 7, resetsAt: W2 } }
  // Held by one reading only: kept, with the time it was read.
  expect(combine(a, b)).toEqual({ takenAt: T, five: { used: 7, resetsAt: W2, takenAt: T + H }, fable })
  expect(combine(b, a)).toEqual(combine(a, b))
  // Held by both: the later one, as for any window.
  const later = { takenAt: T + H, five: { used: 7, resetsAt: W2 }, fable: { used: 44, resetsAt: W2 + 5 * 24 * H } } as unknown as Reading
  expect(combine(a, later)).toEqual(later)
  // Not shaped as a limit at all: the later reading's is copied as it is.
  const odd = { takenAt: T + H, five: { used: 7, resetsAt: W2 }, extra: { note: 'kept' } } as unknown as Reading
  expect((combine(a, odd) as unknown as { extra: unknown }).extra).toEqual({ note: 'kept' })
  // And it survives this Mac's file and a merge of two.
  const saved = withSighting(file('m', { a: { email: who.email, org: who.org, seenAt: T, reading: a } }), 'm', who, b, T + H)
  expect((JSON.parse(serialize(saved)) as { accounts: { a: { reading: { fable: unknown } } } }).accounts.a.reading.fable).toEqual(fable)
  const merged = merge([file('A', { a: { email: who.email, org: who.org, seenAt: T, reading: a } }), file('B', { a: { email: who.email, org: who.org, seenAt: T + H, reading: b } })], [], null)
  expect((merged.get('a')?.reading as unknown as { fable: unknown }).fable).toEqual(fable)
})

test('a limit keeps every field it came with through a combine', () => {
  const a = { takenAt: T, five: { used: 4, resetsAt: W2, source: 'lookup' } } as unknown as Reading
  const b = { takenAt: T + H, week: { used: 7, resetsAt: W2 } }
  expect(combine(a, b)).toEqual({ takenAt: T, five: { used: 4, resetsAt: W2, source: 'lookup' }, week: { used: 7, resetsAt: W2, takenAt: T + H } })
})

// A readings file exactly as the builds before version 2 wrote it (#750), kept as written so every
// later reader is held to it. Its figures were filed by rules that put one account's under another.
const READINGS_V1 = JSON.stringify({
  v: 1,
  mac: 'mac-a',
  accounts: {
    a: { email: 'user1@example.com', org: 'Example Org', seenAt: T, reading: { takenAt: T + 100 * H, five: { used: 100, resetsAt: W2 + 100 * H }, week: { used: 57, resetsAt: W2 + 200 * H } } },
    b: { email: 'user2@example.com', org: 'Example Org', seenAt: T + H },
    z: { email: 'user3@example.com', future: true, reading: { takenAt: T, five: { used: 1, resetsAt: null } } },
  },
})

test('a readings file written before version 2 keeps who each account is and none of its figures', () => {
  const p = parseMacFile(READINGS_V1)
  if (typeof p === 'string') throw new Error(p)
  expect(p.accounts).toEqual({ a: { email: 'user1@example.com', org: 'Example Org', seenAt: T }, b: { email: 'user2@example.com', org: 'Example Org', seenAt: T + H } })
  // An entry this build cannot read keeps everything but its figures.
  expect(p.kept).toEqual({ z: { email: 'user3@example.com', future: true } })
  expect(p.dropped).toBe(true)
})

test('a figure from a version 1 file never reaches a merge, though it is later, higher and resets later than a true one', () => {
  const old = parseMacFile(READINGS_V1)
  if (typeof old === 'string') throw new Error(old)
  const own = file('mac-b', { a: { email: 'user1@example.com', org: 'Example Org', seenAt: T, reading: { takenAt: T, five: { used: 9, resetsAt: W1 } } } })
  for (const files of [[old, own], [own, old]]) {
    const m = merge(files, [], null)
    expect(m.get('a')?.reading).toEqual({ takenAt: T, five: { used: 9, resetsAt: W1 } })
    // An account only the old file names is known, and unread.
    expect(m.get('b')).toEqual({ id: 'b', email: 'user2@example.com', org: 'Example Org' })
  }
  expect(merge([old], [], null).get('a')?.reading).toBeUndefined()
})

test("this Mac's version 1 file is rewritten once as version 2 without its figures, and not again", () => {
  const old = parseMacFile(READINGS_V1)
  if (typeof old === 'string') throw new Error(old)
  // A sighting with no reading, as a session start makes: nothing moved, and it is still written.
  const next = withSighting(old, 'mac-a', { id: 'b', email: 'user2@example.com', org: 'Example Org' }, undefined, T + H)
  expect(isWorthWriting(old, next, T + H)).toBe(true)
  const text = serialize(next)
  expect(JSON.parse(text)).toEqual({ v: 2, mac: 'mac-a', accounts: { a: { email: 'user1@example.com', org: 'Example Org', seenAt: T }, b: { email: 'user2@example.com', org: 'Example Org', seenAt: T + H }, z: { email: 'user3@example.com', future: true } } })
  // Read back, it is version 2: nothing is dropped a second time, and a figure saved since is kept.
  const again = parseMacFile(text)
  if (typeof again === 'string') throw new Error(again)
  expect(again.dropped).toBeUndefined()
  expect(isWorthWriting(again, withSighting(again, 'mac-a', { id: 'b', email: 'user2@example.com', org: 'Example Org' }, undefined, T + H), T + H)).toBe(false)
  const withFigure = parseMacFile(serialize(withSighting(again, 'mac-a', who, at(12, W1, T + 2 * H), T + 2 * H)))
  if (typeof withFigure === 'string') throw new Error(withFigure)
  expect(withFigure.accounts.a?.reading?.five?.used).toBe(12)
  expect(parseMacFile(serialize(withFigure))).toEqual(withFigure)
})

test("a session's own reading has moved only when a figure or a window differs, never when the same figures are read again", () => {
  const cur = { takenAt: T, five: { used: 40, resetsAt: W2 }, week: { used: 30, resetsAt: W2 + 100 * H } }
  expect(moved(undefined, cur)).toBe(true)
  expect(moved(cur, { ...cur, takenAt: T + H })).toBe(false)
  // The same window from a second source, its reset a second off.
  expect(moved(cur, { takenAt: T + H, five: { used: 40, resetsAt: W2 - 1_000 } })).toBe(false)
  expect(moved(cur, { takenAt: T + H, five: { used: 41, resetsAt: W2 } })).toBe(true)
  expect(moved(cur, { takenAt: T + H, five: { used: 40, resetsAt: W2 + 5 * H } })).toBe(true)
  expect(moved(cur, { takenAt: T + H, five: { used: 40, resetsAt: null } })).toBe(true)
  expect(moved({ takenAt: T, five: { used: 40, resetsAt: W2 } }, { takenAt: T + H, week: { used: 1, resetsAt: null } })).toBe(true)
})

test('the Fable week is a window like the others: it moves a reading, is read from a file alone, and is sent when its figure changes', () => {
  const fable = { used: 20, resetsAt: W2 + 100 * H }
  const cur: Reading = { takenAt: T, five: { used: 40, resetsAt: W2 }, fable }
  expect(moved(cur, { takenAt: T + H, fable })).toBe(false)
  expect(moved(cur, { takenAt: T + H, fable: { ...fable, used: 21 } })).toBe(true)
  expect(moved({ takenAt: T, five: { used: 40, resetsAt: W2 } }, { takenAt: T + H, fable })).toBe(true)
  // A reading holding only a Fable figure is a reading, and one whose Fable figure is not a limit is not.
  const only = file('m', { a: { email: who.email, org: who.org, seenAt: T, reading: { takenAt: T, fable } } })
  expect(parseMacFile(serialize(only))).toEqual(only)
  const bad = parseMacFile(JSON.stringify({ v: 2, mac: 'm', accounts: { a: { email: who.email, org: who.org, seenAt: T, reading: { takenAt: T, five: { used: 4, resetsAt: W2 }, fable: { used: 'most' } } } } }))
  expect(typeof bad === 'object' && Object.keys(bad.accounts)).toEqual([])
  // A Fable figure that moved is something the other Macs act on, and one read again is not.
  const f = file('m', { a: { email: who.email, org: who.org, seenAt: T, reading: cur } })
  const after = (r: Reading, now: number) => isWorthWriting(f, withSighting(f, 'm', who, r, now), now)
  expect(after({ takenAt: T + 60_000, fable }, T + 60_000)).toBe(false)
  expect(after({ takenAt: T + 60_000, fable: { ...fable, used: 21 } }, T + 60_000)).toBe(true)
  const late = T + 11 * 60_000
  expect(isWorthWriting(f, { v: 2, mac: 'm', accounts: { a: { email: who.email, org: who.org, seenAt: T, reading: { ...cur, fable: { ...fable, takenAt: late } } } } }, late)).toBe(true)
})

test('each limit is judged by its own reading time, so a Fable week read again with the same figure is written though the others were saved a minute ago (#4404)', () => {
  const MIN = 60_000
  const fable = { used: 20, resetsAt: W2 + 100 * H }
  const savedAt = (others: number, fableAt: number) =>
    file('m', { a: { email: who.email, org: who.org, seenAt: T, reading: { takenAt: others, five: { used: 40, resetsAt: W2 }, week: { used: 30, resetsAt: W2 + 50 * H }, fable: { ...fable, takenAt: fableAt } } } })
  const readAgain = (f: MacFile, at: number) => isWorthWriting(f, withSighting(f, 'm', who, { takenAt: at, fable }, at), at)
  expect(readAgain(savedAt(T + 29 * MIN, T), T + 30 * MIN)).toBe(true)
  expect(readAgain(savedAt(T, T + 20 * MIN), T + 30 * MIN)).toBe(false)
  const f = savedAt(T + 29 * MIN, T)
  expect(isWorthWriting(f, withSighting(f, 'm', who, { takenAt: T + 30 * MIN, five: { used: 40, resetsAt: W2 } }, T + 30 * MIN), T + 30 * MIN)).toBe(false)
})

test('a working hour whose figures stay put is written once per 10 quiet minutes and once per Fable read, never more (#4404)', () => {
  const MIN = 60_000
  const fable = { used: 20, resetsAt: W2 + 100 * H }
  let f: MacFile | undefined
  const writes: number[] = []
  const take = (reading: Reading, minute: number) => {
    const now = T + minute * MIN
    const next = withSighting(f, 'm', who, reading, now)
    if (!isWorthWriting(f, next, now)) return
    f = next
    writes.push(minute)
  }
  for (let minute = 0; minute < 120; minute++) {
    take({ takenAt: T + minute * MIN, five: { used: 40 + minute / 1000, resetsAt: W2 }, week: { used: 30, resetsAt: W2 + 50 * H } }, minute)
    if (minute % 30 === 5) take({ takenAt: T + minute * MIN, fable }, minute)
  }
  expect(writes.filter(m => m >= 60)).toEqual([65, 66, 77, 88, 95, 99, 110])
})

test('a readings file that does not parse is refused with why, never read as no readings (L215)', () => {
  expect(parseMacFile('{"v":2,"mac":"m","accounts":{}}')).toEqual({ v: 2, mac: 'm', accounts: {} })
  expect(parseMacFile('{"v":2,"mac":"m","acc')).toMatch(/^not readable JSON/)
  // A later version is named, never read as no readings, so nothing is written over it.
  expect(parseMacFile('{"v":3,"mac":"m","accounts":{}}')).toMatch(/version 3/)
  expect(parseMacFile('{"mac":"m","accounts":{}}')).toMatch(/version undefined/)
  expect(parseMacFile('[]')).toMatch(/not a readings file/)
  // A malformed entry is dropped rather than taking the whole file with it.
  const p = parseMacFile(JSON.stringify({ v: 2, mac: 'm', accounts: { a: { email: 'a@x.com', org: 'Acme', seenAt: T, reading: { takenAt: 'yesterday' } }, b: { email: 'b@x.com', org: 'B', seenAt: T } } }))
  expect(typeof p === 'object' && Object.keys(p.accounts)).toEqual(['b'])
})

test("the repository's readings folder names each Mac's file; anything else in it is not a Mac", () => {
  expect(macFiles([
    { name: 'Daniels-MacBook-Pro-2.json', type: 'file' },
    { name: 'Dans-MacBook-Pro.json', type: 'file' },
    { name: 'README.md', type: 'file' },
    { name: '.hidden.json', type: 'file' },
    { name: 'old.json', type: 'dir' },
  ])).toEqual([
    { mac: 'Daniels-MacBook-Pro-2', file: 'Daniels-MacBook-Pro-2.json' },
    { mac: 'Dans-MacBook-Pro', file: 'Dans-MacBook-Pro.json' },
  ])
})

test("this Mac's file is rewritten only when a figure the card shows moved, an account is new or changed, or a limit read again was last saved over 10 minutes ago (#750)", () => {
  const MIN = 60_000
  const who = { id: 'a', email: 'a@x.com', org: 'Acme' }
  const r = (five: number, at: number, fiveReset = T + 3 * H) => ({ takenAt: at, five: { used: five, resetsAt: fiveReset }, week: { used: 30, resetsAt: T + 50 * H } })
  const cur = withSighting(undefined, 'm', who, r(40, T), T)
  const after = (reading: ReturnType<typeof r> | undefined, now: number, w = who) => isWorthWriting(cur, withSighting(cur, 'm', w, reading, now), now)
  // No file yet: the first sighting is written.
  expect(isWorthWriting(undefined, cur, T)).toBe(true)
  // The same figures a minute later: nothing to send.
  expect(after(r(40, T + MIN), T + MIN)).toBe(false)
  // A move the card cannot show (40% used either way) waits for the next one it can.
  expect(after(r(40.4, T + MIN), T + MIN)).toBe(false)
  expect(after(r(41, T + MIN), T + MIN)).toBe(true)
  // A reset time that moved is a figure that moved.
  expect(after(r(40, T + MIN, T + 4 * H), T + MIN)).toBe(true)
  // A quiet stretch: at ten minutes nothing yet, past ten the newest reading is sent so the other
  // Mac can tell this one is alive.
  expect(after(r(40, T + 10 * MIN), T + 10 * MIN)).toBe(false)
  expect(after(r(40, T + 10 * MIN + 1), T + 10 * MIN + 1)).toBe(true)
  // A sighting with no reading refreshes no reading, however long it has been.
  expect(after(undefined, T + 3 * H)).toBe(false)
  // Who the account is changed, or an account this file has not held: written.
  expect(after(undefined, T + MIN, { ...who, email: 'b@x.com' })).toBe(true)
  expect(after(undefined, T + MIN, { id: 'z', email: 'z@x.com', org: 'Acme' })).toBe(true)
})

// The nicknames file exactly as the first build wrote it (#659, version 1, a name or null per key and
// no time), kept as written so every later reader is held to it (L1010, L1013).
const NICKNAMES_V1 = '{\n  "v": 1,\n  "names": {\n    "f16e53befe6fbe12": null,\n    "0a1b2c3d4e5f6071": "Work"\n  }\n}\n'

test('nicknames written by the first build, with no times, still read: a name, or null where the ask was skipped (L1010, L1013)', () => {
  expect(parseNicknames(NICKNAMES_V1)).toEqual({ names: { f16e53befe6fbe12: { name: null }, '0a1b2c3d4e5f6071': { name: 'Work' } } })
  expect(parseNicknames('{"v":1,"names":{"a":7}}')).toMatch(/not a name/)
  expect(parseNicknames('nope')).toMatch(/^not readable JSON/)
})

test('nicknames version 2: each entry carries when it was recorded; anything else is refused with why', () => {
  expect(parseNicknames('{"v":2,"names":{"a":{"name":"Work","at":5},"b":{"name":null,"at":3}}}')).toEqual({ names: { a: { name: 'Work', at: 5 }, b: { name: null, at: 3 } } })
  expect(parseNicknames('{"v":2,"names":{"a":"Work"}}')).toMatch(/the entry for a is not a name/)
  expect(parseNicknames('{"v":2,"names":{"a":{"name":"Work","at":"noon"}}}')).toMatch(/the entry for a is not a name/)
  // A later version is named, never read as no nicknames, so nothing is written over it (L105).
  expect(parseNicknames('{"v":3,"names":{}}')).toMatch(/written by version 3/)
  expect(parseNicknames('{"names":{}}')).toMatch(/not a nicknames file/)
})

test('two Macs answering one account: a name beats a skip whichever came later, in either order (#747)', () => {
  const name = { name: 'dwright (team)', at: 100 }
  const skipLater = { name: null, at: 200 }
  const a = { names: { k: name } }
  const b = { names: { k: skipLater } }
  expect(mergeNicknames([a, b]).names.k).toEqual(name)
  expect(mergeNicknames([b, a]).names.k).toEqual(name)
  // A name the first build wrote, with no time, still beats a skip recorded later.
  expect(mergeNicknames([{ names: { k: { name: 'Work' } } }, b]).names.k).toEqual({ name: 'Work' })
})

test('two names for one account: the later stands, in either order; one with no time counts as older (#747)', () => {
  const early = { names: { k: { name: 'Home', at: 100 } } }
  const late = { names: { k: { name: 'Personal', at: 200 } } }
  expect(mergeNicknames([early, late]).names.k).toEqual({ name: 'Personal', at: 200 })
  expect(mergeNicknames([late, early]).names.k).toEqual({ name: 'Personal', at: 200 })
  expect(mergeNicknames([late, { names: { k: { name: 'Zed' } } }]).names.k).toEqual({ name: 'Personal', at: 200 })
  // An exact tie settles the same way on every Mac, whichever file it read first.
  const tieA = { names: { k: { name: 'Alpha', at: 300 } } }
  const tieB = { names: { k: { name: 'Beta', at: 300 } } }
  expect(mergeNicknames([tieA, tieB])).toEqual(mergeNicknames([tieB, tieA]))
  // Accounts only one side knows are kept from both.
  expect(Object.keys(mergeNicknames([{ names: { x: { name: 'X', at: 1 } } }, { names: { y: { name: null, at: 1 } } }]).names).sort()).toEqual(['x', 'y'])
})

test('recording an answer: a skip never replaces a name, a name replaces a skip, and a rename stands even over a clock that ran ahead (#747)', () => {
  const named = { names: { k: { name: 'Work', at: 500 } } }
  expect(withName(named, 'k', null, 900).names.k).toEqual({ name: 'Work', at: 500 })
  expect(withName({ names: { k: { name: null, at: 900 } } }, 'k', 'Work', 100).names.k).toEqual({ name: 'Work', at: 100 })
  // The other Mac stamped "Work" ahead of this Mac's clock: the rename is still the later answer.
  expect(withName(named, 'k', 'Job', 400).names.k).toEqual({ name: 'Job', at: 501 })
  expect(withName({ names: {} }, 'n', 'New', 7).names.n).toEqual({ name: 'New', at: 7 })
})

test('the nicknames file is written as version 2, one account per line in key order, and reads back the same', () => {
  const f = { names: { b: { name: null, at: 3 }, a: { name: 'Work', at: 5 }, c: { name: 'Old' } } }
  const text = serializeNicknames(f)
  expect(text).toBe('{\n  "v": 2,\n  "names": {\n    "a": {"name":"Work","at":5},\n    "b": {"name":null,"at":3},\n    "c": {"name":"Old"}\n  }\n}\n')
  expect(parseNicknames(text)).toEqual(f)
  expect(serializeNicknames({ names: {} })).toBe('{\n  "v": 2,\n  "names": {}\n}\n')
})

test('a nickname that looks like an email address is refused, since the nicknames file is public (#758)', () => {
  for (const n of ['dan@example.com', 'Work (dan@pennie.co.uk)', ' a.b+c@d.io ']) expect(nicknameRefusal(n)).toMatchObject({ kind: 'email', why: expect.stringMatching(/looks like an email address/) })
  // An at sign on its own, or a name with a dot, is a name.
  for (const n of ['Work', 'Dan @ Acme', 'team@home', 'dwright (team)', 'v1.2']) expect(nicknameRefusal(n)).toBeUndefined()
})

test('adding an account to a set of accounts copies it, so a set read and kept elsewhere is never changed (#758)', () => {
  const a: Account = { id: 'a', email: 'a@x.com', org: 'Acme', nickname: null }
  const b: Account = { id: 'b', email: 'b@x.com', org: 'Acme', nickname: null }
  const kept = new Map([['a', a]])
  const out = withAccount(kept, b)
  expect([...out.keys()]).toEqual(['a', 'b'])
  expect([...kept.keys()]).toEqual(['a'])
  // One already there is kept as it is, reading and all.
  expect(withAccount(kept, { ...a, email: 'other@x.com' }).get('a')).toBe(a)
})

// Accounts hidden on this Mac (#4052)

test("the hidden accounts file is this Mac's own: in its state folder, never in the mods tree the sync carries (R63)", () => {
  expect(hiddenPath('HOME')).toBe('HOME/.claude/state/account-room/hidden-accounts.json')
  const mods = nicknamesPath('HOME').slice(0, nicknamesPath('HOME').lastIndexOf('/') + 1)
  expect(mods).toBe('HOME/.claude/mods/')
  expect(hiddenPath('HOME').startsWith(mods)).toBe(false)
})

test('the hidden accounts file reads as the set of keys it lists, and an empty list hides nothing', () => {
  expect(parseHidden('{"v":1,"hidden":["0a1b2c3d4e5f6071","f16e53befe6fbe12"]}\n')).toEqual(new Set(['0a1b2c3d4e5f6071', 'f16e53befe6fbe12']))
  expect(parseHidden('{"v":1,"hidden":[]}')).toEqual(new Set())
})

test('a hidden accounts file that cannot be read is refused with why, never read as nothing hidden (L215)', () => {
  expect(parseHidden('{"v":1,"hidden":["0a1b')).toMatch(/^not readable JSON/)
  expect(parseHidden('[]')).toBe('not a hidden accounts file')
  expect(parseHidden('{"hidden":[]}')).toBe('not a hidden accounts file')
  expect(parseHidden('{"v":1}')).toBe('not a hidden accounts file')
  expect(parseHidden('{"v":1,"hidden":{"0a1b2c3d4e5f6071":true}}')).toBe('not a hidden accounts file')
  expect(parseHidden('{"v":1,"hidden":["0a1b2c3d4e5f6071",7]}')).toBe('its list holds something that is not an account')
  expect(parseHidden('{"v":2,"hidden":[]}')).toBe('written by version 2 of the app, which this mod cannot read')
})
