import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { card, clockText, effective, fromRateLimits, nameOf, notShown, notShownLine, verdict, triggered } from '../hooks/room.ts'
import type { Account, Offset, Reading } from '../hooks/room.ts'
import type { FableRead } from '../hooks/fable-week.ts'

// The account room's judgments (#659), pure so each is tested on its own. The cases are the ones
// Dan gave in the spec (98% against 95% weekly, 99% against 98% 5 hour) and the settled wording
// from the design rounds (docs/mods-design.md "Account room (#659)").

const MIN = 60_000
const HOUR = 60 * MIN
const DAY = 24 * HOUR
// Sunday 2026-10-04 12:00 UTC; with the offset below that is 8:00 AM in New York (EDT, UTC-4).
const NOW = Date.UTC(2026, 9, 4, 12, 0)
const ET = -240

const reading = (five: number | undefined, week: number | undefined, at = NOW - 2 * HOUR, fiveReset = NOW + 3 * HOUR, weekReset = NOW + 4 * DAY): Reading => ({
  takenAt: at,
  ...(five === undefined ? {} : { five: { used: five, resetsAt: fiveReset } }),
  ...(week === undefined ? {} : { week: { used: week, resetsAt: weekReset } }),
})
const account = (id: string, nickname: string | null, r?: Reading): Account => ({ id, email: `${id}@example.com`, org: 'Acme', nickname, ...(r ? { reading: r } : {}) })

test('rate limit windows become a reading, the reset as milliseconds, other windows ignored', () => {
  const r = fromRateLimits(
    [
      { kind: 'five_hour', percentUsed: 12.5, resetsAt: '2026-10-04T18:40:00Z' },
      { kind: 'seven_day', percentUsed: 30, resetsAt: '2026-10-08T13:00:00Z' },
      { kind: 'spend_limit', percentUsed: 5 },
    ],
    NOW,
  )
  expect(r).toEqual({ takenAt: NOW, five: { used: 12.5, resetsAt: Date.UTC(2026, 9, 4, 18, 40) }, week: { used: 30, resetsAt: Date.UTC(2026, 9, 8, 13, 0) } })
  // No subscription windows at all is no reading, never a reading of zero (L90).
  expect(fromRateLimits([], NOW)).toBeUndefined()
  // A reset that does not parse is kept as unknown, not as now.
  expect(fromRateLimits([{ kind: 'five_hour', percentUsed: 40, resetsAt: 'soon' }], NOW)).toEqual({ takenAt: NOW, five: { used: 40, resetsAt: null } })
})

test("a session's own limits name no Fable week, so a window is never read as one by a name that only looks like it", () => {
  expect(fromRateLimits([{ kind: 'fable', percentUsed: 20 }, { kind: 'seven_day_fable', percentUsed: 20 }, { kind: 'weekly_scoped', percentUsed: 20 }], NOW)).toBeUndefined()
})

test('every limit of a kind the card does not place is kept, with its share and reset, beside the reading (#4404)', () => {
  const windows = [
    { kind: 'five_hour', percentUsed: 12.5, resetsAt: '2026-10-04T18:40:00Z' },
    { kind: 'seven_day', percentUsed: 30, resetsAt: '2026-10-08T13:00:00Z' },
    { kind: 'seven_day_example', percentUsed: 41.6, resetsAt: '2026-10-08T13:00:00Z' },
    { kind: 'spend_limit', percentUsed: 5 },
  ]
  expect(notShown(windows)).toEqual([
    { kind: 'seven_day_example', used: 41.6, resetsAt: Date.UTC(2026, 9, 8, 13, 0), resetGiven: true },
    { kind: 'spend_limit', used: 5, resetsAt: null, resetGiven: false },
  ])
  // A reset given that does not parse is told apart from no reset given at all.
  expect(notShown([{ kind: 'spend_limit', percentUsed: 5, resetsAt: 'soon' }])).toEqual([{ kind: 'spend_limit', used: 5, resetsAt: null, resetGiven: true }])
  // What the card places reads exactly as before.
  expect(fromRateLimits(windows, NOW)).toEqual({ takenAt: NOW, five: { used: 12.5, resetsAt: Date.UTC(2026, 9, 4, 18, 40) }, week: { used: 30, resetsAt: Date.UTC(2026, 9, 8, 13, 0) } })
})

test('a limit whose kind is not a string or whose share is not a finite number is skipped, as the card skips it', () => {
  const bad = [
    { kind: 7, percentUsed: 10 },
    { kind: null, percentUsed: 10 },
    { kind: 'seven_day_example', percentUsed: NaN },
    { kind: 'seven_day_example', percentUsed: Infinity },
    { kind: 'seven_day_example', percentUsed: '10' },
    { kind: 'five_hour', percentUsed: NaN },
  ] as never[]
  expect(notShown(bad)).toEqual([])
  expect(fromRateLimits(bad, NOW)).toBeUndefined()
})

