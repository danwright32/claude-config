// One dialog on a question or an offer at a time: what a session reads to know whether another
// session's dialog is still open, and the words that say where Dan is being asked. The record of
// an open dialog (`Asking`, offer-format-4.ts) is kept on the question or the offer itself, by the
// feature that asks it; this module holds what both features share and writes nothing.
//
// A dialog counts as open only while the process of the session that opened it is alive, and for
// at most ASKING_CAP_MS. A process is named by its number and by when it started, read from ps in
// one fixed zone and locale, so a number used again by a later process never reads as the session
// that asked.
//
// A caller can rely on: ownProcess naming the process of the session the hook runs in, or
// throwing; standing answering whether a record still counts as open, and why not where it does
// not, and throwing where ps could not say, never answering either way on a reading it did not
// get; and elsewhereSaid wording where Dan is being asked from the record alone.

import type { EngineInterface } from 'claude-code'
import type { Asking } from './offer-format-4.ts'
import { ran } from './step.ts'

/** How long a dialog counts as open at most, whatever its session's process does. */
export const ASKING_CAP_MS = 2 * 60 * 60 * 1000
const PS_MS = 10_000
const MINUTE_MS = 60_000

/**
 * Prints the number of a process, then when it started, and exits as ps does: 0 for a process
 * that is there, 1 with no second line for one that is not. $1 is the process, and without it the
 * process is the parent of this shell, which is the session's own: Claude Code starts a program a
 * hook runs as a child of the session's process (tests/measured-4582.txt). The zone and the locale
 * are fixed so two sessions started from different shells word one start alike.
 */
export const PROCESS_SCRIPT = 'p=${1:-$PPID}; printf "%s\\n" "$p"; LC_ALL=C TZ=UTC /bin/ps -o lstart= -p "$p"'

/** A process, by its number and when it started. */
export type Process = { pid: number; started: string }

const flat = (text: string) => text.replace(/\s+/g, ' ').trim()

// The script's answer for one process: the process, undefined where ps says there is none, or a
// throw where it said neither.
async function looked($: EngineInterface, pid?: number): Promise<Process | undefined> {
  const r = await ran($, ['/bin/sh', '-c', PROCESS_SCRIPT, 'bigger-is-better', ...(pid === undefined ? [] : [String(pid)])], { timeoutMs: PS_MS })
  const [first = '', ...rest] = r.stdout.split('\n')
  const named = Number(first.trim())
  const started = flat(rest.join(' '))
  if (!Number.isInteger(named) || named < 1 || (pid !== undefined && named !== pid)) throw new Error(`ps was asked about ${pid === undefined ? "the session's own process" : `process ${pid}`} and named ${flat(first).slice(0, 40) || 'none'}`)
  if (r.exitCode === 0 && started !== '') return { pid: named, started }
  if (r.exitCode === 1 && started === '' && flat(r.stderr) === '') return undefined
  throw new Error(`ps could not say whether process ${named} is running (exit ${r.exitCode}${flat(r.stderr) ? `: ${flat(r.stderr).slice(0, 120)}` : ''})`)
}

/** The process of the session this hook runs in. Throws where ps does not name it. */
export async function ownProcess($: EngineInterface): Promise<Process> {
  const own = await looked($)
  if (own === undefined) throw new Error("ps found no process for the session's own")
  return own
}

/** Whether a record is of this process: a dialog this session opened itself, which never refuses it one. */
export const sameProcess = (asking: Asking, own: Process): boolean => asking.pid === own.pid && asking.started === own.started

/** Why a record of an open dialog no longer counts: it is this session's own, it is past the cap, or its session's process has ended. */
export type Lapsed = 'own' | 'too-old' | 'process-ended'

/**
 * Whether the dialog `asking` records still counts as open for the session whose process is `own`:
 * it was opened by another process, less than ASKING_CAP_MS ago, and that process is still running
 * with the start the record names. Throws where ps could not say whether it runs.
 */
export async function standing($: EngineInterface, asking: Asking, own: Process, nowMs: number): Promise<{ open: true } | { open: false; why: Lapsed }> {
  if (sameProcess(asking, own)) return { open: false, why: 'own' }
  const opened = Date.parse(asking.at)
  if (Number.isNaN(opened) || nowMs - opened >= ASKING_CAP_MS) return { open: false, why: 'too-old' }
  const runs = await looked($, asking.pid)
  return runs !== undefined && runs.started === asking.started ? { open: true } : { open: false, why: 'process-ended' }
}

/** The record of a dialog this session opens now. */
export const askingNow = (own: Process, session: string, cwd: string, nowMs: number): Asking => ({ session, pid: own.pid, started: own.started, cwd, at: new Date(nowMs).toISOString() })

// How long ago a dialog opened, in minutes: one is never older than the cap when this is said.
const since = (thenMs: number, nowMs: number): string => {
  const minutes = Math.floor(Math.max(0, nowMs - thenMs) / MINUTE_MS)
  return minutes < 1 ? 'less than a minute ago' : `${minutes} minute${minutes === 1 ? '' : 's'} ago`
}

/**
 * What a session refused a dialog is told, after the words that name the question or the offer
 * (`what`, which completes "Dan is already being asked"): the session that has the dialog, that
 * nothing was asked here, and what to do. `held` says what this same call does once that dialog
 * is answered.
 */
export const elsewhereSaid = (what: string, asking: Asking, nowMs: number, held: string): string =>
  `Dan is already being asked ${what} in another session: the one working in ${asking.cwd || 'a folder it did not name'} (session ${asking.session}), where the dialog opened ${since(Date.parse(asking.at), nowMs)}. ` +
  `One dialog on it is open at a time, so nothing was asked here and nothing is recorded. Tell Dan in one line that it waits for him in that session. ` +
  `Send the same call again only once that dialog is closed: ${held}`
