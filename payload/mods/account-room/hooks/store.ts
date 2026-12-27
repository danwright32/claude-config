import { WINDOWS, readTimeOf, shownOf } from './board.ts'
import type { Account, Limit, Reading } from './room.ts'

// The account room's files (#659), as pure data so the merging and refusals are tested alone.
//
// Nicknames: one file in the claude-sync payload, so both Macs share them. The repository is
// public, so accounts are keyed by a hash of the account and org ids and no email is written there.
// Two Macs can answer for one account before a sync, so each entry carries when it was recorded and
// copies are merged entry by entry (a name over a skip, the later of two names), never replaced (#747).
//
// Hidden accounts: one file in each Mac's own state folder, which is never sent anywhere. The
// account limits app writes it and this mod only reads it.

/**
 * One Mac's readings file. `kept` holds entries this build cannot read (a newer version's, say):
 * never used, but written back unchanged so a rewrite does not erase them (L105).
 *
 * Version 1 files hold figures filed by rules that could put one account's under another (#3979),
 * so one is read as its accounts without their figures and marked `dropped`, which makes it worth
 * rewriting once. A build that reads only version 1 refuses a version 2 file and never writes over
 * it, so no figure filed by the old rules can come back into a file once it is version 2.
 */
export type MacFile = { v: 2; mac: string; accounts: Record<string, MacEntry>; kept?: Record<string, unknown>; dropped?: true }
/** An account as one Mac last saw it: who it is (for the card) and its newest reading there. */
export type MacEntry = { email: string; org: string; seenAt: number; reading?: Reading }
/**
 * One account's nickname: a name, or null where the ask was skipped so it is not asked again, and
 * when it was recorded (ms). An entry written by the first build (file version 1) has no time.
 */
export type NickEntry = { name: string | null; at?: number }
/** The nicknames, whichever version of the file they were read from. */
export type Nicknames = { names: Record<string, NickEntry> }

/** Where the nicknames file is kept, from a home folder: every reader and writer takes it from here. */
export const nicknamesPath = (home: string) => `${home}/.claude/mods/account-room-nicknames.json`

/**
 * Where a Mac keeps which accounts it hides: every reader and writer takes it from here. It is in
 * that Mac's own state folder, which claude-sync carries no part of, and never beside the nicknames,
 * since the mods tree is mirrored to the other Mac.
 */
export const hiddenPath = (home: string) => `${home}/.claude/state/account-room/hidden-accounts.json`

const own = (o: object, k: string) => Object.prototype.hasOwnProperty.call(o, k)

/** The account's key: the first 16 hex digits of SHA-256 over "<account id>:<org id>". */
export const accountKey = async (accountUuid: string, organizationUuid: string): Promise<string> => {
  const bytes = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(`${accountUuid}:${organizationUuid}`)))
  return Array.from(bytes.slice(0, 8), b => b.toString(16).padStart(2, '0')).join('')
}

const isLimit = (l: unknown): l is Limit => {
  const o = l as Limit
  return (
    !!o &&
    typeof o === 'object' &&
    typeof o.used === 'number' &&
    Number.isFinite(o.used) &&
    (o.resetsAt === null || (typeof o.resetsAt === 'number' && Number.isFinite(o.resetsAt))) &&
    (o.takenAt === undefined || (typeof o.takenAt === 'number' && Number.isFinite(o.takenAt)))
  )
}
const isReading = (r: unknown): r is Reading => {
  const o = r as Reading
  if (!o || typeof o !== 'object' || typeof o.takenAt !== 'number' || !Number.isFinite(o.takenAt)) return false
  if (WINDOWS.some(w => o[w] !== undefined && !isLimit(o[w]))) return false
  return WINDOWS.some(w => o[w] !== undefined)
}
const isEntry = (e: unknown): e is MacEntry => {
  const o = e as MacEntry
  return !!o && typeof o === 'object' && typeof o.email === 'string' && typeof o.org === 'string' && typeof o.seenAt === 'number' && (o.reading === undefined || isReading(o.reading))
}

const json = (text: string): unknown | string => {
  try {
    return JSON.parse(text) as unknown
  } catch (err) {
    return `not readable JSON (${String((err as Error)?.message ?? err)})`
  }
}

/**
 * The hidden accounts file the account limits app writes, as the keys it lists, or why it cannot be
 * read. A later version is named, never read as nothing hidden.
 */
