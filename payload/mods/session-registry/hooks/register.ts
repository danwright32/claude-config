import type { EngineInterface, Register } from 'claude-code'
import type { Sessions, SessionsList, SessionsRecord } from '../types/index.d.ts'
import { remember } from './bounded.ts'
import { transcriptPlaces } from './mod-kit/projects.ts'
import { DEAD_MS, NOT_LOOKED, PS_MS, answeredFor, mayHaveStamped, mayRun, processesIn, whyUnrecorded } from './processes.ts'
import type { KnownToRun, Processes } from './processes.ts'

// Decided with Dan (2026-10-04, #633): a record is kept 7 days after its session ended.
const KEEP_MS = 7 * 24 * 60 * 60_000
const DAY_MS = 24 * 60 * 60_000
// #911: a record that ended more than an hour ago leaves the sessions folder for the archive beside
// it, where it waits out the rest of its 7 days. No reader needs it there (read 2026-10-07): the
// collision guard and scope modes read only open and unreadable records, the goal tracker reads this
// session's own, and the sleep queue judges an absent record gone as it judges a closed one. The one
// exception is the job watcher, which reads a closed record for the background jobs it names and
// judges a job left running again at every session start, so a record still naming jobs stays its
// full 7 days. Measured the day of the incident: at most 68 sessions ended in any one hour, so the
// folder holds tens of records rather than the 1,337 every list read that day.
const ARCHIVE_MS = 60 * 60_000
// The list answers within this or refuses, short of the 10 seconds the engine gives a noun call, so
// a refusal names what the registry could not do rather than the engine's bare timeout (#911).
const LIST_MS = 8_000
// Records read at once; a read is one engine call, and under load the wait is the call, not the disk.
const READERS = 16
// Records named in one mv, far under the argument limit (paths are about 90 bytes).
const MOVE_BATCH = 200
const BEAT_MS = 60_000
const MAX_EDITS = 500

let home: string | undefined
let rec: SessionsRecord | undefined
let chain: Promise<unknown> = Promise.resolve()
// One beat per module load, however many times session.start fires on it (a hot reload).
let beating = false

const dirOf = (h: string) => `${h}/.claude/state/sessions`
// One folder per day a record ended (UTC), so the 7 day sweep removes whole days without reading one.
const archiveOf = (h: string) => `${h}/.claude/state/sessions-archive`
const DAY_NAME = /^\d{4}-\d{2}-\d{2}$/
const projectsOf = (h: string) => `${h}/.claude/projects`
// The one writer of this session's record, made inside engine.create (the engine allows the built
// $ to be used there, not passed out) and used by every hook. Every write goes through one queue, so
// two hooks updating the record at once cannot interleave and lose either change (assume it runs
// twice).
let persist: (() => Promise<void>) | undefined
const enqueue = <T>(work: () => Promise<T>): Promise<T> => {
  const next = chain.then(work)
  chain = next.catch(() => undefined)
  return next
}

// `rec` is empty in a module freshly loaded (a hot reload) until its session.start has run, and for
// good where that start failed, while the session goes on and its record may still read open on
// disk. A call that comes then is still answered for the session it belongs to (#4476): the id is
// asked of Claude Code, which gives a subagent's call its parent's id, and that session's own open
// record is gone on with as a start would. Made inside engine.create with the built $, and runs
// inside the queue. `make` is a write's, which needs a record to land on and so makes one where
// there is none; a read never makes one. `took` says a record was taken up or made by this call.
type Asked = { id: string; took: boolean } | { unread: string }
let takeUp: ((make: boolean) => Promise<Asked>) | undefined
// Whether `rec` was made by a call before any start finished, so its folder is the caller's (a
// subagent's may be a worktree) and not yet the one the session started in.
let guessed = false

// After a /clear or a resume (session.end with that reason) the process goes on under a new session
// id and no session.start fires (#735). From then on the next thing to touch the record makes the
// new conversation's own, inside the queue: the /clear's (or the /resume's) own look once its
// command has run, a write, or a read of the list. Never left to the next beat, which for up to a
// minute kept the new conversation out of /goals and let the goal tracker and the job watcher write
// into the record session.end had just closed. A write queued before the session ended stays on the old record. The
// beat still makes it for an id that changed with no session.end seen.
//
// Only a look that comes whatever happened, the command's or the beat's, settles that a
// session end kept its id (a resume of this same session), after which writes stop asking (#739).
// A write or a read of the list can come while the /clear is still under way and find the old id,
// so its look never settles it. A look that cannot read the id fails no write: what the mods write
// meanwhile is held, and goes on the record the next look that reads the id names, never on the
// record session.end just closed, which no reader counts as open. What that costs: until the id
// reads, other sessions do not see those writes, and if it never reads they never land, which the
// debug log says once (lessons review of #739).
//
// Measured once (#751 item 1, L82), and only for what follows: on Claude Code 2.1.292 the id had
// switched by the time a /clear's command had run. One real /clear in an interactive
// `claude --debug` session on Daniels-MacBook-Pro-2 on 2026-10-07, with the managed settings file
// from #876 in place (so the built in security default was not seated and did not bypass the mod),
// logged the line below. A /resume, another version, the other Mac, and a session where the
// security default is seated were not measured:
//   session-registry: once the /clear had run, the session id read 22710d14-5752-45bc-9bb6-51fd4f045c46;
//   session.end had closed 28ec71a1-bfdd-470d-835f-6a7bc11c5f06, so the id had already switched.
// Every look once a /clear or a /resume has run still says in the debug log which id it saw against
// the id session.end closed, so a later Claude Code that reverses the order shows there. Should the
// command ever finish first, its look settles on the old id and reopens that record (as a resume
// would), the new conversation's writes land there until the beat sees the new id, and the beat then
// closes the old record and makes the new one: the #735 defect for that minute, never longer.
let expectNew = false
// Whether a failed id lookup has been said in the debug log since the last one that worked.
let toldNoId = false
// The same for this session's own record being there and unreadable, to a module that holds none.
let toldNoRead = false

