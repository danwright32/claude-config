// The sessions the guard is not loaded in: the ones still open from before it arrived on this Mac.
//
// A session loads its mods as its process starts, so one whose process started before the guard was
// on this Mac has none of its hooks, and only a new process brings them in. The guard refuses and
// records nothing there. So a session start with somebody at the prompt says which sessions those
// are, once for each: every session Claude Code's own record (~/.claude/sessions) lists with
// somebody at its prompt, whose process started more than SETTLED_MS ago, that has no line of its
// own in the guard's events files, and whose process still runs with the start its record names.
// A guarded session writes a line as it starts, so a session past that wait with no line is one
// the guard never started in. That is all the look measures, and the line it says claims no more:
// why the guard is not loaded there is given as the likely cause.
//
// A caller can rely on: `unguardedSaid` never throwing; a session being named at most once on a
// Mac, however many sessions start together; a start with nobody at the prompt saying nothing and
// keeping nothing, so the next start with somebody there names the session; and a record that
// could not be read being said as the guard's own failure, never as a session being unguarded.

import type { EngineInterface } from 'claude-code'
import { processAt } from './asking.ts'
import { GUARD_SAID, MOD } from './feature.ts'
import { isFields } from './offer-format-4.ts'
import { iso } from './passes.ts'
import { SESSION_WORD, event, linesIn, sessionsSeen } from './records.ts'
import { ran, step } from './step.ts'
import { readAt, setAt } from './versions.ts'

/** The store's record of the sessions already named, so each is named once on a Mac. */
export const UNGUARDED_KEY = 'unguarded:said'
/** Where Claude Code keeps a record of each session open on the Mac, under the home folder. */
export const SESSIONS_DIR = '.claude/sessions'
/**
 * How long a session has been open before one with no line counts as unguarded. A guarded session
 * writes its first line off its start's own path, so one that has only just started may not have
 * written it yet.
 */
export const SETTLED_MS = 10 * 60 * 1000
// The most sessions one line names in full, and the longest a session's name is said.
const NAMED_MAX = 5
const NAME_MAX = 60
const LIST_MS = 5_000

/**
 * Prints the record of each session in the folder $1, each on a line of its own, and nothing where
 * the folder is not there. A record is one JSON object, which Claude Code writes on one line with
 * no line end. One that cannot be read fails the call.
 */
export const SESSION_RECORDS_SCRIPT = ['for f in "$1"/*.json; do', '  [ -f "$f" ] || continue', '  tr -d "\\n" < "$f" || exit 1', '  printf "\\n"', 'done', 'exit 0'].join('\n')

/**
 * A session as Claude Code's record gives it: its id, its process and when that started, as ps
 * words a start (`started`) and as a time (`startedMs`), and whether somebody is at its prompt.
 */
export type Open = { id: string; pid: number; started: string; startedMs: number; isAtPrompt: boolean; cwd: string; name: string; release: string }

const flat = (text: string) => text.replace(/\s+/g, ' ').trim()

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec']
/** The time a process start names, as ps words one in UTC ("Wed Dec 2 05:10:03 2026"), or null where it is no such start. */
export const startMs = (started: string): number | null => {
  const m = /^[A-Za-z]{3} ([A-Za-z]{3}) (\d{1,2}) (\d{2}):(\d{2}):(\d{2}) (\d{4})$/.exec(flat(started))
  const month = m === null ? -1 : MONTHS.indexOf(m[1] as string)
  if (m === null || month === -1) return null
  const ms = Date.UTC(Number(m[6]), month, Number(m[2]), Number(m[3]), Number(m[4]), Number(m[5]))
  return Number.isFinite(ms) ? ms : null
}

// Claude Code's record gives a run with nobody at the prompt the same kind as a session with
// somebody there, and tells the two apart by the entry point, which begins with this for a run.
const AT_THE_PROMPT = 'interactive'
const RUN_ENTRY = 'sdk'

/** The sessions a list of records names, and how many of the records could not be read as one. */
export const sessionsIn = (records: readonly unknown[]): { sessions: Open[]; unread: number } => {
  const sessions: Open[] = []
  let unread = 0
  for (const r of records) {
    const startedMs = isFields(r) && typeof r.procStart === 'string' ? startMs(r.procStart) : null
    if (!isFields(r) || typeof r.sessionId !== 'string' || !SESSION_WORD.test(r.sessionId) || typeof r.pid !== 'number' || !Number.isInteger(r.pid) || r.pid < 1 || typeof r.procStart !== 'string' || startedMs === null) {
      unread += 1
      continue
    }
    sessions.push({
      id: r.sessionId,
      pid: r.pid,
      started: flat(r.procStart),
      startedMs,
      isAtPrompt: r.kind === AT_THE_PROMPT && !(typeof r.entrypoint === 'string' && r.entrypoint.startsWith(RUN_ENTRY)),
      cwd: typeof r.cwd === 'string' ? r.cwd : '',
      name: typeof r.name === 'string' ? flat(r.name).slice(0, NAME_MAX) : '',
      release: typeof r.version === 'string' ? r.version : '',
    })
  }
  return { sessions, unread }
}

