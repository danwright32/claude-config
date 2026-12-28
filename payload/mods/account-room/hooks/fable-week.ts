import { usageReportOf } from '../bin/usage-report.ts'
import { stateDir } from './nicknames-io.ts'
import type { Run, Runner } from './readings-io.ts'
import type { Reading } from './room.ts'
import { signInIn } from './store.ts'

const MIN = 60_000

export const READ_EVERY_MS = 30 * MIN
export const ASK_AGAIN_MS = MIN
const READ_LIMIT_S = 180
const RUNNER_TIMEOUT_MS = (READ_LIMIT_S + 30) * 1000
const LIMIT_REACHED = 124

const message = (err: unknown) => String((err as Error)?.message ?? err)
const isObject = (v: unknown): v is Record<string, unknown> => !!v && typeof v === 'object' && !Array.isArray(v)

export const readCommand = (home: string, id: string, now: number): string[] => [
  ...['python3', '-I', `${home}/.claude/mods/account-room/bin/usage-read.py`],
  ...['--base', `${stateDir(home)}/fable-week-${id}`, '--now', String(now), '--every', String(READ_EVERY_MS), '--'],
  ...['bash', `${home}/.claude/hooks/lib/run-with-limit.sh`, String(READ_LIMIT_S)],
  ...['env', '-u', 'CLAUDE_CODE_PLUGIN_DIRS'],
  ...['claude', '--safe-mode', '--setting-sources', '', '--strict-mcp-config', '--no-session-persistence'],
  ...['--output-format', 'stream-json', '--verbose', '-p', '/usage'],
]

const lastLine = (text: string): string => {
  const line = text.trim().split('\n').pop()?.trim() ?? ''
  const held = signInIn(line)
  if (held) return `its words were withheld because they held ${held}`
  return line.length > 120 ? `${line.slice(0, 120)}...` : line || 'no output'
}

const fableIn = (code: number, stdout: string, stderr: string, now: number): Reading | string => {
  if (code === LIMIT_REACHED) return `Claude Code did not answer within ${READ_LIMIT_S / 60} minutes`
  if (code !== 0) return `Claude Code exited ${code}: ${lastLine(stderr)}`
  const report = usageReportOf(stdout)
  if (!report.ok) return report.why
  const { limits, problems } = report.value
  if (!limits.fable) return `the usage report gives no Fable week${problems.length ? ` (${problems.join('; ')})` : ''}`
  return { takenAt: now, fable: limits.fable }
}

export type UsageRead = { kind: 'read'; reading: Reading } | { kind: 'wait'; until: number } | { kind: 'failed'; why: string }

export const readUsage = async (run: Runner, home: string, id: string, now: number): Promise<UsageRead> => {
  const unasked = (why: string): UsageRead => ({ kind: 'failed', why: `the usage report could not be asked for: ${why}` })
  let r: Run
  try {
    r = await run(readCommand(home, id, now), { timeoutMs: RUNNER_TIMEOUT_MS })
  } catch (err) {
    return unasked(message(err))
  }
  if (r.exitCode !== 0) return unasked(lastLine(r.stderr))
  let answer: unknown
  try {
    answer = JSON.parse(r.stdout)
  } catch {
    answer = undefined
  }
  if (isObject(answer) && answer.outcome === 'held') return { kind: 'wait', until: now + ASK_AGAIN_MS }
  if (isObject(answer) && answer.outcome === 'not-due' && typeof answer.last === 'number') return { kind: 'wait', until: answer.last + READ_EVERY_MS }
  if (isObject(answer) && answer.outcome === 'ran' && typeof answer.code === 'number' && typeof answer.stdout === 'string' && typeof answer.stderr === 'string') {
    const found = fableIn(answer.code, answer.stdout, answer.stderr, now)
    return typeof found === 'string' ? { kind: 'failed', why: found } : { kind: 'read', reading: found }
  }
  return unasked('its answer was not understood')
}
