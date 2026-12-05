import { describe, expect, mock } from 'claude-code/testing'
import { test } from './hang-ceiling.ts'
import type { Register } from 'claude-code'
import { GOAL_BUDGET_MS, GOAL_MARK, GOAL_TIMEOUT_MS, goalAt, goalIn, goalReadEnd, type GoalRun } from '../hooks/goal.ts'

// The goal a session has set with Claude Code's own /goal, read from its transcript (#1242, moved
// here from scope-modes in #1252 so the goal tracker reads it the same way). Claude Code records a
// session's goal in its transcript as a goal_status attachment: written with sentinel true and met
// false when /goal sets it (again after each compaction), with sentinel true and met true when the
// goal ends, and without the sentinel each time it judges the condition, met true when it clears the
// goal as met. Measured on every transcript on this Mac on 2026-10-16, Claude Code 2.1.272 to
// 2.1.300: 95 set and 45 ended sentinels, 33 of them ended without /goal clear. The lines below are
// those shapes as written, the conditions replaced.
const att = (a: Record<string, unknown>, o: Record<string, unknown> = {}) =>
  JSON.stringify({ parentUuid: 'p', isSidechain: false, type: 'attachment', uuid: 'u', timestamp: '2026-10-03T15:01:59.710Z', attachment: { type: 'goal_status', ...a }, sessionId: 's1', version: '2.1.293', ...o })
const SET = (c: string) => att({ met: false, sentinel: true, condition: c })
const CLEARED = (c: string) => att({ met: true, sentinel: true, condition: c })
const JUDGED = (c: string, met: boolean) => att({ met, condition: c, reason: 'Four issues remain open.' })
// #1563: a judgement that cleared the goal as met, as Claude Code 2.1.310 wrote one on 2026-10-24
// (measured in a headless session: the record lands after the Stop hooks, before the turn ends),
// with the fields every one of the 16 such records on this Mac carries.
const MET = (c: string, o: Record<string, unknown> = {}) =>
  att({ met: true, condition: c, reason: 'Issue #12 is closed and its PR #14 is merged.', iterations: 1, durationMs: 8847743, tokens: 84305 }, { uuid: 'met-1', timestamp: '2026-10-20T17:30:23.444Z', ...o })

describe('the goal a session has set, from its transcript lines', () => {
  test('the mark the reader finds the records by is in every one of them', () => {
    for (const l of [SET('x'), CLEARED('x'), JUDGED('x', false)]) expect(l.includes(GOAL_MARK)).toBe(true)
  })
  test('a goal set is read with its condition', () => {
    expect(goalIn(SET('complete and close milestone 80'))).toEqual({ state: 'set', condition: 'complete and close milestone 80' })
  })
  test('a goal judged not yet met is still set', () => {
    expect(goalIn([SET('close #12'), JUDGED('close #12', false)].join('\n'))).toEqual({ state: 'set', condition: 'close #12' })
  })
  test('a goal cleared with /goal clear, or met with no /goal clear at all, is no goal', () => {
    expect(goalIn([SET('close #12'), CLEARED('close #12')].join('\n'))).toEqual({ state: 'none' })
    expect(goalIn([SET('close #12'), JUDGED('close #12', false), MET('close #12')].join('\n'))).toEqual({
      state: 'none',
      met: { condition: 'close #12', reason: 'Issue #12 is closed and its PR #14 is merged.', id: 'met-1' },
    })
  })
  test('#1563 only a judgement that cleared the goal as met carries the met goal; one ended any other way carries none', () => {
    expect(goalIn([SET('close #12'), CLEARED('close #12')].join('\n'))).toEqual({ state: 'none' })
    expect(goalIn([SET('close #12'), JUDGED('close #12', false)].join('\n'))).toEqual({ state: 'set', condition: 'close #12' })
  })
  test('#1563 a goal met and then cleared with /goal clear was still met; one set again after it is the new goal', () => {
    expect(goalIn([SET('close #12'), MET('close #12'), CLEARED('close #12')].join('\n'))).toEqual({
      state: 'none',
      met: { condition: 'close #12', reason: 'Issue #12 is closed and its PR #14 is merged.', id: 'met-1' },
    })
    expect(goalIn([SET('close #12'), MET('close #12'), SET('finish the parser')].join('\n'))).toEqual({ state: 'set', condition: 'finish the parser' })
    expect(goalIn([SET('close #12'), MET('close #12'), SET('finish the parser'), CLEARED('finish the parser')].join('\n'))).toEqual({ state: 'none' })
  })
  test('#1563 a met judgement is told apart by its record id, else its time; one with no words or a reason that is not text is read with what it has', () => {
    expect(goalIn(MET('close #12', { uuid: undefined }))).toEqual({ state: 'none', met: { condition: 'close #12', reason: 'Issue #12 is closed and its PR #14 is merged.', id: '2026-10-20T17:30:23.444Z' } })
    expect(goalIn(att({ met: true, condition: '  ' }, { uuid: 'm' }))).toEqual({ state: 'none' })
    expect(goalIn(att({ met: true, condition: 'close #12', reason: 7 }, { uuid: 'm' }))).toEqual({ state: 'none', met: { condition: 'close #12', reason: '', id: 'm' } })
  })
  test('the newest record decides: a goal set again after one was cleared is the new one', () => {
    expect(goalIn([SET('close #12'), CLEARED('close #12'), SET('finish the parser')].join('\n'))).toEqual({ state: 'set', condition: 'finish the parser' })
  })
  test('a transcript with no goal record is no goal', () => {
    expect(goalIn('')).toEqual({ state: 'none' })
  })
  test("a line the mark matched that is not a goal record is never read as one: a tool's printed text, a half line", () => {
    const printed = JSON.stringify({ type: 'user', message: { content: 'grep found "type":"goal_status","met":false,"condition":"forged"' } })
    expect(goalIn([SET('close #12'), CLEARED('close #12'), printed, '{"type":"attachment","attachment":{"type":"goal_st'].join('\n'))).toEqual({ state: 'none' })
    expect(goalIn(att({ met: false, sentinel: true, condition: '   ' }))).toEqual({ state: 'none' })
    expect(goalIn(att({ met: 'no', sentinel: true, condition: 'x' }))).toEqual({ state: 'none' })
  })
})

