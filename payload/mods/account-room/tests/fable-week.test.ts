import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { OVER_MS, READ_EVERY_MS, fableRead, isDue, loadFable, newestKept, parseOutcome, readCommand, readUsage, serializeOutcome } from '../hooks/fable-week.ts'
import type { FableIo } from '../hooks/fable-week.ts'

const MIN = 60_000
const HOUR = 60 * MIN
const NOW = Date.UTC(2026, 9, 4, 12, 0)
const HOME = `${'/Users'}/x`
const BASE = `${HOME}/.claude/state/account-room/fable-week-acct`

const limits = [
  { kind: 'weekly_all', percent: 32, resets_at: '2026-10-07T15:00:00+00:00', scope: null },
  { kind: 'weekly_scoped', percent: 87, resets_at: '2026-10-07T15:00:00+00:00', scope: { model: { display_name: 'Fable' }, surface: null } },
]
const report = (rows: unknown[]) => JSON.stringify({ type: 'assistant', usage_report: { rate_limits: { limits: rows } } })
const ran = (code: number, stdout: string, stderr = '') => ({ exitCode: 0, stdout: JSON.stringify({ outcome: 'ran', code, stdout, stderr }), stderr: '' })

const io = (answer: Awaited<ReturnType<FableIo['run']>> | Error, files: Record<string, string> = {}) => {
  const runs: { argv: readonly string[]; timeoutMs?: number }[] = []
  const it: FableIo = {
    run: async (argv, init) => {
      runs.push({ argv, ...init })
      if (answer instanceof Error) throw answer
      return answer
    },
    read: async path => files[path],
  }
  return { it, runs, files }
}

test('a read is due at the first look and 30 minutes after the last one started, whether that one worked or failed', () => {
  expect(READ_EVERY_MS).toBe(30 * MIN)
  expect(isDue({}, NOW)).toBe(true)
  expect(isDue({ startedAt: NOW - 30 * MIN + 1 }, NOW)).toBe(false)
  expect(isDue({ startedAt: NOW - 30 * MIN }, NOW)).toBe(true)
  const failed = { startedAt: NOW - 29 * MIN, failed: 'x' }
  expect(isDue({ startedAt: failed.startedAt, outcome: failed }, NOW)).toBe(false)
  expect(isDue({ outcome: failed }, NOW)).toBe(false)
  expect(isDue({ startedAt: NOW + 5 }, NOW)).toBe(false)
  expect(isDue({ startedAt: NOW + 31 * MIN }, NOW)).toBe(true)
})

test('never read, being read, read, failed and cut off are five different answers', () => {
  const read = { used: 40, resetsAt: null, at: NOW - 5 * MIN }
  expect(fableRead({}, NOW)).toEqual({ kind: 'never' })
  expect(fableRead({ startedAt: NOW - 1000 }, NOW)).toEqual({ kind: 'reading', since: NOW - 1000 })
  expect(fableRead({ startedAt: NOW - 5 * MIN, outcome: { startedAt: NOW - 5 * MIN, read } }, NOW)).toEqual({ kind: 'read' })
  expect(fableRead({ startedAt: NOW - 5 * MIN, outcome: { startedAt: NOW - 5 * MIN, failed: 'no report' } }, NOW)).toEqual({ kind: 'failed', at: NOW - 5 * MIN, why: 'no report' })
  expect(fableRead({ startedAt: NOW - OVER_MS, outcome: { startedAt: NOW - 40 * MIN, read } }, NOW)).toEqual({ kind: 'reading', since: NOW - OVER_MS })
  expect(fableRead({ startedAt: NOW - OVER_MS - 1 }, NOW)).toEqual({ kind: 'failed', at: NOW - OVER_MS - 1, why: 'the read was cut off before it finished' })
})

test('the outcome reads back as written, and one that is not an outcome is a reason, never a read that found nothing', () => {
  const o = { startedAt: NOW, read: { used: 27, resetsAt: NOW + MIN, at: NOW }, failed: 'x' }
  expect(parseOutcome(serializeOutcome(o))).toEqual(o)
  for (const bad of ['', '[]', '{"v":2,"startedAt":1}', '{"v":1}', '{"v":1,"startedAt":1}', '{"v":1,"startedAt":1,"read":{"used":"27","resetsAt":null,"at":1}}']) expect(typeof parseOutcome(bad)).toBe('string')
})