test('a limit the card does not place is said as its kind as given, its whole percent used and its reset in local time', () => {
  expect(notShownLine({ kind: 'seven_day_example', used: 41.6, resetsAt: Date.UTC(2026, 9, 8, 13, 0), resetGiven: true }, NOW, ET)).toBe(
    'Account room: Claude Code handed this session a limit it does not show yet: seven_day_example, 42% used, resets Thu 9 AM.',
  )
  expect(notShownLine({ kind: 'spend_limit', used: 5, resetsAt: null, resetGiven: false }, NOW, ET)).toBe(
    'Account room: Claude Code handed this session a limit it does not show yet: spend_limit, 5% used, with no reset time given.',
  )
  expect(notShownLine({ kind: 'spend_limit', used: 5, resetsAt: null, resetGiven: true }, NOW, ET)).toBe(
    'Account room: Claude Code handed this session a limit it does not show yet: spend_limit, 5% used, with a reset time that could not be read.',
  )
  // A time zone that could not be read says UTC rather than passing for local.
  expect(notShownLine({ kind: 'spend_limit', used: 5, resetsAt: Date.UTC(2026, 9, 4, 18, 40), resetGiven: true }, NOW, null)).toBe(
    'Account room: Claude Code handed this session a limit it does not show yet: spend_limit, 5% used, resets 6:40 PM UTC.',
  )
})

test('a saved reading whose reset has passed counts as 0% for that limit', () => {
  expect(effective({ used: 99, resetsAt: NOW - 1 }, NOW)).toBe(0)
  expect(effective({ used: 99, resetsAt: NOW + 1 }, NOW)).toBe(99)
  expect(effective({ used: 99, resetsAt: null }, NOW)).toBe(99)
  expect(effective(undefined, NOW)).toBeUndefined()
})

test('the 5 hour limit raises the card at 95% and the weekly one at 90%, and neither below', () => {
  expect(triggered(reading(95, 10), NOW)).toEqual(['five'])
  expect(triggered(reading(94.9, 10), NOW)).toEqual([])
  expect(triggered(reading(10, 90), NOW)).toEqual(['week'])
  expect(triggered(reading(10, 89.9), NOW)).toEqual([])
  expect(triggered(reading(96, 91), NOW)).toEqual(['five', 'week'])
  expect(triggered(undefined, NOW)).toEqual([])
})

const withFable = (used: number, r: Reading = reading(10, 10)): Reading => ({ ...r, fable: { used, resetsAt: NOW + 4 * DAY } })

test('the Fable week raises the card at 90% used and not below, and one whose reset has passed does not (#4404)', () => {
  expect(triggered(withFable(89.9), NOW)).toEqual([])
  expect(triggered(withFable(90), NOW)).toEqual(['fable'])
  expect(triggered({ ...reading(10, 10), fable: { used: 99, resetsAt: NOW - 1 } }, NOW)).toEqual([])
  const v = verdict(account('here', 'This', withFable(92)), [account('work', 'Work', withFable(20))], NOW)
  expect(v.kind === 'room' && v.best.id).toBe('work')
})

test('an account whose Fable week was never read is not offered for a Fable week running out, and the card says it may have room (#4404)', () => {
  const here = account('here', 'This', withFable(92))
  const lines = (others: Account[]) => text(card({ verdict: verdict(here, others, NOW), phase: { kind: 'idle' }, now: NOW, offset: ET, unavailable: [], fable: { kind: 'read' } }).lines as Line[])
  const [lead, info] = lines([account('work', 'Work', reading(20, 30))])
  expect(lead).toBe('This account is low. No other account has more room  [ Dismiss ]')
  expect(info).toContain('Work has no Fable week reading yet and may have room')
  const drawn = card({ verdict: verdict(here, [account('work', 'Work', reading(20, 30))], NOW), phase: { kind: 'idle' }, now: NOW, offset: ET, unavailable: [], fable: { kind: 'read' } })
  expect(drawn.lines[1]?.[0]).toMatchObject({ wrap: true })
  expect(lines([account('work', 'Work', withFable(95, reading(20, 30)))])[1]).not.toContain('may have room')
  expect(lines([account('work', 'Work', reading(100, 30))])[1]).not.toContain('may have room')
})

