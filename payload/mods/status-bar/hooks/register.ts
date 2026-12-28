import type { EngineInterface, Register } from 'claude-code'
import { cutOwn } from './mod-kit/hold.ts'
import type { StatusBar, StatusBarAccount, StatusBarFacts, StatusBarFollowUp, StatusBarMode } from '../types/index.d.ts'
import { CACHE_WARN_MS, checksOf, compactLines, lookParts, unpushedOf } from './facts.ts'
import type { Job, PrReading, QuietAgent, RollupEntry, UnpushedReading } from './facts.ts'
import { errorText, missingOf, skewNews } from './mod-kit/skew.ts'
import { whileHeld } from './mod-kit/held.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
import { answeredLook, failedLook, nextWaitMs, pollLib, takeLook, type Poll } from './mod-kit/ghpoll.ts'

// The status bar (#610), settled with Dan on 2026-10-04 (docs/mods-design.md "Status bar (#610)").
//
// Two surfaces, because a probe showed a mod's own status line is drawn as an amber warning notice:
// - the always-shown facts stay on the classic status line under the prompt, drawn by
//   statusline.sh beside this file, which reads what only this mod knows (when the prompt cache
//   goes cold) from one small file per session that this mod writes;
// - what needs a look (a scope mode, a failing or running PR, jobs, unpushed commits) is the
//   line in the band above the prompt, amber with work only going along in lavender, and the Compact row under it, both published through
//   mod-kit, which draws the band once for every mod.

const MIN = 60_000
const HOUR = 60 * MIN
// The prompt cache lives an hour from the last request (the spec's "1 hour prompt cache").
const CACHE_MS = HOUR
// How often git, the PR and the jobs are read again, and the cache warning is checked.
const TICK_MS = MIN
// How often GitHub is asked about the branch's PR when nothing on it is moving: no PR, or one whose
// checks have finished (#1014). Each ask spends a point of the GraphQL allowance every session on
// the Mac shares, 5,000 an hour, and asking every tick cost each open session 60 points an hour
// whether or not anything could change; on 2026-10-09 the open sessions' status bars were about a fifth of
// this Mac's measured spend. Running checks are still read every tick, and a turn's end always asks
// (it may have pushed or opened a PR), so what waits up to this long is only a change made from
// outside the session: a PR opened, merged or re-run elsewhere.
const PR_IDLE_MS = 10 * MIN
const MODES: readonly StatusBarMode[] = ['ASLEEP', 'AWAKE HERE', 'NO BUILD', 'WINDING DOWN', 'AWAY']
const SESSION_ID = /^[A-Za-z0-9-]+$/
const MOD = 'status-bar'

const modesRef = { plugin: 'status-bar', key: 'modes' } as const
const cacheRef = { plugin: 'status-bar', key: 'cacheExpiresAt' } as const
const accountRef = { plugin: 'status-bar', key: 'account' } as const

/** The job watcher's noun (#611) as its contract will be; it may not be loaded at all. */
type Jobs = { list: () => Promise<Job[]>; agents?: () => Promise<QuietAgent[]> }

let home: string | undefined
let startCwd = ''
let ticking = false
let interactive = false
// One reading at a time: a slow gh must not let the next tick start a second one beside it.
let reading = false
let pr: PrReading | null = null
// When GitHub last ANSWERED about the PR (#1014). An ask that fails sets nothing, so after a failed
// ask (idle or a turn end's forced one) the next comes at the first tick at least PR_IDLE_MS after
// the last ANSWER: the very next tick when that much has already passed, and otherwise once it
// has, or on every tick while that answer had checks running (prDue). Until then the band keeps
// that answer marked stale with its age (L682), never blank.
let prAskedAt: number | undefined
let unpushed: UnpushedReading | null = null
let unpushedNoted = false
let jobs: Job[] = []
let jobsNoted = false
// The job watcher is loaded and its list could not be read (#1727): said on the band, never shown as
// no jobs (L10). A watcher not loaded, or one whose copy lacks list (#1281), is not this.
let jobsUnreadable = false
let agents: QuietAgent[] = []
let agentsNoted = false
let context: number | undefined
// The same reading's size in tokens, which whether compacting saves anything is judged on (#1596):
// the reading's own figure, or its share of its window when it carries none.
let contextTokens: number | undefined
const tokensOf = (c: { tokens?: number; window?: number; percent?: number }): number | undefined =>
  typeof c.tokens === 'number' ? c.tokens : typeof c.percent === 'number' && typeof c.window === 'number' ? (c.percent * c.window) / 100 : undefined
// Set by a compaction of this conversation that ran, and cleared by the next measure carrying a
// context figure: until then usage() may answer the conversation the compaction replaced, so its
// reading is not taken (#1421).
let usageStale = false
let toastedFor: number | null = null
let shownLook = ''
let shownCompact = ''
let writtenId: string | undefined
let toldSave = false
// Whether a main turn is running: from the turn's start to its end. Every request it makes keeps
// the cache warm, so the cache warning and the cache row wait for it to end (#697).
let turnRunning = false
// A Compact pressed while a turn ran, to run when it ends (#1278); cleared by Cancel or by running.
let compactQueued = false
// #1703: both are session facts, kept in $.state, which the engine holds for the session across a
// hot reload of the mod. A reload in the middle of a turn read it as over, so a Compact pressed then
// was sent to a turn that refused it, and one queued before the reload never ran. The two variables
// above are this module's cache of them: filled from $.state at each session start, and each change
// written through. A write that fails is logged; the cache still holds the change for this module.
const turnRef = { plugin: 'status-bar', key: 'turnRunning' } as const
const queuedRef = { plugin: 'status-bar', key: 'compactQueued' } as const
// What $.state is known to hold of each, apart from what this module holds: the module takes a change
// at once, and a write that failed is tried again at the next change to the same value, rather than
// read as written (push review of PR for #1703).
let keptTurn: boolean | undefined
let keptQueued: boolean | undefined
const setTurnRunning = async ($: EngineInterface, value: boolean) => {
  turnRunning = value
  if (keptTurn === value) return
  try {
    await $.state.set(turnRef, value)
    keptTurn = value
  } catch (err) {
    $.ui.log(`status-bar: could not record that the turn ${value ? 'started' : 'ended'}: ${msg(err)}`, { to: 'debug' })
  }
}
const setCompactQueued = async ($: EngineInterface, value: boolean) => {
  compactQueued = value
  if (keptQueued === value) return
  try {
    await $.state.set(queuedRef, value)
    keptQueued = value
  } catch (err) {
    $.ui.log(`status-bar: could not record that a Compact is ${value ? 'queued' : 'no longer queued'}: ${msg(err)}`, { to: 'debug' })
  }
}
// #2082: the handoff note of a Compact the session queued itself, so that once it has run the session
// is told to read the note and carry on; null for one Dan pressed, or none queued. Set by the compact
// tool, and kept in $.state, which outlives a reload of this mod, until the prompt is sent or its
// failure said: a reload in the middle of the compaction cancels every wait of the copy that started
// it (the engine's types: "a hot reload of the plugin cancels its pending waits with the old
// environment"), so whichever copy runs once the compaction has ended sends it. `ranAt` is when the
// turn's end started its Compact (null while still queued), and `compacted` whether a compaction of
// this conversation was heard to end since. A plain string, as the copy before this kept it, is a
// note still queued.
const followUpRef = { plugin: 'status-bar', key: 'compactFollowUp' } as const
let followUp: StatusBarFollowUp | null = null
const followUpOf = (v: unknown): StatusBarFollowUp | null => {
  if (typeof v === 'string') return { note: v, ranAt: null, compacted: false }
  if (v === null || typeof v !== 'object') return null
  const f = v as Partial<StatusBarFollowUp>
  if (typeof f.note !== 'string') return null
  return { note: f.note, ranAt: typeof f.ranAt === 'number' ? f.ranAt : null, compacted: f.compacted === true }
}
const armed = (f: StatusBarFollowUp | null): f is StatusBarFollowUp & { ranAt: number } => f !== null && f.ranAt !== null
const SEND_AFTER_MS = 10_000
const GIVE_UP_MS = 10 * MIN
const GAVE_UP =
  'The Compact the session queued did not say it finished within 10 minutes, so the session was not told to carry on: type "carry on" to start it again.'
