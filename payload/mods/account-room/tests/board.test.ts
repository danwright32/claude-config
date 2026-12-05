import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import {
  AWAKE_GAP_MS,
  CLEAR_AFTER_RUNS,
  FRESH_MS,
  LOOKUP_EVERY_MS,
  LOOKUP_ROUND_MAX_MS,
  NOT_UPDATING_AFTER_MS,
  OTHER_MAC_READ_EVERY_MS,
  OTHER_MAC_RUN_MAX_MS,
  WINDOWS,
  WRITE_RETRY_MAX_MS,
  board,
  hasRoom,
  isShown,
  notices,
  overflow,
  roomOf,
  shownOn,
  tile,
  timeline,
  usedOf,
} from '../hooks/board.ts'
import type { BoardInput, Found, Notice, ProblemKind, Row, Sent, WindowKey } from '../hooks/board.ts'
import { card, triggered, verdict } from '../hooks/room.ts'
import type { Account, Limit, Reading } from '../hooks/room.ts'
import { parseHidden } from '../hooks/store.ts'
import type { NickEntry } from '../hooks/store.ts'
import committedShownCases from './shown-cases.ts'

// Every account here is invented (example.com, made up organizations), as the repository is public.

const MIN = 60_000
const HOUR = 60 * MIN
const DAY = 24 * HOUR
// Monday 2026-11-30 17:00 UTC, which is 12:00 PM in New York (EST, UTC-5).
const NOW = Date.UTC(2026, 10, 30, 17, 0)
const ET = -300

// The rules' own figures, written out here rather than taken from the module, so a test of a rule
// does not pass because the module and the test share a wrong constant.
const R1_MINUTES = 90
const R7_WITHIN = DAY
const R7_UNDER = 50
const R19_DAYS = 8
const R18_MINUTES = 30

const limit = (used: number, resetsAt: number | null, takenAt?: number): Limit => ({ used, resetsAt, ...(takenAt === undefined ? {} : { takenAt }) })
// A reading here has a Fable week far from its limit unless the test says otherwise (null for none),
// so an example about the 5 hour and week figures is not also an example of a limit never read.
const reading = (takenAt: number, five?: Limit, week?: Limit, fable: Limit | null = limit(0, null)): Reading => ({ takenAt, ...(five ? { five } : {}), ...(week ? { week } : {}), ...(fable ? { fable } : {}) })
const account = (id: string, nickname: string | null, r?: Reading): Account => ({ id, email: `${id}@example.com`, org: 'Acme', nickname, ...(r ? { reading: r } : {}) })
const input = (accounts: Account[], inUse: string | null = null, names: Record<string, NickEntry> = {}): BoardInput => ({
  accounts: new Map(accounts.map(a => [a.id, a])),
  nicknames: { names },
  inUse,
  offset: ET,
})
const keys = (rows: readonly Row[]) => rows.map(r => r.key)
const rowOf = (rows: readonly Row[], key: string): Row => {
  const r = rows.find(x => x.key === key)
  if (!r) throw new Error(`no row for ${key}`)
  return r
}
const cellOf = (row: Row, w: WindowKey) => {
  const c = row.cells.find(x => x.window === w)
  if (!c) throw new Error(`row ${row.key} has no ${w} cell`)
  return c
}

// usedOf

test("usedOf rounds a figure exactly as the status line's printf '%.0f' does, halves to even", () => {
  // Measured with /bin/bash (GNU bash 3.2.57, arm64), the status line's own shell, on 2026-11-30:
  // printf '%.0f' of each left hand value printed the right hand one.
  const bash: [number, number][] = [
    [0, 0], [0.5, 0], [1.5, 2], [2.5, 2], [3.5, 4], [12.5, 12], [37, 37], [49.5, 50], [50.5, 50],
    [99.5, 100], [100, 100], [100.5, 100], [0.49999, 0], [2.675, 3], [99.49999999, 99],
  ]
  for (const [figure, shown] of bash) expect([figure, usedOf(limit(figure, NOW + HOUR), NOW)]).toEqual([figure, shown])
})

test('usedOf counts a limit whose reset has passed as 0, and one resetting this instant too', () => {
  expect(usedOf(limit(80, NOW - 1), NOW)).toBe(0)
  expect(usedOf(limit(80, NOW), NOW)).toBe(0)
  expect(usedOf(limit(80, NOW + 1), NOW)).toBe(80)
})

test('usedOf keeps the figure of a limit with no reset time, and gives no answer for no figure', () => {
  expect(usedOf(limit(64, null), NOW)).toBe(64)
  expect(usedOf(undefined, NOW)).toBeUndefined()
})

test('usedOf gives no answer for a figure that is not a number, never 0', () => {
  expect(usedOf(limit(Number.NaN, NOW + HOUR), NOW)).toBeUndefined()
  expect(usedOf(limit(Number.POSITIVE_INFINITY, NOW + HOUR), NOW)).toBeUndefined()
})

test('a figure of 99.5 is at a limit, because it shows as 100%, and 99.4 is not', () => {
  const at = board(input([account('a', 'Work', reading(NOW, limit(99.5, NOW + HOUR), limit(10, NOW + 3 * DAY)))]), NOW)
  const under = board(input([account('a', 'Work', reading(NOW, limit(99.4, NOW + HOUR), limit(10, NOW + 3 * DAY)))]), NOW)
  expect(rowOf(at.rows, 'a').atLimit).toBe(true)
  expect(rowOf(under.rows, 'a').atLimit).toBe(false)
})

// A full week fills the 5 hour and Fable limits (#4045). Written from the rules' words: the 5 hour
// and Fable limits show 100 while the same account's week shows 100, carrying the week's reset and
// read time, and the reading itself is left as it was.

const used = (row: Row) => row.cells.map(c => `${c.window}=${c.used}`).join(' ')
/** When a row is back: the latest reset among its full cells, none when one of them has no reset (the app's RowWords). */
const backAtOf = (row: Row): number | null => {
  const full = row.cells.filter(c => c.used !== null && c.used >= 100)
  if (!full.length || full.some(c => c.resetsAt === null)) return null
  return Math.max(...full.map(c => c.resetsAt as number))
}

test('while the week shows 100 the 5 hour and Fable limits show 100 too, with the week reset and read time, and the reading is left as it was (R14, R25, R38)', () => {
  const rd = reading(NOW - 5 * MIN, limit(30, NOW + 3 * HOUR, NOW - 2 * HOUR), limit(100, NOW + HOUR), limit(40, NOW + 5 * DAY))
  const before = JSON.stringify(rd)
  const row = rowOf(board(input([account('a', 'Work', rd)]), NOW).rows, 'a')
  expect(used(row)).toBe('five=100 week=100 fable=100')
  expect(cellOf(row, 'five')).toEqual({ window: 'five', used: 100, resetsAt: NOW + HOUR, readAt: null })
  expect(cellOf(row, 'fable')).toEqual({ window: 'fable', used: 100, resetsAt: NOW + HOUR, readAt: null })
  expect(JSON.stringify(rd)).toBe(before)
})

test('a week of 99.5 shows 100 and fills the other two, and a week of 99.4 shows 99 and fills nothing (R14)', () => {
  const at = (week: number) => rowOf(board(input([account('a', 'Work', reading(NOW, limit(30, NOW + HOUR), limit(week, NOW + DAY), limit(40, NOW + 5 * DAY)))]), NOW).rows, 'a')
  expect(used(at(99.5))).toBe('five=100 week=100 fable=100')
  expect(used(at(99.4))).toBe('five=30 week=99 fable=40')
})

test('once the week reset has passed the 5 hour and Fable limits show their own figures and resets again (R14)', () => {
  const rd = reading(NOW - 5 * MIN, limit(30, NOW + 3 * HOUR), limit(100, NOW - 1), limit(40, NOW + 5 * DAY))
  const row = rowOf(board(input([account('a', 'Work', rd)]), NOW).rows, 'a')
  expect(used(row)).toBe('five=30 week=0 fable=40')
  expect(cellOf(row, 'five').resetsAt).toBe(NOW + 3 * HOUR)
  expect(cellOf(row, 'fable').resetsAt).toBe(NOW + 5 * DAY)
})

test('a limit never read stays without a figure while the week is full (R14)', () => {
  const noFive = rowOf(board(input([account('a', 'Work', reading(NOW, undefined, limit(100, NOW + DAY), limit(40, NOW + 5 * DAY)))]), NOW).rows, 'a')
  expect(used(noFive)).toBe('five=null week=100 fable=100')
  expect(cellOf(noFive, 'five')).toEqual({ window: 'five', used: null, resetsAt: null, readAt: null })
  const noFable = rowOf(board(input([account('a', 'Work', reading(NOW, limit(30, NOW + HOUR), limit(100, NOW + DAY), null))]), NOW).rows, 'a')
  expect(used(noFable)).toBe('five=100 week=100 fable=null')
  const notANumber = rowOf(board(input([account('a', 'Work', reading(NOW, limit(Number.NaN, NOW + HOUR), limit(100, NOW + DAY)))]), NOW).rows, 'a')
  expect(cellOf(notANumber, 'five').used).toBeNull()
})

test('a full week adds no time of its own to when the account is back: the week reset, or a later reset of a limit that itself reads full (R36)', () => {
  const back = (five: Limit, fable: Limit) => backAtOf(rowOf(board(input([account('a', 'Work', reading(NOW, five, limit(100, NOW + HOUR), fable))]), NOW).rows, 'a'))
  expect(back(limit(30, NOW + 3 * HOUR), limit(40, NOW + 5 * DAY))).toBe(NOW + HOUR)
  expect(back(limit(100, NOW + 3 * HOUR), limit(40, NOW + 5 * DAY))).toBe(NOW + 3 * HOUR)
  expect(back(limit(30, NOW + 3 * HOUR), limit(100, NOW + 5 * DAY))).toBe(NOW + 5 * DAY)
  expect(back(limit(100, NOW + 30 * MIN), limit(40, NOW + 5 * DAY))).toBe(NOW + HOUR)
  const real = rowOf(board(input([account('a', 'Work', reading(NOW, limit(100, NOW + 3 * HOUR, NOW - 2 * HOUR), limit(100, NOW + HOUR), limit(40, NOW + 5 * DAY)))]), NOW).rows, 'a')
  expect(cellOf(real, 'five')).toEqual({ window: 'five', used: 100, resetsAt: NOW + 3 * HOUR, readAt: NOW - 2 * HOUR })
})

test('a full Fable limit with the week at 60 fills nothing else (R14)', () => {
  const row = rowOf(board(input([account('a', 'Work', reading(NOW, limit(30, NOW + HOUR), limit(60, NOW + DAY), limit(100, NOW + 5 * DAY)))]), NOW).rows, 'a')
  expect(used(row)).toBe('five=30 week=60 fable=100')
  expect(backAtOf(row)).toBe(NOW + 5 * DAY)
})

