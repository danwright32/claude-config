import { expect } from 'claude-code/testing'
import type { On } from 'claude-code'
import { settledKey } from '../hooks/settled.ts'
import { asleepRecord, bash, call, CURRENT, MIN, type Opts, type Session, SLEEP, start, T0, type $T } from './engine-harness.tsx'

// #1055: on 2026-10-09 Dan typed /winddown and had to ask what it does. Every switch now opens
// Claude's reply with the mode's name, what it will and will not do, and the mode it replaced, in
// words built from the mode's one definition (hooks/modes.ts), which its per prompt note uses too.
export const ctxOf = (r: { context?: string[] }) => r.context?.join('\n') ?? ''
export const merged = (state = 'MERGED') => ({ pr: { number: 12, state, url: 'https://github.com/o/r/pull/12', closingIssuesReferences: [{ number: 616 }] }, issues: { 616: state === 'MERGED' ? 'CLOSED' : 'OPEN' } })
export const cleaned = { gh: merged(), branchHere: false, branchOnGitHub: false }
// On 2026-10-07 Dan chose twice, through a picker, to leave a partner repository's PR for its
// reviewer, and winding down refused every turn end anyway. His own answer to leave_pr_open,
// recorded against the PR and its head, settles it; nothing else does, and a new push asks again.
export const LEAVE = 'mcp__scope-modes__leave_pr_open'
export const WHY = "awaiting Denys's review"
// Asked with the answer the session recommends and why (#3966): leaving it open for that reason, unless a test says otherwise.
export const leave = (pr: number, extra: Record<string, unknown> = {}, id = 'l1') => ({ tool: LEAVE, pr, recommend: 'Leave it open', reason: WHY, tool_use_id: id, ...extra }) as never
export const openPr = (number: number, head: string) => ({ number, state: 'OPEN', url: `https://github.com/o/r/pull/${number}`, headRefName: `fix-${number}`, headRefOid: head, closingIssuesReferences: [] })
// #2099: in auto mode the message telling another session got no verdict in every real telling
// found in this Mac's transcripts (four sessions, Oct 9 to 20), so the other sessions stayed where
// they were. Dan's decision (2026-11-03): a switch is kept in one record every session reads at its
// next prompt or minute, so no message between sessions is needed, and only what Dan types writes it.
export const PLACE = `${'/Users'}/x/.claude/state/scope-modes/place.json`
export const recordOf = (w: { files: Record<string, string> }) => JSON.parse(w.files[CURRENT] as string) as Record<string, unknown>
export const interactive = (sessionId: string): Session => ({ sessionId, extra: { 'scope-modes': { isInteractive: true } } })
// This Mac's own merge and deploy lists (#843, #1568).
export const LISTS_PATH = `${'/Users'}/x/.claude/mods/sleep-repos.local.json`
export const listsFile = (mergeOnly: { repo: string; mergeDeploys?: boolean }[], mayDeploy: string[] = []) => JSON.stringify({ v: 1, mergeOnly, mayDeploy }, null, 2) + '\n'
// #4613 (Dan, 2026-12-07: "I literally never need to read this"): nothing opens the report or says
// where it is. The session that ends the night reads the whole of it in its morning turn and puts to
// Dan only what needs him, and a morning turn that ends without reading it is itself put to him.

export const NIGHT_REPORT = `${SLEEP}/notes/g0.report.md`
export const proposal = (n: Record<string, unknown>) => JSON.stringify({ v: 1, generation: 'g0', at: T0 - MIN, by: 's2', ...n })
export const PROPOSED = [
  proposal({ kind: 'issue', repo: 'o/r', title: 'Date parse drops the zone', priority: 'priority-p1', labels: ['bug'], milestone: 'Ungrouped', text: 'Seen in parse.ts.' }),
  proposal({ kind: 'lesson', text: 'Parse a date with its zone.' }),
].join('\n') + '\n'
export const PROPOSED_AT = `${'/Users'}/x/.claude/state/sleep/notes/g0.jsonl`
export const morningOf = (w: { prompts: string[] }) => w.prompts.filter(p => p.startsWith('Dan is up'))
// The check that the judgment ran (#4613): silence must mean the report was read and nothing in it
// needed Dan, so a morning turn that ends without a Read of the report is said at once, and carried
// with his next message here, where the session reads it and puts to him what needs him.
export const readCall = (path: string, id: string) => ({ tool: 'Read', file_path: path, tool_use_id: id }) as never
export const readResult = async ($: $T, id: string, isError = false) => {
  await ($ as unknown as { session: { append: (e: never) => Promise<unknown> } }).session.append({
    door: 'tool-result',
    origin: { kind: 'tool', tool: 'Read' },
    uuid: `row-${id}`,
    message: { type: 'user', role: 'user', content: [{ type: 'tool_result', tool_use_id: id, ...(isError ? { is_error: true } : {}), content: [{ type: 'text', text: '# Sleep report' }] }] },
  } as never)
}
export const REPORT_UNREAD = "The night's report was not read at wake"
// #1285: ending sleep is the night's review in every live session, each putting its own to Dan.
export const myQuestion = proposal({ kind: 'question', by: 's1', cwd: '/repo', questions: ['Keep the old export flag?'] })
// The writes of $.state, each by its key, and the keys refused while `refusing` holds any.
export const stateWrites = (on: On) => {
  const s = { refusing: [] as string[], writes: [] as { key: string; value: unknown }[] }
  on('state.set', async ($, e, next) => {
    const { key, value } = e as { key: string; value: unknown }
    if (s.refusing.includes(key)) return { deny: 'state store unavailable' } as never
    s.writes.push({ key, value })
    return next(e)
  })
  return s
}
// A copy of the mod loaded with fresh memory (a reload), as $.state stands: each key given here reads
// as that value, the rest as $.state holds them.
export const reloadedWith = (on: On, values: Record<string, unknown>) =>
  on('state.get', async ($, e, next) => {
    const key = (e as { key: string }).key
    return key in values ? ({ value: { value: values[key], version: 1 } } as never) : next(e)
  })