const setFollowUp = async ($: EngineInterface, value: StatusBarFollowUp | null): Promise<boolean> => {
  followUp = value
  try {
    await $.state.set(followUpRef, value)
    return true
  } catch (err) {
    $.ui.log(`status-bar: could not record whether the session is to carry on after its Compact: ${msg(err)}`, { to: 'debug' })
    return false
  }
}
const claimFollowUp = async ($: EngineInterface, ready: (f: StatusBarFollowUp) => boolean): Promise<StatusBarFollowUp | null> => {
  const held = await $.state.get(followUpRef)
  const f = followUpOf(held.value)
  if (f === null || !ready(f)) return null
  const r = await $.state.set(followUpRef, null, { ifVersion: held.version })
  if (!r.isSet) return null
  followUp = null
  return f
}
const markCompacted = async ($: EngineInterface): Promise<boolean> => {
  const held = await $.state.get(followUpRef)
  const f = followUpOf(held.value)
  if (!armed(f) || f.compacted) return false
  const next: StatusBarFollowUp = { ...f, compacted: true }
  const r = await $.state.set(followUpRef, next, { ifVersion: held.version })
  if (r.isSet) followUp = next
  return r.isSet
}
const sendFollowUp = async ($: EngineInterface, ready: (f: StatusBarFollowUp) => boolean) => {
  let f: StatusBarFollowUp | null
  try {
    f = await claimFollowUp($, ready)
  } catch (err) {
    $.ui.toast(`Compacted, but the session could not be told to carry on (${msg(err).trim().replace(/\.+$/, '')}): type "carry on" to start it again.`)
    return
  }
  if (f !== null) await carryOn($, f.note)
}
const giveUp = async ($: EngineInterface, ranAt: number) => {
  let f: StatusBarFollowUp | null
  try {
    f = await claimFollowUp($, g => g.ranAt === ranAt)
  } catch (err) {
    $.ui.log(`status-bar: could not read whether the session's Compact finished: ${msg(err)}`, { to: 'debug' })
    $.ui.toast(GAVE_UP)
    return
  }
  if (f === null) return
  if (f.compacted) await carryOn($, f.note)
  else $.ui.toast(GAVE_UP)
}
const giveUpLater = ($: EngineInterface, ranAt: number, now: number) => {
  $.clock.after(Math.max(0, ranAt + GIVE_UP_MS - now), () => {
    void giveUp($, ranAt).catch(err => $.ui.log(`status-bar: ${msg(err)}`, { to: 'debug' }))
  })
}
const compactionEnded = async ($: EngineInterface) => {
  if (await markCompacted($)) {
    $.clock.after(SEND_AFTER_MS, () => {
      void sendFollowUp($, f => armed(f) && f.compacted).catch(err => $.ui.log(`status-bar: ${msg(err)}`, { to: 'debug' }))
    })
  }
}
// #2025: the tool a session calls once it has written its handoff note at the context line (#1960,
// hooks/lib/context_size.py, whose notice names it). It queues the same Compact the row's button
// queues while a turn runs, run when the turn ends. A model cannot type /compact itself. NOT YET
// enough for an unattended /goal run: measured on this Mac's transcripts (2026-11-01), a goal judged
// unmet goes on inside the same turn, with no turn end between one judgement and the next, so the
// queued Compact waits until the goal is met or stopped ($.session.compact rejects while a turn
// runs). Refused until
// the note is there, so a session never compacts away decisions it has not written down, and
// refused to a subagent, which hands back instead.
const COMPACT_TOOL = 'queue_compact'
// The note #1960's notice asks for: handoff.md in the session's notes folder, which a restart of the
// Mac cannot clear (#2490: on 2026-11-09 a restart emptied /private/tmp, and a scratchpad note with it).
const NOTES_ROOT = (h: string) => `${h}/.claude/state/session-notes`
const NOTE_NAME = 'handoff.md'
// A folder name in a note's path, never one that climbs out of the folder it names.
const plain = (part: string | undefined): part is string => part !== undefined && part !== '' && part !== '.' && part !== '..'
const NOTE_WHERE = `~/.claude/state/session-notes/<project>/<session>/${NOTE_NAME}`
// Where the note was kept before #2490, which a session mid stretch may still pass once.
const LEGACY_NOTE = /^(?:\/private)?\/tmp\/claude-\d+\/([^/]+)\/([^/]+)\/scratchpad\/handoff\.md$/
// A note older than this, or than the last compaction, belongs to an earlier stretch of the
// conversation, and the session at the line has decided more since.
const NOTE_FRESH_MS = HOUR
const compactedRef = { plugin: 'status-bar', key: 'compactedAt' } as const
const COMPACT_TOOL_SPEC = {
  name: COMPACT_TOOL,
  description:
    'Queues a Compact of this conversation that runs when this turn ends, the same as pressing Compact on the status bar (a /goal run is one turn until the goal is met or stopped). ' +
    `Call it at the context line, only after writing handoff.md in this session's notes folder, ${NOTE_WHERE} (the session start notice names it in full; never the scratchpad, which a restart of the Mac empties), with everything you have decided, and pass that file's absolute path as note. ` +
    'Refused until that note is there, not empty, and written since this conversation was last compacted and within the last hour. ' +
    'Main session only: a subagent writes the note and hands back instead.',
  inputSchema: {
    type: 'object',
    properties: { note: { type: 'string', description: `The absolute path of handoff.md in this session's notes folder, ${NOTE_WHERE}.` } },
    required: ['note'],
  },
} as const