test('of two accounts only the one whose week is full shows its other limits full, and no account moves or changes whether it is at its limit (R25, R37)', () => {
  const full = account('full', 'Alpha', reading(NOW, limit(30, NOW + 3 * HOUR), limit(100, NOW + HOUR), limit(40, NOW + 5 * DAY)))
  const roomy = account('roomy', 'Zed', reading(NOW, limit(20, NOW + 3 * HOUR), limit(40, NOW + 2 * DAY), limit(10, NOW + 5 * DAY)))
  const five = account('five', 'Beta', reading(NOW, limit(100, NOW + 3 * HOUR), limit(60, NOW + 2 * DAY), limit(10, NOW + 5 * DAY)))
  const rows = board(input([full, roomy, five]), NOW).rows
  expect(keys(rows)).toEqual(['roomy', 'full', 'five'])
  expect(used(rowOf(rows, 'roomy'))).toBe('five=20 week=40 fable=10')
  expect(used(rowOf(rows, 'five'))).toBe('five=100 week=60 fable=10')
  expect(used(rowOf(rows, 'full'))).toBe('five=100 week=100 fable=100')
  expect(rows.map(r => [r.key, r.atLimit, r.room])).toEqual([['roomy', false, 60], ['full', true, 0], ['five', true, 0]])
})

// The one reset time a surface may show (#4051, whose rules are R50 to R57): for the account at a
// limit that can be used again soonest, under the bar of the limit holding it back.

const resetOrder = (accounts: Account[], inUse: string | null = null, now = NOW) => board(input(accounts, inUse), now).resetOrder
/** The one time a surface shows while the board is current: the first of the order. */
const soonest = (accounts: Account[], inUse: string | null = null, now = NOW) => resetOrder(accounts, inUse, now)[0] ?? null
/** An account whose 5 hour limit is full and resets at `resetsAt`, with room on its week. */
const fullFive = (id: string, name: string, resetsAt: number | null) => account(id, name, reading(NOW - 5 * MIN, limit(100, resetsAt), limit(40, NOW + 4 * DAY)))
const withRoom = (id: string, name: string, five = 20) => account(id, name, reading(NOW - 5 * MIN, limit(five, NOW + HOUR), limit(40, NOW + 4 * DAY)))

test('with one account at a limit its reset is the one time, under its full limit (R50)', () => {
  expect(soonest([fullFive('a', 'Client', NOW + 3 * HOUR), withRoom('b', 'Side')])).toEqual({ key: 'a', window: 'five', at: NOW + 3 * HOUR })
})

test('with no account at a limit there is no reset time (R50)', () => {
  expect(soonest([withRoom('a', 'Work'), withRoom('b', 'Side')])).toBeNull()
  expect(soonest([])).toBeNull()
})

test('of three accounts at a limit only the one back soonest has the time, whichever is in use (R50)', () => {
  const three = [fullFive('a', 'Work', NOW + 3 * HOUR), fullFive('b', 'Client', NOW + 58 * MIN), fullFive('c', 'Lab', NOW + 2 * DAY)]
  const client = { key: 'b', window: 'five', at: NOW + 58 * MIN }
  expect(soonest(three)).toEqual(client)
  // The account in use is the top row and is back later, so it has no time.
  expect(soonest(three, 'a')).toEqual(client)
  // The account in use takes part like any other.
  expect(soonest(three, 'b')).toEqual(client)
})

test('an account with two full limits is back when the later one resets, and the time is under that limit (R50)', () => {
  const both = account('a', 'Work', reading(NOW, limit(100, NOW + HOUR), limit(100, NOW + 2 * DAY)))
  expect(soonest([both])).toEqual({ key: 'a', window: 'week', at: NOW + 2 * DAY })
  // Its 5 hour limit resets before any other limit here, and the account still cannot be used then.
  expect(soonest([both, fullFive('b', 'Client', NOW + 3 * HOUR)])).toEqual({ key: 'b', window: 'five', at: NOW + 3 * HOUR })
})

test('two accounts back at the same moment: the higher row has the time; two limits of one account resetting together: the first of them in the row', () => {
  const at = NOW + 3 * HOUR
  const pair = [fullFive('lab', 'Lab', at), fullFive('client', 'Client', at)]
  const rows = board(input(pair), NOW).rows
  expect(keys(rows)).toEqual(['client', 'lab'])
  expect(soonest(pair)).toEqual({ key: 'client', window: 'five', at })
  const together = account('a', 'Work', reading(NOW, limit(100, at), limit(100, at), limit(100, at)))
  expect(soonest([together])).toEqual({ key: 'a', window: 'five', at })
  const weekAndFable = account('a', 'Work', reading(NOW, limit(20, at), limit(100, at), limit(100, at)))
  expect(soonest([weekAndFable])).toEqual({ key: 'a', window: 'week', at })
})

test('while the week is full the time is the week reset under the Week bar, and under a limit that itself read full only when that resets later (R50, R14)', () => {
  const week = NOW + HOUR
  const one = (five: Limit, fable: Limit) => soonest([account('a', 'Work', reading(NOW, five, limit(100, week), fable))])
  // The week fills the 5 hour and Fable gauges, which then reset with it: the week holds the account back.
  expect(one(limit(30, NOW + 3 * HOUR), limit(40, NOW + 5 * DAY))).toEqual({ key: 'a', window: 'week', at: week })
  expect(one(limit(100, NOW + 3 * HOUR), limit(40, NOW + 5 * DAY))).toEqual({ key: 'a', window: 'five', at: NOW + 3 * HOUR })
  expect(one(limit(100, NOW + 30 * MIN), limit(40, NOW + 5 * DAY))).toEqual({ key: 'a', window: 'week', at: week })
  expect(one(limit(30, NOW + 3 * HOUR), limit(100, NOW + 5 * DAY))).toEqual({ key: 'a', window: 'fable', at: NOW + 5 * DAY })
})

test('a reset that has passed holds nothing back: a minute before it the time is still shown, and at it the next soonest account has the time (R56)', () => {
  const two = [fullFive('a', 'Client', NOW + 10 * MIN), fullFive('b', 'Lab', NOW + 3 * HOUR)]
  const first = { key: 'a', window: 'five', at: NOW + 10 * MIN }
  const next = { key: 'b', window: 'five', at: NOW + 3 * HOUR }
  expect(soonest(two, null, NOW + 9 * MIN)).toEqual(first)
  expect(soonest(two, null, NOW + 10 * MIN)).toEqual(next)
  expect(soonest(two, null, NOW + 3 * HOUR)).toBeNull()
  // The board changes by time alone at that instant, so the timeline holds an entry for it.
  const t = timeline(input(two), NOW)
  expect(t[0]?.resetOrder).toEqual([first, next])
  expect(t.find(e => e.at === NOW + 10 * MIN)?.resetOrder).toEqual([next])
  for (const e of t) for (const held of e.resetOrder) expect(held.at > e.at).toBe(true)
})

test('the board carries every account at a limit with a known reset, the soonest back first and the higher row first of two back together, so a reader past the first time has the next', () => {
  const at = NOW + 3 * HOUR
  const accounts = [
    fullFive('work', 'Work', NOW + 2 * DAY),
    fullFive('lab', 'Lab', at),
    fullFive('client', 'Client', at),
    fullFive('side', 'Side', NOW + 58 * MIN),
    fullFive('unknown', 'Archive', null),
    withRoom('roomy', 'Spare'),
    account('both', 'Both', reading(NOW, limit(100, NOW + HOUR), limit(100, NOW + DAY))),
  ]
  const order = [
    { key: 'side', window: 'five', at: NOW + 58 * MIN },
    { key: 'client', window: 'five', at },
    { key: 'lab', window: 'five', at },
    { key: 'both', window: 'week', at: NOW + DAY },
    { key: 'work', window: 'five', at: NOW + 2 * DAY },
  ]
  expect(resetOrder(accounts)).toEqual(order)
  // In use, Lab is the top row, so of the two back together it is now the higher.
  expect(resetOrder(accounts, 'lab').map(e => e.key)).toEqual(['side', 'lab', 'client', 'both', 'work'])
  // With no new reading, the entries still ahead at a later time are the order a board built then carries.
  for (const later of [NOW + 58 * MIN, at - 1, at, NOW + DAY - 1, NOW + DAY, NOW + 2 * DAY]) {
    expect(resetOrder(accounts, null, later)).toEqual(order.filter(e => e.at > later))
  }
  expect(resetOrder([withRoom('roomy', 'Spare')])).toEqual([])
})

test('a full account whose reset is not known has no time, and does not stop another from having it (R57)', () => {
  const known = fullFive('b', 'Lab', NOW + 3 * HOUR)
  const lab = { key: 'b', window: 'five', at: NOW + 3 * HOUR }
  expect(soonest([fullFive('a', 'Client', null)])).toBeNull()
  expect(soonest([fullFive('a', 'Client', null), known])).toEqual(lab)
  // One of its two full limits has no reset time, so no time would be true of the account.
  const half = account('a', 'Client', reading(NOW, limit(100, NOW + HOUR), limit(100, null)))
  expect(soonest([half])).toBeNull()
  expect(soonest([half, known])).toEqual(lab)
})

test('an account not read for more than 8 days is stale, so it never has the time and another full account does', () => {
  const old = account('a', 'Archive', reading(NOW - 9 * DAY, limit(100, NOW + HOUR, NOW - 9 * DAY), limit(40, NOW + DAY, NOW - 9 * DAY), null))
  expect(rowOf(board(input([old]), NOW).rows, 'a').stale).toBe(true)
  expect(soonest([old])).toBeNull()
  expect(soonest([old, fullFive('b', 'Lab', NOW + 3 * HOUR)])).toEqual({ key: 'b', window: 'five', at: NOW + 3 * HOUR })
})

test('a tile shows the reset time only when its account is already one of its rows, and its rows and count are the same either way (R53)', () => {
  const roomy = [1, 2, 3, 4, 5].map(i => withRoom(`r${i}`, `Room ${i}`, 10 * i))
  const b = board(input([...roomy, fullFive('z', 'Client', NOW + HOUR)]), NOW)
  expect(b.resetOrder).toEqual([{ key: 'z', window: 'five', at: NOW + HOUR }])
  const medium = tile(b, 4)
  expect(keys(medium.shown)).toEqual(keys(b.rows.slice(0, 3)))
  expect(medium.soonestReset).toBeNull()
  expect({ shown: medium.shown, more: medium.more, moreAtLimit: medium.moreAtLimit }).toEqual(overflow(b.rows, 4))
  expect(medium.moreAtLimit).toBe(1)
  const large = tile(b, 10)
  expect(keys(large.shown)).toEqual(keys(b.rows))
  expect(large.soonestReset).toEqual({ key: 'z', window: 'five', at: NOW + HOUR })
  // In use, the same account is the top row, which every tile shows.
  const used = board(input([...roomy, fullFive('z', 'Client', NOW + HOUR)], 'z'), NOW)
  expect(tile(used, 4).soonestReset).toEqual({ key: 'z', window: 'five', at: NOW + HOUR })
  expect(tile({ rows: [], resetOrder: [] }, 4)).toEqual({ shown: [], more: 0, moreAtLimit: 0, soonestReset: null })
  // The soonest account is off the tile and a later one is on it: the tile still shows no time,
  // since the one time is the soonest account's and no other row may carry one.
  const later = board(input([fullFive('y', 'Aardvark', NOW + 3 * HOUR), ...roomy, fullFive('z', 'Client', NOW + HOUR)], 'y'), NOW)
  expect(later.resetOrder.map(e => e.key)).toEqual(['z', 'y'])
  expect(keys(tile(later, 4).shown)).toContain('y')
  expect(tile(later, 4).soonestReset).toBeNull()
})

// roomOf

test('roomOf is the smallest room across the windows that have a figure', () => {
  expect(roomOf(account('a', null, reading(NOW, limit(30, NOW + HOUR), limit(70, NOW + DAY))), NOW)).toBe(30)
  expect(roomOf(account('a', null, reading(NOW, limit(30, NOW + HOUR))), NOW)).toBe(70)
  expect(roomOf(account('a', null, reading(NOW, undefined, limit(12.5, NOW + DAY))), NOW)).toBe(88)
})