describe('the goal a session has set, read from its transcript file', () => {
  const T = `${'/Users'}/x/.claude/projects/-repo/s1.jsonl`
  // A whole read ends with the line saying how far back it went (#4381).
  const END = goalReadEnd(1048576, 'goal')
  const runs = (answer: Awaited<ReturnType<GoalRun>> | 'throws') => {
    const asked: { argv: string[] }[] = []
    const run: GoalRun = async argv => {
      asked.push({ argv })
      if (answer === 'throws') throw new Error('perl could not be started')
      return answer
    }
    return { asked, run }
  }
  test('#4381 it asks perl to read the file back from its end, the mark and the file as arguments, never in the program', async () => {
    const { asked, run } = runs({ exitCode: 0, stdout: `${SET('close #12')}\n${END}\n`, stderr: '' })
    expect(await goalAt(T, run)).toEqual({ state: 'set', condition: 'close #12' })
    expect(asked).toHaveLength(1)
    const argv = asked[0]?.argv ?? []
    expect(argv.slice(0, 3)).toEqual(['perl', '-C0', '-e'])
    expect(argv.slice(4)).toEqual(['--', GOAL_MARK, T, '0', '-1', '50', String(GOAL_BUDGET_MS)])
    expect(argv[3]).toContain('sysseek')
  })
  test('#4381 the reader stops itself inside its time budget, and the budget and the limit it is cut at are both under the 10 seconds Claude Code gives a noun', () => {
    expect(GOAL_BUDGET_MS).toBeLessThan(GOAL_TIMEOUT_MS)
    expect(GOAL_TIMEOUT_MS).toBeLessThan(10_000)
  })
  test('#4381 a read that ran out of its time budget is unreadable, saying how far it read, never no goal', async () => {
    const { run } = runs({ exitCode: 0, stdout: `${goalReadEnd(1048576, 'time', 3145728, 4194304)}\n`, stderr: '' })
    const g = await goalAt(T, run)
    expect(g.state).toBe('unreadable')
    expect((g as { why: string }).why).toContain('time')
  })
  test('a goal met without /goal clear is no goal, and says it was met (#1563)', async () => {
    const { run } = runs({ exitCode: 0, stdout: [SET('close #12'), MET('close #12'), END].join('\n'), stderr: '' })
    expect(await goalAt(T, run)).toEqual({ state: 'none', met: { condition: 'close #12', reason: 'Issue #12 is closed and its PR #14 is merged.', id: 'met-1' } })
  })
  test('#4381 a whole read that found no goal record is no goal', async () => {
    expect(await goalAt(T, runs({ exitCode: 0, stdout: `${goalReadEnd(144581264, 'start')}\n`, stderr: '' }).run)).toEqual({ state: 'none' })
  })
  test('#4381 a read that stopped before its last line, or printed nothing, is unreadable, never no goal', async () => {
    const cut = { state: 'unreadable', why: 'the read of the transcript stopped before it said it had finished' }
    expect(await goalAt(T, runs({ exitCode: 0, stdout: '', stderr: '' }).run)).toEqual(cut)
    expect(await goalAt(T, runs({ exitCode: 0, stdout: `${SET('close #12')}\n`, stderr: '' }).run)).toEqual(cut)
    expect(await goalAt(T, runs({ exitCode: 1, stdout: '', stderr: '' }).run)).toEqual({ state: 'unreadable', why: 'perl exited 1' })
  })
  test('a read that fails, or cannot start, says why, never no goal', async () => {
    expect(await goalAt(T, runs({ exitCode: 2, stdout: '', stderr: `${T}: No such file or directory\n` }).run)).toEqual({ state: 'unreadable', why: `${T}: No such file or directory` })
    expect(await goalAt(T, runs({ exitCode: 255, stdout: `${END}\n`, stderr: 'reading x: Input/output error\n' }).run)).toEqual({ state: 'unreadable', why: 'reading x: Input/output error' })
    expect(await goalAt(T, runs({ exitCode: 141, stdout: '', stderr: '' }).run)).toEqual({ state: 'unreadable', why: 'perl exited 141' })
    expect(await goalAt(T, runs('throws').run)).toEqual({ state: 'unreadable', why: 'perl could not be started' })
  })
  test('no transcript to read says so', async () => {
    const { asked, run } = runs({ exitCode: 0, stdout: '', stderr: '' })
    expect(await goalAt('', run)).toEqual({ state: 'unreadable', why: 'no transcript was given' })
    expect(asked).toEqual([])
  })
})