export const EARLIER = `${SLEEP}/notes/${T0 - MIN}-s9.jsonl`
// #3018: on 2026-11-15 a session was told to put four leftover overnight questions to Dan. Two were
// one build order note, recorded once by repository and once by folder, that said itself it was not
// a question; two Dan had answered the morning after, their pull request merged since.
export const IN_LEDGER: Opts = { remote: 'git@github.com:exampleco/ledger.git', origins: { '/w/ledger': 'git@github.com:exampleco/ledger.git' } }
export const asked3018 = (n: Record<string, unknown>) => JSON.stringify({ v: 1, generation: 'x', at: T0 - 2 * MIN, kind: 'question', by: 's5', ...n })
export const answeredAt = (repo: string | null, issue: number | null, text: string) => `${SLEEP}/answered/${settledKey(repo, { issue, text })}.json`
export const offeredLedger = (w: { prompts: string[] }) => w.prompts.filter(p => p.startsWith('Proposals and questions for exampleco/ledger'))
// A session started a minute before the moment a test is about, never at T0 (#1016). Once started,
// the session checks every minute, so moving the mock clock from T0 to the evening ran about 1,400
// of those checks, which took 5,105 ms beside 96 CPU burners on 2026-10-09 and failed the runner's
// 5,000 ms limit with nothing broken. Before the start no check is due, so this costs nothing, and
// the minute that follows still crosses one check, as a real session would.
export const startBefore = async ($: $T, clock: { set: (ms: number) => Promise<void>; settle: () => Promise<void> }, at: number) => {
  await clock.set(at - MIN)
  await start($, clock)
}
export const asRegExp = (s: string) => new RegExp(s.replace(/[.*+?^${}()|[\]\\/]/g, '\\$&'))
export const marker = (owner: string, at: number, nonce = 'old') => JSON.stringify({ owner, at, nonce })
export const worker = { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }) } }
// A worker with the goal /sleep recorded for it (#1242): with none it does no work.
export const asleepWorker = (extra: Record<string, unknown> = {}) => asleepRecord({ workers: ['s1'], goals: { s1: 'Close #7 and #9' }, ...extra })
export const kinds = (w: { appended: { line: string }[] }) => w.appended.map(a => (JSON.parse(a.line) as { kind: string }).kind)
export const stopFailure = async ($: $T, error: string, message = 'API Error: 429 rate limited') =>
  (await ($ as unknown as { classic: { StopFailure: (e: never) => Promise<unknown> } }).classic.StopFailure({ error, last_assistant_message: message } as never))
export const BREAKER = 'circuit breaker: 3 blocks in a row with no new commit, claim or note'
export const noted = (n: Record<string, unknown>, at = T0 - 2 * 24 * 60 * MIN) => JSON.stringify({ v: 1, generation: 'g-old', at, by: 's7', ...n })
export const madeOwn = async ($: $T, branch = 'scope-modes-616') => {
  expect(await call($, bash(`git push -u origin ${branch}`, 'own'))).toBe('ran')
}
export const stopWith = async ($: $T, tasks: unknown) => (await $.classic.Stop({ stop_hook_active: false, background_tasks: tasks } as never)) as { block?: string }
export type Turns = { turn: { start: (e: never) => Promise<unknown>; complete: (e: never) => Promise<unknown> } }
export const turnStart = ($: unknown, turnId: string, text = 'go') => ($ as Turns).turn.start({ text, turnId } as never)
export const turnEnd = ($: unknown, turnId: string, reason = 'answer') => ($ as Turns).turn.complete({ answer: 'Done.', durationMs: 1, isAborted: false, turnId, reason } as never)
export const picker = (question: string, id: string) => ({ tool: 'AskUserQuestion', questions: [{ question, header: 'Issues', options: [{ label: '1.1 Date parse', description: 'x' }], multiSelect: true }], tool_use_id: id }) as never
