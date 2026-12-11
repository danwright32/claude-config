// A mod's way onto the floor of GitHub allowance every bulk reader stops at, hooks/lib/gh-allowance.sh:
// once an answer leaves its hourly bucket under the floor kept for merges and status checks, the run
// is stopped, and every later read of that run is refused without asking GitHub. A mod cannot source
// a shell library, so it runs the library's call mode, as the Python twin does; the reading, the
// floor, the stop, its sentence, the retries and the once a run warning stay in the library alone,
// and hooks/test-gh-allowance.sh holds the command built here to the library.
//
// Pure: the caller runs the argv itself ($.process.run in a hook) and keeps one AllowanceRun for
// every read of one run. Kept here and copied byte for byte into each mod that uses it
// (hooks/mod-kit/ghallowance.ts, which tools/check-mod-shared-parts.sh holds to this one).

/** The installed library, under the home folder, where the sync puts the hooks. */
export const allowanceLib = (home: string): string => `${home}/.claude/hooks/lib/gh-allowance.sh`

/**
 * One run of a reader: the library and the id every read of the run carries as GHA_RUN. A stop the
 * library finds on one read holds every later read with the same id, and its warning that no
 * allowance header was read is said once for the id. A hook has no process of its own to name the
 * run after, so a reader makes one of these when its run starts and hands it to every read.
 */
export type AllowanceRun = { lib: string; run: string }

/** A new run of `reader`, started at `nowMs` on the caller's clock, with a random part: the
 *  library keeps a stop under the id, and an id used again would take up an older run's stop. */
export const allowanceRun = (lib: string, reader: string, nowMs: number): AllowanceRun => ({
  lib,
  run: `${reader.replace(/[^\w-]/g, '_')}.${Math.floor(nowMs)}.${Math.random().toString(36).slice(2, 10)}`,
})

/**
 * The argv that runs `gh WORDS` through the library in this run, in place of gh itself. A hook bounds
 * each read with its own timeout, and the kill reaches bash but not a sleep or gh under it, so the
 * library neither tries a read again nor waits for a reset here: the hook's own limit is the bound.
 * The settings are in the command, so none the mod inherited can win.
 */
export const viaAllowance = (a: AllowanceRun, words: readonly string[]): string[] =>
  ['env', `GHA_RUN=${a.run}`, 'GH_ALLOWANCE_RETRIES=0', 'GH_ALLOWANCE_WAIT=0', 'bash', a.lib, 'call', ...words]

/** The gh words of an argv viaAllowance built, and its run id; null for any other argv. */
export const allowanceCall = (argv: readonly string[]): { words: string[]; run: string } | null => {
  if (argv[0] !== 'env') return null
  const bash = argv.indexOf('bash')
  if (bash < 2 || argv[bash + 2] !== 'call' || !argv.slice(1, bash).every(w => /^\w+=/.test(w))) return null
  const run = argv.slice(1, bash).find(w => w.startsWith('GHA_RUN='))
  if (run === undefined) return null
  return { words: argv.slice(bash + 3), run: run.slice('GHA_RUN='.length) }
}

/** The exit the library gives a read it refused, or cut short, because the run is under the floor. */
export const ALLOWANCE_STOP_EXIT = 75
/** The words the library's line saying so starts with. */
export const ALLOWANCE_MARK = 'STOPPED FOR THE GITHUB ALLOWANCE:'

/**
 * The library's line saying the run is stopped, when a read ended for that: the exit is 75 and the
 * line is on stderr. Null for any other answer, a gh that exited 75 for its own reasons included.
 */
export const allowanceStop = (r: { exitCode: number; stderr: string }): string | null => {
  if (r.exitCode !== ALLOWANCE_STOP_EXIT) return null
  return r.stderr.split('\n').find(l => l.startsWith(ALLOWANCE_MARK))?.trim() ?? null
}

/**
 * A runner of `[program, ...words]` that sends gh's reads through the library in run `a`, for a
 * caller that hands a runner on (mod-kit's askAnyAccount). `gh auth` (gh's own accounts, never
 * GitHub's allowance) and every other program run as they are. A read the floor refused comes back
 * with the floor's line as its stderr, so a caller reading the first line reads the floor's words.
 * A caller writing to GitHub keeps its own runner for the write: the floor is for reads.
 */
export const throughAllowance = <A extends unknown[], R extends { exitCode: number; stdout: string; stderr: string }>(
  a: AllowanceRun,
  run: (argv: string[], ...rest: A) => Promise<R>,
) => async (argv: string[], ...rest: A): Promise<R> => {
  if (argv[0] !== 'gh' || argv[1] === 'auth') return run(argv, ...rest)
  const r = await run(viaAllowance(a, argv.slice(1)), ...rest)
  const held = allowanceStop(r)
  return held ? { ...r, stderr: held } : r
}

/**
 * The library's warning that a read carried no allowance header, so the floor was not kept for it:
 * said once a run, on the stderr of a read that worked, which a caller reading only a failed read's
 * stderr never shows. Null when the read's stderr holds none.
 */
export const allowanceWarning = (stderr: string): string | null =>
  stderr.split('\n').find(l => l.startsWith('gh-allowance: no allowance header was read'))?.trim() ?? null