const fableRow = (fable: FableRead, limit?: { used: number; resetsAt: number | null; takenAt?: number }, week = 95) => {
  const here = account('here', 'This', { ...reading(10, week, NOW - MIN), ...(limit ? { fable: limit } : {}) })
  const c = card({ verdict: verdict(here, [account('work', 'Work', reading(12, 30))], NOW), phase: { kind: 'idle' }, now: NOW, offset: ET, unavailable: [], fable })
  const line = (c.lines as Line[])[2] as { text?: string; color?: string }[]
  return { said: text([line])[0], color: line[0]?.color }
}

test("the card has a row for this account's own Fable week, worded as its figures line is, amber from 85% (#4404)", () => {
  const at = (used: number) => fableRow({ kind: 'read' }, { used, resetsAt: NOW + DAY, takenAt: NOW - 10 * MIN })
  expect(at(27)).toEqual({ said: 'This account: 27% of Fable week used · as of 7:50 AM', color: undefined })
  expect(at(84.4).color).toBeUndefined()
  expect(at(84.6)).toEqual({ said: 'This account: 85% of Fable week used · as of 7:50 AM', color: 'warning' })
  expect(at(85)).toEqual({ said: 'This account: 85% of Fable week used · as of 7:50 AM', color: 'warning' })
})

test('while the week is at 100% the Fable row shows 100% with it, whatever its own figure says (#4063)', () => {
  expect(fableRow({ kind: 'read' }, { used: 20, resetsAt: NOW + DAY, takenAt: NOW - 10 * MIN }, 100)).toEqual({ said: 'This account: 100% of Fable week used · as of 7:59 AM', color: 'warning' })
  const reset = { used: 20, resetsAt: NOW - HOUR, takenAt: NOW - 2 * HOUR }
  expect(fableRow({ kind: 'read' }, reset, 100)).toEqual({ said: 'This account: 100% of Fable week used · as of 7:59 AM', color: 'warning' })
  expect(fableRow({ kind: 'never' }, undefined, 100).said).toBe("This account's Fable week has not been read yet")
})

test('a Fable week being read for the first time, one that could not be read and one never read are three different rows, none with a percent (#4404)', () => {
  expect(fableRow({ kind: 'reading', since: NOW - 12_400 }).said).toBe("This account's Fable week is being read for the first time… 12s")
  expect(fableRow({ kind: 'failed', at: NOW - 5 * MIN, why: 'Claude Code did not answer within 3 minutes' }).said).toBe("This account's Fable week could not be read at 7:55 AM: Claude Code did not answer within 3 minutes · tried again from 8:25 AM")
  expect(fableRow({ kind: 'never' }).said).toBe("This account's Fable week has not been read yet")
})

test('a Fable week whose last read cannot be read back says so and why, beside a figure or without one (#4404)', () => {
  const lost: FableRead = { kind: 'unreadable', why: 'EACCES: permission denied' }
  expect(fableRow(lost).said).toBe("This account's Fable week is not known: what the last read found could not be read back (EACCES: permission denied)")
  expect(fableRow(lost, { used: 40, resetsAt: NOW + DAY, takenAt: NOW - 10 * MIN }).said).toBe('This account: 40% of Fable week used · as of 7:50 AM · what the last read found could not be read back (EACCES: permission denied)')
})

test('an old figure says when it was read in place of standing as the figure now, with what stopped a newer one (#4404)', () => {
  const old = { used: 40, resetsAt: NOW + DAY, takenAt: NOW - 3 * HOUR }
  expect(fableRow({ kind: 'read' }, old).said).toBe("This account's Fable week was last read at 5 AM, 40% used then")
  expect(fableRow({ kind: 'read' }, { ...old, takenAt: NOW - 3 * DAY }).said).toBe("This account's Fable week was last read at Thu 8 AM, 40% used then")
  expect(fableRow({ kind: 'reading', since: NOW - 3000 }, old).said).toBe("This account's Fable week was last read at 5 AM, 40% used then · being read again… 3s")
  expect(fableRow({ kind: 'failed', at: NOW - MIN, why: 'no report' }, old).said).toBe("This account's Fable week was last read at 5 AM, 40% used then · could not be read at 7:59 AM: no report · tried again from 8:29 AM")
  expect(fableRow({ kind: 'failed', at: NOW - MIN, why: 'no report' }, { ...old, takenAt: NOW - 31 * MIN }).said).toBe('This account: 40% of Fable week used · as of 7:29 AM · could not be read at 7:59 AM: no report · tried again from 8:29 AM')
  expect(fableRow({ kind: 'read' }, { ...old, used: 88 }).color).toBe('warning')
})

test('a figure from before the Fable week reset is never shown as an empty week (#4404)', () => {
  expect(fableRow({ kind: 'read' }, { used: 95, resetsAt: NOW - HOUR, takenAt: NOW - 2 * HOUR })).toEqual({ said: "This account's Fable week reset at 7 AM and has not been read since", color: undefined })
})

