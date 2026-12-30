import { streamErrorOf, usageReportOf } from '../bin/usage-report.ts'
import { stateDir } from './nicknames-io.ts'
import type { Run } from './readings-io.ts'
import type { Reading } from './room.ts'
import { signInIn } from './store.ts'

const MIN = 60_000

export const READ_EVERY_MS = 30 * MIN
const READ_LIMIT_S = 180
const RUNNER_TIMEOUT_MS = (READ_LIMIT_S + 30) * 1000
export const OVER_MS = RUNNER_TIMEOUT_MS + 30_000
export const LOOK_EVERY_MS = MIN
export const OLD_MS = READ_EVERY_MS + OVER_MS + LOOK_EVERY_MS

export type FableFigure = { used: number; resetsAt: number | null; at: number }
export type FableOutcome = { startedAt: number; read?: FableFigure; failed?: string }
export type FableKept = { startedAt?: number; outcome?: FableOutcome; unreadable?: string }
export type FableRead = { kind: 'never' } | { kind: 'reading'; since: number } | { kind: 'read' } | { kind: 'failed'; at: number; why: string } | { kind: 'unreadable'; why: string }

export type FableIo = {
  run: (argv: readonly string[], init: { timeoutMs: number }) => Promise<Run>
  read: (path: string) => Promise<string | undefined>
}

const basePath = (home: string, id: string) => `${stateDir(home)}/fable-week-${id}`
export const outcomePath = (home: string, id: string) => `${basePath(home, id)}.json`

const message = (err: unknown) => String((err as Error)?.message ?? err)
const isTime = (v: unknown): v is number => typeof v === 'number' && Number.isFinite(v)
const isObject = (v: unknown): v is Record<string, unknown> => !!v && typeof v === 'object' && !Array.isArray(v)

const isFigure = (v: unknown): v is FableFigure => isObject(v) && isTime(v.used) && isTime(v.at) && (v.resetsAt === null || isTime(v.resetsAt))

export const parseOutcome = (text: string): FableOutcome | string => {
  let o: unknown
  try {
    o = JSON.parse(text)
  } catch (err) {
    return `not readable JSON (${message(err)})`
  }
  if (!isObject(o) || o.v !== 1 || !isTime(o.startedAt)) return 'not the outcome of a read'
  const { read, failed } = o
  if (read !== undefined && !isFigure(read)) return 'its figure is not a figure'
  if (failed !== undefined && typeof failed !== 'string') return 'its reason is not a reason'
  if (read === undefined && failed === undefined) return 'it holds neither a figure nor a reason'
  return { startedAt: o.startedAt, ...(read === undefined ? {} : { read }), ...(failed === undefined ? {} : { failed }) }
}

export const serializeOutcome = (o: FableOutcome): string => `${JSON.stringify({ v: 1, ...o })}\n`

export const loadFable = async (io: Pick<FableIo, 'read'>, home: string, id: string): Promise<FableKept> => {
  const kept: FableKept = {}
  try {
    const started = await io.read(`${basePath(home, id)}.started`)
    const at = started === undefined ? NaN : Number.parseInt(started, 10)
    if (Number.isFinite(at)) kept.startedAt = at
    const text = await io.read(outcomePath(home, id))
    const outcome = text === undefined ? undefined : parseOutcome(text)
    if (typeof outcome === 'string') kept.unreadable = outcome
    else if (outcome) kept.outcome = outcome
  } catch (err) {
    kept.unreadable = message(err)
  }
  return kept
}

export const newestKept = (disk: FableKept, mine: FableKept | undefined): FableKept => {
  if (!mine) return disk
  const startedAt = Math.max(disk.startedAt ?? -Infinity, mine.startedAt ?? -Infinity)
  const isMineNewer = mine.outcome !== undefined && mine.outcome.startedAt >= (disk.outcome?.startedAt ?? disk.startedAt ?? -Infinity)
  return { ...(isMineNewer ? { outcome: mine.outcome as FableOutcome } : disk), ...(Number.isFinite(startedAt) ? { startedAt } : {}) }
}

export const readingOf = (f: FableFigure): Reading => ({ takenAt: f.at, fable: { used: f.used, resetsAt: f.resetsAt } })

export const isDue =(kept: FableKept, now: number): boolean =>
  [kept.startedAt, kept.outcome?.startedAt].every(at => at === undefined || Math.abs(now - at) >= READ_EVERY_MS)

export const notReadBack = (why: string) => `what the last read found could not be read back (${why})`