// A change to the record: a file edited, or a key another mod keeps on it.
type Change = { edit: string } | { key: string; value: unknown }
type Changed = Pick<SessionsRecord, 'edits' | 'extra'>
const apply = (r: Changed, c: Change) => {
  if ('edit' in c) r.edits = [...r.edits.filter(p => p !== c.edit), c.edit].slice(-MAX_EDITS)
  else r.extra = { ...r.extra, [c.key]: c.value }
}
// The writes held while the id cannot be read, gathered as the record gathers them, so never larger
// than one; put on a record in the same order they would have reached it.
let held: Changed | undefined
const release = (r: SessionsRecord): boolean => {
  if (!held) return false
  for (const edit of held.edits) apply(r, { edit })
  for (const [key, value] of Object.entries(held.extra)) apply(r, { key, value })
  held = undefined
  return true
}

// Made inside engine.create with the built $. Runs inside the queue, and says what it found: 'new'
// when it made the record for a new id, 'held' when the id kept and writes held for it went on the
// record it has, 'same' when nothing changed, 'unread' when it looked and could not read the id.
// 'held' also covers a record reopened (#751). `afterCommand` is set by the look once a /clear or a
// /resume has run, alone, so that look can say in the debug log which id it saw.
type Rolled = 'new' | 'held' | 'same' | 'unread'
let roll: ((always: boolean, afterCommand?: boolean) => Promise<Rolled>) | undefined
// The id and the reason of the last session end that may keep or change the id, for that line.
let ended: { id: string; reason: string } | undefined
const hold = (change: Change) => apply((held ??= { edits: [], extra: {} }), change)
const save = (change?: Change): Promise<void> =>
  enqueue(async () => {
    if (!persist) return
    // A write to a module that holds no record goes on the session's own, taken up or made here. Where
    // the id cannot be read (or there is no home folder to keep a record in) the write is held like
    // one after a /clear, never dropped, for the record the next call that reads the id goes on with.
    if (!rec) await takeUp?.(change !== undefined)
    if (!rec || !home) {
      if (change) hold(change)
      return
    }
    if ((await roll?.(false)) === 'unread') {
      if (change) hold(change)
      return
    }
    if (change) apply(rec, change)
    await persist()
  })
// The new conversation's record written as soon as its id is seen, with nothing else to write.
// `always` looks whether or not a session end is still waiting on its new id (the command's look).
const catchUp = (always: boolean, afterCommand = false): Promise<void> =>
  enqueue(async () => {
    if (!rec || !home || !persist) return
    const rolled = await roll?.(always, afterCommand)
    if (rolled === 'new' || rolled === 'held') await persist()
  })

// A new record. The engine refuses the built $ as an argument, so each caller asks git and the clock
// with its own $ and hands the answers here.
const topLevel = ['rev-parse', '--show-toplevel']
const rootOf = (r: { exitCode: number; stdout: string } | undefined): string | null => (r?.exitCode === 0 && r.stdout.trim() ? r.stdout.trim() : null)
const blank = (sessionId: string, cwd: string, now: number, repoRoot: string | null): SessionsRecord => ({
  v: 1,
  sessionId,
  cwd,
  repoRoot,
  startedAt: now,
  lastSeen: now,
  closedAt: null,
  transcriptPath: null,
  edits: [],
  extra: {},
})
const fresh = async ($: EngineInterface, sessionId: string, cwd: string): Promise<SessionsRecord> =>
  blank(sessionId, cwd, await $.clock.now(), rootOf(await $.process.run(['git', '-C', cwd, ...topLevel], { timeoutMs: 5_000 }).catch(() => undefined)))

// A beat: the session's id can change under a running process (a /clear), and then this process
// carries on as a new session with a record of its own. The new record replaces the old inside the
// queue, so a save still waiting there cannot write the old record after it (lessons review of #632).
const beat = async (clock: () => Promise<number>) => {
  if (!rec) return
  const now = await clock()
  await enqueue(async () => {
    if (!rec || !home || !persist) return
    if ((await roll?.(true)) !== 'new') rec.lastSeen = now
    await persist()
  })
}

const found = new Map<string, string>()
// Each record file's text when the list last read it, with the size and time the folder listing gave
// it then, by file name; kept to the names the folder still holds (#911).
const seen = new Map<string, { size: number; mtimeMs: number; text: string }>()
let toldUntimed = false
// When a session's transcript was last searched for and not found: searched again after a minute,
// not on every read, since every guarded edit reads the list (lessons review of #636).
const missed = new Map<string, number>()
const SEARCH_AGAIN_MS = 60_000
const errText = (err: unknown) => (err instanceof Error ? err.message : String(err))
const WHY_MAX = 200
const whyOf = (err: unknown) =>
  (errText(err)
    .split('\n')
    .map(l => l.trim())
    .find(Boolean) ?? 'no reason given'
  ).slice(0, WHY_MAX)
