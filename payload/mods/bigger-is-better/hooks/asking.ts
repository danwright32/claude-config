// One dialog on a question or an offer at a time: what a session reads to know whether another
// session's dialog is still open, and the words that say where Dan is being asked. The record of
// an open dialog (`Asking`, offer-format-4.ts) is kept on the question or the offer itself, by the
// feature that asks it; this module holds what both features share, and writes the record only
// through the write a feature hands it.
//
// A dialog counts as open only while the process of the session that opened it is alive, and for
// at most ASKING_CAP_MS. A process is named by its number and by when it started, read from ps in
// one fixed zone and locale, so a number used again by a later process never reads as the session
// that asked.
//
// A caller can rely on: ownProcess naming the process of the session the hook runs in, or
// throwing; standing answering whether a record still counts as open, and why not where it does
// not, and throwing where ps could not say, never answering either way on a reading it did not
// get; dialogOpened writing this session's record only over what it read and never over another
// session's that still counts; dialogClosed taking off only a record of this session's own process;
// and elsewhereSaid wording where Dan is being asked from the record alone.

import type { EngineInterface } from 'claude-code'
import type { Asking } from './offer-format-4.ts'
import { ran } from './step.ts'
import { TRIES } from './versions.ts'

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

/** The process running under a number, or undefined where none is. Throws where ps could not say. */
export async function processAt($: EngineInterface, pid: number): Promise<Process | undefined> {
  return looked($, pid)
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

/**
 * How a feature keeps the record on what it asks about, a question or an offer of type T: `read`
 * gives it as the store holds it now, with the version it is held at; `asking` gives the record
 * it holds, undefined where it holds none, and null where it lies under a format that holds none;
 * and `write` writes it with the record given, or with none, over that version and answers
 * whether the write landed.
 */
export type Dialog<T> = {
  read: () => Promise<{ now: T | undefined; version: number }>
  asking: (now: T) => Asking | undefined | null
  write: (now: T, asking: Asking | undefined, version: number) => Promise<boolean>
}

/**
 * What opening a dialog came to. `own` is the process the record now names, absent where the
 * format holds no record, and `lapsed` the record of another session's that no longer counted and
 * was written over. `elsewhere` is the record of a dialog another session has open, read at
 * `nowMs`: nothing was written. `gone` says it no longer waits as it was checked: nothing was
 * written.
 */
export type Opened = { own?: Process; lapsed?: { why: Exclude<Lapsed, 'own'>; asking: Asking } } | { elsewhere: Asking; nowMs: number } | { gone: true }

const LOST = 'it was changed by another write each time it was tried'

/**
 * The record that this session's dialog is open, written before Dan is asked and only over what
 * was read, so of two sessions opening at one moment one writes it and the other reads it there
 * on its next read. `waits` says whether what the store holds still waits as the call was checked.
 * Nothing is written where another session's record still counts as open. `own` is this session's
 * process where the caller has it, as one dialog on several questions does after the first;
 * without it ps is asked. Throws where the store or ps fails, for the step that asks to say.
 */
export async function dialogOpened<T>($: EngineInterface, on: Dialog<T>, waits: (now: T) => boolean, own?: Process): Promise<Opened> {
  for (let i = 0; i < TRIES; i++) {
    const held = await on.read()
    if (held.now === undefined || !waits(held.now)) return { gone: true }
    const was = on.asking(held.now)
    if (was === null) return {}
    own ??= await ownProcess($)
    const nowMs = await $.clock.now()
    const stands = was === undefined ? undefined : await standing($, was, own, nowMs)
    if (was !== undefined && stands?.open === true) return { elsewhere: was, nowMs }
    if (!(await on.write(held.now, askingNow(own, await $.session.id(), await $.session.cwd(), nowMs), held.version))) continue
    return was !== undefined && stands?.open === false && stands.why !== 'own' ? { own, lapsed: { why: stands.why, asking: was } } : { own }
  }
  throw new Error(LOST)
}

/** What a record that could not be taken off means, for the step that says so. */
export const LEFT_OPEN = `where this session's record of it is still there, other sessions are refused a dialog on it until this session asks again, its process ends or ${ASKING_CAP_MS / 3_600_000} hours pass`

/**
 * Takes this session's record off once its dialog is over: it closed with no answer written, or
 * its hook was cut. Only a record of this session's own process is taken off, never another
 * session's, and nothing is written where there is none. `own` is that process where the caller
 * has it; without it ps is asked, and only where a record is there to judge. Throws where the
 * store or ps fails.
 */
export async function dialogClosed<T>($: EngineInterface, on: Dialog<T>, own?: Process): Promise<void> {
  for (let i = 0; i < TRIES; i++) {
    const held = await on.read()
    const was = held.now === undefined ? undefined : on.asking(held.now)
    if (held.now === undefined || was === undefined || was === null) return
    own ??= await ownProcess($)
    if (!sameProcess(was, own)) return
    if (await on.write(held.now, undefined, held.version)) return
  }
  throw new Error(LOST)
}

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
