import type { Account, Limit, Offset, Reading } from './room.ts'
import type { Nicknames } from './store.ts'

// The account limits board's rules, pure: the one list of limit windows, the percent a limit shows,
// whether an account has room, the order of the accounts, the one reset time a surface may show,
// which accounts a surface on this Mac shows when some are hidden,
// the board at each instant it changes by time alone, and which notifications to send or withdraw.
// The account room card and the readings store take the list, the percent and the judgment of room
// from here, so this file takes only types from theirs. Everything here is a structured value; no
// sentence a person reads is written here.

const MIN = 60_000
const HOUR = 60 * MIN
const DAY = 24 * HOUR

/** A limit window, as a reading names it. */
export type WindowKey = Exclude<keyof Reading, 'takenAt'>
// A record, so a window added to the reading's type fails to compile until it is placed here.
const PLACE: Record<WindowKey, number> = { five: 0, week: 1, fable: 2 }
/** The one list of windows, in the order a row shows them. */
export const WINDOWS: readonly WindowKey[] = (Object.keys(PLACE) as WindowKey[]).sort((a, b) => PLACE[a] - PLACE[b])

/*
 * How old a healthy figure can be when the board is built, so the age past which a figure shows the
 * time it was read. Each part is a ceiling the code doing that work must hold itself to, by
 * importing it as its own time limit: a figure is read by a lookup at the start of one round, the
 * next round starts an hour later and reads it last, its write is retried as long as allowed, the
 * other Mac reads the readings just after and its run takes as long as allowed. R1 allows no more
 * than 90 minutes in all, which a test holds.
 */
export const LOOKUP_EVERY_MS = HOUR
export const LOOKUP_ROUND_MAX_MS = 20 * MIN
export const WRITE_RETRY_MAX_MS = 5 * MIN
export const OTHER_MAC_READ_EVERY_MS = MIN
export const OTHER_MAC_RUN_MAX_MS = 4 * MIN
export const FRESH_MS = LOOKUP_EVERY_MS + LOOKUP_ROUND_MAX_MS + WRITE_RETRY_MAX_MS + OTHER_MAC_READ_EVERY_MS + OTHER_MAC_RUN_MAX_MS

/** An account whose newest figure is more than this old is ranked last, never as having room. */
export const STALE_MS = 8 * DAY
/** An account is used first when its week resets within this, is under this percent used and no limit is full. */
export const USE_FIRST_WITHIN_MS = DAY
export const USE_FIRST_UNDER = 50
const USE_FIRST_WINDOW: WindowKey = 'week'
/** How long after the board was built its timeline ends, with an entry saying the tile is not updating. */
export const NOT_UPDATING_AFTER_MS = 30 * MIN

/** This Mac's reader failing for longer than this while awake is notified. */
export const READER_FAILED_AFTER_MS = HOUR
/** Two runs of the reader further apart than this had sleep, or no app running, between them. */
export const AWAKE_GAP_MS = 5 * MIN
/** A notified problem clears once this many runs in a row have not found it. */
export const CLEAR_AFTER_RUNS = 3

const own = (o: object, k: string) => Object.prototype.hasOwnProperty.call(o, k)

/** An account by its nickname, else its email and org. */
export const nameOf = (a: Account): string => (a.nickname ? a.nickname : a.org ? `${a.email} (${a.org})` : a.email)

/** A limit's use now: a reading whose reset has passed counts as 0%. */
export const effective = (l: Limit | undefined, now: number): number | undefined => {
  if (!l) return undefined
  if (l.resetsAt !== null && l.resetsAt <= now) return 0
  return l.used
}

/**
 * A use as the whole percent every surface shows it. Rounds as C's printf '%.0f' does, which the
 * status line uses: to nearest, a half to even.
 */
export const shownOf = (x: number): number => {
  const floor = Math.floor(x)
  const frac = x - floor
  const n = frac > 0.5 || (frac === 0.5 && floor % 2 !== 0) ? floor + 1 : floor
  return n === 0 ? 0 : n
}