// Far more sessions than are ever open at once; the cap only stops growth over a long process.
const CACHE_MAX = 200
// What a session id looks like; anything else read from disk never goes into a path or a search.
const SESSION_ID = /^[A-Za-z0-9-]+$/

// What a readable record is, one rule for every reader (the list and the cleanup), so a record is
// damaged or readable the same way everywhere (lessons review of #644). Every time it holds must be
// a number, or an age computed from it is NaN and slips past every check (L50).
const isRecord = (r: SessionsRecord): boolean =>
  r.v === 1 && typeof r.sessionId === 'string' && typeof r.lastSeen === 'number' && (r.closedAt === null || typeof r.closedAt === 'number')

// A record's text as a record, or null when it is damaged: one rule for the list and the cleanup.
const parse = (text: string | undefined): SessionsRecord | null => {
  if (text === undefined) return null
  try {
    const r = JSON.parse(text) as SessionsRecord
    return r !== null && typeof r === 'object' && isRecord(r) ? r : null
  } catch {
    return null
  }
}
const isStampedAt = (r: SessionsRecord, now: number) => r.closedAt === null && now - r.lastSeen <= DEAD_MS
const isQuietAt = (r: SessionsRecord, now: number) => r.closedAt === null && !isStampedAt(r, now)
const stampedIn = (records: SessionsRecord[], now: number) => records.filter(r => isStampedAt(r, now)).map(r => r.sessionId)
const isOpenAt = (r: SessionsRecord, now: number, processes: Processes) => isStampedAt(r, now) || (isQuietAt(r, now) && mayRun(processes, r.sessionId))
const isGoneOnWithAt = (r: SessionsRecord, now: number, processes: Processes) => isStampedAt(r, now) || (isQuietAt(r, now) && mayHaveStamped(processes, r.sessionId, r.lastSeen))

const LOOK_AGAIN_MS = 60_000
let looked: { at: number; processes: Processes } | undefined
let toldUnread = false
let sayUnread: ((why: string | null) => void) | undefined
let lookAtProcesses: ((h: string) => Promise<Processes>) | undefined
const processRecordsOf = (h: string) => `${h}/.claude/sessions`
const processesAt = async (h: string, now: number, known: KnownToRun): Promise<Processes> => {
  if (looked && now >= looked.at && now - looked.at < LOOK_AGAIN_MS) {
    const remembered = answeredFor(looked.processes, processRecordsOf(h), known)
    if (remembered.unread === null) return remembered
  }
  const processes = (await lookAtProcesses?.(h)) ?? { ...NOT_LOOKED, unread: 'the mod has not been set up' }
  looked = processes.unread === null ? { at: now, processes } : undefined
  const answered = answeredFor(processes, processRecordsOf(h), known)
  sayUnread?.(answered.unread)
  return answered
}

const OWN_KEY = 'session-registry'
const OWN_LOOK_MS = 60_000
const OWN_LOOKS = 5
const OWN_MISSES = 2
let isOwnLookedFor = false

const keptOf = async (text: string | undefined, id: string, h: string, now: number): Promise<SessionsRecord | null> => {
  const kept = parse(text)
  if (!kept || kept.sessionId !== id || !Array.isArray(kept.edits) || kept.extra === null || typeof kept.extra !== 'object') return null
  return isGoneOnWithAt(kept, now, isQuietAt(kept, now) ? await processesAt(h, now, { asker: id, stamped: [] }) : NOT_LOOKED) ? kept : null
}
const archiveDay = (r: SessionsRecord, now: number, isLive: boolean): string | null => {
  const endedAt = r.closedAt ?? (isLive ? null : r.lastSeen)
  if (endedAt === null || now - endedAt <= ARCHIVE_MS) return null
  const jobs = (r.extra as { jobs?: unknown } | undefined)?.jobs
  if (Array.isArray(jobs) && jobs.length > 0 && now - endedAt <= KEEP_MS) return null
  try {
    return new Date(endedAt).toISOString().slice(0, 10)
  } catch {
    // A time no date can hold stays put, and is judged again at the next start.
    return null
  }
}

type Listing = { name: string; kind: string; size?: number; mtimeMs?: number }
const recordsIn = (entries: Listing[]) => entries.filter(e => e.kind === 'file' && e.name.endsWith('.json') && !e.name.startsWith('.'))
// Reads the files at `paths`, READERS at a time, starting no new read once `stop()` says so. A read
// that fails has undefined for its text; one never started is absent from the answer.
const readMany = async (
  read: (path: string) => Promise<string>,
  paths: string[],
  stop: () => boolean,
  out = new Map<string, string | undefined>(),
): Promise<Map<string, string | undefined>> => {
  let next = 0
  const worker = async () => {
    while (next < paths.length && !stop()) {
      const path = paths[next++] as string
      try {
        out.set(path, await read(path))
      } catch {
        out.set(path, undefined)
      }
    }
  }
  await Promise.all(Array.from({ length: Math.min(READERS, paths.length) }, worker))
  return out
}

// readMany within LIST_MS: what was read by then, without waiting on a read still in flight, which
// is left out as if never started (lessons review of #913: the read back after the move was unbounded).
// `after` is the hook's own clock.after, called in place.
const readWithin = async (after: (ms: number, fn: () => void) => { cancel: () => void }, read: (path: string) => Promise<string>, paths: string[]) => {
  const out = new Map<string, string | undefined>()
  let stopped = false
  let timer: { cancel: () => void } | undefined
  const timeUp = new Promise<void>(resolve => {
    timer = after(LIST_MS, () => {
      stopped = true
      resolve()
    })
  })
  const work = readMany(read, paths, () => stopped, out)
  work.catch(() => undefined)
  await Promise.race([work, timeUp]).finally(() => timer?.cancel())
  return new Map(out)
}