// #2071: the names the note's path is taken under. note is the one the schema declares; handoff is
// the word this tool's own text uses for the note, and a session was measured passing the path
// under it (a claude-config transcript, 2026-11-02), then reading a refusal that named no parameter
// as a fault in the path. Either name's path is judged exactly as note's always was.
const NOTE_KEYS = ['note', 'handoff'] as const
const notePath = (e: Record<string, unknown>): { note: string } | { deny: string } => {
  const given = [...new Set(NOTE_KEYS.map(k => e[k]).filter((v): v is string => typeof v === 'string' && v.trim() !== '').map(v => v.trim()))]
  if (given.length > 1) return { deny: `Pass the handoff note's path once, as note: this call gave both ${given.join(' and ')}.` }
  const note = given[0]
  if (note === undefined) {
    // A blank note or handoff is no path, so it is not reported as one passed.
    const args = toolArgs(e)
    const others = Object.keys(args).filter(k => !(NOTE_KEYS as readonly string[]).includes(k) && args[k] !== undefined)
    return { deny: `Pass the absolute path of handoff.md in this session's notes folder as note, ${NOTE_WHERE}${others.length ? `: this call passed ${others.join(', ')}, and no note` : ''}.` }
  }
  if (!note.startsWith('/') || !note.endsWith(`/${NOTE_NAME}`)) return { deny: `The handoff note is handoff.md in this session's notes folder: pass its absolute path as note, ${NOTE_WHERE}, not ${note}.` }
  return { note }
}

// Where this session's note is kept: a note in its notes folder as given, or a note still in the
// scratchpad (before #2490) with the notes folder path it is carried to. Another session's note,
// or one anywhere else, is refused naming this session's.
const placeNote = async ($: EngineInterface, note: string): Promise<{ note: string; from?: string } | { deny: string }> => {
  if (!home) return { deny: 'The home folder is not known, so the notes folder for the handoff note cannot be found.' }
  const id = await $.session.id()
  const root = NOTES_ROOT(home)
  const mine = (key: string) => `${root}/${key}/${id}/${NOTE_NAME}`
  if (note.startsWith(`${root}/`)) {
    const parts = note.slice(root.length + 1).split('/')
    const [key, sess, name] = parts
    if (parts.length === 3 && name === NOTE_NAME && plain(key) && plain(sess)) {
      if (sess !== id) return { deny: `${note} is another session's handoff note: write this session's at ${mine(key)}.` }
      return { note }
    }
  }
  const legacy = LEGACY_NOTE.exec(note)
  const [, key, sess] = legacy ?? []
  if (plain(key) && plain(sess)) {
    if (sess !== id) return { deny: `${note} is another session's handoff note: write this session's at ${mine(key)}.` }
    const target = mine(key)
    const there = await $.fs.stat(target).then(() => true, () => false)
    if (there) return { deny: `A handoff note is already in the notes folder at ${target}, so ${note} was not copied over it: pass ${target} as note, after writing what you have decided in it.` }
    return { note: target, from: note }
  }
  return { deny: `The handoff note is handoff.md in this session's notes folder, ${NOTE_WHERE}, not ${note}.` }
}

// Why the compact tool will not queue a Compact for this call, or the note's path when it will. A
// note still in the scratchpad is copied into the notes folder first, once, and then used from there.
const compactRefusal = async ($: EngineInterface, e: Record<string, unknown>): Promise<{ note: string; from?: string } | { deny: string }> => {
  if (e.agentId !== undefined) return { deny: 'A subagent never compacts: write handoff.md in the working folder your brief names, then hand back, saying you stopped at the context line, so the main session gives the rest to a fresh agent.' }
  if (!interactive) return { deny: 'This session has no screen, so a queued Compact would never run here.' }
  const path = notePath(e)
  if ('deny' in path) return path
  const placed = await placeNote($, path.note)
  if ('deny' in placed) return placed
  const why = await noteRefusal($, placed.from ?? placed.note)
  if (why !== undefined) return { deny: why }
  if (placed.from === undefined) return placed
  const dir = placed.note.slice(0, placed.note.lastIndexOf('/'))
  const made = await $.process.run(['mkdir', '-p', dir]).catch(err => ({ exitCode: -1, stderr: msg(err) }))
  if (made.exitCode !== 0) return { deny: `The notes folder ${dir} could not be made (${String(made.stderr ?? '').trim() || `exit ${made.exitCode}`}), so ${placed.from} was not copied and no Compact was queued.` }
  try {
    await $.fs.write(placed.note, await $.fs.read(placed.from))
  } catch (err) {
    return { deny: `${placed.from} could not be copied to ${placed.note} (${msg(err)}), so no Compact was queued.` }
  }
  return placed
}

// Why the note at this path will not do: missing, unreadable, empty, or older than what has been decided.
const noteRefusal = async ($: EngineInterface, note: string): Promise<string | undefined> => {
  let st: { kind: string; size: number; mtimeMs: number }
  try {
    st = await $.fs.stat(note)
  } catch (err) {
    if (/ENOENT/.test(msg(err))) return `No handoff note at ${note}: write it there first, covering everything you have decided, then call this again.`
    return `The handoff note at ${note} could not be read (${msg(err)}), so no Compact was queued.`
  }
  if (st.kind !== 'file') return `${note} is not a file: write the handoff note there, then call this again.`
  if (st.size === 0) return `The handoff note at ${note} is empty: write what you have decided in it first, then call this again.`
  const compactedAt = (await $.state.get(compactedRef)).value
  if (typeof compactedAt === 'number' && st.mtimeMs < compactedAt) return `The handoff note at ${note} was written before this conversation was last compacted: write it again with what you have decided since, then call this again.`
  if (st.mtimeMs < (await $.clock.now()) - NOTE_FRESH_MS) return `The handoff note at ${note} was written more than an hour ago: write it again with what you have decided, then call this again.`
  return undefined
}

// The session has ended (not a /clear, after which it carries on): nothing writes its facts again.
let ended = false
let chain: Promise<unknown> = Promise.resolve()

const msg = (err: unknown) => String((err as Error)?.message ?? err)
const dirOf = (h: string) => `${h}/.claude/state/status-bar`
const serial = <T>(work: () => Promise<T>): Promise<T> => {
  const next = chain.then(work)
  chain = next.catch(() => undefined)
  return next
}

const isQuietAgent = (a: unknown): a is QuietAgent => {
  const o = a as QuietAgent
  return !!o && typeof o.name === 'string' && typeof o.quietMs === 'number'
}
const isJob = (j: unknown): j is Job => {
  const o = j as Job
  return !!o && typeof o.label === 'string' && typeof o.runMs === 'number' && typeof o.kept === 'boolean'
}

// The facts file is the status line's only source for the cache time, so one that cannot be saved
// is said, once a session, in the guards' note style: the status line then shows an old or unknown
// cache time (#697).
const cannotSave = ($: EngineInterface, why: string) => {
  if (toldSave) return
  toldSave = true
  $.ui.log(`Status bar couldn't save the cache time for the status line, so it may show it out of date: ${why}`)
}

