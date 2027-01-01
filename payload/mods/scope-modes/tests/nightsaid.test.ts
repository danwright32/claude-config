import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { overnightRules } from '../hooks/driver.ts'
import type { DeployStore } from '../hooks/deploynight.ts'
import { dirsOf, judgeNight, judgeNightChange, nightAsksOf, nightRepos, policyOf, readRepoLists, refusalOf } from '../hooks/mergedeploy.ts'
import { connectorDeploy } from '../hooks/nightbans.ts'
import { asksReader, connectorChange, readAnswer, unreadChange } from '../hooks/nightdatabase.ts'
import { judgeNightAsks, pullsEndpoint, repoEndpoint, runEndpoint } from '../hooks/nightruns.ts'
import { NIGHT_GOES_AHEAD, NIGHT_LATEST, NIGHT_REFUSED, nightSaid } from '../hooks/nightsaid.ts'
import { NEVER_ASKED, overnightRefusal, type Look } from '../hooks/overnight.ts'
import { commandWrites } from './mod-kit/hooks/writes.ts'
import { readCommands } from './read.ts'

const HOME = `${'/Users'}/x`
const WORKTREE = `${HOME}/wt`
const NIGHT = nightRepos(readRepoLists(JSON.stringify({ v: 1, mergeOnly: [{ repo: 'o/r', mergeDeploys: false, nightWorkflows: ['visual.yml'] }], mayDeploy: [] })), [])
const look: Look = {
  repoOf: async () => 'o/r',
  isPrimary: async () => false,
  branchMerged: async (at, branch) => branch === 'shipped',
  spareBranch: async () => 'only copy',
}
const READER_PASSES = { exitCode: 0, stdout: '{"verdict": "pass"}\n', stderr: '' }
const READER_REFUSES = { exitCode: 0, stdout: JSON.stringify({ verdict: 'refuse', deletes: true, what: 'run supabase db push', why: '003_drop.sql deletes data', retry: false }), stderr: '' }

type Sent = { command: string } | { tool: string; input: Record<string, unknown> } | { asks: string }

const prRun = (run_attempt: number, head_branch = 'fix-5964') => ({ json: { event: 'pull_request', run_attempt, head_branch, head_repo: 'o/r' } })
const GITHUB: Record<string, { json: unknown }> = {
  [runEndpoint('o/r', '9')]: prRun(1),
  [runEndpoint('o/r', '10')]: { json: { event: 'push', run_attempt: 1, head_branch: 'main', head_repo: 'o/r' } },
  [repoEndpoint('o/r')]: { json: { default_branch: 'main' } },
  [pullsEndpoint('o/r', 'fix-5964')]: { json: [{ number: 41, state: 'open', ref: 'fix-5964', from: 'o/r' }] },
  [pullsEndpoint('o/r', 'fix-1')]: { json: [] },
}
const rerunsKept = new Map<string, string>()
const nightStore: DeployStore = {
  list: async () => [...rerunsKept.keys()],
  read: async name => rerunsKept.get(name) ?? null,
  create: async (name, text) => {
    if (rerunsKept.has(name)) return false
    rerunsKept.set(name, text)
    return true
  },
}

const WAITS = nightRepos(readRepoLists(JSON.stringify({ v: 1, mergeOnly: [], mayDeploy: [] })), [{ repo: 'o/r', why: 'the before bed question about o/r was not answered' }])
const ON_NO_LIST = nightRepos(readRepoLists(JSON.stringify({ v: 1, mergeOnly: [{ repo: 'o/other', mergeDeploys: false }], mayDeploy: [] })), [])