/**
 * The whole percent of one limit's own figure used now, which judges room. A reset that has passed
 * counts as 0. No figure, or one that is not a number, gives no answer, never 0. What a window shows
 * is `showing`, which can differ from this.
 */
export const usedOf = (l: Limit | undefined, now: number): number | undefined => {
  if (!l || !Number.isFinite(l.used)) return undefined
  const e = effective(l, now)
  return e === undefined ? undefined : shownOf(e)
}

/** The window whose full figure leaves the others no use: a used up week stops the account. */
const FILLS_OTHERS: WindowKey = 'week'

/** What one window shows: the whole percent used, its reset and when its figure was read. */
export type Showing = { used: number; resetsAt: number | null; readAt: number }

/**
 * What one window of a reading shows now: the window's own figure, except that while the week shows 100 or more, a 5 hour or Fable limit with a figure
 * under 100 shows 100 with the week's reset and read time, so a row is back when the week resets,
 * or later only when a limit that itself read full resets later. A window with no figure shows
 * none. The reading is never changed, so room and the order are judged on the figures as read.
 */
export const showing = (r: Reading | undefined, w: WindowKey, now: number): Showing | undefined => {
  const l = r?.[w]
  const used = usedOf(l, now)
  if (!r || !l || used === undefined) return undefined
  const fill = r[FILLS_OTHERS]
  if (w !== FILLS_OTHERS && used < 100 && fill && (usedOf(fill, now) ?? 0) >= 100) {
    return { used: 100, resetsAt: fill.resetsAt, readAt: readTimeOf(r, FILLS_OTHERS) }
  }
  return { used, resetsAt: l.resetsAt, readAt: readTimeOf(r, w) }
}

/** The smallest room left across the windows that have a figure; no answer when none has one. */
export const roomOf = (a: Account, now: number): number | undefined => {
  let least: number | undefined
  for (const w of WINDOWS) {
    const used = usedOf(a.reading?.[w], now)
    if (used !== undefined) least = least === undefined ? 100 - used : Math.min(least, 100 - used)
  }
  return least
}

/** One window of a row: its percent used, the reset still ahead, and the read time once old. */
export type Cell = { window: WindowKey; used: number | null; resetsAt: number | null; readAt: number | null }
/**
 * One account on the board. `readAt` on a cell and `notReadSince` are set only when they are to be
 * shown: a figure older than FRESH_MS, and an account not read for more than STALE_MS.
 */
export type Row = {
  key: string
  name: string
  room: number | null
  inUse: boolean
  useFirst: boolean
  atLimit: boolean
  neverRead: boolean
  stale: boolean
  notReadSince: number | null
  cells: Cell[]
}
export type BoardInput = { accounts: ReadonlyMap<string, Account>; nicknames: Nicknames; inUse: string | null; offset: Offset }
/** When an account at a limit is back: whose row it is on, which limit's bar holds it, and when that resets. */
export type ResetTime = { key: string; window: WindowKey; at: number }
/**
 * The board at one instant. `resetOrder` holds every account at a limit that has a time it is back,
 * the soonest first. A surface shows one reset time, the first, and the order is decided here once,
 * so the list and every tile show the same account, limit and time. The rest are carried for a
 * reader whose board is no longer being rewritten: it passes over the times behind its own clock
 * and shows the first still ahead, which is the first a board built at that moment would carry.
 */
export type Board = { at: number; notUpdating: boolean; rows: Row[]; resetOrder: ResetTime[] }

/** When a window of a reading was read: its own time where it was carried over from another reading. */
export const readTimeOf = (r: Reading, w: WindowKey): number => r[w]?.takenAt ?? r.takenAt

/** When the account's newest window was read: an account is read when any of its limits is. */
const lastReadOf = (a: Account): number | undefined => {
  const r = a.reading
  if (!r) return undefined
  let last: number | undefined
  for (const w of WINDOWS) if (r[w]) last = Math.max(last ?? -Infinity, readTimeOf(r, w))
  return last
}

