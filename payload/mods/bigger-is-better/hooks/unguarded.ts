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
import { GUARD_SAID } from './feature.ts'
import { isFields } from './offer-format-4.ts'
import { iso } from './passes.ts'
import { event, sessionsSeen } from './records.ts'
import { openSessions, type Open } from './sessions.ts'
import { step } from './step.ts'
import { readAt, setAt } from './versions.ts'

export { SESSIONS_DIR, SESSION_RECORDS_SCRIPT, sessionsIn, startMs, type Open } from './sessions.ts'

/** The store's record of the sessions already named, so each is named once on a Mac. */
export const UNGUARDED_KEY = 'unguarded:said'
/**
 * How long a session has been open before one with no line counts as unguarded. A guarded session
 * writes its first line off its start's own path, so one that has only just started may not have
 * written it yet.
 */
export const SETTLED_MS = 10 * 60 * 1000
// The most sessions one line names in full.
const NAMED_MAX = 5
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
