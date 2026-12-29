import type { AccountRoomLimit, AccountRoomPhase, AccountRoomReading, AccountRoomStop } from '../types/index.d.ts'
import { WINDOWS, effective, hasRoom, judgment, nameOf, showing, shownOf } from './board.ts'
import type { WindowKey } from './board.ts'
import { OLD_MS, READ_EVERY_MS } from './fable-week.ts'
import type { FableRead } from './fable-week.ts'

// The account room's judgments (#659), pure so each is tested on its own. Behaviour is the spec
// agreed with Dan on 2026-10-04 (issue #659); the look and every sentence are the design rounds of
// the same day (docs/mods-design.md "Account room (#659)").

export { effective, nameOf }

const MIN = 60_000
const DAY = 24 * 60 * MIN

/** A limit window, from the one list of them. */
export type Which = WindowKey
/** Each limit as the card names it. */
const LABEL: Record<Which, string> = { five: '5 hour', week: 'week', fable: 'Fable week' }
export const TRIGGER: Readonly<Record<Which, number>> = { five: 95, week: 90, fable: 90 }
const FABLE_AMBER_AT = 85
const KIND: Record<string, Which> = { five_hour: 'five', seven_day: 'week' }

/** One limit as read, and one account's figures at one moment: declared once, in the contract. */
export type Limit = AccountRoomLimit
export type Reading = AccountRoomReading
/** An account the mod knows of, by its key (a hash of the account and org ids, never the ids). */
export type Account = { id: string; email: string; org: string; nickname?: string | null; reading?: Reading }

/** One rate limit window as the engine reports it (SessionRateLimit). */
export type Window = { kind: string; percentUsed: number; resetsAt?: string }

/** A window with a kind and a figure, as both the reading and the not shown limits require. */
const readable = (w: Window): boolean => typeof w.kind === 'string' && typeof w.percentUsed === 'number' && Number.isFinite(w.percentUsed)
const placeOf = (kind: string): Which | undefined => (Object.prototype.hasOwnProperty.call(KIND, kind) ? KIND[kind] : undefined)
const resetOf = (w: Window): number | null => {
  const at = w.resetsAt === undefined ? NaN : Date.parse(w.resetsAt)
  return Number.isFinite(at) ? at : null
}

/** The engine's windows as a reading; undefined when it reported neither subscription limit. */
export const fromRateLimits = (windows: readonly Window[], now: number): Reading | undefined => {
  const r: Reading = { takenAt: now }
  for (const w of windows) {
    const which = readable(w) ? placeOf(w.kind) : undefined
    if (!which) continue
    r[which] = { used: w.percentUsed, resetsAt: resetOf(w) }
  }
  return WINDOWS.some(w => r[w]) ? r : undefined
}

/**
 * A limit the engine handed over whose kind the card has no place for. `resetGiven` tells a reset
 * that was given and did not parse from no reset at all, as `resetsAt` is null for both.
 */
export type NotShown = { kind: string; used: number; resetsAt: number | null; resetGiven: boolean }

/**
 * Every readable window whose kind the reading does not place, in the order given, so none is
 * dropped without a word (#4404).
 */
export const notShown = (windows: readonly Window[]): NotShown[] =>
  windows.filter(w => readable(w) && placeOf(w.kind) === undefined).map(w => ({ kind: w.kind, used: w.percentUsed, resetsAt: resetOf(w), resetGiven: w.resetsAt !== undefined }))

const resetWords = (l: NotShown, now: number, offset: Offset): string => {
  if (l.resetsAt !== null) return `resets ${clockText(l.resetsAt, now, offset)}`
  return l.resetGiven ? 'with a reset time that could not be read' : 'with no reset time given'
}

/** The one line said of a limit not shown: its kind exactly as given, its share used and its reset. */
export const notShownLine = (l: NotShown, now: number, offset: Offset): string =>
  `Account room: Claude Code handed this session a limit it does not show yet: ${l.kind}, ${shownOf(l.used)}% used, ${resetWords(l, now, offset)}.`

export const triggered = (r: Reading | undefined, now: number): Which[] => WINDOWS.filter(w => (effective(r?.[w], now) ?? -1) >= TRIGGER[w])

/**
 * Whether another account is worth switching to: it has room, by the judgment the board ranks it
 * with, and more of it than this account on every limit that triggered the card. An account with no
 * figure for a triggering limit cannot be shown to have more, so it does not qualify.
 */