/**
 * What can be said of an account's room, the one judgment the board's order and the account room
 * card both ask: not read for more than STALE_MS, with when it last was; no figure at all; at a
 * limit, when a window with a figure shows as 100% used; or room. A window with no figure is not
 * judged, so a row says separately that a limit was never read.
 */
export type Judgment = { kind: 'stale'; since: number } | { kind: 'unread' } | { kind: 'at-limit' } | { kind: 'room'; room: number }
export const judgment = (a: Account, now: number): Judgment => {
  const last = lastReadOf(a)
  if (last !== undefined && now - last > STALE_MS) return { kind: 'stale', since: last }
  const room = roomOf(a, now)
  if (room === undefined) return { kind: 'unread' }
  return room > 0 ? { kind: 'room', room } : { kind: 'at-limit' }
}
/** Whether an account has room, by the one judgment. */
export const hasRoom = (a: Account, now: number): boolean => judgment(a, now).kind === 'room'

// A row's group is one thing and its use first flag another, so an account with a limit never read
// can be flagged without leaving its group.
type Group = 'room' | 'never-read' | 'at-limit' | 'stale'
const GROUP: Record<Group, number> = { room: 0, 'never-read': 1, 'at-limit': 2, stale: 3 }

type Held = { window: WindowKey; at: number }
type Ranked = { row: Row; group: Group; useFirst: boolean; useFirstReset: number; held: Held | undefined }

/**
 * The limit holding an account at a limit back, and when it resets: the last to reset of the limits
 * that themselves read full, and the earlier of them in the row when two reset together. A gauge
 * the full week filled resets with the week, so the week is what holds it. None when no limit is
 * full, and none when a full limit's reset is not known, since no time would be true of the account.
 */
const heldBack = (r: Reading | undefined, now: number): Held | undefined => {
  let held: Held | undefined
  for (const w of WINDOWS) {
    const s = showing(r, w, now)
    if (!s || s.used < 100) continue
    const filledByTheWeek = (usedOf(r?.[w], now) ?? 0) < 100
    if (filledByTheWeek) continue
    if (s.resetsAt === null) return undefined
    if (!held || s.resetsAt > held.at) held = { window: w, at: s.resetsAt }
  }
  return held
}

/**
 * The accounts at a limit in the order they can be used again, soonest first, and the higher row
 * first when two are back together. A stale row (not read for more than STALE_MS) is left out: the
 * board keeps its last figures, but a surface draws no bar for it, so the time has nowhere to go.
 */
const resetOrderOf = (ranked: readonly Ranked[]): ResetTime[] => {
  const held: (ResetTime & { place: number })[] = []
  ranked.forEach((x, place) => {
    if (!x.row.stale && x.held) held.push({ key: x.row.key, window: x.held.window, at: x.held.at, place })
  })
  return held.sort((a, b) => a.at - b.at || a.place - b.place).map(({ key, window, at }) => ({ key, window, at }))
}