test('below the trigger there is no card, so an amber Fable week alone draws none (#4404)', () => {
  expect(card({ verdict: verdict(account('here', 'This', withFable(86)), [], NOW), phase: { kind: 'idle' }, now: NOW, offset: ET, unavailable: [], fable: { kind: 'read' } }).lines).toEqual([])
})

test('98% weekly here: an account at 95% weekly has more room and qualifies (no fixed cutoff)', () => {
  const here = account('here', 'This', reading(10, 98))
  const v = verdict(here, [account('work', 'Work', reading(50, 95))], NOW)
  expect(v.kind).toBe('room')
  expect(v.kind === 'room' && v.best.id).toBe('work')
})

test('99% 5 hour here: an account at 98% 5 hour qualifies; one at 99% does not', () => {
  const here = account('here', 'This', reading(99, 10))
  expect(verdict(here, [account('work', 'Work', reading(98, 50))], NOW).kind).toBe('room')
  expect(verdict(here, [account('work', 'Work', reading(99, 50))], NOW).kind).toBe('no-room')
})

test('room on the triggering limit is not enough when the other limit is at 100%', () => {
  const here = account('here', 'This', reading(10, 95))
  expect(verdict(here, [account('work', 'Work', reading(100, 20))], NOW).kind).toBe('no-room')
  // At 100% but past its reset it is 0%, so it qualifies again.
  expect(verdict(here, [account('work', 'Work', reading(100, 20, NOW - 6 * HOUR, NOW - HOUR))], NOW).kind).toBe('room')
})

test('a reading past its weekly reset counts as full room and qualifies', () => {
  const here = account('here', 'This', reading(10, 95))
  const v = verdict(here, [account('work', 'Work', reading(10, 99, NOW - 8 * DAY, NOW - 7 * DAY, NOW - DAY))], NOW)
  expect(v.kind === 'room' && v.best.id).toBe('work')
})

test('an account not read for more than 8 days is never offered, whatever its figures say, and is named with when it was last read (R19)', () => {
  const here = account('here', 'This', reading(10, 95))
  // Read 9 days ago, both resets long past: by its figures alone it is empty.
  const work = account('work', 'Work', reading(10, 99, NOW - 9 * DAY, NOW - 8 * DAY, NOW - 2 * DAY))
  const v = verdict(here, [work], NOW)
  expect(v.kind).toBe('no-room')
  expect(v.kind === 'no-room' && v.stale).toEqual([{ account: work, since: NOW - 9 * DAY }])
  // One window read since keeps it in the running, as the board reads an account by its newest window.
  const fresh = account('work', 'Work', { ...reading(10, 99, NOW - 9 * DAY, NOW - 8 * DAY, NOW - 2 * DAY), five: { used: 10, resetsAt: NOW + HOUR, takenAt: NOW - HOUR } })
  expect(verdict(here, [fresh], NOW).kind).toBe('room')
})

test('an account with a limit that shows as 100% is not offered, on the limit that raised the card or any other, the Fable week included (R16)', () => {
  const here = account('here', 'This', reading(10, 95))
  // 99.6 shows as 100% everywhere, so the board ranks the account at a limit.
  expect(verdict(here, [account('work', 'Work', reading(99.6, 20))], NOW).kind).toBe('no-room')
  expect(verdict(here, [account('work', 'Work', reading(99.4, 20))], NOW).kind).toBe('room')
  const fullFable: Reading = { ...reading(10, 20), fable: { used: 100, resetsAt: NOW + 4 * DAY } }
  expect(verdict(here, [account('work', 'Work', fullFable)], NOW).kind).toBe('no-room')
  const someFable: Reading = { ...reading(10, 20), fable: { used: 60, resetsAt: NOW + 4 * DAY } }
  expect(verdict(here, [account('work', 'Work', someFable)], NOW).kind).toBe('room')
})

test('among those that qualify, the most weekly room wins', () => {
  const here = account('here', 'This', reading(96, 50))
  const v = verdict(here, [account('a', 'A', reading(10, 60)), account('b', 'B', reading(80, 20)), account('c', 'C', reading(5, 40))], NOW)
  expect(v.kind === 'room' && v.best.id).toBe('b')
})

test('below the trigger there is no card at all', () => {
  expect(verdict(account('here', 'This', reading(50, 50)), [account('work', 'Work', reading(1, 1))], NOW).kind).toBe('none')
})