// This session's facts for the status line script, written whole and moved into place so the
// script never reads half a file. After a /clear the session id changes, and the old file goes. A
// write that fails (an unwritable or full disk) is said, never thrown: nothing after it stops, not
// the refresh being armed at session start, the band, or a turn ending (#697).
const writeFacts = async ($: EngineInterface) => {
  if (!home) return
  try {
    const id = await $.session.id()
    if (!SESSION_ID.test(id)) return
    const cache = (await $.state.get(cacheRef)).value ?? null
    const account = (await $.state.get(accountRef)).value ?? null
    const facts: StatusBarFacts = { v: 1, sessionId: id, cacheExpiresAt: cache, account }
    const tmp = `${dirOf(home)}/.${id}.json.tmp`
    await $.fs.write(tmp, JSON.stringify(facts))
    const mv = await $.process.run(['mv', '-f', tmp, `${dirOf(home)}/${id}.json`])
    if (mv.exitCode !== 0) throw new Error(mv.stderr.trim() || `mv exited ${mv.exitCode}`)
    if (writtenId && writtenId !== id) await $.process.run(['rm', '-f', `${dirOf(home)}/${writtenId}.json`]).catch(() => undefined)
    writtenId = id
  } catch (err) {
    cannotSave($, msg(err))
  }
}

// The account this session runs on, the one its limits belong to (#815): the Mac's login as it
// stands at session start, read through mod-kit's one reader of the login file (#1205). Read then and
// not again here: every later change arrives as modkit.login, a /login in this session at once
// (#1200) and a login made elsewhere at the next prompt or re-read of the context (#1235), since
// Claude Code keeps one credential per Mac. No login at all (an API key) is an empty
// record; a file that cannot be read, or a mod-kit that cannot answer, is null, said as unknown,
// never as no login (L11).
const readAccount = async ($: EngineInterface): Promise<StatusBarAccount | null> => {
  try {
    const a = await $.modkit.account()
    return a ? { ...a } : null
  } catch (err) {
    $.ui.log(`status-bar: mod-kit could not read the login file, so the status line shows this session's account as unknown: ${msg(err)}`, { to: 'debug' })
    return null
  }
}

// The commits not pushed anywhere. No repository, no remote, or no commit yet is nothing to push:
// a reading of zero. Anything else git cannot answer (an error, a timeout) is no reading: never a
// zero, which would drop the commits off the line (L215, #697).
const countUnpushed = async ($: EngineInterface, root: string): Promise<{ count: number } | { unreadable: string }> => {
  try {
    const rem = await $.process.run(['git', '-C', root, 'remote'], { timeoutMs: 10_000 })
    if (rem.exitCode !== 0) {
      if (/not a git repository/i.test(rem.stderr)) return { count: 0 }
      return { unreadable: rem.stderr.trim() || `git remote exited ${rem.exitCode}` }
    }
    // No remote is nothing to push to: every commit would otherwise count as unpushed.
    if (!rem.stdout.trim()) return { count: 0 }
    const c = await $.process.run(['git', '-C', root, 'rev-list', '--count', 'HEAD', '--not', '--remotes'], { timeoutMs: 10_000 })
    if (c.exitCode === 0) {
      const n = unpushedOf(c.stdout)
      return n === undefined ? { unreadable: `git gave no count (${c.stdout.trim() || 'nothing'})` } : { count: n }
    }
    // A repository with no commit yet has no HEAD, and nothing to push.
    if (/unknown revision|ambiguous argument 'HEAD'/i.test(c.stderr)) return { count: 0 }
    return { unreadable: c.stderr.trim() || `git rev-list exited ${c.exitCode}` }
  } catch (err) {
    return { unreadable: msg(err) }
  }
}

// A refresh that fails keeps what was last read, marked stale with its age, as the PR does (L682),
// and says so once in the debug log until a reading comes again.
const readUnpushed = async ($: EngineInterface, root: string) => {
  const now = await $.clock.now()
  const got = await countUnpushed($, root)
  if ('count' in got) {
    unpushed = { count: got.count, readAt: now, isStale: false }
    unpushedNoted = false
    return
  }
  if (unpushed) unpushed = { ...unpushed, isStale: true }
  if (unpushedNoted) return
  unpushedNoted = true
  const kept = unpushed ? 'so the last count stays, with its age' : 'so none is shown'
  $.ui.log(`status-bar: could not read the unpushed commits, ${kept}: ${got.unreadable}`, { to: 'debug' })
}

// THE ONE POLLING POLICY (#1482, hooks/lib/gh-poll.sh, reached through mod-kit's ghpoll.ts). On
// 2026-10-22 GitHub's burst limit refused every session on the account for about 40 minutes while
// one session's loops polled at once, and this read of a PR whose checks run is one such loop. So
// each read first takes a look from the session's shared budget (held while a rate limit pause is in
// force or the session's minute is full, a turn end's read included, which stays owed), a failed
// read's error is handed back (a rate limit answer pauses every loop in the session), and after an
// answer the policy says how long to wait before the next read of running checks: longer while
// nothing on the PR changes, a minute again once anything does. A policy that cannot be asked never
// stops the read: it is said once in the debug log and the read goes ahead at a minute's pace.
let prWaitMs = TICK_MS
let prSaid: string | undefined
let pollNoted = false
const pollOf = async ($: EngineInterface): Promise<Poll | undefined> =>
  home ? { run: (argv, env) => $.process.run(argv, env ? { env } : {}), lib: pollLib(home), session: await $.session.id() } : undefined
const pollFailed = ($: EngineInterface, err: unknown) => {
  if (pollNoted) return
  pollNoted = true
  $.ui.log(`status-bar: the polling policy (gh-poll.sh) could not be asked, so the PR is read without it: ${msg(err)}`, { to: 'debug' })
}
// An answer GitHub gave: how long until running checks are read again, from whether it changed.
const prAnswered = async ($: EngineInterface, poll: Poll | undefined, said: string) => {
  const changed = said !== prSaid
  prSaid = said
  if (!poll) return
  try {
    prWaitMs = await nextWaitMs(poll, prWaitMs, changed)
    await answeredLook(poll)
  } catch (err) {
    prWaitMs = TICK_MS
    pollFailed($, err)
  }
}

// The branch's PR. A refresh that fails keeps what was last read, marked stale with its age, never
// blank (L682); only gh saying there is no PR clears it. Returns false when the polling policy held
// the look, so a turn end's read stays owed.
const readPr = async ($: EngineInterface, root: string): Promise<boolean> => {
  const now = await $.clock.now()
  const poll = await pollOf($)
  if (poll) {
    try {
      if (!(await takeLook(poll, now)).take) return false
    } catch (err) {
      pollFailed($, err)
    }
  }
  try {
    const r = await $.process.run(['gh', 'pr', 'view', '--json', 'number,state,statusCheckRollup'], { cwd: root, timeoutMs: 20_000 })
    if (r.exitCode === 0) {
      const j = JSON.parse(r.stdout) as { number?: number; state?: string; statusCheckRollup?: RollupEntry[] }
      if (typeof j.number !== 'number') throw new Error('no PR number in gh output')
      pr = j.state === 'OPEN' ? { number: j.number, checks: checksOf(j.statusCheckRollup ?? []), readAt: now, isStale: false } : null
      prAskedAt = now
      await prAnswered($, poll, r.stdout)
      return true
    }
    if (/no pull requests found/i.test(r.stderr)) {
      pr = null
      prAskedAt = now
      await prAnswered($, poll, '')
      return true
    }
    if (poll) await failedLook(poll, now, r.stderr).catch(err => pollFailed($, err))
    throw new Error(r.stderr.trim() || `gh exited ${r.exitCode}`)
  } catch {
    if (pr) pr = { ...pr, isStale: true }
  }
  return true
}