const rank = (a: Account, input: BoardInput, now: number): Ranked => {
  const r = a.reading
  const cells: Cell[] = WINDOWS.map(w => {
    const s = showing(r, w, now)
    if (!s) return { window: w, used: null, resetsAt: null, readAt: null }
    return { window: w, used: s.used, resetsAt: s.resetsAt !== null && s.resetsAt > now ? s.resetsAt : null, readAt: now - s.readAt > FRESH_MS ? s.readAt : null }
  })
  const judged = judgment(a, now)
  const stale = judged.kind === 'stale'
  const atLimit = cells.some(c => c.used !== null && c.used >= 100)
  const neverRead = cells.some(c => c.used === null)
  const weekReset = r?.[USE_FIRST_WINDOW]?.resetsAt ?? null
  const weekUsed = usedOf(r?.[USE_FIRST_WINDOW], now)
  const soon = weekReset !== null && weekReset > now && weekReset - now <= USE_FIRST_WITHIN_MS && weekUsed !== undefined && weekUsed < USE_FIRST_UNDER
  const inUse = input.inUse !== null && a.id === input.inUse
  const group: Group = judged.kind === 'stale' ? 'stale' : judged.kind === 'at-limit' ? 'at-limit' : neverRead ? 'never-read' : 'room'
  // Judged on the limits that were read, as room is: a limit with no figure does not stop the flag.
  const useFirst = judged.kind === 'room' && soon
  const nickname = own(input.nicknames.names, a.id) ? (input.nicknames.names[a.id]?.name ?? null) : (a.nickname ?? null)
  const room = roomOf(a, now)
  return {
    row: {
      key: a.id,
      name: nameOf({ ...a, nickname }),
      room: room ?? null,
      inUse,
      useFirst: !inUse && useFirst,
      atLimit,
      neverRead,
      stale,
      notReadSince: judged.kind === 'stale' ? judged.since : null,
      cells,
    },
    group,
    useFirst,
    useFirstReset: weekReset ?? Infinity,
    held: heldBack(r, now),
  }
}

const cmp = (a: string, b: string) => (a < b ? -1 : a > b ? 1 : 0)
const byName = (a: Row, b: Row) => cmp(a.name.toLowerCase(), b.name.toLowerCase()) || cmp(a.name, b.name) || cmp(a.key, b.key)

// No read time takes part, so a newer reading of the same figures never moves a row.
const order = (a: Ranked, b: Ranked): number => {
  if (a.row.inUse !== b.row.inUse) return a.row.inUse ? -1 : 1
  if (a.group !== b.group) return GROUP[a.group] - GROUP[b.group]
  if (a.group === 'room' || a.group === 'never-read') {
    if (a.useFirst !== b.useFirst) return a.useFirst ? -1 : 1
    if (a.useFirst && a.useFirstReset !== b.useFirstReset) return a.useFirstReset - b.useFirstReset
    if (!a.useFirst && a.row.room !== b.row.room) return (b.row.room ?? -Infinity) - (a.row.room ?? -Infinity)
  }
  return byName(a.row, b.row)
}

/**
 * Every account as a row, in order: the account in use; accounts with room on every limit;
 * accounts with a limit never read; accounts at a limit; accounts not read for more than STALE_MS.
 * Each of the first two groups runs the same way: accounts to use first, the soonest weekly reset
 * first, then the most room first, on the limits that were read. Rows otherwise equal are in name
 * order.
 */
export const board = (input: BoardInput, now: number): Board => {
  const ranked = [...input.accounts.values()].map(a => rank(a, input, now)).sort(order)
  return { at: now, notUpdating: false, rows: ranked.map(x => x.row), resetOrder: resetOrderOf(ranked) }
}

/**
 * The rows a tile with `fits` lines shows. When there are more, the last line is the count of the
 * rest, so one fewer row is shown, with how many of the rest are at a limit.
 */
export const overflow = (rows: readonly Row[], fits: number): { shown: Row[]; more: number; moreAtLimit: number } => {
  if (!Number.isInteger(fits) || fits < 1) throw new RangeError(`a tile needs at least one line, and was given ${fits}`)
  if (rows.length <= fits) return { shown: [...rows], more: 0, moreAtLimit: 0 }
  const rest = rows.slice(fits - 1)
  return { shown: rows.slice(0, fits - 1), more: rest.length, moreAtLimit: rest.filter(r => r.atLimit).length }
}

/**
 * What a tile with `fits` lines shows of a board: the rows and the count `overflow` gives, and the
 * board's one reset time, the first of its order, only when its account is one of those rows. The
 * time never chooses a tile's rows, so a tile whose rows lack that account shows no time, even when
 * an account back later is among them. Given the board a surface shows (`shownOn`), a hidden
 * account takes no row and is not in the count.
 */