test('no account qualifies: the soonest reset across every account, this one included, and the unread ones by name', () => {
  const here = account('here', 'This', reading(64, 91, NOW - 2 * HOUR, NOW + 3 * HOUR, NOW + 2 * DAY))
  const v = verdict(here, [account('work', 'Work', reading(20, 95, NOW - HOUR, NOW + 5 * HOUR, NOW + 4 * DAY)), account('side', 'Side')], NOW)
  expect(v.kind).toBe('no-room')
  if (v.kind !== 'no-room') return
  expect(v.soonest).toEqual({ account: here, limit: 'five', at: NOW + 3 * HOUR })
  expect(v.unread.map(a => a.id)).toEqual(['side'])
  expect(v.stale).toEqual([])
})

test("the soonest reset can be a Fable week's", () => {
  const here = account('here', 'This', reading(64, 91, NOW - HOUR, NOW + 3 * HOUR, NOW + 2 * DAY))
  const work = account('work', 'Work', { ...reading(20, 95, NOW - HOUR, NOW + 5 * HOUR, NOW + 4 * DAY), fable: { used: 100, resetsAt: NOW + HOUR } })
  const v = verdict(here, [work], NOW)
  expect(v.kind === 'no-room' && v.soonest).toEqual({ account: work, limit: 'fable', at: NOW + HOUR })
})

test('an account is named by its nickname, else its email and org', () => {
  expect(nameOf(account('work', 'Work'))).toBe('Work')
  expect(nameOf(account('work', null))).toBe('work@example.com (Acme)')
})

test('reset times read in the Mac own time zone: today as a time, later as weekday and time', () => {
  // 18:40 UTC is 2:40 PM in New York.
  expect(clockText(Date.UTC(2026, 9, 4, 18, 40), NOW, ET)).toBe('2:40 PM')
  // Thursday 13:00 UTC is 9 AM in New York: minutes left out on the hour.
  expect(clockText(Date.UTC(2026, 9, 8, 13, 0), NOW, ET)).toBe('Thu 9 AM')
  // The day is the local one: 03:30 UTC on Monday is still Sunday evening in New York, and
  // 04:30 UTC is just past local midnight.
  expect(clockText(Date.UTC(2026, 9, 5, 3, 30), NOW, ET)).toBe('11:30 PM')
  expect(clockText(Date.UTC(2026, 9, 5, 4, 30), NOW, ET)).toBe('Mon 12:30 AM')
})

test('each time reads in the offset in force at that instant, so a reset after a clock change is not an hour off', () => {
  // New York leaves daylight time on 1 November: a reset after it is UTC-5, today is UTC-4.
  const offsetAt = (ms: number) => (ms >= Date.UTC(2026, 10, 1, 6, 0) ? -300 : -240)
  expect(clockText(Date.UTC(2026, 10, 2, 14, 0), NOW, offsetAt)).toBe('Mon 9 AM')
  expect(clockText(Date.UTC(2026, 9, 4, 18, 40), NOW, offsetAt)).toBe('2:40 PM')
})

test('a time zone that could not be read shows the time in UTC and says so, never as if local', () => {
  expect(clockText(Date.UTC(2026, 9, 4, 18, 40), NOW, null)).toBe('6:40 PM UTC')
  expect(clockText(Date.UTC(2026, 9, 8, 13, 0), NOW, null)).toBe('Thu 1 PM UTC')
})

test('a time six days back or more carries its date, and its year when that differs, so a weekday never names the wrong week (R1)', () => {
  // Monday 13:00 UTC, 5 days 23 hours before now: the weekday still names one day only.
  expect(clockText(NOW - 6 * DAY + HOUR, NOW, ET)).toBe('Mon 9 AM')
  // Six days back is last Monday, which a reader on a Sunday could take for tomorrow's.
  expect(clockText(NOW - 6 * DAY, NOW, ET)).toBe('Sep 28, 8 AM')
  expect(clockText(NOW - 9 * DAY - 51 * MIN, NOW, ET)).toBe('Sep 25, 7:09 AM')
  expect(clockText(Date.UTC(2025, 11, 31, 19, 9), NOW, ET)).toBe('Dec 31 2025, 3:09 PM')
  expect(clockText(NOW - 9 * DAY, NOW, null)).toBe('Sep 25, 12 PM UTC')
  // A reset is ahead, and the furthest one is a week off: it keeps its weekday.
  expect(clockText(NOW + 7 * DAY - MIN, NOW, ET)).toBe('Sun 7:59 AM')
})

type Line = ({ text?: string; color?: string; button?: string; label?: string } | { divider: true })[] | { divider: true }
const text = (lines: Line[]) => lines.map(l => (Array.isArray(l) ? l.map(p => ('text' in p ? p.text : 'label' in p ? `[ ${p.label} ]` : '')).join('') : '---'))