const qualifies = (other: Account, here: Reading, on: readonly Which[], now: number): boolean => {
  if (!hasRoom(other, now)) return false
  for (const w of on) {
    const theirs = effective(other.reading?.[w], now)
    const mine = effective(here[w], now)
    if (theirs === undefined || mine === undefined || !(theirs < mine)) return false
  }
  return true
}

const room = (a: Account, w: Which, now: number) => {
  const e = effective(a.reading?.[w], now)
  return e === undefined ? -Infinity : 100 - e
}

/** The soonest reset still ahead across every account, this one included. */
export type Soonest = { account: Account; limit: Which; at: number }

/** An account not read for too long to be offered, with when its newest figure was read. */
export type Stale = { account: Account; since: number }

export type Unjudged = { account: Account; limit: Which }

export type Verdict =
  | { kind: 'none' }
  | { kind: 'room'; here: Account; best: Account }
  | { kind: 'no-room'; here: Account; soonest?: Soonest; unread: Account[]; stale: Stale[]; withRoom: Account[]; unjudged: Unjudged[] }

const unjudgedOn = (a: Account, here: Reading, on: readonly Which[], now: number): Unjudged[] => {
  const isUnread = (w: Which) => effective(a.reading?.[w], now) === undefined
  const limit = on.find(isUnread)
  if (limit === undefined || !qualifies(a, here, on.filter(w => !isUnread(w)), now)) return []
  return [{ account: a, limit }]
}

/**
 * What the card says: nothing below the trigger; else the qualifying account with the most weekly
 * room (then the most 5 hour room, then the newest reading); else that none qualifies, with the
 * soonest reset, every account with no reading yet and every account not read for too long to
 * judge, so a missing or an old reading never reads as a full account (L622). `withRoom` holds the
 * accounts that have room by the judgment the board ranks with and did not qualify, so the card
 * never says an account lacks room that the board shows with it.
 */
export const verdict = (here: Account, others: readonly Account[], now: number): Verdict => {
  const on = triggered(here.reading, now)
  if (!on.length || !here.reading) return { kind: 'none' }
  const mine = here.reading
  const rest = others.filter(a => a.id !== here.id)
  const fit = rest.filter(a => qualifies(a, mine, on, now))
  if (fit.length) {
    const best = [...fit].sort(
      (a, b) => room(b, 'week', now) - room(a, 'week', now) || room(b, 'five', now) - room(a, 'five', now) || (b.reading?.takenAt ?? 0) - (a.reading?.takenAt ?? 0),
    )[0] as Account
    return { kind: 'room', here, best }
  }
  let soonest: Soonest | undefined
  for (const a of [here, ...rest]) {
    for (const w of WINDOWS) {
      const at = a.reading?.[w]?.resetsAt
      if (typeof at === 'number' && at > now && (!soonest || at < soonest.at)) soonest = { account: a, limit: w, at }
    }
  }
  const unread = rest.filter(a => !a.reading)
  const stale = rest.flatMap((a): Stale[] => {
    const j = judgment(a, now)
    return j.kind === 'stale' ? [{ account: a, since: j.since }] : []
  })
  return { kind: 'no-room', here, ...(soonest ? { soonest } : {}), unread, stale, withRoom: rest.filter(a => hasRoom(a, now)), unjudged: rest.flatMap(a => unjudgedOn(a, mine, on, now)) }
}

const DAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat']
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec']

/**
 * A time as the card shows it, in the Mac's own time zone (`offset`, minutes east of UTC, as
 * `date +%z` gives it): "6:40 PM" when it falls on today's local date, "Thu 9 AM" otherwise, the
 * minutes left out on the hour, as the design rounds drew them. A time six days back or more reads
 * "Sep 27, 3:09 PM", with its year when that is not this one: a weekday alone would name a day of
 * this week, and an old figure must not read as a recent one. When the time zone could not be
 * read (`offset` null) the time is UTC and says so, rather than passing for local (L11). Given as a
 * function, the offset is the one in force at each instant, so a reset after a clock change reads
 * right.
 */
export type Offset = number | null | ((at: number) => number | null)