// The job watcher may not be loaded: that is no job item, never an error. One that is loaded and
// fails to answer, or answers something that is not a list, is named once in the debug log and
// sets jobsUnreadable, so the band says "job list unreadable" once Claude's turn has ended (#1727).
const readJobs = async ($: EngineInterface) => {
  // The noun is called in place each time, as the engine requires, never held in a variable.
  try {
    const list: unknown = await ($ as unknown as { jobs: Jobs }).jobs.list()
    // An answer that is not a list is no more readable than a throw, never no jobs (#1727, L10).
    if (!Array.isArray(list)) throw new Error(`the watcher answered ${list === null ? 'null' : typeof list}, not a list`)
    jobs = list.filter(isJob)
    jobsNoted = false
    jobsUnreadable = false
  } catch (err) {
    jobs = []
    agents = []
    const msg = errorText(err, MOD)
    // The job watcher not loaded is no job; one whose loaded copy lacks list is told once (#1281).
    const news = skewNews(err, MOD)
    if (news) $.ui.toast(news)
    const isAbsent = missingOf(err) !== null
    // Loaded and failing (since #1695 it also throws on a malformed stored list): the band says the
    // list could not be read once Claude has stopped (#1727), and the debug log names why, once.
    jobsUnreadable = !isAbsent
    if (!isAbsent && !jobsNoted) {
      jobsNoted = true
      $.ui.log(`status-bar: the job watcher's jobs could not be read, so the band says the job list is unreadable: ${msg}`, { to: 'debug' })
    }
    return
  }
  // The quiet agents (#759), in a failure boundary of their own so the jobs still show (L73): a
  // watcher from before them has no agents to ask, which is none.
  try {
    const quiet = await ($ as unknown as { jobs: Required<Jobs> }).jobs.agents()
    agents = Array.isArray(quiet) ? quiet.filter(isQuietAgent) : []
    agentsNoted = false
  } catch (err) {
    agents = []
    const msg = errorText(err, MOD)
    // A watcher from before the quiet agents lacks the member: none, by design, so unsaid (#759).
    const isAbsent = missingOf(err) !== null
    if (!isAbsent && !agentsNoted) {
      agentsNoted = true
      $.ui.log(`status-bar: the job watcher's quiet agents could not be read, so none shows: ${msg}`, { to: 'debug' })
    }
  }
}

// How the band is reached, made in engine.create from the built $ (which may be used there, never
// passed out), so a mode set by another mod through $.statusbar redraws the band as a hook does.
type BandIo = {
  now: () => Promise<number>
  modes: () => Promise<StatusBarMode[]>
  cache: () => Promise<number | null>
  show: (row: { mod: string; id: string; slot: 'needs-a-look' | 'compact'; lines: unknown[][] }) => Promise<void>
  clear: (id: string) => Promise<void>
  log: (text: string) => void
}
let io: BandIo | undefined

// What the band shows from this mod: the amber line and the Compact row, each published only when
// it changed, and cleared when there is nothing to show.
const publish = () =>
  serial(async () => {
    if (!io) return
    const now = await io.now()
    const cache = await io.cache()
    const look = lookParts({ modes: await io.modes(), pr, jobs, jobsUnreadable, agents, unpushed, now, isWorking: turnRunning })
    const ctx = context === undefined ? [] : [{ text: `context ${Math.round(context)}% `, color: 'warning' }]
    // A press while a turn runs is queued (#1278): the row says so and offers Cancel until it runs.
    // Otherwise each line says why it shows, and the cache's says to send a message (#1596).
    const compact: unknown[][] = compactQueued
      ? [[...ctx, { text: 'Compact queued, runs when this reply ends ' }, { button: 'compact-cancel', label: 'Cancel', instead: [{ text: 'type: ', dim: true }, { text: '/press status-bar compact-cancel' }] }]]
      : compactLines({ contextPercent: context, contextTokens, cacheExpiresAt: cache, now, isWorking: turnRunning })
    try {
      const lookKey = JSON.stringify(look)
      if (lookKey !== shownLook) {
        if (look.length) await io.show({ mod: MOD, id: 'look', slot: 'needs-a-look', lines: [look] })
        else await io.clear('look')
        shownLook = lookKey
      }
      const compactKey = JSON.stringify(compact)
      if (compactKey !== shownCompact) {
        if (compact.length) await io.show({ mod: MOD, id: 'compact', slot: 'compact', lines: compact })
        else await io.clear('compact')
        shownCompact = compactKey
      }
    } catch (err) {
      io.log(`status-bar: the band could not be updated: ${String((err as Error)?.message ?? err)}`)
    }
  })

// One toast per hour of cache, 5 minutes before it goes cold (the spec). Not while a main turn runs:
// its next request warms the cache again, and Dan has nothing to do about it then (#697).
const warnCache = async ($: EngineInterface) => {
  if (turnRunning) return
  const cache = (await $.state.get(cacheRef)).value ?? null
  if (cache === null || toastedFor === cache) return
  const left = cache - (await $.clock.now())
  if (left <= 0 || left > CACHE_WARN_MS) return
  toastedFor = cache
  const m = Math.ceil(left / MIN)
  $.ui.toast(`The prompt cache goes cold in ${m} ${m === 1 ? 'minute' : 'minutes'}: send any message to keep it warm.`)
}

// Whether this reading asks GitHub about the PR (#1014): always when told to (a turn just ended),
// on the first reading, and while the last answer had checks running once the polling policy's wait
// has passed (#1482, a minute at first); otherwise once PR_IDLE_MS has passed since GitHub last
// answered. The policy can still hold a due read (readPr).
const prDue = (now: number, force: boolean): boolean =>
  force || prAskedAt === undefined || now - prAskedAt >= (pr?.checks === 'running' ? prWaitMs : PR_IDLE_MS)
// A turn's end that asked while a reading was already running: kept for the next reading rather
// than dropped with the tick, so that ask still happens.
let prForced = false

const tick = async ($: EngineInterface, force = false) => {
  if (force) prForced = true
  if (reading) return
  reading = true
  try {
    await read($)
  } finally {
    reading = false
  }
}

const read = async ($: EngineInterface) => {
  const root = await $.session.root().catch(() => startCwd)
  await readUnpushed($, root)
  if (prDue(await $.clock.now(), prForced)) {
    if (await readPr($, root)) prForced = false
  }
  await readJobs($)
  // Not asked at all after a compaction until a measure has brought the new conversation's figure.
  if (!usageStale) {
    try {
      const c = (await $.session.usage()).context
      if (typeof c.percent === 'number' && !usageStale) {
        context = c.percent
        contextTokens = tokensOf(c)
      }
    } catch {
      // The next measurement brings it.
    }
  }
  await warnCache($)
  await publish()
  if ((await $.session.id()) !== writtenId) await writeFacts($)
}

// The cache clock moved (a request started a new hour, or a compaction replaced the conversation):
// the status line's file and the band follow, off the path of whatever moved it.
const cacheMoved = async ($: EngineInterface) => {
  await writeFacts($)
  await publish().catch(err => $.ui.log(`status-bar: the band could not be updated: ${msg(err)}`, { to: 'debug' }))
}