// Frame f1 of the settled design (docs/design/3979-account-room-card-used.html): Side, its figures
// read at 3:09 PM, on a card drawn at 5:00 PM New York time.
const EVENING = Date.UTC(2026, 9, 4, 21, 0)
const READ = Date.UTC(2026, 9, 4, 19, 9)
const sideAt = (takenAt: number, more: Partial<Reading> = {}): Account =>
  account('side', 'Side', { takenAt, five: { used: 12, resetsAt: EVENING + 3 * HOUR }, week: { used: 35, resetsAt: EVENING + 4 * DAY }, ...more })
const drawn = (best: Account, now = EVENING, offset: Offset = ET) => {
  const here = account('here', 'This', { takenAt: now - MIN, five: { used: 10, resetsAt: now + HOUR }, week: { used: 95, resetsAt: now + DAY } })
  return card({ verdict: verdict(here, [best], now), phase: { kind: 'idle' }, now, offset, unavailable: [] })
}
const figuresOf = (best: Account, now = EVENING, offset: Offset = ET) => text(drawn(best, now, offset).lines as Line[])[1]

test('the card naming the best account: amber lead with Switch and Dismiss, then each limit as percent used, the Fable week named, no reset times, and the clock time the figures were read (Requirement 2.1)', () => {
  const c = drawn(sideAt(READ, { fable: { used: 20, resetsAt: EVENING + 5 * DAY } }))
  expect(c.frame).toEqual({ kind: 'box' })
  expect(text(c.lines as Line[])).toEqual(['This account is low. Side has room  [ Switch ] [ Dismiss ]', '12% of 5 hour used · 35% of week used · 20% of Fable week used · as of 3:09 PM'])
  const lead = (c.lines[0] as { text?: string; color?: string }[])[0]
  expect(lead).toMatchObject({ color: 'warning' })
})

test('a reading with no Fable figure draws no Fable part on the card', () => {
  expect(figuresOf(sideAt(READ))).toBe('12% of 5 hour used · 35% of week used · as of 3:09 PM')
  expect(figuresOf(account('side', 'Side', { takenAt: READ, week: { used: 35, resetsAt: null } }))).toBe('35% of week used · as of 3:09 PM')
})

test('the card always gives the clock time its figures were read: a minute ago, over 90 minutes ago, on an earlier day and over a week back (R1)', () => {
  expect(figuresOf(sideAt(EVENING - MIN))).toBe('12% of 5 hour used · 35% of week used · as of 4:59 PM')
  // 111 minutes old.
  expect(figuresOf(sideAt(READ))).toBe('12% of 5 hour used · 35% of week used · as of 3:09 PM')
  expect(figuresOf(sideAt(READ - DAY))).toBe('12% of 5 hour used · 35% of week used · as of Sat 3:09 PM')
  expect(figuresOf(sideAt(READ - 7 * DAY))).toBe('12% of 5 hour used · 35% of week used · as of Sep 27, 3:09 PM')
  // A time zone that could not be read is said, never passed off as local.
  expect(figuresOf(sideAt(READ), EVENING, null)).toBe('12% of 5 hour used · 35% of week used · as of 7:09 PM UTC')
})

test("the card's time is its oldest figure's, so one window read since never makes the others look fresh (R1)", () => {
  const laterWeek = sideAt(READ, { week: { used: 35, resetsAt: EVENING + 4 * DAY, takenAt: EVENING - MIN } })
  expect(figuresOf(laterWeek)).toBe('12% of 5 hour used · 35% of week used · as of 3:09 PM')
  const earlierFive = sideAt(EVENING - MIN, { five: { used: 12, resetsAt: EVENING + 3 * HOUR, takenAt: READ } })
  expect(figuresOf(earlierFive)).toBe('12% of 5 hour used · 35% of week used · as of 3:09 PM')
})

test('on the card a limit whose reset has passed reads 0% used, and a figure is rounded as every other surface rounds it (R3, R14)', () => {
  expect(figuresOf(sideAt(READ, { five: { used: 88, resetsAt: EVENING - 1 } }))).toBe('0% of 5 hour used · 35% of week used · as of 3:09 PM')
  // Halves go to the even percent, as the status line's printf does.
  const halves = sideAt(READ, { five: { used: 12.5, resetsAt: null }, week: { used: 35.5, resetsAt: null }, fable: { used: 20.4, resetsAt: null } })
  expect(figuresOf(halves)).toBe('12% of 5 hour used · 36% of week used · 20% of Fable week used · as of 3:09 PM')
})