export const parseHidden = (text: string): Set<string> | string => {
  const j = json(text)
  if (typeof j === 'string' && j.startsWith('not readable JSON')) return j
  const o = j as { v?: unknown; hidden?: unknown }
  if (!o || typeof o !== 'object' || Array.isArray(o) || typeof o.v !== 'number' || !Array.isArray(o.hidden)) return 'not a hidden accounts file'
  if (o.v !== 1) return `written by version ${String(o.v)} of the app, which this mod cannot read`
  if (!o.hidden.every(k => typeof k === 'string')) return 'its list holds something that is not an account'
  return new Set(o.hidden as string[])
}

/** A readings file, or why it cannot be read. A malformed entry is dropped, not the whole file. */
export const parseMacFile = (text: string): MacFile | string => {
  const j = json(text)
  if (typeof j === 'string' && j.startsWith('not readable JSON')) return j
  const o = j as Partial<MacFile>
  if (!o || typeof o !== 'object' || Array.isArray(o) || typeof o.accounts !== 'object' || o.accounts === null || typeof o.mac !== 'string') return 'not a readings file'
  const v: unknown = o.v
  if (v !== 1 && v !== 2) return `written by version ${String(v)} of the mod, which this one cannot read`
  const accounts: Record<string, MacEntry> = {}
  const kept: Record<string, unknown> = {}
  for (const [id, raw] of Object.entries(o.accounts)) {
    const e = v === 1 ? withoutFigures(raw) : raw
    if (isEntry(e)) accounts[id] = e
    else kept[id] = e
  }
  return { v: 2, mac: o.mac, accounts, ...(Object.keys(kept).length ? { kept } : {}), ...(v === 1 ? { dropped: true as const } : {}) }
}

/** An entry of a version 1 file with everything but its figures, readable by this build or not. */
const withoutFigures = (e: unknown): unknown => {
  if (!e || typeof e !== 'object' || Array.isArray(e)) return e
  const { reading: _figures, ...rest } = e as Record<string, unknown>
  return rest
}

/**
 * The nicknames file, or why it cannot be read. Each version is read by the rules it was written
 * under (L1010, L1013): version 1 holds a name or null per account; version 2 (#747) an entry with
 * the name and the time it was recorded. A later version is named, never read as no nicknames, so
 * nothing is written over it (L105).
 */
export const parseNicknames = (text: string): Nicknames | string => {
  const j = json(text)
  if (typeof j === 'string' && j.startsWith('not readable JSON')) return j
  const o = j as { v?: unknown; names?: unknown }
  if (!o || typeof o !== 'object' || Array.isArray(o) || !o.names || typeof o.names !== 'object' || Array.isArray(o.names)) return 'not a nicknames file'
  if (o.v !== 1 && o.v !== 2) return o.v === undefined ? 'not a nicknames file' : `written by version ${String(o.v)} of the mod, which this one cannot read`
  const names: Record<string, NickEntry> = {}
  for (const [id, raw] of Object.entries(o.names as Record<string, unknown>)) {
    if (o.v === 1) {
      if (raw !== null && typeof raw !== 'string') return `the entry for ${id} is not a name`
      names[id] = { name: raw }
      continue
    }
    const e = raw as { name?: unknown; at?: unknown }
    const nameOk = !!e && typeof e === 'object' && (e.name === null || typeof e.name === 'string')
    const atOk = !!e && (e.at === undefined || (typeof e.at === 'number' && Number.isFinite(e.at)))
    if (!nameOk || !atOk) return `the entry for ${id} is not a name`
    names[id] = { name: e.name as string | null, ...(e.at === undefined ? {} : { at: e.at as number }) }
  }
  return { names }
}

/**
 * Which of two answers for one account stands (#747). A name beats a skip whatever their times: a
 * skip only means "do not ask again", so it never takes a name away, whichever Mac recorded it or
 * when. Of two names, or two skips, the later stands, an entry with no time (the first build's)
 * counting as older than any with one. An exact tie goes to the greater name, so every Mac settles
 * on the same entry whichever file it read first.
 */
const settle = (a: NickEntry, b: NickEntry): NickEntry => {
  if ((a.name === null) !== (b.name === null)) return a.name !== null ? a : b
  const ta = a.at ?? -Infinity
  const tb = b.at ?? -Infinity
  if (ta !== tb) return ta > tb ? a : b
  return (a.name ?? '') >= (b.name ?? '') ? a : b
}

/** Every account across several copies of the nicknames, each settled entry by entry. */
export const mergeNicknames = (files: readonly Nicknames[]): Nicknames => {
  const names: Record<string, NickEntry> = {}
  for (const f of files) {
    for (const [id, e] of Object.entries(f.names)) names[id] = own(names, id) ? settle(names[id] as NickEntry, e) : e
  }
  return { names }
}