// When a Stop hook's context was stored on this conversation with no request yet seen after it
// (#2726): taken as a request's time once a response follows, dropped by any request heard first.
let heldContextAt: number | null = null

// A main request went out at `at`: the hour of cache starts again from it. The file and the band
// follow off the request's path, so a slow disk never holds a request up.
const restartCache = async ($: EngineInterface, at: number) => {
  heldContextAt = null
  try {
    await $.state.set(cacheRef, at + CACHE_MS)
    $.clock.after(0, () => void cacheMoved($))
  } catch (err) {
    $.ui.log(`status-bar: could not restart the cache clock: ${msg(err)}`, { to: 'debug' })
  }
}

// A compaction replaces the conversation, so the hour being counted belonged to one that is gone:
// the clock starts again from nothing, as after a /clear, and the Compact row's cache line (the
// time left and "send any message", #1596) goes with it (#697).
const cacheReplaced = async ($: EngineInterface) => {
  heldContextAt = null
  await $.state.set(cacheRef, null)
  toastedFor = null
  await cacheMoved($)
}

// When this conversation was replaced, by a compaction or a /clear, which a handoff note must be
// newer than (#2025). A write that fails is logged: the note is then judged by its age alone.
const markReplaced = async ($: EngineInterface) => {
  try {
    await $.state.set(compactedRef, await $.clock.now())
  } catch (err) {
    $.ui.log(`status-bar: could not record when this conversation was compacted: ${msg(err)}`, { to: 'debug' })
  }
}

// A compaction of this conversation that ran: the context reading belonged to the conversation it
// replaced, so it goes with the cache clock, and the band is redrawn without it (#1421).
const conversationCompacted = async ($: EngineInterface) => {
  await markReplaced($)
  context = undefined
  contextTokens = undefined
  usageStale = true
  await cacheReplaced($)
}

// #2082: the rows Claude Code keeps at the end of every compaction of this conversation (its boundary
// notice and its summary, by session.append's compaction door), raised by the engine rather than by
// this mod, so whichever copy of it is running then hears them, including one loaded while its own
// Compact was in flight. Not the PostCompact or compact SessionStart settings hooks, which carry the
// same moment: Claude Code's security default sends every classic event past the tier mods load in
// (#875), so they would reach this mod only while the managed settings file is in place. A subagent's
// rows carry its id and are left alone. A note armed by a turn's end is marked compacted, and its
// prompt sent 10 seconds on unless the copy that started the Compact has sent it by then. The cache
// clock is reset too, which the copy a reload replaced could no longer do; a compaction keeps more
// than one row, and resetting twice changes nothing.
const compactionHeard = async ($: EngineInterface, agentId: string | undefined) => {
  if (!interactive || agentId !== undefined) return
  await conversationCompacted($).catch(err => $.ui.log(`status-bar: could not reset the cache clock after compacting: ${msg(err)}`, { to: 'debug' }))
  await compactionEnded($).catch(err => $.ui.log(`status-bar: could not record that the session's Compact finished: ${msg(err)}`, { to: 'debug' }))
}