export const tile = (b: Pick<Board, 'rows' | 'resetOrder'>, fits: number): ReturnType<typeof overflow> & { soonestReset: ResetTime | null } => {
  const fitted = overflow(b.rows, fits)
  const reset = b.resetOrder[0]
  return { ...fitted, soonestReset: reset && fitted.shown.some(r => r.key === reset.key) ? reset : null }
}

/** The accounts whose Show in list switch is off on this Mac, by key. */
export type Hidden = ReadonlySet<string>

/**
 * Whether a surface on this Mac shows an account: every account but a hidden one, and a hidden one
 * all the same while it is the account in use. This is the one judgment of it: `shownOn` asks here
 * for a board, and the account room card asks here for each account it could suggest.
 */
export const isShown = (key: string, inUse: boolean, hidden: Hidden): boolean => inUse || !hidden.has(key)

/**
 * A board as a surface on this Mac draws it: the board without the rows of the accounts out of
 * sight, and without their reset times. So the one reset time and a tile's rows and count, taken
 * from the result, are what they would be if those accounts did not exist, and a board with no
 * account out of sight comes back with every row and time it had. The board given is left whole.
 * The account limits app has its own copy of this in Swift, and tests/shown-cases.ts holds the two
 * to each other.
 */
export const shownOn = <B extends Pick<Board, 'rows' | 'resetOrder'>>(b: B, hidden: Hidden): B => {
  const outOfSight = new Set(b.rows.filter(r => !isShown(r.key, r.inUse, hidden)).map(r => r.key))
  return { ...b, rows: b.rows.filter(r => !outOfSight.has(r.key)), resetOrder: b.resetOrder.filter(t => !outOfSight.has(t.key)) }
}

const offsetAt = (offset: Offset, at: number): number => (typeof offset === 'function' ? offset(at) : offset) ?? 0

/** The first local midnight after `at`; UTC's when the time zone is not known, as the card's times are. */
const nextMidnight = (at: number, offset: Offset): number => {
  const first = offsetAt(offset, at) * MIN
  const guess = (Math.floor((at + first) / DAY) + 1) * DAY - first
  const then = offsetAt(offset, guess) * MIN
  return then === first ? guess : (Math.floor((at + then) / DAY) + 1) * DAY - then
}

/**
 * The board now and at every later instant it changes by time alone (a reset, a figure passing
 * FRESH_MS, a week coming within USE_FIRST_WITHIN_MS of its reset, an account passing STALE_MS,
 * and each local midnight, when the same reset times read as another day), ending
 * NOT_UPDATING_AFTER_MS after now with an entry marking the tile as not updating.
 */
export const timeline = (input: BoardInput, now: number): Board[] => {
  const end = now + NOT_UPDATING_AFTER_MS
  const instants = new Set<number>()
  for (const a of input.accounts.values()) {
    const r = a.reading
    if (!r) continue
    for (const w of WINDOWS) {
      const l = r[w]
      if (!l) continue
      if (l.resetsAt !== null) instants.add(l.resetsAt)
      if (l.resetsAt !== null && w === USE_FIRST_WINDOW) instants.add(l.resetsAt - USE_FIRST_WITHIN_MS)
      instants.add(readTimeOf(r, w) + FRESH_MS + 1)
    }
    const last = lastReadOf(a)
    if (last !== undefined) instants.add(last + STALE_MS + 1)
  }
  const midnights = new Set<number>()
  for (let m = nextMidnight(now, input.offset); m < end && !midnights.has(m); m = nextMidnight(m, input.offset)) midnights.add(m)
  const out: Board[] = [board(input, now)]
  const ahead = [...instants, ...midnights].filter(t => t > now && t < end).sort((a, b) => a - b)
  for (const t of ahead) {
    const prev = out[out.length - 1] as Board
    if (t === prev.at) continue
    const next = board(input, t)
    // The one reset time moves only when a limit stops showing full, which changes a row.
    if (midnights.has(t) || JSON.stringify(next.rows) !== JSON.stringify(prev.rows)) out.push(next)
  }
  out.push({ ...board(input, end), notUpdating: true })
  return out
}