const prune = async ($: EngineInterface, h: string, now: number) => {
  const dir = dirOf(h)
  let entries: Listing[]
  try {
    entries = await $.fs.list(dir)
  } catch {
    return
  }
  const after = (ms: number, fn: () => void) => $.clock.after(ms, fn)
  const names = recordsIn(entries).map(e => e.name)
  const texts = await readWithin(after, p => $.fs.read(p), names.map(n => `${dir}/${n}`))
  const records = [...texts.values()].flatMap(text => parse(text) ?? [])
  const isAnyDueByStamp = records.some(r => isQuietAt(r, now) && archiveDay(r, now, false) !== null)
  const self = isAnyDueByStamp ? await $.session.id().catch(() => undefined) : undefined
  const processes = isAnyDueByStamp ? await processesAt(h, now, { asker: self ?? null, stamped: stampedIn(records, now) }) : NOT_LOOKED
  const isLive = (r: SessionsRecord) => (r.sessionId === self ? isGoneOnWithAt : isOpenAt)(r, now, processes)
  const damaged: string[] = []
  const moves = new Map<string, string[]>()
  for (const name of names) {
    const path = `${dir}/${name}`
    if (!texts.has(path)) continue
    const r = parse(texts.get(path))
    if (r) {
      const day = archiveDay(r, now, isLive(r))
      if (day) moves.set(day, [...(moves.get(day) ?? []), path])
      continue
    }
    let changedAt: number
    try {
      changedAt = (await $.fs.stat(path)).mtimeMs
    } catch {
      continue
    }
    if (now - changedAt <= KEEP_MS) continue
    const rm = await $.process.run(['rm', '-f', path], { timeoutMs: 10_000 }).catch(() => undefined)
    if (rm?.exitCode === 0) damaged.push(name)
  }
  if (damaged.length) $.ui.log(`Session registry deleted ${damaged.length === 1 ? 'a damaged record' : `${damaged.length} damaged records`} older than ${KEEP_MS / DAY_MS} days: ${damaged.join(', ')}.`)

  const arch = archiveOf(h)
  const archived: string[] = []
  for (const [day, paths] of moves) {
    const to = `${arch}/${day}`
    const made = await $.process.run(['mkdir', '-p', to], { timeoutMs: 10_000 }).catch(() => undefined)
    if (made?.exitCode !== 0) {
      $.ui.log(`session-registry: could not make the archive folder ${to}, so ${paths.length} ended records stay in the sessions folder: ${made?.stderr.trim() ?? 'mkdir did not run'}`, { to: 'debug' })
      continue
    }
    for (let i = 0; i < paths.length; i += MOVE_BATCH) {
      const batch = paths.slice(i, i + MOVE_BATCH)
      const mv = await $.process
        .run(['mv', '-f', ...batch, `${to}/`], { timeoutMs: 10_000 })
        .catch((err: unknown) => ({ exitCode: -1, stderr: err instanceof Error ? err.message : String(err) }))
      // A record another session starting at the same moment moved first is not there to move.
      if (mv.exitCode !== 0) $.ui.log(`session-registry: moving ended records to ${to} did not all go: ${mv.stderr.trim()}`, { to: 'debug' })
      archived.push(...batch.map(p => `${to}/${p.slice(dir.length + 1)}`))
    }
  }
  const back = await readWithin(after, p => $.fs.read(p), archived)
  for (const [path, text] of back) {
    const r = parse(text)
    if (!r || archiveDay(r, now, isLive(r)) !== null) continue
    const put = await $.process.run(['mv', '-n', path, `${dir}/${path.split('/').pop()}`], { timeoutMs: 10_000 }).catch(() => undefined)
    if (put?.exitCode !== 0) $.ui.log(`session-registry: could not put the live record ${path} back in the sessions folder: ${put?.stderr.trim() ?? 'mv did not run'}`, { to: 'debug' })
  }

  let days: Listing[] = []
  try {
    days = await $.fs.list(arch)
  } catch {
    // No archive yet.
  }
  for (const d of days) {
    if (d.kind !== 'dir' || !DAY_NAME.test(d.name)) continue
    const dayEnd = Date.parse(`${d.name}T00:00:00Z`) + DAY_MS
    if (!Number.isFinite(dayEnd) || now - dayEnd <= KEEP_MS) continue
    const rm = await $.process.run(['rm', '-rf', `${arch}/${d.name}`], { timeoutMs: 10_000 }).catch(() => undefined)
    if (rm?.exitCode !== 0) $.ui.log(`session-registry: could not remove the archive folder ${arch}/${d.name}: ${rm?.stderr.trim() ?? 'rm did not run'}`, { to: 'debug' })
  }
}