export const clockText = (at: number, now: number, offset: Offset): string => {
  const at0 = typeof offset === 'function' ? offset(at) : offset
  const now0 = typeof offset === 'function' ? offset(now) : offset
  if (at0 === null || now0 === null) return `${clockText(at, now, 0)} UTC`
  const local = new Date(at + at0 * MIN)
  const today = new Date(now + now0 * MIN)
  const h24 = local.getUTCHours()
  const m = local.getUTCMinutes()
  const h = h24 % 12 === 0 ? 12 : h24 % 12
  const time = `${h}${m ? `:${String(m).padStart(2, '0')}` : ''} ${h24 < 12 ? 'AM' : 'PM'}`
  const sameDay = local.getUTCFullYear() === today.getUTCFullYear() && local.getUTCMonth() === today.getUTCMonth() && local.getUTCDate() === today.getUTCDate()
  if (sameDay) return time
  if (now - at >= 6 * DAY) {
    const year = local.getUTCFullYear() === today.getUTCFullYear() ? '' : ` ${local.getUTCFullYear()}`
    return `${MONTHS[local.getUTCMonth()]} ${local.getUTCDate()}${year}, ${time}`
  }
  return `${DAYS[local.getUTCDay()]} ${time}`
}

/** What Switch is doing (the contract's AccountRoomPhase). */
export type Phase = AccountRoomPhase

/** The parts of a band line, as mod-kit draws them. */
export type Part = { text: string; color?: string; dim?: boolean; wrap?: true } | { button: string; label: string }
export type Card = { lines: Part[][]; frame: { kind: 'box' } }

export type Unavailable = { mac: string | null; why: string }
/** This Mac's own readings that could not be saved to the repository, with why. */
export type Unsaved = { mac: string; why: string }

const AMBER = 'warning'
const RED = 'error'
const GAP = { text: '  ' }
const SPACE = { text: ' ' }
const SEP = ' · '

/**
 * The figures line: each limit that has a figure as the percent used every surface shows, then the
 * clock time the oldest of them was read, so the line never dates a figure later than it was read.
 */
const figures = (a: Account, now: number, offset: Offset): string => {
  const r = a.reading
  if (!r) return ''
  const parts: string[] = []
  let oldest: number | undefined
  for (const w of WINDOWS) {
    const s = showing(r, w, now)
    if (!s) continue
    parts.push(`${s.used}% of ${LABEL[w]} used`)
    oldest = Math.min(oldest ?? Infinity, s.readAt)
  }
  if (oldest !== undefined) parts.push(`as of ${clockText(oldest, now, offset)}`)
  return parts.join(SEP)
}

const secondsSince = (since: number, now: number): string => `${Math.max(0, Math.floor((now - since) / 1000))}s`

const fableRow = (here: Account, read: FableRead, now: number, offset: Offset): Part[] => {
  const at = (when: number) => clockText(when, now, offset)
  const mine = "This account's Fable week"
  const row = (text: string, isAmber = false): Part[] => [{ text, wrap: true, ...(isAmber ? { color: AMBER } : {}) }]
  const failed = read.kind === 'failed' ? `could not be read at ${at(read.at)}: ${read.why}${SEP}tried again from ${at(read.at + READ_EVERY_MS)}` : ''
  const limit = here.reading?.fable
  const shown = showing(here.reading, 'fable', now)
  if (!limit || !shown) {
    if (read.kind === 'reading') return row(`${mine} is being read for the first time… ${secondsSince(read.since, now)}`)
    return row(failed ? `${mine} ${failed}` : `${mine} has not been read yet`)
  }
  const isAmber = shown.used >= FABLE_AMBER_AT
  const figure = `This account: ${shown.used}% of ${LABEL.fable} used${SEP}as of ${at(shown.readAt)}`
  const isFilledByWeek = shown.used !== shownOf(effective(limit, now) ?? 0)
  if (isFilledByWeek) return row(figure, isAmber)
  const hasReset = limit.resetsAt !== null && limit.resetsAt <= now
  const isOld = hasReset || now - shown.readAt > OLD_MS
  const again = failed || (read.kind === 'reading' && isOld ? `being read again… ${secondsSince(read.since, now)}` : '')
  const tail = again ? `${SEP}${again}` : ''
  if (hasReset) return row(`${mine} reset at ${at(limit.resetsAt as number)} and has not been read since${tail}`)
  if (isOld) return row(`${mine} was last read at ${at(shown.readAt)}, ${shown.used}% used then${tail}`, isAmber)
  return row(`${figure}${tail}`, isAmber)
}

const listed = (names: string[]) => (names.length <= 1 ? names.join('') : `${names.slice(0, -1).join(', ')} and ${names[names.length - 1]}`)