test('roomOf counts a window whose reset has passed as all room', () => {
  expect(roomOf(account('a', null, reading(NOW, limit(100, NOW - 1), limit(40, NOW + DAY))), NOW)).toBe(60)
})

test('roomOf gives no answer for an account with no figure at all', () => {
  expect(roomOf(account('a', null), NOW)).toBeUndefined()
  expect(roomOf(account('a', null, { takenAt: NOW }), NOW)).toBeUndefined()
})

// The order

test('rows run: in use, use first, room (most first), a limit never read, at a limit, not read for 8 days', () => {
  const fresh = NOW - 10 * MIN
  const rows = board(
    input(
      [
        account('stale', 'Archive', reading(NOW - 9 * DAY, limit(0, NOW - 8 * DAY), limit(0, NOW - 3 * DAY))),
        account('full', 'Busy', reading(fresh, limit(100, NOW + 2 * HOUR), limit(40, NOW + 3 * DAY))),
        account('half', 'Half', reading(fresh, limit(20, NOW + 2 * HOUR))),
        account('roomy', 'Roomy', reading(fresh, limit(5, NOW + 2 * HOUR), limit(10, NOW + 5 * DAY))),
        account('some', 'Some', reading(fresh, limit(40, NOW + 2 * HOUR), limit(60, NOW + 5 * DAY))),
        account('soon', 'Soon', reading(fresh, limit(10, NOW + 2 * HOUR), limit(35, NOW + 6 * HOUR))),
        account('mine', 'Mine', reading(fresh, limit(90, NOW + 2 * HOUR), limit(95, NOW + 2 * DAY))),
        account('never', 'Never'),
      ],
      'mine',
    ),
    NOW,
  ).rows
  expect(keys(rows)).toEqual(['mine', 'soon', 'roomy', 'some', 'half', 'never', 'full', 'stale'])
  expect(rows.map(r => [r.key, r.inUse, r.useFirst, r.neverRead, r.atLimit, r.stale])).toEqual([
    ['mine', true, false, false, false, false],
    ['soon', false, true, false, false, false],
    ['roomy', false, false, false, false, false],
    ['some', false, false, false, false, false],
    ['half', false, false, true, false, false],
    ['never', false, false, true, false, false],
    ['full', false, false, false, true, false],
    ['stale', false, false, false, false, true],
  ])
})

test('an account whose week is 35% used and resets in 6 hours is flagged to use first and placed second', () => {
  const fresh = NOW - 10 * MIN
  const rows = board(
    input(
      [
        account('mine', 'Mine', reading(fresh, limit(50, NOW + HOUR), limit(50, NOW + 3 * DAY))),
        account('empty', 'Empty', reading(fresh, limit(0, NOW + HOUR), limit(0, NOW + 6 * DAY))),
        account('soon', 'Soon', reading(fresh, limit(10, NOW + HOUR), limit(35, NOW + 6 * HOUR))),
      ],
      'mine',
    ),
    NOW,
  ).rows
  expect(keys(rows)).toEqual(['mine', 'soon', 'empty'])
  expect(rowOf(rows, 'soon').useFirst).toBe(true)
})

test('of two accounts to use first, the one whose week resets sooner comes first', () => {
  const fresh = NOW - 10 * MIN
  const rows = board(
    input([
      account('a', 'Alpha', reading(fresh, limit(0, NOW + HOUR), limit(10, NOW + 20 * HOUR))),
      account('b', 'Beta', reading(fresh, limit(0, NOW + HOUR), limit(40, NOW + 2 * HOUR))),
    ]),
    NOW,
  ).rows
  expect(keys(rows)).toEqual(['b', 'a'])
  expect(rows.every(r => r.useFirst)).toBe(true)
})

test('accounts with a limit never read are ranked among themselves as accounts with room are: use first, then most room first, then name', () => {
  const fresh = NOW - 10 * MIN
  const soon = limit(10, NOW + 2 * HOUR)
  // No account has a Fable figure, as when nothing reads one yet.
  const rows = board(
    input(
      [
        account('a', 'Alpha', reading(fresh, limit(60, NOW + 2 * HOUR), limit(70, NOW + 5 * DAY), null)),
        account('b', 'Beta', reading(fresh, limit(5, NOW + 2 * HOUR), limit(10, NOW + 5 * DAY), null)),
        account('c', 'Gamma', reading(fresh, limit(40, NOW + 2 * HOUR), limit(20, NOW + 5 * DAY), null)),
        account('d', 'Delta', reading(fresh, soon, limit(35, NOW + 6 * HOUR), null)),
        account('e', 'Epsilon', reading(fresh, limit(40, NOW + 2 * HOUR), limit(20, NOW + 5 * DAY), null)),
        account('n', 'Never'),
        account('mine', 'Mine', reading(fresh, limit(90, NOW + 2 * HOUR), limit(95, NOW + 2 * DAY), null)),
      ],
      'mine',
    ),
    NOW,
  ).rows
  expect(rows.every(r => r.neverRead)).toBe(true)
  // Delta's week is 35% used and resets in 6 hours, so it leads. Then room 90, 60 and 60 in name
  // order, 30, and last the account with no figure at all. By name alone Alpha would lead.
  expect(keys(rows)).toEqual(['mine', 'd', 'b', 'e', 'c', 'a', 'n'])
  expect(rows.map(r => r.room)).toEqual([5, 65, 90, 60, 60, 30, null])
  expect(rows.filter(r => r.useFirst).map(r => r.key)).toEqual(['d'])
})

test('an account with room on every limit sits above every account with a limit never read, whatever room each has, and a use first flag lifts no row out of its group (R6)', () => {
  const fresh = NOW - 10 * MIN
  const rows = board(
    input([
      account('full', 'Full', reading(fresh, limit(100, NOW + 2 * HOUR), limit(10, NOW + 5 * DAY), null)),
      account('open', 'Open', reading(fresh, limit(1, NOW + 2 * HOUR), limit(2, NOW + 5 * DAY), null)),
      account('soon', 'Soon', reading(fresh, limit(10, NOW + 2 * HOUR), limit(35, NOW + 6 * HOUR), null)),
      account('tight', 'Tight', reading(fresh, limit(90, NOW + 2 * HOUR), limit(95, NOW + 5 * DAY))),
    ]),
    NOW,
  ).rows
  expect(rows.map(r => [r.key, r.room, r.useFirst, r.neverRead, r.atLimit])).toEqual([
    ['tight', 5, false, false, false],
    ['soon', 65, true, true, false],
    ['open', 98, false, true, false],
    ['full', 0, false, true, true],
  ])
})

test('an account is not flagged to use first when its week is shown at 50%, resets past 24 hours or another limit is full, and one with a limit never read is judged on the limits read', () => {
  const fresh = NOW - 10 * MIN
  const rows = board(
    input([
      account('fifty', 'Fifty', reading(fresh, limit(0, NOW + HOUR), limit(49.5, NOW + 6 * HOUR))),
      account('later', 'Later', reading(fresh, limit(0, NOW + HOUR), limit(10, NOW + DAY + 1))),
      account('edge', 'Edge', reading(fresh, limit(0, NOW + HOUR), limit(10, NOW + DAY))),
      account('full', 'Full', reading(fresh, limit(100, NOW + HOUR), limit(10, NOW + 6 * HOUR))),
      account('half', 'Half', reading(fresh, undefined, limit(10, NOW + 6 * HOUR))),
    ]),
    NOW,
  ).rows
  // Half has no 5 hour figure: its week still resets within the day under half used, so it is
  // flagged, in its own group below the accounts read on every limit.
  expect(rows.filter(r => r.useFirst).map(r => r.key)).toEqual(['edge', 'half'])
  expect(keys(rows).indexOf('half')).toBeGreaterThan(keys(rows).indexOf('later'))
})

test('an account read exactly 8 days ago is ranked by its figures, and one read a moment longer ago goes last', () => {
  const at = NOW - 8 * DAY
  const rows = board(
    input([
      account('b', 'Beta', reading(at, limit(0, null), limit(0, null))),
      account('c', 'Gamma', reading(at - 1, limit(0, null), limit(0, null))),
      account('a', 'Alpha', reading(NOW, limit(100, NOW + HOUR), limit(0, NOW + 3 * DAY))),
    ]),
    NOW,
  ).rows
  expect(keys(rows)).toEqual(['b', 'a', 'c'])
  expect(rowOf(rows, 'c').stale).toBe(true)
  expect(rowOf(rows, 'c').notReadSince).toBe(at - 1)
  expect(rowOf(rows, 'b').notReadSince).toBeNull()
})

test('an account is read as of its newest window, so one fresh window keeps it from going stale', () => {
  const rows = board(input([account('a', 'Alpha', reading(NOW - 20 * DAY, limit(10, NOW + HOUR, NOW - HOUR), limit(10, null)))]), NOW).rows
  expect(rowOf(rows, 'a').stale).toBe(false)
})

test('an account read yesterday whose limits have since reset is ranked as having room, above one at a limit', () => {
  const rows = board(
    input([
      account('a', 'Alpha', reading(NOW, limit(100, NOW + HOUR), limit(20, NOW + 3 * DAY))),
      account('y', 'Yesterday', reading(NOW - DAY, limit(100, NOW - 20 * HOUR), limit(100, NOW - HOUR))),
    ]),
    NOW,
  ).rows
  expect(keys(rows)).toEqual(['y', 'a'])
  expect(rowOf(rows, 'y').room).toBe(100)
  expect(rowOf(rows, 'y').stale).toBe(false)
})

test('a row moves when its room changes', () => {
  const at = (used: number) =>
    keys(
      board(
        input([
          account('a', 'Alpha', reading(NOW, limit(used, NOW + HOUR), limit(used, NOW + 3 * DAY))),
          account('b', 'Beta', reading(NOW, limit(40, NOW + HOUR), limit(40, NOW + 3 * DAY))),
        ]),
        NOW,
      ).rows,
    )
  expect(at(10)).toEqual(['a', 'b'])
  expect(at(70)).toEqual(['b', 'a'])
})

test('rows with the same room keep name order whichever was read more recently', () => {
  const rows = board(
    input([
      account('z', 'Zed', reading(NOW - 1 * MIN, limit(20, NOW + HOUR), limit(20, NOW + 3 * DAY))),
      account('y', 'Amber', reading(NOW - 50 * MIN, limit(20, NOW + 2 * HOUR), limit(10, NOW + 4 * DAY))),
    ]),
    NOW,
  ).rows
  expect(keys(rows)).toEqual(['y', 'z'])
})

test('a row is named from the nicknames file before the account record, and by email and org without either', () => {
  const rows = board(
    input([account('a', 'Old', reading(NOW, limit(1, NOW + HOUR))), account('b', null, reading(NOW, limit(2, NOW + HOUR)))], null, { a: { name: 'Work', at: NOW } }),
    NOW,
  ).rows
  expect(rowOf(rows, 'a').name).toBe('Work')
  expect(rowOf(rows, 'b').name).toBe('b@example.com (Acme)')
})