const WHEN = new Intl.DateTimeFormat('en-US', { timeZone: 'America/New_York', month: 'long', day: 'numeric', hour: 'numeric', minute: '2-digit', hour12: true })
// A time as Dan reads one: the day, then the time of day in US Eastern.
const when = (ms: number): string => {
  const part = Object.fromEntries(WHEN.formatToParts(new Date(ms)).map(p => [p.type, p.value]))
  return `${part.month} ${part.day}, ${part.hour}:${part.minute} ${part.dayPeriod} ET`
}
const named = (s: Open): string =>
  `${s.name ? `"${s.name}"` : `a session with no name (${s.id.slice(0, 8)})`}${s.cwd ? ` in ${s.cwd}` : ''}, open since ${when(s.startedMs)}`

/** What Dan is told of the sessions the guard is not loaded in: which they are, and what brings the guard in. */
export const unguardedLine = (sessions: readonly Open[]): string => {
  const one = sessions.length === 1
  const rest = sessions.length - NAMED_MAX
  const list = `${sessions.slice(0, NAMED_MAX).map(named).join('; ')}${rest > 0 ? `; and ${rest} more` : ''}`
  return (
    `${GUARD_SAID} is not loaded in ${one ? '1 session' : `${sessions.length} sessions`} still open on this Mac: ${list}. ` +
    `${one ? 'It has' : 'Each has'} written no line to the guard's record, most likely because ${one ? 'it was' : 'each was'} open before the guard arrived. ` +
    `Nothing ${one ? 'it changes' : 'they change'} is refused or recorded until ${one ? 'it' : 'each'} is restarted: quit ${one ? 'it' : 'each one'} and resume it in a new process (claude --resume). /reload-plugins does not bring the guard in.`
  )
}

type Said = { id: string; started: string; at: string }
const saidIn = (kept: unknown): Said[] =>
  isFields(kept) && Array.isArray(kept.said)
    ? kept.said.filter((s): s is Said => isFields(s) && typeof s.id === 'string' && typeof s.started === 'string' && typeof s.at === 'string')
    : []
const same = (a: { id: string; started: string }, b: { id: string; started: string }) => a.id === b.id && a.started === b.started

// The record of each session open on the Mac. Throws where the records cannot be read.
async function openSessions($: EngineInterface): Promise<{ sessions: Open[]; unread: number }> {
  const home = (await $.env.get('HOME')) ?? ''
  if (!home.startsWith('/')) throw new Error('HOME is not set')
  const r = await ran($, ['/bin/sh', '-c', SESSION_RECORDS_SCRIPT, MOD, `${home}/${SESSIONS_DIR}`], { timeoutMs: LIST_MS })
  if (r.exitCode !== 0) throw new Error(`the records of the sessions open here could not be read: ${flat(r.stderr).slice(0, 160) || `exit ${r.exitCode}`}`)
  if (r.isStdoutTruncated) throw new Error('the records of the sessions open here hold more than could be read whole')
  const read = linesIn(r.stdout)
  const found = sessionsIn(read.lines)
  return { sessions: found.sessions, unread: found.unread + read.unread }
}

/**
 * The part of a session start that names the sessions the guard is not loaded in. `isInteractive`
 * is the start's own word on whether somebody is at the prompt. Never throws.
 */
export async function unguardedSaid($: EngineInterface, isInteractive: boolean | undefined): Promise<void> {
  if (isInteractive !== true) return
  await step($, 'find the sessions still open from before it arrived', 'no such session was named by this start, and the next session start looks again', async () => {
    const mine = await $.session.id()
    const records = await openSessions($)
    const now = await $.clock.now()
    const open = records.sessions.filter(s => s.id !== mine && s.isAtPrompt && now - s.startedMs >= SETTLED_MS)
    if (open.length === 0) return
    // The cheap readings first, so a Mac whose sessions are all guarded asks ps nothing.
    const held = await readAt($, UNGUARDED_KEY)
    const before = saidIn(held.value)
    const unsaid = open.filter(s => !before.some(o => same(o, s)))
    if (unsaid.length === 0) return
    const seen = await sessionsSeen($, unsaid.map(s => s.id))
    const fresh: Open[] = []
    for (const s of unsaid) {
      if (seen.has(s.id)) continue
      // A record can outlive its process, and its number can pass to another: only the process the
      // record names, by its number and its start, is the session.
      const runs = await processAt($, s.pid)
      if (runs !== undefined && runs.started === s.started) fresh.push(s)
    }
    if (fresh.length === 0) return
    const at = iso(now)
    // A session whose record is gone has ended, so its entry goes: the list holds only sessions still open.
    const kept = [...before.filter(o => open.some(s => same(o, s))), ...fresh.map(s => ({ id: s.id, started: s.started, at }))]
    // Kept at the version read, so of sessions starting together one names them.
    if (!(await setAt($, UNGUARDED_KEY, { v: 1, said: kept }, held.version))) return
    await event($, 'unguarded', { named: fresh.map(s => ({ id: s.id, pid: s.pid, started: s.started, cwd: s.cwd, release: s.release })), unread: records.unread })
    await $.ui.log(unguardedLine(fresh))
  })
}