/**
 * The red lead for a Switch that stopped at the sign out, one sentence per measured cause (#736,
 * L11, L440). "claude.ai didn't confirm the sign out" is the design round's sentence and is kept for
 * the one case it describes, a check that ran and did not print "signed out"; the others say what
 * was found instead of claiming a check that never ran. Typed as a complete record, so a new cause
 * cannot fall back on another's sentence (L113).
 */
export const STOPPED: Record<AccountRoomStop, string> = {
  'no-route': 'No sign out was attempted: no browser logout route is set up. Nothing was changed.',
  'logout-failed': 'The browser logout command failed. Nothing else was changed.',
  'check-not-run': 'The signed out check could not be run. Nothing else was changed.',
  'check-unanswered': 'The signed out check could not read the browser, so whether it signed out is unknown. Nothing else was changed.',
  'not-confirmed': "claude.ai didn't confirm the sign out. Nothing else was changed.",
  interrupted: 'A reload cut Switch off before the sign out was confirmed. Nothing else was changed.',
}

/**
 * The boxed card in the band (design rounds 1 to 3 and the wording rounds): an amber lead line with
 * its buttons, then one line of figures or of the soonest reset. While Switch works the lead itself
 * is the progress with elapsed seconds and the buttons go; a Switch stopped at the sign out turns it
 * red, saying why (STOPPED).
 */
export const card = (f: { verdict: Verdict; phase: Phase; now: number; offset: Offset; unavailable: readonly Unavailable[]; unsaved?: Unsaved; fable?: FableRead }): Card => {
  const v = f.verdict
  const lines: Part[][] = []
  if (v.kind === 'room') {
    const name = nameOf(v.best)
    if (f.phase.kind === 'working') {
      const secs = Math.max(0, Math.floor((f.now - f.phase.since) / 1000))
      const doing = f.phase.step === 'logout' ? 'signing claude.ai out in the browser' : 'opening the sign in page'
      lines.push([{ text: `Switching to ${name}: ${doing}… ${secs}s`, color: AMBER }])
    } else if (f.phase.kind === 'failed') {
      lines.push([{ text: STOPPED[f.phase.cause ?? 'not-confirmed'], color: RED }, GAP, { button: 'retry', label: 'Try again' }, SPACE, { button: 'dismiss', label: 'Dismiss' }])
    } else {
      lines.push([{ text: `This account is low. ${name} has room`, color: AMBER }, GAP, { button: 'switch', label: 'Switch' }, SPACE, { button: 'dismiss', label: 'Dismiss' }])
    }
    lines.push([{ text: figures(v.best, f.now, f.offset) }])
  } else if (v.kind === 'no-room') {
    lines.push([{ text: `This account is low. No other account has ${v.withRoom.length ? 'more room' : 'room'}`, color: AMBER }, GAP, { button: 'dismiss', label: 'Dismiss' }])
    const info: string[] = []
    if (v.soonest) {
      const who = v.soonest.account.id === v.here.id ? "This account's" : `${nameOf(v.soonest.account)}'s`
      info.push(`${who} ${LABEL[v.soonest.limit]} resets first, at ${clockText(v.soonest.at, f.now, f.offset)}`)
    }
    if (v.unread.length) info.push(`${listed(v.unread.map(nameOf))} ${v.unread.length === 1 ? 'has' : 'have'} no reading yet and may have room`)
    for (const u of v.unjudged) info.push(`${nameOf(u.account)} has no ${LABEL[u.limit]} reading yet and may have room`)
    for (const s of v.stale) info.push(`${nameOf(s.account)} was last seen ${clockText(s.since, f.now, f.offset)} and may have room`)
    if (info.length) lines.push([{ text: info.join(SEP), ...(v.unjudged.length ? { wrap: true } : {}) }])
  }
  if (v.kind !== 'none' && f.fable) lines.push(fableRow(v.here, f.fable, f.now, f.offset))
  // Readings GitHub could not give, and this Mac's own that could not be saved, are said, never
  // dropped (the spec, L215). Their wording and place were not part of a design round: see
  // docs/mods-design.md.
  if (v.kind !== 'none') {
    for (const u of f.unavailable) lines.push([{ text: u.mac === null ? `The other Macs' readings are unavailable: ${u.why}` : `${u.mac}'s readings are unavailable: ${u.why}` }])
    if (f.unsaved) lines.push([{ text: `${f.unsaved.mac}'s readings could not be saved to GitHub: ${f.unsaved.why}` }])
  }
  return { lines, frame: { kind: 'box' } }
}