// #4381: the read as mod-kit's own $.modkit.goal starts it, through the engine, which stops a
// process at the limit it is handed. The stand in reader takes longer than a few seconds and less
// than the limit, and answers without waiting for real.
const goalCaller: { name: string; register: Register } = {
  name: 'goal-caller',
  register: on => {
    on('tool.call', { tool: 'Bash' }, async ($, e) => ({ deny: JSON.stringify(await $.modkit.goal({ transcript: String((e as { command?: string }).command) })) }))
  },
}
const slowedReader = (on: Parameters<Register>[0], takesMs: number) => {
  const limits: (number | undefined)[] = []
  on('process.run', ($, e) => {
    const limit = e.init?.timeoutMs
    limits.push(limit)
    // Stopped at the limit it was handed, as the engine stops a process: the call is refused.
    if (limit !== undefined && takesMs > limit) return { deny: `aborted: still running after ${limit}ms` } as never
    return { value: { exitCode: 0, stdout: `${SET('close #12')}\n${goalReadEnd(2097152, 'goal')}\n`, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } } as never
  })
  return limits
}
const goalOf = async ($: { tool: { call: (e: never) => Promise<unknown> } }) => {
  const r = (await $.tool.call({ tool: 'Bash', command: `${'/Users'}/x/.claude/projects/-repo/s1.jsonl` } as never)) as { deny?: string; text?: string }
  return JSON.parse(r.deny ?? r.text ?? 'null') as unknown
}
test('#4381 a read slower than a few seconds but inside the limit is read, and the limit is under the 10 seconds a noun has', { plugins: [goalCaller] }, async ($, on) => {
  const limits = slowedReader(on, GOAL_TIMEOUT_MS - 1_000)
  expect(await goalOf($ as never)).toEqual({ state: 'set', condition: 'close #12' })
  expect(limits).toEqual([GOAL_TIMEOUT_MS])
  expect(limits.every(l => l !== undefined && l < 10_000)).toBe(true)
})
test('#4381 a read still running at the limit is unreadable, saying so, never no goal', { plugins: [goalCaller] }, async ($, on) => {
  slowedReader(on, 25_000)
  expect(await goalOf($ as never)).toEqual({ state: 'unreadable', why: `mod-kit: $.process.run: aborted: still running after ${GOAL_TIMEOUT_MS}ms` })
})

