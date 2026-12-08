// #2511: the background work an overnight worker started that is still working, read at its Stop.
//
// On 2026-11-08 a worker held a claim its builder subagent was working in a worktree of its own.
// Each turn the worker ended to wait for the builder's report was blocked, three such turns read as
// no progress, and the circuit breaker failed the claim minutes before the builder finished. The
// driver (driver.ts, decideStop) now lets a worker rest while this reading names work, and judges
// it as before when it names none.
//
// A subagent counts while Claude Code lists it as running and the job watcher has not judged it
// quiet past twenty minutes (hung, #759); a job counts while this conversation kept it and the
// watcher has not measured it stalled. Anything that cannot be read (the agent list, or the job
// watcher not loaded or failing, so working cannot be told from hung) counts as no work, logged, so
// the breaker still trips as it did before.
//
// #2897: a Monitor counts while Claude Code lists it as running in the stop's own list of the
// session's work in flight (background_tasks), by its type 'monitor' (the Stop hook's schema in
// 2.1.325 documents 'shell', 'subagent', 'monitor' and 'workflow'). A finished one is left out of the
// list or listed with another status, and a list that is missing or not a list counts none, logged,
// as above. A Monitor that never ends cannot rest the night away: a rest counts against the night's
// cap, and the claim's active time still runs toward its stuck limit (driver.ts).
//
// #4580: that list is the whole session's work in flight, its subagents' Monitors included, so only
// a Monitor this session's own call started counts: its task id is recorded in $.state when its
// result names it (ownMonitors). A subagent's Monitor, or one whose start was never seen here, is
// not this session's work to wait on, and a record that cannot be read counts none, logged.

import type { EngineInterface } from 'claude-code'
import { busyWords } from './driver.ts'
import { errorText } from './mod-kit/skew.ts'

type JobsNoun = { list: () => Promise<unknown>; agents: () => Promise<unknown> }

// A function declaration, since the engine follows $ past an import only into one; the job
// watcher's noun is called in place each time, as it requires, never held in a variable.
export async function busyNow($: EngineInterface, backgroundTasks?: unknown): Promise<string | null> {
  let subagents = 0
  try {
    const listed: unknown = await $.agent.list()
    if (!Array.isArray(listed)) throw new Error('the agent list is not a list')
    const running = listed.filter(a => (a as { status?: unknown } | null)?.status === 'running').length
    if (running > 0) {
      // The watcher reads the same list, so the running agents it did not judge quiet are working.
      const quiet: unknown = await ($ as unknown as { jobs: JobsNoun }).jobs.agents()
      if (!Array.isArray(quiet)) throw new Error("the job watcher's quiet agents are not a list")
      subagents = Math.max(0, running - quiet.length)
    }
  } catch (err) {
    $.ui.log(`scope-modes: the overnight driver could not tell whether this session's subagents are still working, so it counts none: ${errorText(err, 'scope-modes')}`, { to: 'debug' })
  }
  let kept = 0
  try {
    const list: unknown = await ($ as unknown as { jobs: JobsNoun }).jobs.list()
    if (!Array.isArray(list)) throw new Error("the job watcher's jobs are not a list")
    kept = list.filter(j => {
      const x = (j ?? {}) as { kept?: unknown; stuck?: unknown; owner?: unknown }
      return x.kept === true && x.stuck !== true && x.owner === null
    }).length
  } catch (err) {
    $.ui.log(`scope-modes: the overnight driver could not read this session's kept jobs, so it counts none: ${errorText(err, 'scope-modes')}`, { to: 'debug' })
  }
  let own: ReadonlySet<string> = new Set()
  try {
    own = new Set(await ownMonitorsOf($))
  } catch (err) {
    $.ui.log(`scope-modes: the overnight driver could not read which Monitors this session started, so it counts none: ${errorText(err, 'scope-modes')}`, { to: 'debug' })
  }
  const monitors = runningMonitors(backgroundTasks, own)
  if (monitors === undefined) $.ui.log("scope-modes: the overnight driver could not read the stop's list of work in flight, so it counts no Monitor", { to: 'debug' })
  return busyWords(subagents, kept, monitors ?? 0)
}

/**
 * How many of this session's own Monitors (`own`, by task id) the stop's background_tasks lists as
 * running (#2897, #4580), or undefined when that list is not a list.
 */
export const runningMonitors = (raw: unknown, own: ReadonlySet<string>): number | undefined => {
  if (!Array.isArray(raw)) return undefined
  return raw.filter(t => {
    const e = (typeof t === 'object' && t !== null ? t : {}) as { id?: unknown; type?: unknown; status?: unknown }
    return e.type === 'monitor' && e.status === 'running' && typeof e.id === 'string' && own.has(e.id)
  }).length
}

/** The task id a Monitor call's result names in its taskId field, or undefined when it names none. */
export const monitorTaskOf = (r: { result?: unknown }): string | undefined => {
  const fields = typeof r.result === 'object' && r.result !== null ? (r.result as { taskId?: unknown }) : {}
  return typeof fields.taskId === 'string' && fields.taskId ? fields.taskId : undefined
}

const ownMonitorsRef = { plugin: 'scope-modes', key: 'ownMonitors' } as const
// Only the newest are kept, so the record stays small over a long session. A Monitor still running
// after this many later starts is no longer counted, and the breaker then judges the session as idle.
const OWN_MONITORS_KEPT = 100

/** The task ids of the Monitors this session's own calls started, as recorded in $.state. */
export async function ownMonitorsOf($: EngineInterface): Promise<string[]> {
  return (await $.state.get(ownMonitorsRef)).value ?? []
}

/** Records a Monitor this session's own call started, by its task id, written by version so two at once both land. */
export async function noteOwnMonitor($: EngineInterface, id: string): Promise<void> {
  for (let i = 0; i < 5; i++) {
    const held = await $.state.get(ownMonitorsRef)
    const ids = held.value ?? []
    if (ids.includes(id)) return
    if ((await $.state.set(ownMonitorsRef, [...ids, id].slice(-OWN_MONITORS_KEPT), { ifVersion: held.version })).isSet) return
  }
  throw new Error("the record of this session's Monitors kept changing underneath five writes in a row")
}

/**
 * After a Monitor call of the session's own has run: records the task its result names. The Monitor
 * runs whatever happens here, so a failure is logged, never thrown into the call's result.
 */
export async function noteStartedMonitor($: EngineInterface, r: { result?: unknown }): Promise<void> {
  const id = monitorTaskOf(r)
  if (id === undefined) {
    $.ui.log("scope-modes: a Monitor call's result named no task, so a sleeping session will not rest on it", { to: 'debug' })
    return
  }
  try {
    await noteOwnMonitor($, id)
  } catch (err) {
    $.ui.log(`scope-modes: Monitor ${id} could not be recorded as this session's own, so a sleeping session will not rest on it: ${errorText(err, 'scope-modes')}`, { to: 'debug' })
  }
}