export const register: Register = on => {
  on('engine.create', async ($, e, next) => {
    const built = await next(e)
    persist = async () => {
      if (!rec || !home) return
      const dir = dirOf(home)
      const tmp = `${dir}/.${rec.sessionId}.json.tmp`
      await built.fs.write(tmp, JSON.stringify(rec))
      // Bounded under a noun's 10 s, since this runs inside engine.create's code (#802); a run cut off
      // is said like any other failed save.
      const mv = await built.process
        .run(['mv', '-f', tmp, `${dir}/${rec.sessionId}.json`], { timeoutMs: 5_000 })
        .catch((err: unknown) => ({ exitCode: -1, stderr: err instanceof Error ? err.message : String(err) }))
      if (mv.exitCode !== 0) built.ui.log(`session-registry: could not save this session's record: ${mv.stderr.trim()}`, { to: 'debug' })
    }
    lookAtProcesses = h =>
      processesIn(
        {
          list: d => built.fs.list(d),
          read: p => built.fs.read(p),
          exists: p => built.fs.exists(p),
          run: argv => built.process.run(argv, { timeoutMs: PS_MS }),
          clock: { after: (ms, fn) => built.clock.after(ms, fn) },
        },
        processRecordsOf(h),
      )
    sayUnread = why => {
      if (why !== null && !toldUnread)
        built.ui.log(
          `session-registry: which quiet sessions are still running could not be told (${why}), so until it can, a session silent for over ${DEAD_MS / 60_000} minutes that did not close cleanly counts as open and its record is not archived.`,
          { to: 'debug' },
        )
      toldUnread = why !== null
    }
    // Runs inside the queue. `always` is the beat's and the command's, which look whether or
    // not a session end was seen; any other caller looks only after a /clear or a resume (above).
    roll = async (always, afterCommand = false) => {
      if (!rec || (!always && !expectNew)) return 'same'
      let id: string
      try {
        id = await built.session.id()
      } catch (err) {
        if (!toldNoId) {
          toldNoId = true
          built.ui.log(
            `session-registry: could not read this session's id (${err instanceof Error ? err.message : String(err)}). Until it can, writes made since a /clear or a resume are held for the record it names, and the beat keeps to the record of ${rec.sessionId}.`,
            { to: 'debug' },
          )
        }
        return 'unread'
      }
      toldNoId = false
      // Whether Claude Code had switched the id by the time the /clear's (or /resume's) command had
      // run, said in the debug log on every such look. This line is the measurement cited above
      // expectNew (#751 item 1), and keeps showing should a later Claude Code reverse the order.
      if (afterCommand && expectNew && ended) {
        built.ui.log(
          `session-registry: once the /${ended.reason} had run, the session id read ${id}; session.end had closed ${ended.id}, so the id had ${id === ended.id ? 'not changed' : 'already switched'}.`,
          { to: 'debug' },
        )
      }
      if (id === rec.sessionId) {
        // Only a settling look (the command's or the beat's) reopens a record a session end
        // closed and whose id kept (#751): a resume of this same session goes on under it, so every
        // reader must count it open. A read or a write during the /clear can see the old id before
        // the switch, so its look never does.
        let reopened = false
        if (always && expectNew) {
          expectNew = false
          if (rec.closedAt !== null) {
            rec.closedAt = null
            reopened = true
          }
        }
        return release(rec) || reopened ? 'held' : 'same'
      }
      expectNew = false
      // The conversation under the old id is over: a record still open (reopened by a look that came
      // before the switch, or one whose end was never seen) is closed before the new one is made.
      if (rec.closedAt === null) {
        rec.closedAt = await built.clock.now()
        await persist?.()
      }
      const cwd = rec.cwd
      rec = blank(id, cwd, await built.clock.now(), rootOf(await built.process.run(['git', '-C', cwd, ...topLevel], { timeoutMs: 5_000 }).catch(() => undefined)))
      release(rec)
      return 'new'
    }
    takeUp = async make => {
      if (rec) return { id: rec.sessionId, took: false }
      let id: string
      try {
        id = await built.session.id()
      } catch (err) {
        if (!toldNoId) {
          toldNoId = true
          built.ui.log(
            `session-registry: could not read this session's id (${errText(err)}), and this load of the mod holds no record of the session (its start has not finished, or failed). Until the id reads, a list is refused and what other mods write is held for the record it names.`,
            { to: 'debug' },
          )
        }
        return { unread: `Claude Code gave no session id: ${errText(err)}` }
      }
      if (typeof id !== 'string' || !id) return { unread: 'Claude Code gave an empty session id' }
      toldNoId = false
      home ??= await built.env.get('HOME').catch(() => undefined)
      if (!home) return { id, took: false }
      const now = await built.clock.now()
      const own = `${dirOf(home)}/${id}.json`
      let text: string | undefined
      if (SESSION_ID.test(id)) {
        try {
          text = await built.fs.read(own)
        } catch (err) {
          // A record that is there and could not be read may be this session's, still open, so no
          // new one is written over it: the caller is named, and a write is held for the next look.
          if (await built.fs.exists(own).catch(() => true)) {
            if (!toldNoRead) {
              toldNoRead = true
              built.ui.log(`session-registry: this session's record ${own} is there and could not be read (${errText(err)}), so it is neither gone on with nor replaced; what other mods write is held until it reads.`, { to: 'debug' })
            }
            return { id, took: false }
          }
        }
      }
      toldNoRead = false
      const kept = await keptOf(text, id, home, now)
      if (kept) {
        kept.lastSeen = now
        rec = kept
      } else if (make) {
        let cwd: string
        try {
          cwd = await built.session.cwd()
        } catch (err) {
          built.ui.log(`session-registry: could not make this session's record, since the folder it works in could not be read (${errText(err)}); what other mods write is held until it can.`, { to: 'debug' })
          return { id, took: false }
        }
        await built.process.run(['mkdir', '-p', dirOf(home)], { timeoutMs: 5_000 }).catch(() => undefined)
        rec = blank(id, cwd, now, rootOf(await built.process.run(['git', '-C', cwd, ...topLevel], { timeoutMs: 5_000 }).catch(() => undefined)))
        guessed = true
      } else return { id, took: false }
      expectNew = false
      release(rec)
      if (!beating) {
        built.clock.every(BEAT_MS, () => beat(() => built.clock.now()))
        beating = true
      }
      return { id, took: true }
    }
    // Whose call a list is, for an answer that always says (#4476): the session whose record this
    // module holds, else the one Claude Code names. Where neither can say, the list refuses by
    // throwing, which every reader already treats as a list it could not get. It never answers
    // with no session named: a reader that leaves itself out by this id would then take this
    // session's own record for another's (#4383).
    const asker = async (): Promise<string> => {
      const asked: Asked = rec?.sessionId
        ? { id: rec.sessionId, took: false }
        : rec
          ? { unread: 'Claude Code gave an empty session id' }
          : await enqueue(async () => (await takeUp?.(false)) ?? { unread: 'the mod has not been set up' })
      if ('unread' in asked) throw new Error(`session-registry cannot say which session is asking, so it gives no list: ${asked.unread}`)
      // The record just taken up is stamped as seen on disk too, so it does not read closed to
      // other sessions before the first beat.
      if (asked.took) await save().catch((err: unknown) => built.ui.log(`session-registry: could not save this session's record: ${errText(err)}`, { to: 'debug' }))
      return asked.id
    }
    // Where a session's transcript is, only if that file is really there: in the folder for the
    // directory it started in, else wherever a file named by its id is. Never a guessed path, so a
    // reader can say the transcript was not found rather than fail to read one that never existed.
    // A check or a search that fails is no answer (#1636): under a load average past 100 one did,
    // and was read as no file, so /sleep told Dan a session with a /goal had none. Such a lookup
    // gives `unread`, naming each failure, and is never remembered as a miss, so the next read looks again.
    // `early` holds the looks the list began before the records were read (#3673), by path: the
    // first look at such a path takes that answer, asked in this same list, rather than ask again.
    const transcriptOf = async (h: string, r: SessionsRecord, now: number, early?: Map<string, Promise<boolean>>): Promise<{ path: string | null; unread?: string }> => {
      if (!SESSION_ID.test(r.sessionId)) return { path: null }
      const failures: string[] = []
      // Where its folder's spelling puts it: named outright for an ordinary folder, and for one past
      // 200 characters only by listing the folders that begin the same way (#1725), so that listing
      // is made only once the places already known have missed.
      const spelled = async (): Promise<string[]> => {
        try {
          return await transcriptPlaces(d => built.fs.list(d), projectsOf(h), r.cwd, r.sessionId)
        } catch (err) {
          failures.push(`the folders under ${projectsOf(h)} could not be listed (${errText(err)})`)
          return []
        }
      }
      for (const p of [found.get(r.sessionId), r.transcriptPath, spelled]) {
        for (const q of typeof p === 'function' ? await p() : [p]) {
          if (!q) continue
          let there = false
          try {
            const begun = early?.get(q)
            early?.delete(q)
            there = await (begun ?? built.fs.exists(q))
          } catch (err) {
            failures.push(`whether ${q} is there could not be checked (${errText(err)})`)
          }
          if (there) {
            remember(found, r.sessionId, q, CACHE_MAX)
            return { path: q }
          }
        }
      }
      const last = missed.get(r.sessionId)
      if (!failures.length && last !== undefined && now - last < SEARCH_AGAIN_MS) return { path: null }
      const name = `${r.sessionId}.jsonl`
      try {
        const f = await built.process.run(['find', projectsOf(h), '-maxdepth', '2', '-name', name], { timeoutMs: 5_000 })
        // find exits 1 when a folder it passes cannot be read, and still prints what it found.
        const p = f.stdout.split('\n').map(l => l.trim()).find(Boolean)
        if (p) {
          remember(found, r.sessionId, p, CACHE_MAX)
          missed.delete(r.sessionId)
          return { path: p }
        }
        if (f.exitCode !== 0) failures.push(`the search for ${name} failed (${f.stderr.trim() || `find exited ${f.exitCode}`})`)
      } catch (err) {
        // Refused, which is how a search cut off at its timeout reaches a mod.
        failures.push(`the search for ${name} failed (${errText(err)})`)
      }
      if (failures.length) return { path: null, unread: failures.join('; ') }
      remember(missed, r.sessionId, now, CACHE_MAX)
      return { path: null }
    }
    const sessions: Sessions = {
      list: async (): Promise<SessionsList> => {
        // After a /clear, this session is the new conversation from the first read (#735).
        if (expectNew) await catchUp(false)
        const isTakingUp = rec === undefined
        let stopped = false
        let timer: { cancel: () => void } | undefined
        const sinceFirstAsked = new Promise<'expired'>(resolve => {
          timer = built.clock.after(LIST_MS, () => {
            stopped = true
            resolve('expired')
          })
        })
        const asked = await Promise.race([asker().then(selfId => ({ selfId })), sinceFirstAsked]).catch((err: unknown) => {
          timer?.cancel()
          throw err
        })
        if (asked === 'expired')
          throw new Error(`session-registry could not go on with this session's own record within ${LIST_MS / 1000} seconds, so it gives no list`)
        const h = home ?? (await built.env.get('HOME'))
        const out: SessionsList = { open: [], closed: [], unreadable: [], selfId: asked.selfId }
        if (!h) {
          timer?.cancel()
          out.unreadable.push('the sessions folder (HOME is not set)')
          return out
        }
        const now = await built.clock.now()
        const dir = dirOf(h)
        const listingFailures: string[] = []
        let entries: Listing[] | null = null
        try {
          entries = await built.fs.list(dir)
        } catch (err) {
          listingFailures.push(whyOf(err))
        }
        const firstFailed = entries === null
        if (!entries) {
          if (stopped)
            throw new Error(
              `session-registry's first listing of the sessions folder failed (${listingFailures[0]}) and left none of the list's ${LIST_MS / 1000} seconds to list it again, so it cannot say which sessions are open`,
            )
          const second = built.fs.list(dir).then(
            (got): Listing[] | null => got,
            (err: unknown) => {
              listingFailures.push(whyOf(err))
              return null
            },
          )
          const got = await Promise.race([second, sinceFirstAsked])
          if (got === 'expired')
            throw new Error(
              `session-registry listed the sessions folder again after a first listing failed (${listingFailures[0]}), and the second did not answer before the list's ${LIST_MS / 1000} seconds were up, so it cannot say which sessions are open`,
            )
          if (!got) {
            timer?.cancel()
            out.unreadable.push(`the sessions folder (listed twice: ${[...new Set(listingFailures)].join(', then ')})`)
            return out
          }
          built.ui.log(`session-registry: the first listing of the sessions folder failed (${listingFailures[0]}), and the second answered`, { to: 'debug' })
          entries = got
        }
        const files = recordsIn(entries)
        const texts = new Map<string, string | undefined>()
        const toRead: string[] = []
        // #3673: every question a list asks is put to Claude Code's main thread, which every agent of
        // the session shares, and Claude Code ends the whole list at 10 seconds. Asked one after
        // another, each waits its own turn there, and on a busy session that alone outran the 10
        // seconds: 26 calls the collision guard refused on the personal MacBook, 2026-11-20 to
        // 2026-11-27, while 59 of 82 quick calls around them took 5 seconds or more. So the looks for
        // the open sessions' transcripts no longer wait for every record to be read. Begun here, by
        // path, before the reads: for each record about to be read whose session an earlier list in
        // this process found a transcript for, whether that file is still there. Only the look is
        // early. Whether the session is open, and where else its transcript may be, are still judged
        // from the record once it is read. A look nobody needs (the record turned out closed, say) is
        // still asked; only its answer is ignored. So a remembered transcript's presence is judged as
        // of the start of the list: one deleted while the records are read is handed on as there, where
        // a look after the reads said none, and the next list says none. This saves a step only when
        // every open session's transcript is remembered: one that is not, and the first list after a
        // start, still look after the reads.
        const early = new Map<string, Promise<boolean>>()
        let untimed = false
        for (const ent of files) {
          const isTimed = typeof ent.size === 'number' && typeof ent.mtimeMs === 'number' && ent.mtimeMs > 0
          if (!isTimed) untimed = true
          const was = seen.get(ent.name)
          const r = isTimed && was && was.size === ent.size && was.mtimeMs === ent.mtimeMs ? parse(was.text) : null
          if (r && !isStampedAt(r, now)) texts.set(ent.name, was?.text)
          else {
            toRead.push(ent.name)
            const last = was ? parse(was.text) : null
            const at = last && SESSION_ID.test(last.sessionId) ? found.get(last.sessionId) : undefined
            if (at !== undefined && !early.has(at)) {
              const look = built.fs.exists(at)
              // Its failure is said by the reader that takes it; one nobody takes is not an error.
              look.catch(() => undefined)
              early.set(at, look)
            }
          }
        }
        if (untimed && !toldUntimed) {
          toldUntimed = true
          built.ui.log('session-registry: the sessions folder listing gave no modification times, so every record is read on every list', { to: 'debug' })
        }
        const listed = new Set(files.map(e => e.name))
        for (const name of seen.keys()) if (!listed.has(name)) seen.delete(name)

        let read = 0
        let isLooking = false
        const expired = firstFailed || isTakingUp
          ? sinceFirstAsked
          : new Promise<'expired'>(resolve => {
              timer?.cancel()
              stopped = false
              timer = built.clock.after(LIST_MS, () => {
                stopped = true
                resolve('expired')
              })
            })
        const work = (async () => {
          const got = await readMany(p => built.fs.read(p).finally(() => void read++), toRead.map(n => `${dir}/${n}`), () => stopped)
          for (const ent of files) {
            const path = `${dir}/${ent.name}`
            if (!got.has(path)) continue
            const text = got.get(path)
            // A record moved out between the listing and its read (the archive, at another session's
            // start) is no longer a session here; one still there that cannot be read is named.
            if (text === undefined && !(await built.fs.exists(path).catch(() => true))) continue
            texts.set(ent.name, text)
            if (text !== undefined && typeof ent.size === 'number' && typeof ent.mtimeMs === 'number' && ent.mtimeMs > 0)
              seen.set(ent.name, { size: ent.size, mtimeMs: ent.mtimeMs, text })
          }
          if (stopped) return
          const open: SessionsRecord[] = []
          const records: SessionsRecord[] = []
          for (const ent of files) {
            if (!texts.has(ent.name)) continue
            const r = parse(texts.get(ent.name))
            if (r) records.push(r)
            else out.unreadable.push(ent.name)
          }
          isLooking = records.some(r => isQuietAt(r, now))
          const processes = isLooking ? await processesAt(h, now, { asker: asked.selfId, stamped: stampedIn(records, now) }) : NOT_LOOKED
          if (stopped) return
          isLooking = false
          for (const r of records) (isOpenAt(r, now, processes) ? open : out.closed).push(r)
          await Promise.all(
            open.map(async r => {
              const t = await transcriptOf(h, r, now, early)
              r.transcriptPath = t.path
              if (t.unread !== undefined) r.transcriptUnread = t.unread
              else delete r.transcriptUnread
            }),
          )
          out.open.push(...open)
        })()
        work.catch(() => undefined)
        const settled = await Promise.race([work.then(() => 'done' as const), expired]).finally(() => timer?.cancel())
        if (settled === 'expired') {
          const had = files.length - toRead.length + read
          throw new Error(
            had < files.length
              ? `session-registry read ${had} of ${files.length} session records within ${LIST_MS / 1000} seconds, so it cannot say which sessions are open`
              : `session-registry read all ${files.length} session records but could not ${isLooking ? 'tell which quiet sessions are still running' : "find the open sessions' transcripts"} within ${LIST_MS / 1000} seconds`,
          )
        }
        return out
      },
      noteEdit: ({ path }) => save({ edit: path }),
      setExtra: ({ key, value }) => save({ key, value }),
    }
    return { ...built, sessions }
  })

  on('session.start', async ($, e, next) => {
    // A start fired again on a module that already held a record, never a fresh load of the mod.
    const restarted = rec !== undefined
    home = await $.env.get('HOME')
    if (home) {
      const homeAtStart = home
      const dir = dirOf(homeAtStart)
      await $.process.run(['mkdir', '-p', dir])
      await prune($, home, await $.clock.now())
      const id = await $.session.id()
      await enqueue(async () => {
        const now = await $.clock.now()
        if (rec && rec.sessionId === id && rec.closedAt === null) {
          if (guessed) {
            const at = await fresh($, id, e.cwd)
            rec.cwd = at.cwd
            rec.repoRoot = at.repoRoot
          }
        } else {
          const own = `${dir}/${id}.json`
          const text = SESSION_ID.test(id) && (await $.fs.exists(own).catch(() => false)) ? await $.fs.read(own).catch(() => undefined) : undefined
          rec = (await keptOf(text, id, homeAtStart, now)) ?? (await fresh($, id, e.cwd))
        }
        rec.lastSeen = now
        guessed = false
        expectNew = false
        // A write held from before a start fired again has no record of its own to go on. One held
        // because this load of the mod had no record yet and could not read the id is this session's.
        if (restarted) held = undefined
        else release(rec)
      })
      await save()
      if (!beating) {
        beating = true
        $.clock.every(BEAT_MS, () => beat(() => $.clock.now()))
      }
      if (e.isInteractive && !isOwnLookedFor) {
        isOwnLookedFor = true
        const lookForOwn = async (looksLeft: number, misses: number): Promise<void> => {
          const id = await $.session.id()
          const processes = await lookAtProcesses?.(homeAtStart)
          if (!processes || processes.running.has(id)) return
          const why = whyUnrecorded(processes, processRecordsOf(homeAtStart))
          if (why === null) return lookAgain(looksLeft - 1, misses)
          if (misses + 1 < OWN_MISSES) return lookAgain(looksLeft - 1, misses + 1)
          if (rec?.extra[OWN_KEY] !== undefined) return
          $.ui.log(
            `Claude Code's own records of running sessions do not show this one (${why}). An update of Claude Code may have changed them. Until they show it, a session that has gone quiet cannot be told from one that ended, so its worktrees and issue claims are kept, and sleep mode hands out no new issues. If the next new session says this too, ask it to file an issue on claude-config.`,
          )
          await save({ key: OWN_KEY, value: { saidUnrecorded: true } }).catch((err: unknown) =>
            $.ui.log(`session-registry: that this session was told its process record is missing could not be saved, so it may be told again: ${errText(err)}`, { to: 'debug' }),
          )
        }
        const lookAgain = (looksLeft: number, misses: number): void => {
          if (looksLeft <= 0) return
          $.clock.after(OWN_LOOK_MS, () => {
            lookForOwn(looksLeft, misses).catch((err: unknown) => $.ui.log(`session-registry: whether Claude Code's process records show this session could not be asked: ${errText(err)}`, { to: 'debug' }))
          })
        }
        lookAgain(OWN_LOOKS, 0)
      }
    } else {
      $.ui.log("Session registry couldn't find the home folder, so other mods can't see this session.")
    }
    return next(e)
  })

  on('session.end', async ($, e, next) => {
    const now = await $.clock.now()
    // Closed without looking for a new id, since this is the old conversation's last write; only
    // after it may the next one make the new conversation's record (#735).
    await enqueue(async () => {
      if (!rec || !persist || rec.sessionId !== e.sessionId) return
      rec.closedAt = now
      await persist()
    })
    if (e.reason === 'clear' || e.reason === 'resume') {
      expectNew = true
      ended = { id: e.sessionId, reason: e.reason }
    }
    return next(e)
  })

  // Once a /clear or a /resume has run, the new conversation's record is made (#735), looked for
  // even when a read during it already found the old id (#739). The look is the command's own, never
  // the classic SessionStart that announces the new conversation: Claude Code's built-in security
  // default, seated outermost on a Team or Enterprise organization (both Macs), sends every classic
  // hook event past the plugins a person installs, so that hook never ran (#751, measured on a real
  // /clear 2026-10-06). The session ends inside the command, so by the time it has run session.end
  // has said whether a new id is on the way.
  on('command.run', { command: ['clear', 'resume'] }, async ($, e, next) => {
    const result = await next(e)
    if (expectNew) await catchUp(true, true)
    return result
  })
}