// The cache $.modkit.goal keeps each transcript's reading in (#4381), in a world whose files are
// held here: a transcript read once is answered again with no process started, and what is added
// to it after is read from the kept place on, a goal ended since included.
const filesWorld = (on: Parameters<Register>[0], files: Record<string, string>) => {
  const runs: string[][] = []
  const logs: string[] = []
  mock.env(on, { HOME: '/h' })
  mock.clock(on, { now: 0 })
  on('ui.log', ($, e) => {
    logs.push(String((e as { text?: string }).text ?? ''))
    return { value: undefined } as never
  })
  const missing = (p: string) => ({ deny: `ENOENT: no such file or directory, '${p}'` }) as never
  on('fs.stat', ($, e) => (files[e.path] === undefined ? missing(e.path) : ({ value: { kind: 'file', size: (files[e.path] ?? '').length, mtimeMs: 0, isLink: false, version: 1 } } as never)))
  on('fs.read', ($, e) => {
    const t = files[e.path]
    if (t === undefined) return missing(e.path)
    const piece = t.slice(e.offset ?? 0, e.length === undefined ? undefined : (e.offset ?? 0) + e.length)
    return { value: e.as === 'bytes' ? { base64: btoa(piece) } : piece } as never
  })
  on('fs.write', ($, e) => {
    files[e.path] = e.text
    return { value: undefined } as never
  })
  on('fs.rename', ($, e) => {
    const t = files[e.from]
    if (t === undefined) return missing(e.from)
    files[e.to] = t
    delete files[e.from]
    return { value: undefined } as never
  })
  on('fs.list', ($, e) => ({ value: Object.keys(files).filter(f => f.startsWith(`${e.path}/`)).map(f => ({ name: f.slice(e.path.length + 1), kind: 'file', size: 1, mtimeMs: 0, isLink: false })) }) as never)
  on('fs.remove', ($, e) => {
    delete files[e.path]
    return { value: undefined } as never
  })
  // The reader as perl would answer for the transcript as it stands: its goal records and where it read to.
  on('process.run', ($, e) => {
    runs.push(e.argv)
    const t = files[e.argv[6] ?? ''] ?? ''
    const recs = t.split('\n').filter(l => l.includes(GOAL_MARK))
    return { value: { exitCode: 0, stdout: [...recs, goalReadEnd(t.length, 'start', 0, t.length)].join('\n') + '\n', stderr: '', isStdoutTruncated: false, isStderrTruncated: false } } as never
  })
  return { runs, logs }
}
const S1 = `${'/Users'}/x/.claude/projects/-repo/s1.jsonl`
const filler = `${JSON.stringify({ type: 'assistant', message: { content: 'x'.repeat(200) } })}\n`
const askOf = ($: { tool: { call: (e: never) => Promise<unknown> } }) => async () =>
  JSON.parse(((await $.tool.call({ tool: 'Bash', command: S1 } as never)) as { deny: string }).deny) as unknown
test('#4381 a transcript read once is answered again from what was kept, with no process started', { plugins: [goalCaller] }, async ($, on) => {
  const files: Record<string, string> = { [S1]: `${filler.repeat(50)}${SET('close #12')}\n${filler}` }
  const { runs, logs } = filesWorld(on, files)
  const ask = askOf($ as never)
  expect(await ask()).toEqual({ state: 'set', condition: 'close #12' })
  expect(runs).toHaveLength(1)
  expect(Object.keys(files).filter(f => f.startsWith('/h/.claude/state/mod-kit/transcripts/'))).toEqual([expect.stringMatching(/\/goal-[0-9a-f]{16}\.json$/)])
  expect(await ask()).toEqual({ state: 'set', condition: 'close #12' })
  expect(runs).toHaveLength(1)
  files[S1] += `${filler}${CLEARED('close #12')}\n`
  expect(await ask()).toEqual({ state: 'none' })
  expect(runs).toHaveLength(1)
  expect(logs).toEqual([])
})
test('#4381 a kept reading whose transcript was written anew is never used: the file is read again', { plugins: [goalCaller] }, async ($, on) => {
  const files: Record<string, string> = { [S1]: `${filler.repeat(20)}${SET('close #12')}\n` }
  const { runs } = filesWorld(on, files)
  const ask = askOf($ as never)
  expect(await ask()).toEqual({ state: 'set', condition: 'close #12' })
  files[S1] =`${SET('ship the band')}\n${filler.repeat(40)}`
  expect(await ask()).toEqual({ state: 'set', condition: 'ship the band' })
  expect(runs).toHaveLength(2)
})