test('the card figures line shows what the board shows, even for an account whose week is full, which no verdict offers today (R14, R38)', () => {
  // The card must not be able to disagree with the board if a later change lets such an account reach it.
  const best = sideAt(READ, {
    five: { used: 12, resetsAt: EVENING + 3 * HOUR, takenAt: READ - 2 * HOUR },
    week: { used: 100, resetsAt: EVENING + HOUR },
    fable: { used: 20, resetsAt: EVENING + 5 * DAY },
  })
  const here = account('here', 'This', { takenAt: EVENING - MIN, five: { used: 10, resetsAt: EVENING + HOUR }, week: { used: 95, resetsAt: EVENING + DAY } })
  const c = card({ verdict: { kind: 'room', here, best }, phase: { kind: 'idle' }, now: EVENING, offset: ET, unavailable: [] })
  expect(text(c.lines as Line[])[1]).toBe('100% of 5 hour used · 100% of week used · 100% of Fable week used · as of 3:09 PM')
})

test('while Switch works the lead is the progress with elapsed seconds, and the buttons go', () => {
  const v = verdict(account('here', 'This', reading(10, 95)), [account('work', 'Work', reading(12, 30))], NOW)
  const c = card({ verdict: v, phase: { kind: 'working', step: 'logout', since: NOW - 25_000 }, now: NOW, offset: ET, unavailable: [] })
  expect(text(c.lines as Line[])[0]).toBe('Switching to Work: signing claude.ai out in the browser… 25s')
  expect(JSON.stringify(c.lines)).not.toContain('"button"')
  const login = card({ verdict: v, phase: { kind: 'working', step: 'login', since: NOW - 3_000 }, now: NOW, offset: ET, unavailable: [] })
  expect(text(login.lines as Line[])[0]).toBe('Switching to Work: opening the sign in page… 3s')
})

test('a sign out that is not confirmed turns the lead red, claiming only that, with Try again and Dismiss', () => {
  const v = verdict(account('here', 'This', reading(10, 95)), [account('work', 'Work', reading(12, 30))], NOW)
  const c = card({ verdict: v, phase: { kind: 'failed', cause: 'not-confirmed' }, now: NOW, offset: ET, unavailable: [] })
  expect(text(c.lines as Line[])[0]).toBe("claude.ai didn't confirm the sign out. Nothing else was changed.  [ Try again ] [ Dismiss ]")
  expect((c.lines[0] as { color?: string }[])[0]).toMatchObject({ color: 'error' })
  // A failure stored by a build before #736 carried no cause, and that build only ever said this.
  expect(text(card({ verdict: v, phase: { kind: 'failed' }, now: NOW, offset: ET, unavailable: [] }).lines as Line[])[0]).toBe(text(c.lines as Line[])[0])
})

test('a Switch stopped for another reason says what was measured, never that claude.ai was asked (#736, L11, L440)', () => {
  const v = verdict(account('here', 'This', reading(10, 95)), [account('work', 'Work', reading(12, 30))], NOW)
  const lead = (cause: 'no-route' | 'logout-failed' | 'check-not-run' | 'check-unanswered' | 'interrupted') => {
    const c = card({ verdict: v, phase: { kind: 'failed', cause }, now: NOW, offset: ET, unavailable: [] })
    expect((c.lines[0] as { color?: string }[])[0]).toMatchObject({ color: 'error' })
    return text(c.lines as Line[])[0]
  }
  expect(lead('no-route')).toBe('No sign out was attempted: no browser logout route is set up. Nothing was changed.  [ Try again ] [ Dismiss ]')
  expect(lead('logout-failed')).toBe('The browser logout command failed. Nothing else was changed.  [ Try again ] [ Dismiss ]')
  expect(lead('check-not-run')).toBe('The signed out check could not be run. Nothing else was changed.  [ Try again ] [ Dismiss ]')
  // The check ran and could not read the browser (exit 2), so no answer was read at all (#773).
  expect(lead('check-unanswered')).toBe('The signed out check could not read the browser, so whether it signed out is unknown. Nothing else was changed.  [ Try again ] [ Dismiss ]')
  expect(lead('interrupted')).toBe('A reload cut Switch off before the sign out was confirmed. Nothing else was changed.  [ Try again ] [ Dismiss ]')
})

test('the no room card: amber lead with Dismiss, then the soonest reset and the unread account', () => {
  const here = account('here', 'This', reading(64, 91, NOW - HOUR, Date.UTC(2026, 9, 4, 22, 40), NOW + 2 * DAY))
  const v = verdict(here, [account('work', 'Work', reading(20, 95, NOW - HOUR, NOW + 20 * HOUR, NOW + 4 * DAY)), account('side', 'Side')], NOW)
  const c = card({ verdict: v, phase: { kind: 'idle' }, now: NOW, offset: ET, unavailable: [] })
  // Work shows 20% and 95% used: it has room, and no more of it than this account on the week.
  expect(text(c.lines as Line[])).toEqual(['This account is low. No other account has more room  [ Dismiss ]', "This account's 5 hour resets first, at 6:40 PM · Side has no reading yet and may have room"])
})