test('what is kept on disk is read for the one account, and an outcome that cannot be read back says so', async () => {
  const good = io(new Error('not run'), { [`${BASE}.started`]: String(NOW), [`${BASE}.json`]: serializeOutcome({ startedAt: NOW, failed: 'x' }) })
  expect(await loadFable(good.it, HOME, 'acct')).toEqual({ startedAt: NOW, outcome: { startedAt: NOW, failed: 'x' } })
  expect(await loadFable(good.it, HOME, 'other')).toEqual({})
  const broken = await loadFable(io(new Error('not run'), { [`${BASE}.started`]: String(NOW - MIN), [`${BASE}.json`]: '{' }).it, HOME, 'acct')
  const said = fableRead(broken, NOW)
  expect(said.kind === 'failed' && said.why).toContain('what the last read found could not be read back')
  expect(isDue(broken, NOW)).toBe(false)
})

test("what this session knows of a read stands where the disk does not have it yet, and never over a newer read's", () => {
  const read = { used: 40, resetsAt: null, at: NOW }
  const mine = { startedAt: NOW, outcome: { startedAt: NOW, read } }
  expect(newestKept({ startedAt: 5 }, undefined)).toEqual({ startedAt: 5 })
  expect(newestKept({}, { startedAt: NOW })).toEqual({ startedAt: NOW })
  expect(newestKept({ startedAt: NOW, unreadable: 'x' }, mine)).toEqual(mine)
  const newer = { startedAt: NOW + MIN, outcome: { startedAt: NOW + MIN, failed: 'x' } }
  expect(newestKept(newer, mine)).toEqual(newer)
  expect(newestKept({ startedAt: NOW - HOUR, outcome: { startedAt: NOW - HOUR, read } }, { startedAt: NOW })).toEqual({ startedAt: NOW, outcome: { startedAt: NOW - HOUR, read } })
})

test("the run loads none of this setup's hooks or mods, saves no session, and is under the limit that ends its process group", () => {
  const argv = readCommand(HOME, 'acct', NOW)
  const at = argv.indexOf('--')
  expect(argv.slice(0, at)).toEqual(['python3', '-I', `${HOME}/.claude/mods/account-room/bin/usage-read.py`, '--base', BASE, '--now', String(NOW), '--every', String(READ_EVERY_MS)])
  const run = argv.slice(at + 1)
  expect(run.slice(0, 6)).toEqual(['bash', `${HOME}/.claude/hooks/lib/run-with-limit.sh`, '180', 'env', '-u', 'CLAUDE_CODE_PLUGIN_DIRS'])
  expect(run[6]).toBe('claude')
  for (const flag of ['--safe-mode', '--no-session-persistence', '--strict-mcp-config']) expect(run).toContain(flag)
  expect(run[run.indexOf('--setting-sources') + 1]).toBe('')
  expect(run.slice(-2)).toEqual(['-p', '/usage'])
})

test('a report read gives the Fable week, dated by when the read started, and only the Fable week', async () => {
  const { it, runs } = io(ran(0, report(limits)))
  expect(await readUsage(it, HOME, 'acct', NOW)).toEqual({ kind: 'read', read: { used: 87, resetsAt: Date.parse('2026-10-07T15:00:00Z'), at: NOW } })
  expect(runs).toHaveLength(1)
  expect(runs[0]?.timeoutMs).toBeGreaterThan(180_000)
  expect(runs[0]?.timeoutMs).toBeLessThan(OVER_MS)
})

test('a claim another session holds, and a read not yet due, are no read and no failure', async () => {
  for (const outcome of ['held', 'not-due']) expect(await readUsage(io({ exitCode: 0, stdout: JSON.stringify({ outcome }), stderr: '' }).it, HOME, 'acct', NOW)).toEqual({ kind: 'not-ours' })
})

const failedResult = (more: Record<string, unknown>) => JSON.stringify({ type: 'result', subtype: 'success', is_error: true, ...more })
const whyFailed = async (code: number, stdout: string, stderr = '') => {
  const r = await readUsage(io(ran(code, stdout, stderr)).it, HOME, 'acct', NOW)
  return r.kind === 'failed' ? r.why : r.kind
}