test('a window with no figure is unknown, never 0, and a passed reset time is not shown', () => {
  const rows = board(input([account('a', 'Alpha', reading(NOW - 10 * MIN, limit(70, NOW - MIN)))]), NOW).rows
  const row = rowOf(rows, 'a')
  expect(cellOf(row, 'five')).toEqual({ window: 'five', used: 0, resetsAt: null, readAt: null })
  expect(cellOf(row, 'week')).toEqual({ window: 'week', used: null, resetsAt: null, readAt: null })
  expect(row.room).toBe(100)
  expect(row.neverRead).toBe(true)
})

test('each window carries the time it was read only once that is older than the freshness window', () => {
  const old = NOW - FRESH_MS - 1
  const rows = board(input([account('a', 'Alpha', reading(old, limit(10, NOW + HOUR), limit(20, NOW + DAY, NOW - 5 * MIN)))]), NOW).rows
  const row = rowOf(rows, 'a')
  expect(cellOf(row, 'five').readAt).toBe(old)
  expect(cellOf(row, 'week').readAt).toBeNull()
})

test('the board lists every window of the one list of windows, in its order', () => {
  expect([...WINDOWS]).toEqual(['five', 'week', 'fable'])
  const rows = board(input([account('a', 'Alpha')]), NOW).rows
  expect(rowOf(rows, 'a').cells.map(c => c.window)).toEqual([...WINDOWS])
})

test('the Fable week is a limit like the others: shown as percent used, at a limit when full, and never read when it has no figure', () => {
  const fresh = NOW - 10 * MIN
  const rows = board(
    input([
      account('with', 'With', reading(fresh, limit(12, NOW + HOUR), limit(35, NOW + 3 * DAY), limit(20.4, NOW + 4 * DAY))),
      account('full', 'Full', reading(fresh, limit(12, NOW + HOUR), limit(35, NOW + 3 * DAY), limit(99.5, NOW + 4 * DAY))),
      account('none', 'None', reading(fresh, limit(12, NOW + HOUR), limit(35, NOW + 3 * DAY), null)),
    ]),
    NOW,
  ).rows
  expect(keys(rows)).toEqual(['with', 'none', 'full'])
  expect(cellOf(rowOf(rows, 'with'), 'fable')).toEqual({ window: 'fable', used: 20, resetsAt: NOW + 4 * DAY, readAt: null })
  expect([rowOf(rows, 'full').atLimit, rowOf(rows, 'full').room]).toEqual([true, 0])
  expect(cellOf(rowOf(rows, 'none'), 'fable')).toEqual({ window: 'fable', used: null, resetsAt: null, readAt: null })
  expect([rowOf(rows, 'none').neverRead, rowOf(rows, 'none').room]).toEqual([true, 65])
})

// One judgment of room, shared with the account room card

test('an account has room when it was read in the last 8 days and no limit read for it shows as full', () => {
  const fresh = NOW - 10 * MIN
  expect(hasRoom(account('a', null, reading(fresh, limit(99.4, NOW + HOUR), limit(35, NOW + DAY))), NOW)).toBe(true)
  expect(hasRoom(account('a', null, reading(fresh, limit(99.5, NOW + HOUR), limit(35, NOW + DAY))), NOW)).toBe(false)
  expect(hasRoom(account('a', null, reading(fresh, limit(100, NOW - 1), limit(35, NOW + DAY))), NOW)).toBe(true)
  expect(hasRoom(account('a', null, reading(NOW - R19_DAYS * DAY, limit(0, null), limit(0, null))), NOW)).toBe(true)
  expect(hasRoom(account('a', null, reading(NOW - R19_DAYS * DAY - 1, limit(0, null), limit(0, null))), NOW)).toBe(false)
  // No figure at all is no room to point at, never full room.
  expect(hasRoom(account('a', null), NOW)).toBe(false)
  expect(hasRoom(account('a', null, { takenAt: fresh }), NOW)).toBe(false)
})

// The freshness window

test('the freshness window is the sum of its named parts and no longer than the 90 minutes R1 allows', () => {
  expect(FRESH_MS).toBe(LOOKUP_EVERY_MS + LOOKUP_ROUND_MAX_MS + WRITE_RETRY_MAX_MS + OTHER_MAC_READ_EVERY_MS + OTHER_MAC_RUN_MAX_MS)
  expect(OTHER_MAC_READ_EVERY_MS).toBe(60_000)
  expect(LOOKUP_EVERY_MS).toBe(HOUR)
  expect(FRESH_MS <= R1_MINUTES * MIN).toBe(true)
  expect(FRESH_MS > LOOKUP_EVERY_MS).toBe(true)
})

test('a healthy reading seen at the slowest path\'s worst instant shows no read time, and a moment later it does', () => {
  // A lookup reads the figure first in its round; the next round's lookup of it comes last, its
  // write is retried as long as allowed, the other Mac reads just after and runs as long as allowed.
  const readAt = NOW
  const worst = readAt + LOOKUP_EVERY_MS + LOOKUP_ROUND_MAX_MS + WRITE_RETRY_MAX_MS + OTHER_MAC_READ_EVERY_MS + OTHER_MAC_RUN_MAX_MS
  const a = account('a', 'Alpha', reading(readAt, limit(10, worst + DAY), limit(20, worst + 3 * DAY)))
  const atWorst = rowOf(board(input([a]), worst).rows, 'a')
  expect(atWorst.cells.map(c => c.readAt)).toEqual([null, null, null])
  const after = rowOf(board(input([a]), worst + 1).rows, 'a')
  expect(after.cells.map(c => c.readAt)).toEqual([readAt, readAt, readAt])
})

// Overflow

test('with more accounts than fit, the last line counts the rest and how many of them are at a limit', () => {
  const fresh = NOW - 10 * MIN
  const accounts = Array.from({ length: 9 }, (_, i) => account(`k${i}`, `Name ${i}`, reading(fresh, limit(i >= 6 ? 100 : i * 10, NOW + HOUR), limit(5, NOW + 3 * DAY))))
  const rows = board(input(accounts), NOW).rows
  const o = overflow(rows, 6)
  expect(o.shown).toHaveLength(5)
  expect(keys(o.shown)).toEqual(keys(rows).slice(0, 5))
  expect(o.more).toBe(4)
  expect(o.moreAtLimit).toBe(3)
})

test('when every account fits, every one is shown and nothing is counted', () => {
  const rows = board(input([account('a', 'Alpha'), account('b', 'Beta')]), NOW).rows
  expect(overflow(rows, 2)).toEqual({ shown: rows, more: 0, moreAtLimit: 0 })
})

test('overflow refuses a tile with no line for a row or a count', () => {
  expect(() => overflow([], 0)).toThrow()
})

// The timeline

test('the timeline starts at now and ends 30 minutes after with an entry marking the tile as not updating', () => {
  const t = timeline(input([account('a', 'Alpha', reading(NOW, limit(10, NOW + DAY), limit(10, NOW + 3 * DAY)))]), NOW)
  expect(t[0]?.at).toBe(NOW)
  expect(t[0]?.notUpdating).toBe(false)
  const last = t[t.length - 1]
  expect(last?.at).toBe(NOW + R18_MINUTES * MIN)
  expect(last?.notUpdating).toBe(true)
  expect(t.slice(0, -1).every(e => !e.notUpdating)).toBe(true)
  expect(NOT_UPDATING_AFTER_MS).toBe(R18_MINUTES * MIN)
})

test('the timeline has an entry at a reset, a figure passing the freshness window, a week reaching 24 hours and an account passing 8 days', () => {
  const reset = NOW + 3 * MIN
  const fresh = NOW + 5 * MIN - FRESH_MS
  const week = NOW + 7 * MIN + DAY
  const staleRead = NOW + 11 * MIN - R19_DAYS * DAY
  const t = timeline(
    input([
      account('r', 'Reset', reading(NOW - MIN, limit(60, reset), limit(10, NOW + 3 * DAY))),
      account('f', 'Fresh', reading(fresh, limit(10, NOW + DAY), limit(10, NOW + 3 * DAY))),
      account('w', 'Week', reading(NOW - MIN, limit(10, NOW + HOUR), limit(10, week))),
      account('s', 'Stale', reading(staleRead, limit(10, null), limit(10, null))),
    ]),
    NOW,
  )
  const ats = t.map(e => e.at)
  expect(ats).toContain(reset)
  expect(ats).toContain(fresh + FRESH_MS + 1)
  expect(ats).toContain(week - DAY)
  expect(ats).toContain(staleRead + R19_DAYS * DAY + 1)
})

test('the timeline has an entry at local midnight, when the same instants read as another day', () => {
  // 11:50 PM in New York on 2026-11-30 is 04:50 UTC on 2026-12-01.
  const now = Date.UTC(2026, 11, 1, 4, 50)
  const t = timeline(input([account('a', 'Alpha', reading(now, limit(10, now + DAY), limit(10, now + 3 * DAY)))]), now)
  expect(t.map(e => e.at)).toContain(Date.UTC(2026, 11, 1, 5, 0))
})

test('the timeline leaves out instants at which nothing changes', () => {
  const t = timeline(input([account('a', 'Alpha', reading(NOW, limit(90, NOW + 10 * MIN), limit(90, NOW + DAY + 4 * MIN)))]), NOW)
  // The week reaching 24 hours changes nothing, as it is 90% used; the reset does.
  expect(t.map(e => e.at)).toEqual([NOW, NOW + 10 * MIN, NOW + R18_MINUTES * MIN])
})

// Notices

const healthy = (accounts: string[], over: Partial<Found> = {}): Found => ({
  holdsLookups: true,
  accounts,
  lookups: accounts,
  signInAgain: [],
  readerOk: true,
  lookupsStopped: false,
  ...over,
})
const kindsOf = (ns: readonly Notice[]) => ns.map(n => [n.account, n.kind])

test('the first run seeds every account present, so nothing is notified about any of them', () => {
  const first = notices(healthy(['a', 'b', 'c'], { lookups: [] }), null, NOW)
  expect(first.post).toEqual([])
  expect(first.withdraw).toEqual([])
  expect([...first.sent.seeded].sort()).toEqual(['a', 'b', 'c'])
})

test('an account new since the first run with no lookup is notified once on the Mac that holds lookups', () => {
  let sent: Sent = notices(healthy(['a']), null, NOW).sent
  const one = notices(healthy(['a', 'b'], { lookups: ['a'] }), sent, NOW + MIN)
  expect(kindsOf(one.post)).toEqual([['b', 'no-live-lookup']])
  expect(one.post[0]?.key).toBe('b:no-live-lookup')
  sent = one.sent
  for (let i = 2; i < 10; i++) {
    const again = notices(healthy(['a', 'b'], { lookups: ['a'] }), sent, NOW + i * MIN)
    expect(again.post).toEqual([])
    sent = again.sent
  }
})

test('no live lookup yet is never raised on a Mac that holds no lookups', () => {
  const sent = notices(healthy(['a'], { holdsLookups: false, lookups: [] }), null, NOW).sent
  const r = notices(healthy(['a', 'b'], { holdsLookups: false, lookups: [] }), sent, NOW + MIN)
  expect(r.post).toEqual([])
})

test('a problem clears after its stated number of healthy runs, and its notice is marked for withdrawal then', () => {
  let sent = notices(healthy(['a']), null, NOW).sent
  const raised = notices(healthy(['a'], { signInAgain: ['a'] }), sent, NOW + MIN)
  expect(kindsOf(raised.post)).toEqual([['a', 'sign-in-again']])
  sent = raised.sent
  for (let i = 1; i < CLEAR_AFTER_RUNS; i++) {
    const r = notices(healthy(['a']), sent, NOW + (1 + i) * MIN)
    expect(r.withdraw).toEqual([])
    sent = r.sent
  }
  const cleared = notices(healthy(['a']), sent, NOW + (1 + CLEAR_AFTER_RUNS) * MIN)
  expect(kindsOf(cleared.withdraw)).toEqual([['a', 'sign-in-again']])
  const back = notices(healthy(['a'], { signInAgain: ['a'] }), cleared.sent, NOW + (2 + CLEAR_AFTER_RUNS) * MIN)
  expect(kindsOf(back.post)).toEqual([['a', 'sign-in-again']])
})