/** The problems a person must act on, each on the Mac where it can be acted on. */
export type ProblemKind = 'sign-in-again' | 'no-live-lookup' | 'reader-failing' | 'lookups-stopped'
/**
 * What one run of this Mac's reader found. Nothing about the other Mac or about how recently an
 * account was used is here, so neither can raise a notification.
 */
export type Found = {
  /** Whether this Mac holds the lookups, from its own setting. */
  holdsLookups: boolean
  /** Every account present now. */
  accounts: readonly string[]
  /** The accounts with a lookup set up on this Mac. */
  lookups: readonly string[]
  /** The lookups whose sign in has to be done again. */
  signInAgain: readonly string[]
  readerOk: boolean
  lookupsStopped: boolean
}
/** One notification, keyed by the account and the kind of problem; Mac wide problems have no account. */
export type Notice = { key: string; kind: ProblemKind; account: string | null }
type Open = { kind: ProblemKind; account: string | null; since: number; healthyRuns: number }
/** What has been notified, kept between runs. `seeded` is every account present at the first run. */
export type Sent = { v: 1; seeded: string[]; open: Record<string, Open>; readerFailing: { awakeMs: number; lastRunAt: number } | null }

const keyOf = (kind: ProblemKind, account: string | null) => (account === null ? kind : `${account}:${kind}`)

/**
 * The one decider of every notification. `sent` is null on the first run, which records every
 * account present then as already known, so none of them is ever new. A problem found is posted
 * once and stays open while found; once CLEAR_AFTER_RUNS runs in a row have not found it, it clears
 * and its notice is returned for withdrawal. The lookup problems are raised only where the lookups
 * are held, and the reader's failure counts only time between runs close enough to be awake.
 */
export const notices = (found: Found, sent: Sent | null, now: number): { sent: Sent; post: Notice[]; withdraw: Notice[] } => {
  const seeded = sent ? sent.seeded : [...new Set(found.accounts)]
  const was = sent?.readerFailing ?? null
  const gap = was ? now - was.lastRunAt : 0
  const readerFailing = found.readerOk ? null : was ? { awakeMs: was.awakeMs + (gap > 0 && gap <= AWAKE_GAP_MS ? gap : 0), lastRunAt: now } : { awakeMs: 0, lastRunAt: now }

  const problems = new Map<string, Notice>()
  const add = (kind: ProblemKind, account: string | null) => problems.set(keyOf(kind, account), { key: keyOf(kind, account), kind, account })
  if (readerFailing && readerFailing.awakeMs > READER_FAILED_AFTER_MS) add('reader-failing', null)
  if (found.holdsLookups) {
    if (found.lookupsStopped) add('lookups-stopped', null)
    for (const a of found.signInAgain) add('sign-in-again', a)
    for (const a of found.accounts) if (!seeded.includes(a) && !found.lookups.includes(a)) add('no-live-lookup', a)
  }

  const before = sent?.open ?? {}
  const open: Record<string, Open> = {}
  const post: Notice[] = []
  const withdraw: Notice[] = []
  for (const p of problems.values()) {
    const o = own(before, p.key) ? before[p.key] : undefined
    if (o) open[p.key] = { ...o, healthyRuns: 0 }
    else {
      open[p.key] = { kind: p.kind, account: p.account, since: now, healthyRuns: 0 }
      post.push(p)
    }
  }
  for (const [key, o] of Object.entries(before)) {
    if (problems.has(key)) continue
    const healthyRuns = o.healthyRuns + 1
    if (healthyRuns >= CLEAR_AFTER_RUNS) withdraw.push({ key, kind: o.kind, account: o.account })
    else open[key] = { ...o, healthyRuns }
  }
  return { sent: { v: 1, seeded, open, readerFailing }, post, withdraw }
}
