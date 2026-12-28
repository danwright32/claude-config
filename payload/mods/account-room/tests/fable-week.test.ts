import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { ASK_AGAIN_MS, READ_EVERY_MS, readCommand, readUsage } from '../hooks/fable-week.ts'

const MIN = 60_000
const NOW = Date.UTC(2026, 9, 4, 12, 0)
const HOME = `${'/Users'}/x`

type Ran = { exitCode: number; stdout: string; stderr: string }

const limits = [
  { kind: 'weekly_all', percent: 32, resets_at: '2026-10-07T15:00:00+00:00', scope: null },
  { kind: 'weekly_scoped', percent: 87, resets_at: '2026-10-07T15:00:00+00:00', scope: { model: { display_name: 'Fable' }, surface: null } },
]
const report = (rows: unknown[]) => JSON.stringify({ type: 'assistant', usage_report: { rate_limits: { limits: rows } } })
const answers = (o: object): Ran => ({ exitCode: 0, stdout: JSON.stringify(o), stderr: '' })
const ran = (code: number, stdout: string, stderr = '') => answers({ outcome: 'ran', code, stdout, stderr })

const reading = async (answer: Ran | Error) => {
  const asked: { argv: readonly string[]; timeoutMs: number }[] = []
  const run = async (argv: readonly string[], init: { timeoutMs: number }) => {
    asked.push({ argv, ...init })
    if (answer instanceof Error) throw answer
    return answer
  }
  return { got: await readUsage(run, HOME, 'acct', NOW), asked }
}

test("the run loads none of this setup's hooks or mods, saves no session, and is under the limit that ends its process group", () => {
  const argv = readCommand(HOME, 'acct', NOW)
  const at = argv.indexOf('--')
  expect(argv.slice(0, at)).toEqual(['python3', '-I', `${HOME}/.claude/mods/account-room/bin/usage-read.py`, '--base', `${HOME}/.claude/state/account-room/fable-week-acct`, '--now', String(NOW), '--every', String(30 * MIN)])
  const run = argv.slice(at + 1)
  expect(run.slice(0, 7)).toEqual(['bash', `${HOME}/.claude/hooks/lib/run-with-limit.sh`, '180', 'env', '-u', 'CLAUDE_CODE_PLUGIN_DIRS', 'claude'])
  for (const flag of ['--safe-mode', '--no-session-persistence', '--strict-mcp-config']) expect(run).toContain(flag)
  expect(run[run.indexOf('--setting-sources') + 1]).toBe('')
  expect(run.slice(-2)).toEqual(['-p', '/usage'])
})

test('a report read gives the Fable week, dated by when the read started, and only the Fable week', async () => {
  const { got, asked } = await reading(ran(0, report(limits)))
  expect(got).toEqual({ kind: 'read', reading: { takenAt: NOW, fable: { used: 87, resetsAt: Date.parse('2026-10-07T15:00:00Z') } } })
  expect(asked).toHaveLength(1)
  expect(asked[0]?.timeoutMs).toBeGreaterThan(180_000)
})

test('a read not yet due waits until 30 minutes after the last one started, and a claim another session holds is asked about again in a minute', async () => {
  expect(READ_EVERY_MS).toBe(30 * MIN)
  expect(ASK_AGAIN_MS).toBe(MIN)
  expect((await reading(answers({ outcome: 'not-due', last: NOW - 10 * MIN }))).got).toEqual({ kind: 'wait', until: NOW + 20 * MIN })
  expect((await reading(answers({ outcome: 'held' }))).got).toEqual({ kind: 'wait', until: NOW + MIN })
})

test('each way a read fails says what was found', async () => {
  const why = async (answer: Ran | Error) => {
    const { got } = await reading(answer)
    return got.kind === 'failed' ? got.why : got.kind
  }
  expect(await why(new Error('spawn python3 ENOENT'))).toBe('the usage report could not be asked for: spawn python3 ENOENT')
  expect(await why({ exitCode: 1, stdout: '', stderr: 'Traceback\nOSError: No space left on device\n' })).toBe('the usage report could not be asked for: OSError: No space left on device')
  expect(await why({ exitCode: 0, stdout: 'nonsense', stderr: '' })).toBe('the usage report could not be asked for: its answer was not understood')
  expect(await why(answers({ outcome: 'not-due' }))).toBe('the usage report could not be asked for: its answer was not understood')
  expect(await why(ran(124, ''))).toBe('Claude Code did not answer within 3 minutes')
  expect(await why(ran(1, '', 'Invalid API key\n'))).toBe('Claude Code exited 1: Invalid API key')
  expect(await why(ran(1, ''))).toBe('Claude Code exited 1: no output')
  expect(await why(ran(0, 'not a report'))).toBe('the output holds no usage report')
  expect(await why(ran(0, report(limits.slice(0, 1))))).toBe('the usage report gives no Fable week')
  expect(await why(ran(0, report([...limits.slice(0, 1), { ...limits[1], percent: 'lots' }])))).toBe('the usage report gives no Fable week (the weekly_scoped limit has a percent that is not a number from 0 to 100)')
  const secret = `gho_${'a'.repeat(36)}`
  expect(await why(ran(1, '', `bad ${secret}`))).toBe('Claude Code exited 1: its words were withheld because they held a GitHub token')
})