test('the no room lead says no other account has room only when none has it by the judgment the board ranks with, and that none has more room when one has (R16)', () => {
  const here = account('here', 'This', reading(64, 91))
  const lead = (others: Account[]) => text(card({ verdict: verdict(here, others, NOW), phase: { kind: 'idle' }, now: NOW, offset: ET, unavailable: [] }).lines as Line[])[0]
  const roomy = account('work', 'Work', reading(20, 95))
  const full = account('full', 'Full', reading(100, 20))
  const old = account('old', 'Old', reading(10, 20, NOW - 9 * DAY, NOW - 8 * DAY, NOW - 2 * DAY))
  expect(lead([roomy])).toBe('This account is low. No other account has more room  [ Dismiss ]')
  expect(lead([full, roomy, old])).toBe('This account is low. No other account has more room  [ Dismiss ]')
  // At a limit, never read, and not read for 8 days: none of them has room the board would rank.
  expect(lead([full, account('side', 'Side'), old])).toBe('This account is low. No other account has room  [ Dismiss ]')
  expect(lead([])).toBe('This account is low. No other account has room  [ Dismiss ]')
  // An account with room and no figure for the limit that raised the card cannot be shown to have more.
  expect(lead([account('work', 'Work', reading(20, undefined))])).toBe('This account is low. No other account has more room  [ Dismiss ]')
  const v = verdict(here, [full, roomy, old], NOW)
  expect(v.kind === 'no-room' && v.withRoom.map(a => a.id)).toEqual(['work'])
})

test('the no room card names an account not read for more than 8 days as last seen then, in the widget row\'s own words, never as one with no room (R19)', () => {
  const here = account('here', 'This', reading(64, 91, NOW - HOUR, Date.UTC(2026, 9, 4, 22, 40), NOW + 2 * DAY))
  const old = account('old', 'Old', reading(10, 20, NOW - 9 * DAY - 51 * MIN, NOW - 8 * DAY, NOW - 2 * DAY))
  const c = card({ verdict: verdict(here, [old, account('side', 'Side')], NOW), phase: { kind: 'idle' }, now: NOW, offset: ET, unavailable: [] })
  expect(text(c.lines as Line[])).toEqual([
    'This account is low. No other account has room  [ Dismiss ]',
    "This account's 5 hour resets first, at 6:40 PM · Side has no reading yet and may have room · Old was last seen Sep 25, 7:09 AM and may have room",
  ])
})

test("another account's reset coming first is named by that account", () => {
  const here = account('here', 'This', reading(10, 95, NOW - HOUR, NOW + 4 * HOUR, NOW + 2 * DAY))
  const v = verdict(here, [account('work', 'Work', reading(100, 20, NOW - HOUR, NOW + HOUR, NOW + 3 * DAY))], NOW)
  const c = card({ verdict: v, phase: { kind: 'idle' }, now: NOW, offset: ET, unavailable: [] })
  expect(text(c.lines as Line[])[1]).toBe("Work's 5 hour resets first, at 9 AM")
})

test("an unreadable other Mac's readings are named as unavailable, never dropped", () => {
  const v = verdict(account('here', 'This', reading(10, 95)), [], NOW)
  const c = card({ verdict: v, phase: { kind: 'idle' }, now: NOW, offset: ET, unavailable: [{ mac: 'Dans-MacBook-Pro', why: 'not readable JSON (Unexpected end)' }] })
  expect(text(c.lines as Line[])).toContain("Dans-MacBook-Pro's readings are unavailable: not readable JSON (Unexpected end)")
})

test("what GitHub could not give is said on the card: every other Mac's readings when the folder could not be listed, and this Mac's own save (#750)", () => {
  const v = verdict(account('here', 'This', reading(10, 95)), [], NOW)
  const c = card({ verdict: v, phase: { kind: 'idle' }, now: NOW, offset: ET, unavailable: [{ mac: null, why: 'gh is not logged in to GitHub (gh auth login)' }], unsaved: { mac: 'Daniels-MacBook-Pro-2', why: 'gh is not logged in to GitHub (gh auth login)' } })
  expect(text(c.lines as Line[]).slice(-2)).toEqual(["The other Macs' readings are unavailable: gh is not logged in to GitHub (gh auth login)", "Daniels-MacBook-Pro-2's readings could not be saved to GitHub: gh is not logged in to GitHub (gh auth login)"])
  // Below the trigger there is no card, so none of it is drawn.
  expect(card({ verdict: verdict(account('here', 'This', reading(10, 10)), [], NOW), phase: { kind: 'idle' }, now: NOW, offset: ET, unavailable: [], unsaved: { mac: 'm', why: 'x' } }).lines).toEqual([])
})