/**
 * One answer recorded, merged rather than replacing (#747): a skip over a name changes nothing, and
 * a rename is stamped later than the name it replaces even when the other Mac's clock ran ahead, so
 * a rename made here is the answer that stands. A name over a skip takes this Mac's time as it is:
 * a skip's time never decides between names, so it is not carried into one.
 */
export const withName = (f: Nicknames, id: string, name: string | null, now: number): Nicknames => {
  const was = own(f.names, id) ? f.names[id] : undefined
  const rename = name !== null && was !== undefined && was.name !== null && was.at !== undefined
  const mine: NickEntry = { name, at: rename ? Math.max(now, (was.at as number) + 1) : now }
  return { names: { ...f.names, [id]: was ? settle(was, mine) : mine } }
}

/**
 * The file's text, version 2: one account per line, in key order, so the same nicknames are the
 * same bytes on both Macs and two Macs answering different accounts touch different lines. It holds
 * only the hashed keys and the names; the repository is public, so no email is ever written here.
 */
export const serializeNicknames = (f: Nicknames): string => {
  const ids = Object.keys(f.names).sort()
  if (!ids.length) return '{\n  "v": 2,\n  "names": {}\n}\n'
  const line = (id: string) => {
    const e = f.names[id] as NickEntry
    return `    ${JSON.stringify(id)}: ${JSON.stringify({ name: e.name, ...(e.at === undefined ? {} : { at: e.at }) })}`
  }
  return `{\n  "v": 2,\n  "names": {\n${ids.map(line).join(',\n')}\n  }\n}\n`
}

/**
 * Two sources name one window's reset up to a second apart (the engine and the usage report,
 * measured once), and two windows of one limit are hours apart, so resets within a minute are one
 * window.
 */
export const RESET_TOLERANCE_MS = 60_000

type Timed = Limit & { takenAt: number }

/**
 * Which of two figures for one window stands (#3979): the one read later, whatever the figures say.
 * A figure's time is when a reply or a lookup reported it, so a later, lower figure is a limit that
 * was raised or an earlier figure that was wrong, and a later reset proves nothing by itself.
 *
 * Only two figures read at the same instant are judged by what they hold: the later window, then
 * the higher use inside one window, since use only rises until the reset. A window with no reset
 * time cannot be placed, so the second of the two then stands.
 */
const newer = (la: Timed, lb: Timed): Timed => {
  if (la.takenAt !== lb.takenAt) return lb.takenAt > la.takenAt ? lb : la
  if (la.resetsAt !== null && lb.resetsAt !== null) {
    if (Math.abs(la.resetsAt - lb.resetsAt) > RESET_TOLERANCE_MS) return lb.resetsAt > la.resetsAt ? lb : la
    if (la.used !== lb.used) return lb.used > la.used ? lb : la
  }
  return lb
}

/**
 * Two readings of one account combined window by window (L510): each window keeps the figure read
 * later (`newer`), by its own time (`takenAt` on the limit when it was carried over from an earlier
 * reading, else the reading's). The result is dated by its oldest window, so "as of" never claims a
 * figure is fresher than it is, and a window whose time differs from that date carries its own.
 *
 * Every key is carried, not only the windows this build draws: a window a later build added is
 * combined like any other, and anything not shaped as a limit is copied from the later reading. A
 * limit keeps every field it came with.
 */
export const combine = (a: Reading | undefined, b: Reading | undefined): Reading | undefined => {
  if (!a || !b) return a ?? b
  const ra = a as unknown as Record<string, unknown>
  const rb = b as unknown as Record<string, unknown>
  const timed = (v: unknown, r: Reading): Timed | undefined => (isLimit(v) ? { ...v, takenAt: v.takenAt ?? r.takenAt } : undefined)
  const windows: Record<string, Timed> = {}
  const rest: Record<string, unknown> = {}
  for (const k of new Set([...Object.keys(ra), ...Object.keys(rb)])) {
    if (k === 'takenAt') continue
    const la = timed(ra[k], a)
    const lb = timed(rb[k], b)
    if (la && lb) windows[k] = newer(la, lb)
    else if (own(ra, k) && own(rb, k)) {
      // One side is not a limit, so the two cannot be compared: the later reading's stands whole.
      const [v, l] = b.takenAt >= a.takenAt ? [rb[k], lb] : [ra[k], la]
      if (l) windows[k] = l
      else rest[k] = v
    } else if (la ?? lb) windows[k] = (la ?? lb) as Timed
    else rest[k] = own(ra, k) ? ra[k] : rb[k]
  }
  const times = Object.values(windows).map(l => l.takenAt)
  const takenAt = times.length ? Math.min(...times) : Math.max(a.takenAt, b.takenAt)
  const out: Record<string, unknown> = { takenAt, ...rest }
  for (const [k, l] of Object.entries(windows)) {
    if (l.takenAt !== takenAt) out[k] = l
    else {
      const { takenAt: _same, ...bare } = l
      out[k] = bare
    }
  }
  return out as unknown as Reading
}