test("a failed run is explained by the stream's own error, and by standard error only when the stream has none", async () => {
  const refused = failedResult({ result: 'Not logged in · Please run /login' })
  expect(await whyFailed(1, `{"type":"system"}\n${refused}\n`)).toBe('Claude Code exited 1: Not logged in · Please run /login')
  expect(await whyFailed(1, refused, 'a warning\n')).toBe('Claude Code exited 1: Not logged in · Please run /login')
  expect(await whyFailed(1, failedResult({ subtype: 'error_during_execution', errors: ['no network', 'gave up'] }))).toBe('Claude Code exited 1: no network; gave up')
  expect(await whyFailed(1, failedResult({ result: 'two\nlines' }))).toBe('Claude Code exited 1: two lines')
  expect(await whyFailed(0, refused)).toBe('Claude Code answered with an error: Not logged in · Please run /login')
  expect(await whyFailed(1, failedResult({ is_error: false, result: 'fine' }), 'no network\n')).toBe('Claude Code exited 1: no network')
  expect(await whyFailed(1, failedResult({}))).toBe('Claude Code exited 1: it gave no reason')
  expect(await whyFailed(1, failedResult({ result: `bad gho_${'a'.repeat(36)}\nmore` }))).toBe('Claude Code exited 1: its words were withheld because they held a GitHub token')
})

const RUNNER = 'run-with-limit: '
const leftBehind = (ended: string) =>
  `${RUNNER}the command ended in time (${ended}) and left a process running, which was stopped: its whole process group (id 41) ended at TERM. This run fails with 123: env -u X claude\n`

test("the time limit runner's own codes are never said to be Claude Code's", async () => {
  expect(await whyFailed(125, '', `${RUNNER}nothing was run: python3 could not be started: env -u X claude\n`)).toBe('the program that keeps its time limit failed: nothing was run: python3 could not be started')
  expect(await whyFailed(125, '', 'its own words\n')).toBe('Claude Code exited 125: its own words')
  expect(await whyFailed(123, '', 'its own words\n')).toBe('Claude Code exited 123: its own words')
  expect(await whyFailed(123, '', `no network\n${leftBehind('exit code 1')}`)).toBe('Claude Code exited 1: no network')
  expect(await whyFailed(123, '', leftBehind('signal 9'))).toBe('Claude Code exited 137: it gave no reason')
})

test('a whole report is used when Claude Code ended well and only left a process behind', async () => {
  expect(await readUsage(io(ran(123, report(limits), leftBehind('exit code 0'))).it, HOME, 'acct', NOW)).toMatchObject({ kind: 'read', read: { used: 87 } })
})

test('kept files that cannot be read back are never taken for a Fable week nobody has read', async () => {
  const noStart = await loadFable(io(new Error('not run'), { [`${BASE}.json`]: '{' }).it, HOME, 'acct')
  expect(fableRead(noStart, NOW)).toEqual({ kind: 'unreadable', why: expect.stringContaining('not readable JSON') })
  const refused = await loadFable({ read: async () => { throw new Error('EACCES: permission denied') } }, HOME, 'acct')
  expect(fableRead(refused, NOW)).toEqual({ kind: 'unreadable', why: 'EACCES: permission denied' })
})

test('each way a read fails says what was found', async () => {
  const why = async (answer: Parameters<typeof io>[0]) => {
    const r = await readUsage(io(answer).it, HOME, 'acct', NOW)
    return r.kind === 'failed' ? r.why : r.kind
  }
  expect(await why(new Error('spawn python3 ENOENT'))).toBe('the usage report could not be asked for: spawn python3 ENOENT')
  expect(await why({ exitCode: 1, stdout: '', stderr: 'Traceback\nOSError: No space left on device\n' })).toBe('the usage report could not be asked for: OSError: No space left on device')
  expect(await why({ exitCode: 0, stdout: 'nonsense', stderr: '' })).toBe('the usage report could not be asked for: its answer was not understood')
  expect(await why(ran(124, ''))).toBe('Claude Code did not answer within 3 minutes')
  expect(await why(ran(1, '', 'Invalid API key\n'))).toBe('Claude Code exited 1: Invalid API key')
  expect(await why(ran(1, ''))).toBe('Claude Code exited 1: it gave no reason')
  expect(await why(ran(0, 'not a report'))).toBe('the output holds no usage report')
  expect(await why(ran(0, report(limits.slice(0, 1))))).toBe('the usage report gives no Fable week')
  expect(await why(ran(0, report([...limits.slice(0, 1), { ...limits[1], percent: 'lots' }])))).toBe('the usage report gives no Fable week (the weekly_scoped limit has a percent that is not a number from 0 to 100)')
  const secret = `gho_${'a'.repeat(36)}`
  expect(await why(ran(1, '', `bad ${secret}`))).toBe('Claude Code exited 1: its words were withheld because they held a GitHub token')
})
