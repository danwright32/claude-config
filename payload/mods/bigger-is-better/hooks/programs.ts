// The one way the bigger is better guard starts a program: every git, gh and shell the mod runs is
// started by `started` here, and nowhere else calls the engine's process call
// (tests/test-bigger-is-better-programs.sh fails on one that does). This module imports no record
// file, so the record files' own writes start their shell here too, and it can write no line and
// say nothing itself: a hook reaches it through step.ts's `ran`, which writes and says for it,
// and only a module step.ts is built on, or one loaded outside a hook, calls it directly.
//
// What a caller can rely on:
// - A folder that is gone is never started in. With a folder to fall back to (`instead`) that is
//   there, the program runs in that one and the answer names the folder that was gone; with none,
//   `FolderGone` is thrown, which the mod's failure line says once a session for that folder.
// - A program named without a folder (gh, git) is started as the engine finds it. Where the engine
//   cannot start it in a folder that is there, it is looked for the way the Bash tool finds a
//   program, in the PATH of the session's shell snapshot, and started by the path found there for
//   the rest of the session. Where that finds none either, the throw says both.
// - A program given `until` runs no longer than it leaves, the finding of where it is included,
//   and is not started once it has passed; either way `CutOff` is thrown, never its answer. The
//   engine stops a program at its time limit with every process under it, so a program cut off
//   leaves nothing running (measured, #5005).

import type { EngineInterface } from 'claude-code'
import { MOD } from './feature.ts'
import { errorText } from './mod-kit/skew.ts'

export type Started = Awaited<ReturnType<EngineInterface['process']['run']>>
/**
 * When something waiting on a program by the clock stops waiting: `at`, on the guard's clock, and
 * `what` names what waits, as a line says it ("the wait at the end of the turn").
 */
export type Until = { at: number; what: string }
/**
 * How a program is started. `cwd` is where it runs, and `instead` the folder it runs in once `cwd`
 * is gone. `timeoutMs` is its own limit, and `until` the end of whatever waits on it, where sooner.
 */
export type StartInit = { cwd?: string; instead?: string; env?: Record<string, string>; stdin?: string; timeoutMs: number; until?: Until | undefined }

/** A program stopped, or never started, because what waited on it stopped waiting. `ranMs` is null for one never started. */
export class CutOff extends Error {
  readonly program: string
  readonly ranMs: number | null
  readonly what: string
  constructor(program: string, ranMs: number | null, what: string) {
    super(ranMs === null ? `${program} was not started, since ${what} had run out` : `${program} was stopped after ${ranMs} ms, when ${what} ran out`)
    this.name = 'CutOff'
    this.program = program
    this.ranMs = ranMs
    this.what = what
  }
}

/** A folder a program was to run in that is no longer there, with nowhere it could run instead. */
export class FolderGone extends Error {
  readonly folder: string
  readonly program: string
  constructor(program: string, folder: string) {
    super(`${program} was to run in ${folder}, which is gone`)
    this.name = 'FolderGone'
    this.folder = folder
    this.program = program
  }
}

// The text a rejection carries, as the engine wrote it: the readable form names a failed start as a
// missing file, which a missing folder or a missing program both read as.
const rawText = (err: unknown): string => {
  const m = typeof err === 'object' && err !== null ? (err as { message?: unknown }).message : undefined
  return typeof m === 'string' ? m : String(err)
}

/** Whether a rejection is the engine's spawn saying it could not start the program at all. */
export const notStarted = (err: unknown): boolean => {
  const text = rawText(err)
  return /\bENOENT\b/.test(text) && /spawn/.test(text)
}

/**
 * The Bash tool runs each command in the shell its session's snapshot was taken from, with that
 * snapshot sourced first, so a program it finds is one `command -v` finds there. $1 is the home
 * folder and $2 the program. The newest snapshot is the one read: every snapshot on a Mac is taken
 * from the same login shell. Exit 3: no snapshot; 4: a snapshot of a shell this does not know.
 */
export const FIND_SCRIPT = [
  's=',
  'for f in "$1"/.claude/shell-snapshots/snapshot-*.sh; do',
  '  [ -f "$f" ] || continue',
  '  if [ -z "$s" ] || [ "$f" -nt "$s" ]; then s=$f; fi',
  'done',
  '[ -n "$s" ] || exit 3',
  'case "${s##*/}" in snapshot-zsh-*) sh=/bin/zsh ;; snapshot-bash-*) sh=/bin/bash ;; *) exit 4 ;; esac',
  'exec "$sh" -c \'. "$1" >/dev/null 2>&1 </dev/null; command -v -- "$2"\' "$sh" "$s" "$2"',
].join('\n')
export const FIND_MS = 10_000
export const findArgv = (home: string, program: string): string[] => ['/bin/sh', '-c', FIND_SCRIPT, 'bigger-is-better', home, program]