export const register: Register = on => {
  on('engine.create', async ($, e, next) => {
    const built = await next(e)
    io = {
      now: () => built.clock.now(),
      modes: async () => (await built.state.get(modesRef)).value ?? [],
      cache: async () => (await built.state.get(cacheRef)).value ?? null,
      show: row => built.modkit.bandRow(row as never),
      clear: id => built.modkit.clearBandRow({ mod: MOD, id }),
      log: text => built.ui.log(text, { to: 'debug' }),
    }
    const setModes: StatusBar['setModes'] = async ({ modes }) => {
      if (!Array.isArray(modes)) throw new Error('modes must be a list of scope modes')
      for (const m of modes) if (!MODES.includes(m)) throw new Error(`"${String(m)}" is not a scope mode; the modes are ${MODES.join(', ')}`)
      if (new Set(modes).size !== modes.length) throw new Error(`a scope mode is named twice in ${modes.join(', ')}`)
      await built.state.set(modesRef, [...modes])
      await publish()
    }
    const statusbar: StatusBar = {
      setModes,
      setMode: ({ mode }) => setModes({ modes: mode === null ? [] : [mode] }),
    }
    return { ...built, statusbar }
  })

  on('session.start', async ($, e, next) => {
    // A session with no screen (claude -p, a hook's detached run) shows no status line or band, so
    // it reads no git or GitHub and writes no file.
    if (!e.isInteractive) return next(e)
    interactive = true
    ended = false
    // Offered only where a queued Compact can run: a session with a screen, whose turns end here.
    await $.tool.register(COMPACT_TOOL_SPEC).catch(err => $.ui.log(`status-bar: the compact tool could not be offered: ${msg(err)}`))
    // Taken up from $.state, so a reload in the middle of a turn keeps it running and keeps a Compact
    // queued for its end (#1703); a new process has neither. One that cannot be read is neither, as
    // before this was kept, and is logged.
    keptTurn = undefined
    keptQueued = undefined
    try {
      turnRunning = keptTurn = (await $.state.get(turnRef)).value === true
      compactQueued = keptQueued = (await $.state.get(queuedRef)).value === true
      followUp = followUpOf((await $.state.get(followUpRef)).value)
    } catch (err) {
      turnRunning = false
      compactQueued = false
      followUp = null
      $.ui.log(`status-bar: could not read whether a turn is running or a Compact queued: ${msg(err)}`, { to: 'debug' })
    }
    // #2082: a note whose Compact ran before this copy started. Its compaction already heard to end
    // (by the copy before, or this one in the moment before this ran) is sent now; one still in
    // flight waits for the rows Claude Code keeps at its end, and is given up at the same ten minutes after
    // it started as the copy before would have.
    if (armed(followUp)) {
      if (followUp.compacted) {
        $.clock.after(0, () => {
          void sendFollowUp($, f => armed(f) && f.compacted).catch(err => $.ui.log(`status-bar: ${msg(err)}`, { to: 'debug' }))
        })
      } else {
        giveUpLater($, followUp.ranAt, await $.clock.now())
      }
    }
    startCwd = e.cwd
    home = await $.env.get('HOME')
    if (home) {
      // Read once a session: a second session.start in the same process (a reload of the mod) keeps
      // the account last taken in, since any change since arrives as modkit.login (#1235).
      if ((await $.state.get(accountRef)).value === undefined) await $.state.set(accountRef, await readAccount($))
      const made = await $.process.run(['mkdir', '-p', dirOf(home)]).catch(err => ({ exitCode: -1, stderr: msg(err) }))
      if (made.exitCode === 0) await writeFacts($)
      else cannotSave($, made.stderr.trim() || `mkdir exited ${made.exitCode}`)
    } else {
      $.ui.log("Status bar couldn't find the home folder, so the status line can't show the cache time.")
    }
    if (!ticking) {
      ticking = true
      $.clock.every(TICK_MS, () => void tick($))
    }
    // The first reading runs after the session is ready rather than holding up its start.
    $.clock.after(0, () => void tick($))
    return next(e)
  })

  // The hour of cache starts again at every main request (the spec's "measured from the last
  // request", #697), so a long turn keeps it warm on the status line as each of its requests really
  // does. A subagent's request carries its own conversation, not this one.
  //
  // #2726, Dan 2026-11-11: heard from the moments just before a request goes out, never from the
  // request itself. A turn.step hook carries the model's stream through the hooks worker, and Claude
  // Code drops pieces of a tool call's input when it replaces that worker mid stream, so the bar
  // takes the turn's start (its first request), each tool result (the request after it), and a Stop
  // hook's context once a response shows a request followed it. Measured on headless runs, each is
  // 6 to 19 ms before its request (148 ms once, with a settings hook running at the turn's start),
  // so the hour reads that much early: the harmless side, a warning a moment soon, never late.
  on('turn.start', async ($, e, next) => {
    if (interactive && e.agentId === undefined) {
      // Also what takes this conversation's quiet background commands off the band while Claude
      // works (#1583): cacheMoved below draws the band again from it.
      await setTurnRunning($, true)
      await restartCache($, await $.clock.now())
    }
    return next(e)
  })

  // The request after a tool call goes out once the results are stored; with several calls at once
  // the last result's row is the one just before it. A tool result is only ever inside a turn, so it
  // also writes again a turn's start whose write failed (#1703).
  on('session.append', { door: 'tool-result' }, async ($, e, next) => {
    if (interactive && e.agentId === undefined) {
      await setTurnRunning($, true)
      await restartCache($, await $.clock.now())
    }
    return next(e)
  })

  // A Stop hook that sends the turn on stores its context and the request follows with no tool
  // result before it; one that lets the turn end stores one too, and no request follows. So the row
  // is held, and taken at its own time only once a response is stored after it (#2726).
  on('session.append', { door: 'hook-context' }, async ($, e, next) => {
    if (interactive && e.agentId === undefined) heldContextAt = await $.clock.now()
    return next(e)
  })
  on('session.append', { door: 'response' }, async ($, e, next) => {
    if (interactive && e.agentId === undefined && heldContextAt !== null) await restartCache($, heldContextAt)
    return next(e)
  })

  // #2082: a prompt Dan sends himself once the session's Compact has started, at the terminal or
  // from his phone or the web, takes the place of the prompt to carry on, so the note is dropped
  // rather than sent after his turn. Judged by where the engine says the prompt came from, never by
  // a turn starting: a subagent's hand-back, a Stop hook's review and another mod's prompt all run
  // turns on the main conversation too, and live (2026-11-02, 9:40 PM ET) two of them ran before the
  // prompt to carry on, so dropping it on any turn lost it with no prompt and no toast. A slash
  // command (/context) starts no turn of the work, and leaves it. Whose a prompt is, is mod-kit's
  // one answer (#1135); one it cannot give is logged and drops nothing.
  on('prompt.submit', async ($, e, next) => {
    if (interactive && e.command === undefined && armed(followUp)) {
      const own = await $.modkit.isDans({ origin: e.origin }).catch(err => {
        $.ui.log(`status-bar: could not tell whether a prompt was Dan's own: ${msg(err)}`, { to: 'debug' })
        return false
      })
      if (own) await claimFollowUp($, armed).catch(err =>
        $.ui.log(`status-bar: could not drop the prompt to carry on after Dan's own prompt took its place: ${msg(err)}`, { to: 'debug' }),
      )
    }
    return next(e)
  })

  // A /login in this session changes the account this session runs on (#1200), and mod-kit raises
  // it with the account the login file names, once the command is done and again if the file changes
  // within the half minute after it (#1205); a login made elsewhere it raises at the next prompt or
  // re-read of the context (#1235). Taken in only while the session runs, so a login landing
  // as it ends never writes an ended session's facts file back. A failure is logged, never thrown.
  // Taken in once the raise has returned, never inside it: mod-kit's login is a call Claude Code
  // cuts off at 10 seconds (#744), and writing the facts file runs a process.
  on('modkit.login', async ($, e, next) => {
    const now = e.account ? { ...e.account } : null
    $.clock.after(0, () => {
      void (async () => {
        if (!interactive || !home || ended) return
        if (JSON.stringify(now) === JSON.stringify((await $.state.get(accountRef)).value ?? null)) return
        await $.state.set(accountRef, now)
        await writeFacts($)
      })().catch(err => $.ui.log(`status-bar: the account this session logged in to could not be recorded: ${msg(err)}`, { to: 'debug' }))
    })
    return next(e)
  })

  on('turn.complete', async ($, e, next) => {
    if (interactive && e.agentId === undefined) {
      await setTurnRunning($, false)
      // A Compact queued during the turn runs now, from this later event, as Claude Code asks (#1278).
      if (compactQueued) {
        // Taken before anything is awaited, so a second raise of this event finds nothing queued: one
        // Compact, and at most one prompt to carry on after it (#2082).
        const queued = followUp !== null && followUp.ranAt === null ? followUp : null
        await setCompactQueued($, false)
        // #2082: the note is kept, armed with when this Compact started, until its prompt is sent or
        // its failure said, so a copy of this mod loaded during the compaction can still send it.
        const ranAt = await $.clock.now()
        const kept = queued === null ? false : await setFollowUp($, { note: queued.note, ranAt, compacted: false })
        // Unkept, it is sent by this copy alone, as before #2082 reopened, and this copy holds no note.
        if (queued !== null && !kept) followUp = null
        if (queued !== null && kept) giveUpLater($, ranAt, ranAt)
        $.clock.after(0, () => {
          void (async () => {
            const ran = await compactNow($)
            if (queued === null) return
            // One the session queued itself is followed by a prompt to read its note and carry on,
            // once it has run; a skipped or failed one has already said so, and sends none.
            if (!kept) {
              if (ran) await carryOn($, queued.note)
            } else if (ran) {
              await sendFollowUp($, f => f.ranAt === ranAt)
            } else {
              await claimFollowUp($, f => f.ranAt === ranAt)
            }
          })().catch(err => $.ui.toast(`Compact did not run: ${msg(err)}`))
        })
      }
      // The turn's end makes no request, so the cache clock stays where its last request put it;
      // only the band changes, since a cache warning waits for the turn to end.
      await publish().catch(err => $.ui.log(`status-bar: the band could not be updated: ${msg(err)}`, { to: 'debug' }))
      // A turn may have committed, pushed or opened a PR: read git and ask about the PR now rather
      // than at the next tick, however recently it was last asked (#1014).
      $.clock.after(0, () => void tick($, true))
    }
    return next(e)
  })

  // Any compaction of this conversation (the Compact row, /compact, the threshold) resets the cache
  // clock. A subagent compacting its own transcript, a precompute that installs nothing, and a
  // compaction that was skipped leave this conversation as it is.
  on('session.compact', async ($, e, next) => {
    const r = await next(e)
    const skipped = typeof (r as { skip?: unknown } | undefined)?.skip === 'string'
    if (interactive && e.agentId === undefined && e.trigger !== 'precompute' && !skipped) {
      await conversationCompacted($).catch(err => $.ui.log(`status-bar: could not reset the cache clock after compacting: ${msg(err)}`, { to: 'debug' }))
    }
    return r
  })

  // #2082: the rows a compaction of this conversation keeps at its end (compactionHeard above), taken
  // once each is stored.
  on('session.append', { door: 'compaction' }, async ($, e, next) => {
    const r = await next(e)
    await compactionHeard($, e.agentId)
    return r
  })

  on('session.measure', async ($, e, next) => {
    if (typeof e.context.percent === 'number') {
      context = e.context.percent
      contextTokens = tokensOf(e.context)
      usageStale = false
    }
    await publish()
    return next(e)
  })

  // Compact, pressed by a click or by /press (#939): mod-kit raises both as modkit.press.
  on('modkit.press', ($, e, next) => {
    if (e.element === 'status-bar:compact-cancel') {
      void setCompactQueued($, false)
      void setFollowUp($, null)
      void publish().catch(err => $.ui.log(`status-bar: the band could not be updated: ${msg(err)}`, { to: 'debug' }))
      return { value: { isAnswered: true } }
    }
    if (e.element !== 'status-bar:compact') return next(e)
    // #1278: Claude Code refuses a compaction while a turn runs, so a press then is queued, shown on
    // the row, and run when the turn ends.
    if (turnRunning) {
      void setCompactQueued($, true)
      void publish().catch(err => $.ui.log(`status-bar: the band could not be updated: ${msg(err)}`, { to: 'debug' }))
      return { value: { isAnswered: true } }
    }
    // Taken at once and done just after: a noun's call is cut off at 10 s (#744), and compacting
    // runs a model call that takes longer.
    $.clock.after(0, () => {
      void compactNow($).catch(err => $.ui.toast(`Compact did not run: ${msg(err)}`))
    })
    return { value: { isAnswered: true } }
  })

  // The compact tool (#2025): with the note written, queued exactly as a press during a turn is, and
  // run by turn.complete above; shown on the row with Cancel, so Dan sees it and can stop it.
  on('tool.call', { tool: `mcp__status-bar__${COMPACT_TOOL}` }, async ($, e) => {
    // Answered here and never passed down, so the guards beneath are asked through mod-kit's screen.
    const screened = await $.modkit.screen(e)
    if (screened) return screened
    const why = await compactRefusal($, e as unknown as Record<string, unknown>)
    if ('deny' in why) return why
    const { note, from } = why
    await setCompactQueued($, true)
    await setFollowUp($, { note, ranAt: null, compacted: false })
    await publish().catch(err => $.ui.log(`status-bar: the band could not be updated: ${msg(err)}`, { to: 'debug' }))
    return {
      result:
        'Compact queued: it runs when this turn ends, the same as pressing Compact on the status bar, and Dan can cancel it there. ' +
        `End this reply now; the conversation after it starts from the summary, and ${note} holds what you decided${from ? ` (copied from ${from}, which a restart clears)` : ''}. ` +
        'In a /goal run the turn goes on until the goal is met or stopped, so the Compact waits until then.',
    }
  }).catch(($, e, next) => cutOwn('the status bar', next))

  on('session.end', async ($, e, next) => {
    // A login landing after this would write the facts file of a session that has ended. A /clear
    // ends only the conversation, and the session's account is still the one a /login is landing.
    if (e.reason !== 'clear') ended = true
    if (home && SESSION_ID.test(e.sessionId)) {
      await $.process.run(['rm', '-f', `${dirOf(home)}/${e.sessionId}.json`, `${dirOf(home)}/${e.sessionId}.credits.json`]).catch(() => undefined)
      if (writtenId === e.sessionId) writtenId = undefined
    }
    // A /clear starts a new conversation, whose cache starts cold, and ends any turn. A Compact queued
    // for the conversation it ended is dropped with it (#1278), and so is that conversation's context
    // reading, as after a compaction (#1421).
    if (e.reason === 'clear') {
      heldContextAt = null
      await $.state.set(cacheRef, null)
      toastedFor = null
      await setTurnRunning($, false)
      await setCompactQueued($, false)
      await setFollowUp($, null)
      await markReplaced($)
      context = undefined
      contextTokens = undefined
      usageStale = true
      // Taken off the band now, not at the next tick, so it never claims a compact that will not run.
      await publish().catch(err => $.ui.log(`status-bar: the band could not be updated: ${msg(err)}`, { to: 'debug' }))
    }
    return next(e)
  })
}