/**
 * Whether `next` holds anything `cur` does not: a window `cur` lacks, another use, or another
 * window (a reset beyond the tolerance, or known on one side only). The same figures read again
 * have not moved, so a session records them once and they keep the time they were first read.
 */
export const moved = (cur: Reading | undefined, next: Reading): boolean => {
  if (!cur) return true
  return WINDOWS.some(w => {
    const n = next[w]
    if (!n) return false
    const c = cur[w]
    if (!c || c.used !== n.used) return true
    if (c.resetsAt === null || n.resetsAt === null) return c.resetsAt !== n.resetsAt
    return Math.abs(c.resetsAt - n.resetsAt) > RESET_TOLERANCE_MS
  })
}


/**
 * This Mac's file with one sighting of an account added: who it is and when it was seen, and the
 * reading when it is newer than the one already there (two sessions can write out of order).
 */
export const withSighting = (f: MacFile | undefined, mac: string, who: Pick<Account, 'id' | 'email' | 'org'>, reading: Reading | undefined, now: number): MacFile => {
  const accounts = { ...(f?.accounts ?? {}) }
  const was = own(accounts, who.id) ? accounts[who.id] : undefined
  const keep = combine(was?.reading, reading)
  accounts[who.id] = { email: who.email, org: who.org, seenAt: now, ...(keep ? { reading: keep } : {}) }
  const kept = { ...(f?.kept ?? {}) }
  delete kept[who.id]
  return { v: 2, mac, accounts, ...(Object.keys(kept).length ? { kept } : {}) }
}

/** The file's text, always version 2, with any entries this build could not read put back unchanged. */
export const serialize = (f: MacFile): string => `${JSON.stringify({ v: 2, mac: f.mac, accounts: { ...(f.kept ?? {}), ...f.accounts } })}\n`

export type DeleteNote = { v: 1; mac: string; deleted: Record<string, number> }

const DELETE_NOTE_PREFIX = '.deleted-'
export const deleteNotePath = (mac: string) => `readings/${DELETE_NOTE_PREFIX}${mac}.json`

export const parseDeleteNote = (text: string): DeleteNote | string => {
  const j = json(text)
  if (typeof j === 'string' && j.startsWith('not readable JSON')) return j
  const o = j as { v?: unknown; mac?: unknown; deleted?: unknown }
  if (!o || typeof o !== 'object' || Array.isArray(o) || typeof o.v !== 'number' || typeof o.mac !== 'string' || !o.deleted || typeof o.deleted !== 'object' || Array.isArray(o.deleted)) return 'not a note of deleted accounts'
  if (o.v !== 1) return `written by version ${String(o.v)} of the mod, which this one cannot read`
  const deleted = o.deleted as Record<string, unknown>
  const bad = Object.keys(deleted).find(id => typeof deleted[id] !== 'number' || !Number.isFinite(deleted[id]))
  return bad === undefined ? { v: 1, mac: o.mac, deleted: deleted as Record<string, number> } : `its entry for ${bad} is not a time`
}

export const serializeDeleteNote = (n: DeleteNote): string => `${JSON.stringify({ v: 1, mac: n.mac, deleted: Object.fromEntries(Object.entries(n.deleted).sort(([a], [b]) => (a < b ? -1 : 1))) })}\n`

export const lastSeenAt = (files: readonly MacFile[], id: string): number | undefined => {
  const seen = files.flatMap(f => (own(f.accounts, id) ? [(f.accounts[id] as MacEntry).seenAt] : []))
  return seen.length ? Math.max(...seen) : undefined
}

export const withDeletion = (n: DeleteNote | undefined, mac: string, id: string, seenAt: number, now: number): DeleteNote | undefined => {
  const was = n && own(n.deleted, id) ? (n.deleted[id] as number) : -Infinity
  return was >= seenAt ? undefined : { v: 1, mac, deleted: { ...(n?.deleted ?? {}), [id]: Math.max(now, seenAt) } }
}