test('a problem that comes back before it has cleared is not notified again', () => {
  let sent = notices(healthy(['a']), null, NOW).sent
  sent = notices(healthy(['a'], { signInAgain: ['a'] }), sent, NOW + MIN).sent
  sent = notices(healthy(['a']), sent, NOW + 2 * MIN).sent
  const back = notices(healthy(['a'], { signInAgain: ['a'] }), sent, NOW + 3 * MIN)
  expect(back.post).toEqual([])
  expect(back.withdraw).toEqual([])
})

test("this Mac's reader failing for over an hour while awake is notified once", () => {
  let sent = notices(healthy(['a']), null, NOW).sent
  let posted: Notice[] = []
  for (let m = 1; m <= 62; m++) {
    const r = notices(healthy(['a'], { readerOk: false }), sent, NOW + m * MIN)
    posted = posted.concat(r.post)
    sent = r.sent
  }
  expect(kindsOf(posted)).toEqual([[null, 'reader-failing']])
  expect(posted[0]?.key).toBe('reader-failing')
})

test('a reader failing across a night asleep is not notified until it has failed an hour awake', () => {
  let sent = notices(healthy(['a']), null, NOW).sent
  sent = notices(healthy(['a'], { readerOk: false }), sent, NOW + MIN).sent
  const woke = notices(healthy(['a'], { readerOk: false }), sent, NOW + 10 * HOUR)
  expect(woke.post).toEqual([])
  sent = woke.sent
  for (let m = 1; m <= 30; m++) {
    const r = notices(healthy(['a'], { readerOk: false }), sent, NOW + 10 * HOUR + m * MIN)
    expect(r.post).toEqual([])
    sent = r.sent
  }
})

test('lookups that have stopped themselves are notified on the Mac that holds them', () => {
  const sent = notices(healthy(['a']), null, NOW).sent
  expect(kindsOf(notices(healthy(['a'], { lookupsStopped: true }), sent, NOW + MIN).post)).toEqual([[null, 'lookups-stopped']])
  expect(notices(healthy(['a'], { holdsLookups: false, lookupsStopped: true }), sent, NOW + MIN).post).toEqual([])
})

test('a healthy run notifies nothing however many accounts there are and however long since any was used', () => {
  const sent = notices(healthy(['a', 'b']), null, NOW).sent
  const r = notices(healthy(['a', 'b'], { holdsLookups: false, lookups: [] }), sent, NOW + 30 * DAY)
  expect(r.post).toEqual([])
  expect(r.withdraw).toEqual([])
})

// Property tests. Each case draws from its own seed, which the failure message names, so one
// failing case can be run again on its own.

const rng = (seed: number) => {
  let s = seed >>> 0
  return () => {
    s = (s + 0x6d2b79f5) >>> 0
    let t = s
    t = Math.imul(t ^ (t >>> 15), t | 1)
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61)
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296
  }
}
type Rand = () => number
const int = (r: Rand, lo: number, hi: number) => lo + Math.floor(r() * (hi - lo + 1))
const pick = <T>(r: Rand, xs: readonly T[]): T => xs[Math.floor(r() * xs.length)] as T
const chance = (r: Rand, p: number) => r() < p

const CASES = 400
const SEED = 3979_0000
const property = (rule: string, body: (r: Rand) => void) => {
  for (let i = 0; i < CASES; i++) {
    const seed = SEED + i
    try {
      body(rng(seed))
    } catch (e) {
      throw new Error(`${rule} broke on seed ${seed}: ${e instanceof Error ? e.message : String(e)}`)
    }
  }
}
const check = (ok: boolean, what: string) => {
  if (!ok) throw new Error(what)
}

const USED = [0, 0.5, 1.5, 12, 35, 49, 49.4, 49.5, 50, 50.5, 75, 99, 99.4, 99.5, 100, 100.5, 104] as const
const NAMES = ['Work', 'Home', 'Side', 'Lab', 'Work'] as const

/** How long ago a figure was read, in ms, landing on the ages the rules turn on as often as between them. */
const ageOf = (r: Rand) =>
  pick(r, [
    () => int(r, 0, FRESH_MS),
    () => FRESH_MS,
    () => FRESH_MS + 1,
    () => FRESH_MS - int(r, 0, 30 * MIN),
    () => R1_MINUTES * MIN + int(r, 0, 2),
    () => int(r, 0, 10 * DAY),
    () => R19_DAYS * DAY,
    () => R19_DAYS * DAY + 1,
    () => R19_DAYS * DAY - int(r, 0, 30 * MIN),
  ])()
const resetOf = (r: Rand, now: number): number | null =>
  pick(r, [
    () => null,
    () => now - int(r, 0, 2 * DAY),
    () => now,
    () => now + int(r, 1, 30 * MIN),
    () => now + int(r, 0, 8 * DAY),
    () => now + R7_WITHIN,
    () => now + R7_WITHIN + 1,
    () => now + R7_WITHIN + int(r, 0, 30 * MIN),
  ])()

type World = { input: BoardInput; now: number }
const world = (r: Rand): World => {
  const now = NOW + int(r, -DAY, DAY)
  const n = int(r, 0, 9)
  const accounts: Account[] = []
  const names: Record<string, NickEntry> = {}
  for (let i = 0; i < n; i++) {
    const id = `acct${i}`
    let rd: Reading | undefined
    if (chance(r, 0.85)) {
      const times: Partial<Record<WindowKey, number>> = {}
      const figs: Partial<Record<WindowKey, Limit>> = {}
      for (const w of WINDOWS) {
        if (!chance(r, 0.8)) continue
        times[w] = now - ageOf(r)
        figs[w] = limit(chance(r, 0.7) ? pick(r, USED) : r() * 105, resetOf(r, now))
      }
      const present = WINDOWS.filter(w => times[w] !== undefined)
      const oldest = present.length ? Math.min(...present.map(w => times[w] as number)) : now - ageOf(r)
      rd = { takenAt: oldest }
      for (const w of present) {
        const f = figs[w] as Limit
        rd[w] = times[w] === oldest ? f : { ...f, takenAt: times[w] as number }
      }
    }
    const nickname = chance(r, 0.4) ? pick(r, NAMES) : null
    accounts.push({ id, email: `user${i}@example.com`, org: pick(r, ['Acme', 'Globex', '']), nickname, ...(rd ? { reading: rd } : {}) })
    if (chance(r, 0.4)) names[id] = { name: chance(r, 0.8) ? pick(r, NAMES) : null, at: now }
  }
  const inUse = pick(r, [null, 'missing', ...accounts.map(a => a.id)])
  return { input: { accounts: new Map(accounts.map(a => [a.id, a])), nicknames: { names }, inUse, offset: ET }, now }
}

// Oracles, written from the rules' words rather than from the module's predicates.
const timeOf = (rd: Reading, w: WindowKey) => rd[w]?.takenAt ?? rd.takenAt
const lastReadOf = (a: Account): number | undefined => {
  const rd = a.reading
  if (!rd) return undefined
  const ts = WINDOWS.filter(w => rd[w]).map(w => timeOf(rd, w))
  return ts.length ? Math.max(...ts) : undefined
}
const isStale = (a: Account, now: number) => {
  const t = lastReadOf(a)
  return t !== undefined && now - t > R19_DAYS * DAY
}
const shown = (a: Account, w: WindowKey, now: number) => usedOf(a.reading?.[w], now)
/** The window whose figure a cell shows (R14): a 5 hour or Fable limit with a figure under 100 shows the week's while the week shows 100. */
const sourceOf = (a: Account, w: WindowKey, now: number): WindowKey => {
  const own = shown(a, w, now)
  return w !== 'week' && own !== undefined && own < 100 && (shown(a, 'week', now) ?? -1) >= 100 ? 'week' : w
}
const isAtLimit = (a: Account, now: number) => WINDOWS.some(w => (shown(a, w, now) ?? -1) >= 100)
const hasUnread = (a: Account, now: number) => WINDOWS.some(w => shown(a, w, now) === undefined)
const roomOnAll = (a: Account, now: number) => !isStale(a, now) && !hasUnread(a, now) && !isAtLimit(a, now)
const accountOf = (w: World, key: string): Account => {
  const a = w.input.accounts.get(key)
  if (!a) throw new Error(`row ${key} names no account`)
  return a
}
const belowTop = (w: World, rows: readonly Row[]) => rows.filter(r => r.key !== w.input.inUse)

test('R1 property: a figure past 90 minutes always shows the time it was read, and never a later one, a figure filled by a full week being the week (R38)', () => {
  property('R1', r => {
    const w = world(r)
    for (const row of board(w.input, w.now).rows) {
      const a = accountOf(w, row.key)
      for (const c of row.cells) {
        const rd = a.reading
        const l = rd?.[c.window]
        if (!rd || !l || usedOf(l, w.now) === undefined) {
          check(c.readAt === null, `${row.key} ${c.window} has no figure but a read time`)
          continue
        }
        const t = timeOf(rd, sourceOf(a, c.window, w.now))
        if (w.now - t > R1_MINUTES * MIN) check(c.readAt === t, `${row.key} ${c.window} read at ${t}, ${w.now - t} ms ago, shows ${c.readAt}`)
        if (w.now - t <= FRESH_MS) check(c.readAt === null, `${row.key} ${c.window} read ${w.now - t} ms ago shows a read time`)
        check(c.readAt === null || c.readAt === t, `${row.key} ${c.window} shows read at ${c.readAt}, but it was read at ${t}`)
      }
    }
  })
})

test('R3 property: a limit whose reset has passed counts as 0% used, unless a full week fills it (R14)', () => {
  property('R3', r => {
    const w = world(r)
    for (const row of board(w.input, w.now).rows) {
      const a = accountOf(w, row.key)
      for (const c of row.cells) {
        const l = a.reading?.[sourceOf(a, c.window, w.now)]
        if (l && Number.isFinite(l.used) && l.resetsAt !== null && l.resetsAt <= w.now) {
          check(c.used === 0, `${row.key} ${c.window} reset at ${l.resetsAt} shows ${c.used}`)
          check(c.resetsAt === null, `${row.key} ${c.window} shows a reset already passed`)
        }
        if (l && l.resetsAt !== null && l.resetsAt > w.now) check(c.resetsAt === l.resetsAt, `${row.key} ${c.window} lost its reset time`)
      }
    }
  })
})