export const fableRead = (kept: FableKept, now: number): FableRead => {
  const { startedAt, outcome } = kept
  if (startedAt !== undefined && startedAt > (outcome?.startedAt ?? -Infinity)) {
    if (Math.abs(now - startedAt) <= OVER_MS && kept.unreadable === undefined) return { kind: 'reading', since: startedAt }
    return { kind: 'failed', at: startedAt, why: kept.unreadable === undefined ? 'the read was cut off before it finished' : notReadBack(kept.unreadable) }
  }
  if (!outcome) return kept.unreadable === undefined ? { kind: 'never' } : { kind: 'unreadable', why: kept.unreadable }
  return outcome.failed === undefined ? { kind: 'read' } : { kind: 'failed', at: outcome.startedAt, why: outcome.failed }
}

export const readCommand = (home: string, id: string, now: number): string[] => [
  ...['python3', '-I', `${home}/.claude/mods/account-room/bin/usage-read.py`],
  ...['--base', basePath(home, id), '--now', String(now), '--every', String(READ_EVERY_MS), '--'],
  ...['bash', `${home}/.claude/hooks/lib/run-with-limit.sh`, String(READ_LIMIT_S)],
  ...['env', '-u', 'CLAUDE_CODE_PLUGIN_DIRS'],
  ...['claude', '--safe-mode', '--setting-sources', '', '--strict-mcp-config', '--no-session-persistence'],
  ...['--output-format', 'stream-json', '--verbose', '-p', '/usage'],
]

const short = (words: string): string => {
  const held = signInIn(words)
  if (held) return `its words were withheld because they held ${held}`
  return words.length > 120 ? `${words.slice(0, 120)}...` : words || 'it gave no reason'
}
const lastLine = (text: string): string => short(text.trim().split('\n').pop()?.trim() ?? '')

const LEFT_RUNNING = 123
const LIMIT_REACHED = 124
const NOTHING_RUN = 125
const RUNNER_SAYS = 'run-with-limit: '

type Ended = { code: number; stderr: string } | { runnerFailed: string }
const endedOf = (code: number, stderr: string): Ended => {
  const lines = stderr.split('\n')
  const said = lines.filter(l => l.startsWith(RUNNER_SAYS)).pop()?.slice(RUNNER_SAYS.length)
  const own = lines.filter(l => !l.startsWith(RUNNER_SAYS)).join('\n')
  if (said === undefined || (code !== LEFT_RUNNING && code !== NOTHING_RUN)) return { code, stderr: own }
  const ended = code === LEFT_RUNNING ? /^the command ended in time \((exit code|signal) (\d+)\)/.exec(said) : null
  if (!ended) return { runnerFailed: said.split(': env ')[0] ?? said }
  return { code: Number(ended[2]) + (ended[1] === 'signal' ? 128 : 0), stderr: own }
}

const figureOf = (code: number, stdout: string, stderr: string, now: number): FableFigure | string => {
  if (code === LIMIT_REACHED) return `Claude Code did not answer within ${READ_LIMIT_S / 60} minutes`
  const ended = endedOf(code, stderr)
  if ('runnerFailed' in ended) return `the program that keeps its time limit failed: ${short(ended.runnerFailed)}`
  const error = streamErrorOf(stdout)
  if (ended.code !== 0) return `Claude Code exited ${ended.code}: ${error === undefined ? lastLine(ended.stderr) : short(error)}`
  if (error !== undefined) return `Claude Code answered with an error: ${short(error)}`
  const report = usageReportOf(stdout)
  if (!report.ok) return report.why
  const { limits, problems } = report.value
  if (!limits.fable) return `the usage report gives no Fable week${problems.length ? ` (${problems.join('; ')})` : ''}`
  return { ...limits.fable, at: now }
}

export type UsageRead = { kind: 'read'; read: FableFigure } | { kind: 'not-ours' } | { kind: 'failed'; why: string }

export const readUsage = async (io: Pick<FableIo, 'run'>, home: string, id: string, now: number): Promise<UsageRead> => {
  const unasked = (why: string): UsageRead => ({ kind: 'failed', why: `the usage report could not be asked for: ${why}` })
  let r: Run
  try {
    r = await io.run(readCommand(home, id, now), { timeoutMs: RUNNER_TIMEOUT_MS })
  } catch (err) {
    return unasked(message(err))
  }
  if (r.exitCode !== 0) return unasked(lastLine(r.stderr))
  let answer: unknown
  try {
    answer = JSON.parse(r.stdout)
  } catch {
    return unasked('its answer was not understood')
  }
  if (isObject(answer) && (answer.outcome === 'held' || answer.outcome === 'not-due')) return { kind: 'not-ours' }
  if (!isObject(answer) || answer.outcome !== 'ran' || typeof answer.code !== 'number' || typeof answer.stdout !== 'string' || typeof answer.stderr !== 'string') return unasked('its answer was not understood')
  const figure = figureOf(answer.code, answer.stdout, answer.stderr, now)
  return typeof figure === 'string' ? { kind: 'failed', why: figure } : { kind: 'read', read: figure }
}