export const merge = (files: readonly MacFile[], notes: readonly DeleteNote[], inUse: string | null): Map<string, Account> => {
  const out = new Map<string, Account>()
  const seen = new Map<string, number>()
  for (const f of files) {
    for (const [id, e] of Object.entries(f.accounts)) {
      const cur = out.get(id)
      const reading = combine(cur?.reading, e.reading)
      const fresher = !cur || e.seenAt > (seen.get(id) ?? -Infinity)
      const who = fresher ? { email: e.email, org: e.org } : { email: cur.email, org: cur.org }
      if (fresher) seen.set(id, e.seenAt)
      out.set(id, { id, ...who, ...(reading ? { reading } : {}) })
    }
  }
  for (const n of notes) {
    for (const [id, at] of Object.entries(n.deleted)) if (id !== inUse && at >= (seen.get(id) ?? Infinity)) out.delete(id)
  }
  return out
}

/**
 * The accounts with one more, as a new Map: the one given may be a read kept for a minute and
 * shared with the card, so it is never changed in place (third lessons review of #757). An account
 * already there keeps what it holds.
 */
export const withAccount = (accounts: ReadonlyMap<string, Account>, a: Account): Map<string, Account> => {
  const out = new Map(accounts)
  if (!out.has(a.id)) out.set(a.id, a)
  return out
}

const SIGN_IN_SHAPES: readonly [RegExp, string][] = [
  [/sk-ant-[a-z0-9]+-[A-Za-z0-9_-]{16,}/, 'an Anthropic key or token'],
  [/"(?:accessToken|refreshToken|access_token|refresh_token|oauthToken|oauth_token|apiKey|api_key)"\s*:/, 'a token field'],
  [/\b(?:gh[opsur]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,})/, 'a GitHub token'],
]

export const signInIn = (text: string): string | undefined => SIGN_IN_SHAPES.find(([re]) => re.test(text))?.[1]

export type NicknameRefusal = { kind: 'email' | 'sign-in'; why: string }

export const nicknameRefusal = (name: string): NicknameRefusal | undefined => {
  const refused = (kind: NicknameRefusal['kind'], what: string): NicknameRefusal => ({ kind, why: `it ${what}, and the nicknames file is published in a public repository. Use a name instead.` })
  const carried = signInIn(name)
  if (carried) return refused('sign-in', `holds ${carried}`)
  return /[^\s@()<>]+@[^\s@()<>]+\.[^\s@()<>]+/.test(name) ? refused('email', 'looks like an email address') : undefined
}

const filesNamed = (entries: readonly { name: string; type: string }[], name: RegExp): { mac: string; file: string }[] =>
  entries.flatMap(e => {
    const m = e.type === 'file' ? name.exec(e.name) : null
    return m ? [{ mac: m[1] as string, file: e.name }] : []
  })

export const macFiles = (entries: readonly { name: string; type: string }[]) => filesNamed(entries, /^([^.][^/]*)\.json$/)
export const deleteNoteFiles = (entries: readonly { name: string; type: string }[]) => filesNamed(entries, /^\.deleted-([^/]+)\.json$/)

/** A quiet stretch longer than this rewrites the file anyway, so the other Mac can tell this one is alive (#750). */
export const WRITE_STALE_MS = 10 * 60_000

/** The newest window time in a file: when this Mac last sent a reading of any account. */
const newestOf = (f: MacFile): number => {
  let n = -Infinity
  for (const e of Object.values(f.accounts)) {
    const r = e.reading
    for (const w of WINDOWS) if (r?.[w]) n = Math.max(n, readTimeOf(r, w))
  }
  return n
}

/**
 * What the other Macs act on in a file, at the precision every surface shows it: each account, who
 * it is, and for each limit the whole percent used and when it resets. Times are left out: they are
 * judged by the quiet stretch, not as a change (L40, L405).
 */
const sent = (f: MacFile): string =>
  JSON.stringify([
    Object.keys(f.accounts)
      .sort()
      .map(id => {
        const e = f.accounts[id] as MacEntry
        const figs = WINDOWS.map(w => {
          const l = e.reading?.[w]
          return l ? [shownOf(l.used), l.resetsAt] : null
        })
        return [id, e.email, e.org, ...figs]
      }),
    Object.keys(f.kept ?? {}).sort(),
  ])

const lastAccountSeen = (f: MacFile): string | undefined => {
  const seen = Object.entries(f.accounts)
  return seen.length ? seen.reduce((a, b) => (b[1].seenAt > a[1].seenAt ? b : a))[0] : undefined
}

export const isWorthWriting = (cur: MacFile | undefined, next: MacFile, now: number): boolean => {
  if (!cur || cur.dropped) return true
  if (lastAccountSeen(cur) !== lastAccountSeen(next)) return true
  if (sent(cur) !== sent(next)) return true
  const was = newestOf(cur)
  return newestOf(next) > was && now - was > WRITE_STALE_MS
}