test('R14, R36 and R37 property: while the week shows 100 every 5 hour and Fable figure shows 100, back at adds no time of its own, and no judgment moves', () => {
  let filled = 0
  property('R14', r => {
    const w = world(r)
    for (const row of board(w.input, w.now).rows) {
      const a = accountOf(w, row.key)
      const weekFull = (shown(a, 'week', w.now) ?? -1) >= 100
      for (const c of row.cells) {
        const own = shown(a, c.window, w.now)
        const filledHere = sourceOf(a, c.window, w.now) !== c.window
        if (filledHere) filled++
        check(c.used === (own === undefined ? null : filledHere ? 100 : own), `${row.key} ${c.window} own ${own}, week full ${weekFull}, shows ${c.used}`)
      }
      check(row.atLimit === isAtLimit(a, w.now), `${row.key} at its limit ${row.atLimit}, by its own figures ${isAtLimit(a, w.now)}`)
      const rooms = WINDOWS.map(x => shown(a, x, w.now)).filter((x): x is number => x !== undefined).map(x => 100 - x)
      check(row.room === (rooms.length ? Math.min(...rooms) : null), `${row.key} room ${row.room}, by its own figures ${rooms}`)
      if (weekFull) {
        const lim = (x: WindowKey) => a.reading?.[x]
        const resets = WINDOWS.filter(x => x === 'week' || (shown(a, x, w.now) ?? -1) >= 100).map(x => lim(x)?.resetsAt ?? null)
        const expected = resets.some(t => t === null) ? null : Math.max(...(resets as number[]))
        check(backAtOf(row) === expected, `${row.key} back at ${backAtOf(row)}, by the rule ${expected}`)
      }
    }
  })
  // The property must have met the case it is about, or it holds nothing.
  check(filled > 50, `only ${filled} figures were filled by a full week across ${CASES} cases`)
})

test('R5 property: the account this Mac is signed into is always the top row', () => {
  property('R5', r => {
    const w = world(r)
    const rows = board(w.input, w.now).rows
    const inUse = w.input.inUse
    if (inUse !== null && w.input.accounts.has(inUse)) {
      check(rows[0]?.key === inUse && rows[0]?.inUse === true, `top row is ${rows[0]?.key}, in use is ${inUse}`)
      check(rows.filter(x => x.inUse).length === 1, 'more than one row is in use')
    } else {
      check(rows.every(x => !x.inUse), 'a row is in use though the account in use is not listed')
    }
  })
})

test('R6 property: below the top row nothing at a limit sits above an account with room on all, a limit never read sits between, and each of those two groups runs most room first', () => {
  let ranked = 0
  property('R6', r => {
    const w = world(r)
    const rows = belowTop(w, board(w.input, w.now).rows)
    const at = rows.map(x => accountOf(w, x.key))
    // The room on the limits that were read, worked out here from the figures shown.
    const roomBy = (x: Account) => {
      const used = WINDOWS.map(k => shown(x, k, w.now)).filter((u): u is number => u !== undefined)
      return used.length ? 100 - Math.max(...used) : -Infinity
    }
    const group = (x: Account) => (isStale(x, w.now) ? 3 : isAtLimit(x, w.now) ? 2 : hasUnread(x, w.now) ? 1 : 0)
    for (let i = 0; i < rows.length; i++) {
      const a = at[i] as Account
      check((rows[i] as Row).neverRead === hasUnread(a, w.now), `${a.id} neverRead flag is ${(rows[i] as Row).neverRead}`)
      const below = at[i + 1]
      if (below && group(a) <= 1 && group(a) === group(below) && !(rows[i] as Row).useFirst && !(rows[i + 1] as Row).useFirst) {
        if (group(a) === 1 && roomBy(a) !== roomBy(below)) ranked++
        check(roomBy(a) >= roomBy(below), `${a.id} with ${roomBy(a)} room sits above ${below.id} with ${roomBy(below)} in the same group`)
      }
      for (let j = i + 1; j < rows.length; j++) {
        const b = at[j] as Account
        check(!(isAtLimit(a, w.now) && !isStale(a, w.now) && roomOnAll(b, w.now)), `${a.id} at a limit sits above ${b.id} with room on all`)
        const aBetween = hasUnread(a, w.now) && !isAtLimit(a, w.now) && !isStale(a, w.now)
        const bBetween = hasUnread(b, w.now) && !isAtLimit(b, w.now) && !isStale(b, w.now)
        check(!(aBetween && roomOnAll(b, w.now)), `${a.id} with a limit never read sits above ${b.id} with room on all`)
        check(!(isAtLimit(a, w.now) && !isStale(a, w.now) && bBetween), `${a.id} at a limit sits above ${b.id} with a limit never read`)
      }
    }
  })
  // The order inside the never read group is only tested by pairs that differ in room.
  expect(ranked).toBeGreaterThan(20)
})

test('R7 property: use first only when the week resets within 24 hours, is under half used and no limit read is full; soonest first, straight under the top, or leading the accounts with a limit never read', () => {
  let leading = 0
  property('R7', r => {
    const w = world(r)
    const all = board(w.input, w.now).rows
    const rows = belowTop(w, all)
    // Flagged rows read on every limit, and flagged rows with a limit never read.
    const firsts: Row[] = []
    const firstsBetween: Row[] = []
    for (const row of rows) {
      const a = accountOf(w, row.key)
      const reset = a.reading?.week?.resetsAt ?? null
      const weekUsed = shown(a, 'week', w.now)
      const qualifies = reset !== null && reset > w.now && reset - w.now <= R7_WITHIN && weekUsed !== undefined && weekUsed < R7_UNDER && !isAtLimit(a, w.now) && !isStale(a, w.now)
      if (row.useFirst) {
        check(qualifies, `${row.key} is flagged to use first without qualifying`)
        ;(hasUnread(a, w.now) ? firstsBetween : firsts).push(row)
      }
      if (qualifies) check(row.useFirst, `${row.key} qualifies on the limits read for it but is not flagged`)
    }
    check(keys(rows.slice(0, firsts.length)).join() === keys(firsts).join(), 'accounts to use first are not straight under the top row')
    // R6 keeps a row with a limit never read in its group, and a flagged one leads that group.
    const between = rows.filter(row => {
      const a = accountOf(w, row.key)
      return hasUnread(a, w.now) && !isAtLimit(a, w.now) && !isStale(a, w.now)
    })
    check(keys(between.slice(0, firstsBetween.length)).join() === keys(firstsBetween).join(), 'accounts to use first do not lead the accounts with a limit never read')
    if (firstsBetween.length && between.length > firstsBetween.length) leading++
    for (const group of [firsts, firstsBetween]) {
      for (let i = 1; i < group.length; i++) {
        const prev = accountOf(w, (group[i - 1] as Row).key).reading?.week?.resetsAt as number
        const cur = accountOf(w, (group[i] as Row).key).reading?.week?.resetsAt as number
        check(prev <= cur, `${(group[i] as Row).key} resets sooner than the account above it`)
      }
    }
    check(all.filter(x => x.inUse).every(x => !x.useFirst), 'the row in use is flagged to use first')
  })
  expect(leading).toBeGreaterThan(5)
})

test('R8 property: no account is left off the tile without the last line counting it, and the full list has every one', () => {
  property('R8', r => {
    const w = world(r)
    const rows = board(w.input, w.now).rows
    check(rows.length === w.input.accounts.size, `${rows.length} rows for ${w.input.accounts.size} accounts`)
    check([...keys(rows)].sort().join() === [...w.input.accounts.keys()].sort().join(), 'the rows are not the accounts')
    const fits = int(r, 1, 12)
    const o = overflow(rows, fits)
    check(o.shown.length + o.more === rows.length, `${o.shown.length} shown and ${o.more} counted of ${rows.length}`)
    check(keys(o.shown).join() === keys(rows.slice(0, o.shown.length)).join(), 'the rows shown are not the top of the list')
    if (rows.length <= fits) check(o.more === 0 && o.shown.length === rows.length, 'rows that fit were counted')
    else check(o.shown.length === fits - 1 && o.more >= 2, `${rows.length} rows in ${fits} lines showed ${o.shown.length}`)
    check(o.moreAtLimit === rows.slice(o.shown.length).filter(x => x.atLimit).length, 'the count at a limit is wrong')
  })
})

/**
 * The one reset time by the rules' own words, from each account's figures as read: an account is
 * held back until the last of its full limits resets, the account back soonest has the time, and
 * the higher row has it when two are back together. An account with a full limit whose reset is not
 * known, and one whose figures are too old to show, has none.
 */
const soonestByTheRules = (w: World, rows: readonly Row[], now: number) => {
  let best: { key: string; window: WindowKey; at: number } | null = null
  const all: { key: string; window: WindowKey; at: number }[] = []
  let passedOver = 0
  let held = 0
  for (const row of rows) {
    const a = accountOf(w, row.key)
    if (isStale(a, now)) continue
    const full = WINDOWS.filter(x => (shown(a, x, now) ?? -1) >= 100)
    if (!full.length) continue
    const resets = full.map(x => a.reading?.[x]?.resetsAt ?? null)
    if (resets.some(t => t === null)) {
      passedOver++
      continue
    }
    held++
    const at = Math.max(...(resets as number[]))
    const one = { key: row.key, window: full[resets.indexOf(at)] as WindowKey, at }
    all.push(one)
    if (best === null || at < best.at) best = one
  }
  // Soonest first; of two back together the higher row, which a stable sort of the rows in order keeps.
  const order = all.map((e, i) => ({ e, i })).sort((a, b) => a.e.at - b.e.at || a.i - b.i).map(x => x.e)
  return { best, order, passedOver, held }
}

test('R50, R56 and R57 property: whatever the mix of full accounts, the one reset time is the soonest any of them is back, under the limit holding that account back, never a time that has passed and never an account whose reset is not known', () => {
  let timed = 0
  let amongSeveral = 0
  let pastAnUnknown = 0
  let underALaterLimit = 0
  property('R50', r => {
    const w = world(r)
    for (const b of timeline(w.input, w.now)) {
      const { best, order, passedOver, held } = soonestByTheRules(w, b.rows, b.at)
      const got = b.resetOrder[0] ?? null
      check(JSON.stringify(got) === JSON.stringify(best), `at ${b.at} the board gives ${JSON.stringify(got)}, and the rules ${JSON.stringify(best)}`)
      check(JSON.stringify(b.resetOrder) === JSON.stringify(order), `at ${b.at} the board's order is ${JSON.stringify(b.resetOrder)}, and the rules give ${JSON.stringify(order)}`)
      if (!got) continue
      timed++
      if (held > 1) amongSeveral++
      if (passedOver > 0) pastAnUnknown++
      if (got.window !== 'five') underALaterLimit++
      check(got.at > b.at, `the time ${got.at} is not ahead of ${b.at}`)
      const row = rowOf(b.rows, got.key)
      const under = cellOf(row, got.window)
      check(under.used !== null && under.used >= 100, `the time is under ${got.window} of ${got.key}, which shows ${under.used}`)
      check(under.resetsAt === got.at, `the time ${got.at} is not the reset ${under.resetsAt} of the bar it is under`)
      check(!row.stale, `${got.key} is stale (not read for more than STALE_MS) and has the time`)
      // Nothing the account shows full resets later than the time it is given.
      for (const c of row.cells) check(c.used === null || c.used < 100 || (c.resetsAt !== null && c.resetsAt <= got.at), `${got.key} ${c.window} is full until ${c.resetsAt}, after the time ${got.at}`)
    }
  })
  // The property is only as strong as the cases that reached it.
  check(timed > 200 && amongSeveral > 40 && pastAnUnknown > 20 && underALaterLimit > 40, `${timed} boards had a time, ${amongSeveral} among several full accounts, ${pastAnUnknown} past an account with no reset time, ${underALaterLimit} under a limit other than the first`)
})