// What Compact does, pressed or typed (#939). True once the compaction has run; false when it was
// skipped or failed, which it has already said in a toast.
// #2100: while it runs, the Compact holds back mod-kit's reload of this mod, which would drop the
// wait for its end; at most ten minutes, past which mod-kit lets the reload go and says so. A hold
// that cannot be taken is no reason not to compact, so it is said in the debug log and the Compact
// runs as before (#2113 already carries the prompt to carry on across a reload). #2132: through
// mod-kit's held.ts, the one way every mod takes and lets go of a hold.
const compactNow = ($: EngineInterface): Promise<boolean> =>
  whileHeld(
    {
      mod: MOD,
      id: 'compact',
      what: 'the Compact it started',
      ms: 10 * 60_000,
      hold: input => $.modkit.hold(input),
      release: input => $.modkit.release(input),
      log: line => $.ui.log(line, { to: 'debug' }),
    },
    () => compactHeld($),
  )
const compactHeld = async ($: EngineInterface): Promise<boolean> => {
  let r: { skip?: string } | undefined
  try {
    r = (await $.session.compact()) as { skip?: string }
  } catch (err) {
    $.ui.toast(`Compact did not run: ${msg(err)}`)
    return false
  }
  if (r && typeof r.skip === 'string') {
    $.ui.toast(`Compact did not run: ${r.skip}`)
    return false
  }
  // Reset here as well: this mod's own call does not pass through its own session.compact hook
  // (the engine skips the calling plugin, measured in the tests), and resetting twice changes nothing.
  await conversationCompacted($).catch(err => $.ui.log(`status-bar: could not reset the cache clock after compacting: ${msg(err)}`, { to: 'debug' }))
  return true
}

// #2082: the prompt that starts the session again after a Compact it queued itself, naming the note
// it wrote. $.prompt.submit is this session's own prompt, a turn of its own once the session is idle;
// $.session.send would go to another agent or session.
const carryOnText = (note: string) =>
  `This conversation was just compacted, as you queued with ${COMPACT_TOOL} at the context line. ` +
  `Read your handoff note at ${note} and carry on with the next steps it lists.`
const carryOn = async ($: EngineInterface, note: string) => {
  let why: string | undefined
  try {
    const r = await $.prompt.submit({ text: carryOnText(note) })
    if (r.drop !== undefined) why = r.drop
  } catch (err) {
    why = msg(err)
  }
  if (why === undefined) return
  // Never silent: with no prompt the session stops here, so Dan is told how to start it again.
  const reason = why.trim().replace(/\.+$/, '')
  $.ui.toast(`Compacted, but the session could not be told to carry on${reason ? ` (${reason})` : ''}: type "carry on" to start it again.`)
}