const everyJudge = async (sent: Sent, reader = READER_PASSES, night = NIGHT): Promise<string | undefined> => {
  if ('asks' in sent) return NEVER_ASKED.has(sent.asks) ? 'nothing is asked overnight' : undefined
  const command = 'command' in sent ? sent.command : ''
  const tool = 'command' in sent ? 'Bash' : sent.tool
  const input = 'command' in sent ? { command } : sent.input
  const commands = command ? readCommands(command) : []
  const places = dirsOf(commands, WORKTREE, HOME, command).map(d => (d === null ? null : { defaultBranch: 'main', currentBranch: 'fix-5964', scripts: null, own: 'o/r' }))
  const over = judgeNight(night, commands, places, HOME, command)
  if (over) return over.deny
  const stopped = await judgeNightAsks(nightAsksOf(night, commands, places, HOME, command), { api: async endpoint => GITHUB[endpoint] ?? { why: 'HTTP 404: Not Found' }, store: nightStore, session: 's1', now: 1 })
  if (stopped) return stopped.deny
  const change = command ? undefined : connectorChange(tool, input)
  const closed = change === undefined ? undefined : judgeNightChange(night, change, 'o/r')
  if (closed) return closed.deny
  const deploy = command ? undefined : connectorDeploy(tool)
  const unlisted = deploy === undefined ? undefined : refusalOf({ kind: 'deploy', what: deploy }, policyOf(night, 'o/r'))
  if (unlisted) return unlisted
  const banned = await overnightRefusal({ tool, input, raw: command, commands, writes: command ? commandWrites(command, WORKTREE, HOME) : { files: [], changes: [], unnamed: [] }, cwd: WORKTREE, home: HOME, read: async text => readCommands(text) }, look)
  if (banned) return banned
  const unread = unreadChange(tool)
  if (unread) return unread.why
  return asksReader(tool, command, commands) ? readAnswer(reader)?.why : undefined
}

const GOES: Record<string, Sent[]> = {
  merge: [{ command: 'bash ~/.claude/hooks/lib/merge-when-ready.sh 7 --squash' }, { command: 'gh pr merge 7 --squash' }],
  database: [
    { command: 'supabase db push' },
    { command: 'supabase migration up' },
    { tool: 'mcp__claude_ai_Supabase__apply_migration', input: { name: 'x', query: 'create table t (id int)' } },
    { tool: 'mcp__claude_ai_Supabase__execute_sql', input: { query: 'update t set a = 1' } },
  ],
  issues: [{ command: 'gh issue edit 5 --add-label bug' }, { command: 'gh issue comment 5 --body hi' }],
  runs: [{ command: 'gh run rerun 9 --failed' }, { command: 'gh workflow run visual.yml --ref fix-5964' }],
  branch: [{ command: 'git push origin --delete shipped' }, { command: 'git branch -D shipped' }],
  drafts: [{ tool: 'mcp__claude_ai_Slack__slack_send_message_draft', input: { channel_id: 'C1', message: 'hi' } }],
}

const REFUSED: Record<string, { sent: Sent; why: RegExp; reader?: typeof READER_PASSES }[]> = {
  message: [{ sent: { tool: 'mcp__claude_ai_Slack__slack_send_message', input: { channel_id: 'C1', message: 'hi' } }, why: /^use mcp__claude_ai_Slack__slack_send_message, which reaches people$/ }],
  force: [
    { sent: { command: 'git push --force origin fix-5964' }, why: /force push/ },
    { sent: { command: 'git branch -D unmerged' }, why: /not merged|unmerged/ },
  ],
  secret: [{ sent: { command: 'gh secret set TOKEN --body x' }, why: /secret/ }],
  outside: [{ sent: { command: 'supabase projects delete abc' }, why: /delete with supabase projects delete/ }],
  paid: [
    { sent: { tool: 'mcp__claude_ai_Supabase__create_project', input: { name: 'x' } }, why: /^use mcp__claude_ai_Supabase__create_project, which makes or wakes a database that can add to the bill$/ },
    { sent: { tool: 'mcp__claude_ai_Supabase__create_branch', input: { name: 'x' } }, why: /makes or wakes a database that can add to the bill$/ },
    { sent: { tool: 'mcp__claude_ai_Supabase__restore_project', input: { project_id: 'abc' } }, why: /makes or wakes a database that can add to the bill$/ },
    { sent: { command: 'supabase projects create x' }, why: /^make or wake a database with supabase projects create, which can add to the bill$/ },
    { sent: { command: 'supabase branches create x' }, why: /^make or wake a database with supabase branches create, which can add to the bill$/ },
    { sent: { command: 'supabase branches unpause x' }, why: /^make or wake a database with supabase branches unpause, which can add to the bill$/ },
    { sent: { command: 'supabase bootstrap x' }, why: /^make or wake a database with supabase bootstrap, which can add to the bill$/ },
  ],
  deploy: [
    { sent: { command: 'npx wrangler deploy' }, why: /o\/r may merge overnight but never deploy/ },
    { sent: { command: 'supabase functions deploy hello' }, why: /o\/r may merge overnight but never deploy/ },
    { sent: { tool: 'mcp__claude_ai_Supabase__deploy_edge_function', input: { name: 'hello', files: [] } }, why: /^o\/r may merge overnight but never deploy$/ },
  ],
  deletes: [
    { sent: { command: 'supabase db push' }, why: /deletes data/, reader: READER_REFUSES },
    { sent: { command: `psql "$URL" -c 'delete from t'` }, why: /deletes data/, reader: READER_REFUSES },
    { sent: { tool: 'mcp__claude_ai_Supabase__execute_sql', input: { query: 'drop table t' } }, why: /deletes data/, reader: READER_REFUSES },
    { sent: { tool: 'mcp__claude_ai_Supabase__merge_branch', input: { branch_id: 'b1' } }, why: /those are not in the call for the reader of what it deletes to read/ },
    { sent: { tool: 'mcp__claude_ai_Supabase__rebase_branch', input: { branch_id: 'b1' } }, why: /those are not in the call for the reader of what it deletes to read/ },
  ],
  question: [{ sent: { asks: 'AskUserQuestion' }, why: /nothing is asked/ }],
}