test('R53 and R54 property: a tile shows the rows and the count it shows without the time, and the board\'s one reset time only when its account is one of those rows', () => {
  let shownOnTile = 0
  let leftOff = 0
  property('R53', r => {
    const w = world(r)
    const b = board(w.input, w.now)
    const fits = int(r, 1, 12)
    const t = tile(b, fits)
    const o = overflow(b.rows, fits)
    check(JSON.stringify({ shown: t.shown, more: t.more, moreAtLimit: t.moreAtLimit }) === JSON.stringify(o), 'the tile\'s rows or count differ from the rows that fit')
    const first = b.resetOrder[0] ?? null
    const onTile = first !== null && keys(t.shown).includes(first.key)
    check(JSON.stringify(t.soonestReset) === JSON.stringify(onTile ? first : null), `the tile gives ${JSON.stringify(t.soonestReset)}, the board ${JSON.stringify(first)}, and its account ${onTile ? 'is' : 'is not'} a row of the tile`)
    if (first) onTile ? shownOnTile++ : leftOff++
  })
  check(shownOnTile > 20 && leftOff > 20, `the time was on the tile in ${shownOnTile} cases and left off it in ${leftOff}`)
})

test('R19 property: an account not read for more than 8 days is never ranked as having room and says since when', () => {
  property('R19', r => {
    const w = world(r)
    const rows = belowTop(w, board(w.input, w.now).rows)
    let seenStale = false
    for (const row of rows) {
      const a = accountOf(w, row.key)
      const stale = isStale(a, w.now)
      check(row.stale === stale, `${row.key} stale flag is ${row.stale}`)
      check(row.notReadSince === (stale ? (lastReadOf(a) as number) : null), `${row.key} says not read since ${row.notReadSince}`)
      if (stale) {
        seenStale = true
        check(!row.useFirst, `${row.key} unread for 8 days is flagged to use first`)
      } else check(!seenStale, `${row.key} sits below an account unread for 8 days`)
    }
  })
})

test('R16 property: the card offers only an account the board ranks with room, and says no other account has room only when the board ranks none with room', () => {
  let offered = 0
  let refused = 0
  let saidNone = 0
  let saidNoMore = 0
  property('R16', r => {
    const w = world(r)
    const all = [...w.input.accounts.values()]
    const rows = board(w.input, w.now).rows
    // What the board's own row says of an account, read off the row and not from the shared judgment.
    const ranked = (a: Account) => {
      const row = rowOf(rows, a.id)
      return !row.stale && !row.atLimit && row.room !== null && row.room > 0
    }
    const use = (a: Account, k: WindowKey) => {
      const l = a.reading?.[k]
      return l ? (l.resetsAt !== null && l.resetsAt <= w.now ? 0 : l.used) : undefined
    }
    // Each account in turn is the one in use.
    for (const here of all) {
      const others = all.filter(a => a.id !== here.id)
      const v = verdict(here, others, w.now)
      if (v.kind === 'none') continue
      // The card's own question on top: more room than this account on each limit that raised it.
      const on = triggered(here.reading, w.now)
      const beats = (a: Account) => on.every(k => (use(a, k) ?? Infinity) < (use(here, k) as number))
      if (v.kind === 'room') {
        offered++
        check(ranked(v.best), `with ${here.id} in use the card offers ${v.best.id}, which the board does not rank with room`)
        check(beats(v.best), `with ${here.id} in use the card offers ${v.best.id}, which has no more room than it`)
      } else {
        refused++
        for (const a of others) check(!(ranked(a) && beats(a)), `with ${here.id} in use the card says no account has room, and the board ranks ${a.id} with room and more of it`)
        for (const a of others) if (isStale(a, w.now)) check(v.stale.some(s => s.account.id === a.id && s.since === lastReadOf(a)), `${a.id}, unread for 8 days, is not named on the card`)
        // The sentence the card draws, against the board's rows: it may say no other account has
        // room only when no row has it.
        const lead = (card({ verdict: v, phase: { kind: 'idle' }, now: w.now, offset: 0, unavailable: [] }).lines[0] as { text?: string }[])[0]?.text
        const withRoom = others.filter(ranked)
        if (withRoom.length) {
          saidNoMore++
          check(lead === 'This account is low. No other account has more room', `with ${here.id} in use the card says "${lead}", and the board ranks ${(withRoom[0] as Account).id} with room`)
        } else {
          saidNone++
          check(lead === 'This account is low. No other account has room', `with ${here.id} in use the card says "${lead}", and the board ranks no other account with room`)
        }
      }
    }
  })
  // The property is only as strong as the cases that reached it.
  expect(offered).toBeGreaterThan(20)
  expect(refused).toBeGreaterThan(20)
  expect(saidNone).toBeGreaterThan(10)
  expect(saidNoMore).toBeGreaterThan(10)
})

test('R22 property: equal rows keep name order, and a newer reading of the same figures moves no row', () => {
  property('R22', r => {
    const w = world(r)
    const rows = board(w.input, w.now).rows
    const below = belowTop(w, rows)
    for (let i = 1; i < below.length; i++) {
      const a = below[i - 1] as Row
      const b = below[i] as Row
      const same = a.room === b.room && a.useFirst === b.useFirst && a.neverRead === b.neverRead && a.atLimit === b.atLimit && a.stale === b.stale && !a.useFirst
      if (same && !a.atLimit && !a.stale) check(a.name.toLowerCase() <= b.name.toLowerCase(), `${a.name} and ${b.name} have the same room out of name order`)
    }
    // The same figures read again later: every window of a recently read account gets a newer time.
    const accounts = new Map<string, Account>()
    for (const [id, a] of w.input.accounts) {
      const rd = a.reading
      if (!rd || isStale(a, w.now)) {
        accounts.set(id, a)
        continue
      }
      const moved: Reading = { takenAt: rd.takenAt }
      const shift = int(r, 0, Math.max(0, w.now - (lastReadOf(a) ?? w.now)))
      for (const k of WINDOWS) {
        const l = rd[k]
        if (l) moved[k] = { ...l, takenAt: timeOf(rd, k) + shift }
      }
      accounts.set(id, { ...a, reading: moved })
    }
    const again = board({ ...w.input, accounts }, w.now).rows
    check(keys(again).join() === keys(rows).join(), `a newer reading moved rows: ${keys(rows).join()} became ${keys(again).join()}`)
  })
})

test('timeline property: the board between two entries is the board of the entry before it', () => {
  property('timeline', r => {
    const w = world(r)
    const t = timeline(w.input, w.now)
    check(t[0]?.at === w.now, 'the first entry is not now')
    check(t[t.length - 1]?.at === w.now + R18_MINUTES * MIN, 'the last entry is not 30 minutes on')
    for (let i = 1; i < t.length; i++) check((t[i - 1]?.at as number) < (t[i]?.at as number), 'entries are not in time order')
    const probes = [w.now + int(r, 0, R18_MINUTES * MIN - 1), ...t.slice(1).map(e => e.at - 1), ...t.map(e => e.at)].filter(x => x >= w.now && x < w.now + R18_MINUTES * MIN)
    for (const at of probes) {
      const before = [...t].reverse().find(e => e.at <= at)
      check(before !== undefined, `no entry before ${at}`)
      check(JSON.stringify(board(w.input, at).rows) === JSON.stringify(before?.rows), `the board at ${at} differs from the entry at ${before?.at}`)
    }
  })
})

test('timeline property: the one reset time between two entries is the one the entry before them carries (R56)', () => {
  let moved = 0
  property('timeline reset', r => {
    const w = world(r)
    const t = timeline(w.input, w.now)
    const probes = [w.now + int(r, 0, R18_MINUTES * MIN - 1), ...t.slice(1).map(e => e.at - 1), ...t.map(e => e.at)].filter(x => x >= w.now && x < w.now + R18_MINUTES * MIN)
    for (const at of probes) {
      const before = [...t].reverse().find(e => e.at <= at)
      check(JSON.stringify(board(w.input, at).resetOrder) === JSON.stringify(before?.resetOrder), `the reset order at ${at} is ${JSON.stringify(board(w.input, at).resetOrder)}, and the entry at ${before?.at} carries ${JSON.stringify(before?.resetOrder)}`)
    }
    for (let i = 1; i < t.length; i++) if (JSON.stringify(t[i]?.resetOrder[0]) !== JSON.stringify(t[i - 1]?.resetOrder[0])) moved++
  })
  check(moved > 20, `the reset time changed between entries in only ${moved} places`)
})

test('R56 property: with no new reading, the entries of a reset order still ahead at any later time are the order a board built then carries, so a reader that passes over the times behind it shows the next soonest account', () => {
  let passedSome = 0
  property('reset order later', r => {
    const w = world(r)
    const b = board(w.input, w.now)
    for (const e of b.resetOrder) {
      for (const at of [e.at - 1, e.at, e.at + int(r, 1, 3 * DAY)]) {
        const then = board(w.input, at)
        // A row that has since gone stale is passed over: a surface draws no bar for it.
        const staleNow = new Set(then.rows.filter(x => x.stale).map(x => x.key))
        const ahead = b.resetOrder.filter(x => x.at > at && !staleNow.has(x.key))
        check(JSON.stringify(then.resetOrder) === JSON.stringify(ahead), `at ${at} a board carries ${JSON.stringify(then.resetOrder)}, and the order from ${w.now} still ahead is ${JSON.stringify(ahead)}`)
        if (ahead.length > 0 && ahead.length < b.resetOrder.length) passedSome++
      }
    }
  })
  check(passedSome > 40, `only ${passedSome} later boards had a time left after one had passed`)
})

// R12: sequences of runs, with retries, sleep, first launch, accounts arriving and lookups moving.

type Run = { found: Found; at: number }
const runsOf = (r: Rand): Run[] => {
  const pool = ['acct0', 'acct1', 'acct2', 'acct3', 'acct4']
  let at = NOW
  let present = pool.slice(0, int(r, 0, 3))
  const runs: Run[] = []
  const holds = chance(r, 0.7)
  const failing = chance(r, 0.5)
  const count = int(r, 1, 120)
  for (let i = 0; i < count; i++) {
    if (chance(r, 0.1)) present = pool.slice(0, int(r, 0, pool.length))
    const lookups = present.filter(() => chance(r, 0.6))
    runs.push({
      at,
      found: {
        holdsLookups: chance(r, 0.95) ? holds : !holds,
        accounts: present,
        lookups,
        signInAgain: lookups.filter(() => chance(r, 0.15)),
        readerOk: failing ? chance(r, 0.05) : chance(r, 0.9),
        lookupsStopped: chance(r, 0.1),
      },
    })
    at += pick(r, [MIN, MIN, MIN, 2 * MIN, AWAKE_GAP_MS, AWAKE_GAP_MS + 1, 8 * HOUR, int(r, 1, 3 * HOUR)])
  }
  return runs
}
const LOOKUP_KINDS: ProblemKind[] = ['sign-in-again', 'no-live-lookup', 'lookups-stopped']

