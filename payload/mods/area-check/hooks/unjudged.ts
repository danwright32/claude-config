// An edit or command the area check could not judge (#4469): what each failure leaves behind, and
// the words its hold is said in. Pure, so every rule here is tested without the engine.
//
// The check failing says nothing about the call, so the call is held, never let through and never
// refused for good. A first failure is held with one way on: send it again, and the check judges it
// then. A failure of the same call again inside RETRY_WINDOW_MS stays held and adds a second way,
// so nobody is left with a call that can never run: whoever was held may decide proceed with a
// reason, and the call is then let through once, with a line in the log saying it was not judged.
// That one pass is used only if the check fails once more; a check that answers judges the call as
// any other, and the decision is dropped.

import { DECIDE_TOOL, unreadTypeLead, type AgentKind } from './rules.ts'

/** How long one failure is remembered: a failure later than this after the last is a first one again. */
export const RETRY_WINDOW_MS = 10 * 60_000

/** How many calls that could not be judged are remembered at once, the oldest dropped first. */
export const UNJUDGED_MAX = 50

export type Unjudged = {
  key: string
  agent: string | null
  what: string
  why: string
  id: string
  at: number
  times: number
  command?: string
  proceed?: { reason: string; who?: AgentKind; command?: string }
}

export const COMMAND_WHAT = 'Bash command'

type Failure = Pick<Unjudged, 'key' | 'agent' | 'what' | 'why' | 'id' | 'command'>

const spends = (pass: NonNullable<Unjudged['proceed']>, f: Failure) => pass.command === undefined || pass.command === f.command

const live = (list: readonly Unjudged[], now: number) => list.filter(u => now - u.at < RETRY_WINDOW_MS)

/**
 * The list after one more failure of a call: `entry`, the failure counted and held, or `passed`,
 * the decided entry this failure spends, which lets the call through once and is gone.
 */
export const nextUnjudged = (list: readonly Unjudged[], f: Failure, now: number): { list: Unjudged[]; entry: Unjudged } | { list: Unjudged[]; passed: Unjudged } => {
  const kept = live(list, now)
  const had = kept.find(u => u.key === f.key)
  const rest = kept.filter(u => u.key !== f.key)
  if (had?.proceed && spends(had.proceed, f)) return { list: rest, passed: had }
  const entry: Unjudged = { ...f, at: now, times: (had?.times ?? 0) + 1 }
  return { list: [...rest, entry].slice(-UNJUDGED_MAX), entry }
}

/** The hold a decision may be taken on: one that failed at least twice, under its latest call id, by whoever was held. */
export const decidable = (list: readonly Unjudged[], id: string, agent: string | null, now: number): Unjudged | undefined =>
  live(list, now).find(u => u.id === id && u.agent === agent && u.times >= 2 && !u.proceed)

export const passOf = (u: Unjudged, reason: string, who?: AgentKind, tied = false): NonNullable<Unjudged['proceed']> => ({
  reason,
  ...(who ? { who } : {}),
  ...(tied && u.command !== undefined ? { command: u.command } : {}),
})

export const proceeded = (list: readonly Unjudged[], id: string, reason: string, now: number, who?: AgentKind, tied = false): Unjudged[] =>
  list.map(u => (u.id === id ? { ...u, at: now, proceed: passOf(u, reason, who, tied) } : u))

const counted = (u: Pick<Unjudged, 'times'>) => (u.times < 2 ? '' : u.times === 2 ? ' a second time' : ` ${u.times} times in a row`)

const noDecideTool = (u: Unjudged): string =>
  u.agent === null
    ? ''
    : ` If you have no ${DECIDE_TOOL} tool, and one ToolSearch for it finds none, waiting and sending it again is your only way on: do not reach the same end with another command or tool. While it stays held, go on with the work that does not need it, and report in your hand back the id of this call (${u.id}), the call as you sent it and the reason above.`

export const unjudgedReaderProblem = (u: Unjudged, unread?: string): string | undefined =>
  u.command !== undefined
    ? undefined
    : `${unreadTypeLead(unread)}A reader changes nothing in a repository, and this ${u.what} could not be judged, so no decision of yours lets it through: wait a minute and send it again, unchanged, and the check judges it then. While it stays held, go on with the work that does not need it, and report in your hand back the id of this call (${u.id}), the call as you sent it and the reason it was held.`

export const unjudgedRefusal = (u: Unjudged): string => {
  const head = `The area check could not judge this ${u.what}${counted(u)} (${u.why})`
  if (u.times < 2) return `${head}, so it is held: nothing was decided about it. Send it again, unchanged, and the check judges it then.`
  return `${head}, so it is still held. Either wait a minute and send it again, unchanged, and the check judges it then; or decide it yourself: call ${DECIDE_TOOL} with {"call": "${u.id}", "decision": "proceed", "reason": "<why this change adds no structural problem to the file>"}, then send it again, unchanged. It is then let through once, and the log records that it was not judged, with your reason.${noDecideTool(u)}`
}

/** The grey card under the held call. */
export const unjudgedCard = (u: Unjudged): { reason: string; safeWay: string } => ({
  reason: `The area check could not judge this ${u.what}${counted(u)} (${u.why}). Nothing was decided about it.`,
  safeWay: u.times < 2 ? 'Send it again, unchanged.' : 'Wait a minute and send it again, unchanged, or decide it with the decide tool.',
})

/** Why a decision other than proceed cannot be taken on a call that was never judged. */
export const notJudgedProblem = (u: Unjudged): string =>
  `This ${u.what} could not be judged, so there is nothing to fold a fix into or restructure: decide proceed with a reason, or wait a minute and send it again, unchanged.`

/** What the decide tool answers once the decision is recorded. */
export const proceedRecorded = (u: Unjudged): string => `Recorded: this ${u.what} goes ahead once without being judged. Send it again, unchanged.`