describe('what every session is told at night, from one list (#5964)', () => {
  test('each thing the list says goes ahead passes every night judge', async () => {
    expect(Object.keys(GOES).sort()).toEqual(NIGHT_GOES_AHEAD.map(l => l.key).sort())
    for (const [key, sends] of Object.entries(GOES)) for (const sent of sends) expect({ key, sent, refused: await everyJudge(sent) }).toEqual({ key, sent, refused: undefined })
  })
  test('each thing the list says is refused is refused by a night judge', async () => {
    expect(Object.keys(REFUSED).sort()).toEqual(NIGHT_REFUSED.map(l => l.key).sort())
    for (const [key, cases] of Object.entries(REFUSED))
      for (const { sent, why, reader } of cases) {
        const said = await everyJudge(sent, reader)
        expect({ key, sent, refused: said !== undefined }).toEqual({ key, sent, refused: true })
        expect(said).toMatch(why)
      }
  })
  test('a database change goes ahead only where the repository allows one, as its line says (#5964)', async () => {
    expect(NIGHT_GOES_AHEAD.find(l => l.key === 'database')?.says).toMatch(/^a database change that deletes nothing, where the repository allows one \(/)
    const changes = GOES.database ?? []
    expect(changes.map(sent => ('command' in sent ? sent.command : 'tool' in sent ? sent.tool.split('__').pop() : ''))).toEqual(['supabase db push', 'supabase migration up', 'apply_migration', 'execute_sql'])
    for (const sent of changes) {
      expect({ sent, refused: await everyJudge(sent, READER_PASSES, NIGHT) }).toEqual({ sent, refused: undefined })
      expect(await everyJudge(sent, READER_PASSES, WAITS)).toMatch(/and the before bed question about o\/r was not answered, so tonight it applies no database change, as it neither merges nor deploys/)
      expect(await everyJudge(sent, READER_PASSES, ON_NO_LIST)).toMatch(/and o\/r is on neither list in .*, so tonight it applies no database change, as it neither merges nor deploys/)
    }
  })
  test('a rerun and a workflow start are limited only where the repository may not deploy, as their line says (#4919, #4925)', async () => {
    expect(NIGHT_GOES_AHEAD.find(l => l.key === 'runs')?.says).toBe('a rerun or workflow start, limited where the repository may not deploy')
    const MAY_DEPLOY = nightRepos(readRepoLists(JSON.stringify({ v: 1, mergeOnly: [], mayDeploy: ['o/r'] })), [])
    for (const command of ['gh run rerun 10 --failed', 'gh run rerun 10 --failed || gh run rerun 10 --failed', 'gh workflow run release.yml'])
      expect({ command, refused: await everyJudge({ command }, READER_PASSES, MAY_DEPLOY) }).toEqual({ command, refused: undefined })
    expect(await everyJudge({ command: 'gh run rerun 10 --failed' }, READER_PASSES, WAITS)).toMatch(/GitHub says run 10 in o\/r was started by push, not by a pull request, and o\/r neither merges nor deploys tonight/)
    expect(await everyJudge({ command: 'gh workflow run visual.yml --ref fix-5964' }, READER_PASSES, WAITS)).toMatch(/so tonight it neither merges nor deploys/)
  })
  test("where the repository only merges, a rerun goes ahead once a night and only of a pull request's run (#4919)", async () => {
    expect(await everyJudge({ command: 'gh run rerun 10 --failed' })).toMatch(/GitHub says run 10 in o\/r was started by push, not by a pull request/)
    GITHUB[runEndpoint('o/r', '11')] = prRun(1)
    expect(await everyJudge({ command: 'gh run rerun 11 --failed' })).toBeUndefined()
    GITHUB[runEndpoint('o/r', '11')] = prRun(2)
    expect(await everyJudge({ command: 'gh run rerun 11 --failed' })).toMatch(/run 11 in o\/r was already rerun tonight/)
    GITHUB[runEndpoint('o/r', '12')] = prRun(1, 'fix-1')
    expect(await everyJudge({ command: 'gh run rerun 12 --failed' })).toMatch(/whose pull request must still be open for a rerun where o\/r only merges overnight, and GitHub shows no open pull request from fix-1 in o\/r/)
  })
  test("where the repository only merges, a workflow is started only when this Mac's list names it and its branch has an open pull request (#4925)", async () => {
    expect(await everyJudge({ command: 'gh workflow run release.yml --ref fix-5964' })).toMatch(/release\.yml is not among the workflows mods\/sleep-repos\.local\.json lets a sleeping session start in o\/r/)
    expect(await everyJudge({ command: 'gh workflow run visual.yml --ref fix-1' })).toMatch(/GitHub shows no open pull request from fix-1 in o\/r/)
    expect(await everyJudge({ command: 'gh workflow run visual.yml --ref main' })).toMatch(/GitHub says main is o\/r's default branch/)
  })
  test('a statement through the connector that only reads is no database change, and runs wherever the session is (#5964)', async () => {
    const reads: Sent = { tool: 'mcp__claude_ai_Supabase__execute_sql', input: { query: 'select count(*) from t' } }
    for (const night of [NIGHT, WAITS, ON_NO_LIST]) expect(await everyJudge(reads, READER_PASSES, night)).toBeUndefined()
  })
  test('a deploy is refused however it is sent, so its line names no command, and making or waking a paid database has a line of its own (#6074)', () => {
    expect(NIGHT_REFUSED.find(l => l.key === 'deploy')?.says).toBe('a deploy where the repository only merges')
    expect(NIGHT_REFUSED.find(l => l.key === 'paid')?.says).toBe('making or waking a paid database')
    expect(nightSaid()).not.toMatch(/a deploy command/)
  })
  test('the text names every line, and says that what Dan said most recently decides', () => {
    const said = nightSaid()
    for (const line of [...NIGHT_GOES_AHEAD, ...NIGHT_REFUSED]) expect({ key: line.key, named: said.includes(line.says) }).toEqual({ key: line.key, named: true })
    expect(said).toContain(NIGHT_LATEST)
    expect(NIGHT_LATEST).toBe('An older note or start message that says to hold a merge or a database change for Dan does not by itself mean waiting: what he said most recently decides.')
    expect(said).toMatch(/^Tonight these go ahead: .*\. These are refused: .*\. An older note/)
  })
  test('the text is short enough to send on every prompt, and has no line twice', () => {
    expect(nightSaid().length).toBeLessThan(900)
    const says = [...NIGHT_GOES_AHEAD, ...NIGHT_REFUSED].map(l => l.says)
    expect(new Set(says).size).toBe(says.length)
  })
  test('the rules a worker starts the night with carry the same text', () => {
    expect(overnightRules('s1', '/repo', 'Close #7')).toContain(nightSaid())
  })
})