test('R12 property: a problem is notified once until it clears, only where it can be acted on, never at first launch or for sleep', () => {
  property('R12', r => {
    const runs = runsOf(r)
    let sent: Sent | null = null
    const open = new Map<string, number>()
    const healthyRuns = new Map<string, number>()
    let seeded: string[] = []
    let awake = 0
    let failingSince: number | null = null
    let lastAt: number | null = null
    runs.forEach(({ found, at }, i) => {
      if (i === 0) seeded = [...found.accounts]
      if (found.readerOk) failingSince = null
      else {
        if (failingSince === null) awake = 0
        else if (lastAt !== null && at - lastAt <= AWAKE_GAP_MS) awake += at - lastAt
        failingSince = failingSince ?? at
      }
      lastAt = at
      // Every problem this run found, judged from the run itself and R12's four cases.
      const foundKeys = new Set<string>()
      if (!found.readerOk && awake > HOUR) foundKeys.add('reader-failing')
      if (found.holdsLookups) {
        if (found.lookupsStopped) foundKeys.add('lookups-stopped')
        for (const a of found.signInAgain) foundKeys.add(`${a}:sign-in-again`)
        for (const a of found.accounts) if (!seeded.includes(a) && !found.lookups.includes(a)) foundKeys.add(`${a}:no-live-lookup`)
      }
      const res = notices(found, sent, at)
      sent = res.sent
      for (const n of res.post) {
        check(!open.has(n.key), `${n.key} was notified again before it cleared (run ${i})`)
        check(n.key === (n.account === null ? n.kind : `${n.account}:${n.kind}`), `${n.key} is not the account and kind`)
        if (LOOKUP_KINDS.includes(n.kind)) check(found.holdsLookups, `${n.key} was notified on a Mac holding no lookups`)
        if (n.kind === 'no-live-lookup') {
          check(i > 0, `${n.key} was notified at first launch`)
          check(!seeded.includes(n.account as string), `${n.key} is for an account present at first launch`)
          check(!found.lookups.includes(n.account as string), `${n.key} has a lookup`)
        }
        if (n.kind === 'sign-in-again') check(found.signInAgain.includes(n.account as string), `${n.key} was not found`)
        if (n.kind === 'lookups-stopped') check(found.lookupsStopped, `${n.key} was not found`)
        if (n.kind === 'reader-failing') check(!found.readerOk && awake > HOUR, `${n.key} after ${awake} ms failing awake`)
        open.set(n.key, i)
        healthyRuns.set(n.key, 0)
      }
      const raised = new Set(res.post.map(n => n.key))
      for (const n of res.withdraw) {
        check(open.has(n.key), `${n.key} was withdrawn without having been notified`)
        check(!foundKeys.has(n.key), `${n.key} was withdrawn on a run that found it`)
        check((healthyRuns.get(n.key) ?? 0) + 1 >= CLEAR_AFTER_RUNS, `${n.key} was withdrawn after ${(healthyRuns.get(n.key) ?? 0) + 1} healthy runs`)
        open.delete(n.key)
        healthyRuns.delete(n.key)
      }
      const withdrawn = new Set(res.withdraw.map(n => n.key))
      for (const key of [...open.keys()]) {
        if (raised.has(key) || withdrawn.has(key)) continue
        const healthy = foundKeys.has(key) ? 0 : (healthyRuns.get(key) ?? 0) + 1
        check(healthy < CLEAR_AFTER_RUNS, `${key} stayed open after ${healthy} healthy runs`)
        healthyRuns.set(key, healthy)
      }
      for (const key of foundKeys) check(open.has(key), `${key} was found on run ${i} and has never been notified`)
    })
  })
})

// Accounts hidden on this Mac (#4052). `shownOn` is the one function every surface asks.

// One of every kind of row, so a mix of hidden and shown accounts crosses every group of the order:
// three at a limit back at three times, two with room, one to use first, one stale, one never read.
const MIXED: Account[] = [
  fullFive('work', 'Work', NOW + 2 * DAY),
  fullFive('lab', 'Lab', NOW + 3 * HOUR),
  fullFive('side', 'Side', NOW + 58 * MIN),
  withRoom('spare', 'Spare', 10),
  withRoom('personal', 'Personal', 35),
  account('first', 'First', reading(NOW - 5 * MIN, limit(5, NOW + HOUR), limit(35, NOW + 6 * HOUR))),
  account('archive', 'Archive', reading(NOW - 9 * DAY, limit(60, NOW + HOUR, NOW - 9 * DAY), limit(40, NOW + DAY, NOW - 9 * DAY), null)),
  account('fresh', 'Fresh'),
]
const subsetsOf = (ids: readonly string[]): string[][] => ids.reduce<string[][]>((sets, id) => [...sets, ...sets.map(s => [...s, id])], [[]])
/** Every mix of hidden and shown accounts, with each account in turn in use and with none. */
const everyMix = (accounts: readonly Account[], check: (hidden: Set<string>, inUse: string | null) => void) => {
  const ids = accounts.map(a => a.id)
  for (const inUse of [null, ...ids]) for (const hidden of subsetsOf(ids)) check(new Set(hidden), inUse)
}
/** What the rule says is shown, written out apart from the code: not hidden, or the account in use. */
const shownByTheRule = (accounts: readonly Account[], hidden: Set<string>, inUse: string | null) => accounts.filter(a => !hidden.has(a.id) || a.id === inUse)

test('R60, R62 property: for every mix of hidden accounts, a surface has a row for each account that is not hidden and for the account in use, and for no other', () => {
  let mixes = 0
  let hiddenAndInUse = 0
  everyMix(MIXED, (hidden, inUse) => {
    mixes++
    const all = board(input(MIXED, inUse), NOW)
    const shown = shownOn(all, hidden)
    expect(keys(shown.rows).sort()).toEqual(shownByTheRule(MIXED, hidden, inUse).map(a => a.id).sort())
    // The rows are the board's own, in the board's order, so a row shown again has its figures as read.
    expect(shown.rows).toEqual(all.rows.filter(r => keys(shown.rows).includes(r.key)))
    if (inUse !== null && hidden.has(inUse)) {
      hiddenAndInUse++
      expect(rowOf(shown.rows, inUse).inUse).toBe(true)
      // In use moves to another account: the hidden one is out of sight again.
      const other = MIXED.find(a => a.id !== inUse && !hidden.has(a.id))
      if (other) expect(keys(shownOn(board(input(MIXED, other.id), NOW), hidden).rows)).not.toContain(inUse)
    }
  })
  expect(mixes).toBe(9 * 256)
  expect(hiddenAndInUse).toBe(8 * 128)
})

test('R68, R67 property: the one reset time, a tile and its count are what they would be if the accounts out of sight did not exist', () => {
  let timesMoved = 0
  everyMix(MIXED, (hidden, inUse) => {
    const shown = shownOn(board(input(MIXED, inUse), NOW), hidden)
    const without = board(input(shownByTheRule(MIXED, hidden, inUse), inUse), NOW)
    expect(shown.rows).toEqual(without.rows)
    expect(shown.resetOrder).toEqual(without.resetOrder)
    for (const fits of [1, 2, 4, 6, 10]) expect(tile(shown, fits)).toEqual(tile(without, fits))
    if (shown.resetOrder[0]?.key !== board(input(MIXED, inUse), NOW).resetOrder[0]?.key) timesMoved++
  })
  // The property is not passing on boards where hiding never moves the time.
  expect(timesMoved).toBeGreaterThan(0)
})

test('a hidden account never carries the one reset time and never keeps a shown account from carrying it; shown, the soonest has it (R68)', () => {
  const all = board(input(MIXED), NOW)
  expect(all.resetOrder[0]).toEqual({ key: 'side', window: 'five', at: NOW + 58 * MIN })
  expect(shownOn(all, new Set(['side'])).resetOrder[0]).toEqual({ key: 'lab', window: 'five', at: NOW + 3 * HOUR })
  expect(shownOn(all, new Set(['side', 'lab', 'work'])).resetOrder).toEqual([])
  // Hiding an account that is back later moves nothing.
  expect(shownOn(all, new Set(['work'])).resetOrder[0]).toEqual(all.resetOrder[0])
  // In use, the hidden account is shown, and being the soonest it has the time again.
  expect(shownOn(board(input(MIXED, 'side'), NOW), new Set(['side'])).resetOrder[0]?.key).toBe('side')
})

test("a tile's count leaves hidden accounts out, and still counts the shown accounts that do not fit (R67)", () => {
  const all = board(input(MIXED), NOW)
  expect(tile(all, 4)).toMatchObject({ more: 5, moreAtLimit: 3 })
  expect(tile(shownOn(all, new Set(['work'])), 4)).toMatchObject({ more: 4, moreAtLimit: 2 })
  expect(tile(shownOn(all, new Set(['work', 'lab', 'side', 'archive'])), 4)).toMatchObject({ more: 0, moreAtLimit: 0 })
  expect(keys(tile(shownOn(all, new Set(['work', 'lab', 'side', 'archive'])), 4).shown).sort()).toEqual(['first', 'fresh', 'personal', 'spare'])
})

test('with nothing hidden a surface shows the whole board, a key no account has hides nothing, and every account hidden with none in use leaves no row (R69)', () => {
  const all = board(input(MIXED), NOW)
  expect(shownOn(all, new Set())).toEqual(all)
  expect(shownOn(all, new Set(['nobody']))).toEqual(all)
  const none = shownOn(all, new Set(MIXED.map(a => a.id)))
  expect(none).toEqual({ ...all, rows: [], resetOrder: [] })
  // The board itself still holds every account, which is what the Settings window lists (R66).
  expect(all.rows.length).toBe(MIXED.length)
  expect(isShown('work', false, new Set(['work']))).toBe(false)
  expect(isShown('work', true, new Set(['work']))).toBe(true)
  expect(isShown('work', false, new Set())).toBe(true)
})

// The cases the account limits app's own judgment of which accounts are shown is held to (its
// HiddenAccountsTests read this same file). tools/account-limits-board.ts writes it.
type ShownCases = {
  boards: Record<string, { rows: { key: string; inUse: boolean; atLimit: boolean }[]; resetOrder: { key: string; window: string; at: number }[] }>
  cases: { board: string; hidden: string[]; rows: string[]; resetOrder: string[] }[]
  files: { hidden: string[]; text: string }[]
  unreadable: string[]
}
const shownCases = committedShownCases as unknown as ShownCases

test('every committed shown case is what shownOn and isShown answer, so the helper and the app are held to one set of cases', () => {
  const { boards, cases } = shownCases
  expect(cases.length).toBeGreaterThan(100)
  let hiddenAndInUse = 0
  for (const c of cases) {
    const b = boards[c.board]
    if (!b) throw new Error(`the case names the board "${c.board}", which the file does not hold`)
    const hidden = new Set(c.hidden)
    const said = `${c.board}, hidden ${c.hidden.join(' ') || 'none'}`
    const shown = shownOn(b as unknown as Parameters<typeof shownOn>[0], hidden)
    expect(`${said}: ${shown.rows.map(r => r.key).join(' ')}`).toBe(`${said}: ${c.rows.join(' ')}`)
    expect(`${said}: ${shown.resetOrder.map(t => t.key).join(' ')}`).toBe(`${said}: ${c.resetOrder.join(' ')}`)
    for (const r of b.rows) expect(`${said}: ${r.key} ${isShown(r.key, r.inUse, hidden)}`).toBe(`${said}: ${r.key} ${c.rows.includes(r.key)}`)
    if (b.rows.some(r => r.inUse && hidden.has(r.key))) hiddenAndInUse++
  }
  expect(hiddenAndInUse).toBeGreaterThan(20)
})

test('every committed hidden accounts file reads as the accounts it was written for, and every text the cases call unreadable is refused', () => {
  expect(shownCases.files.length).toBeGreaterThan(2)
  for (const f of shownCases.files) expect(parseHidden(f.text)).toEqual(new Set(f.hidden))
  expect(shownCases.unreadable.length).toBeGreaterThan(5)
  for (const text of shownCases.unreadable) expect(`${text}: ${typeof parseHidden(text)}`).toBe(`${text}: string`)
})