/** What the finding answered: the program's absolute path, or why there is none. */
export const foundIn = (r: { exitCode: number; stdout: string; stderr: string }): { at: string } | { why: string } => {
  const at = r.stdout.trim().split('\n').pop() ?? ''
  if (r.exitCode === 0 && at.startsWith('/')) return { at }
  if (r.exitCode === 3) return { why: 'no shell snapshot of the Bash tool was found' }
  if (r.exitCode === 4) return { why: "the Bash tool's shell snapshot is of a shell the guard does not read" }
  return { why: 'its shell does not find it either' }
}

const foundRef = { plugin: 'bigger-is-better', key: 'programsFound' } as const

// The paths this session found, by program. What is kept outlives its session, and a path a past
// session found may since have moved, so one kept under another session's id counts for nothing.
async function foundThisSession($: EngineInterface, session: string): Promise<Record<string, string>> {
  const kept = (await $.state.get(foundRef)).value
  const x = typeof kept === 'object' && kept !== null ? (kept as { session?: unknown; found?: unknown }) : {}
  if (x.session !== session || typeof x.found !== 'object' || x.found === null) return {}
  return Object.fromEntries(Object.entries(x.found).filter((e): e is [string, string] => typeof e[1] === 'string' && e[1].startsWith('/')))
}

async function foundBefore($: EngineInterface, program: string): Promise<string | null> {
  return (await foundThisSession($, await $.session.id()))[program] ?? null
}

async function keepFound($: EngineInterface, program: string, at: string): Promise<void> {
  const session = await $.session.id()
  await $.state.set(foundRef, { session, found: { ...(await foundThisSession($, session)), [program]: at } })
}

// Where the Bash tool finds a program.
async function bashFinds($: EngineInterface, program: string, until: Until | undefined): Promise<{ at: string } | { why: string }> {
  const home = (await $.env.get('HOME')) ?? ''
  if (!home.startsWith('/')) return { why: "HOME is not set, so the Bash tool's shell snapshot could not be found" }
  return foundIn(await within($, program, findArgv(home, program), { timeoutMs: FIND_MS }, until))
}

// One run of the engine's, no longer than `until` leaves and none once it has passed. `name` is
// the program as the caller named it, which a cut off line says.
async function within($: EngineInterface, name: string, argv: readonly string[], opts: { timeoutMs: number }, until: Until | undefined): Promise<Started> {
  if (until === undefined) return $.process.run(argv, opts)
  const from = await $.clock.now()
  const left = until.at - from
  if (left <= 0) throw new CutOff(name, null, until.what)
  try {
    return await $.process.run(argv, { ...opts, timeoutMs: Math.min(opts.timeoutMs, left) })
  } catch (err) {
    const now = await $.clock.now()
    // Past the end, whatever the engine said: its limit was the end's, or the program ran on to it.
    if (now >= until.at && !notStarted(err)) throw new CutOff(name, now - from, until.what)
    throw err
  }
}

/**
 * One program started, and the folder asked for where it was gone and another was used (null where
 * it ran where it was asked to). Throws `FolderGone`, the engine's own failure, or, for a program
 * neither the engine nor the Bash tool's shell can find, a failure that says so.
 *
 * Where a program was found is kept only to save asking the shell again, so a state that cannot be
 * read or written never stops the program being looked for and run: each such failure is handed
 * back in `unkept` for the caller to say, since nothing here can say one.
 */
export async function started($: EngineInterface, argv: readonly string[], init: StartInit): Promise<{ r: Started; gone: string | null; unkept: unknown[] }> {
  const program = argv[0] ?? ''
  let cwd = init.cwd
  let gone: string | null = null
  const unkept: unknown[] = []
  if (cwd !== undefined && !(await $.fs.exists(cwd))) {
    if (init.instead === undefined || !(await $.fs.exists(init.instead))) throw new FolderGone(program, cwd)
    gone = cwd
    cwd = init.instead
  }
  const opts = { timeoutMs: init.timeoutMs, ...(cwd !== undefined ? { cwd } : {}), ...(init.env ? { env: init.env } : {}), ...(init.stdin !== undefined ? { stdin: init.stdin } : {}) }
  if (program.includes('/')) return { r: await within($, program, argv, opts, init.until), gone, unkept }
  let first: unknown
  try {
    return { r: await within($, program, argv, opts, init.until), gone, unkept }
  } catch (err) {
    if (!notStarted(err)) throw err
    first = err
  }
  // Asked only once the engine could not start it, so a session whose own PATH finds it reads nothing more.
  let before: string | null = null
  try {
    before = await foundBefore($, program)
  } catch (err) {
    unkept.push(err)
  }
  const found = before !== null ? { at: before } : await bashFinds($, program, init.until)
  if ('why' in found) throw new Error(`${program} could not be started (${errorText(first, MOD)}), and the Bash tool's shell was asked where it is: ${found.why}`)
  // A state that could not be read is not written to either: the one failure is the one said.
  if (before === null && unkept.length === 0) {
    try {
      await keepFound($, program, found.at)
    } catch (err) {
      unkept.push(err)
    }
  }
  return { r: await within($, program, [found.at, ...argv.slice(1)], opts, init.until), gone, unkept }
}
