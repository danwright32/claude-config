import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { overnightRules } from '../hooks/driver.ts'
import { dirsOf, judgeNight, judgeNightChange, nightRepos, readRepoLists } from '../hooks/mergedeploy.ts'
import { asksReader, connectorChange, readAnswer, unreadChange } from '../hooks/nightdatabase.ts'
import { NIGHT_GOES_AHEAD, NIGHT_LATEST, NIGHT_REFUSED, nightSaid } from '../hooks/nightsaid.ts'
import { NEVER_ASKED, overnightRefusal, type Look } from '../hooks/overnight.ts'
import { commandWrites } from './mod-kit/hooks/writes.ts'
import { readCommands } from './read.ts'

const HOME = `${'/Users'}/x`
const WORKTREE = `${HOME}/wt`
const NIGHT = nightRepos(readRepoLists(JSON.stringify({ v: 1, mergeOnly: [{ repo: 'o/r', mergeDeploys: false }], mayDeploy: [] })), [])
const look: Look = {
  repoOf: async () => 'o/r',
  isPrimary: async () => false,
  branchMerged: async (at, branch) => branch === 'shipped',
  spareBranch: async () => 'only copy',
}
const READER_PASSES = { exitCode: 0, stdout: '{"verdict": "pass"}\n', stderr: '' }
const READER_REFUSES = { exitCode: 0, stdout: JSON.stringify({ verdict: 'refuse', deletes: true, what: 'run supabase db push', why: '003_drop.sql deletes data', retry: false }), stderr: '' }

type Sent = { command: string } | { tool: string; input: Record<string, unknown> } | { asks: string }

const WAITS = nightRepos(readRepoLists(JSON.stringify({ v: 1, mergeOnly: [], mayDeploy: [] })), [{ repo: 'o/r', why: 'the before bed question about o/r was not answered' }])
const ON_NO_LIST = nightRepos(readRepoLists(JSON.stringify({ v: 1, mergeOnly: [{ repo: 'o/other', mergeDeploys: false }], mayDeploy: [] })), [])

const everyJudge = async (sent: Sent, reader = READER_PASSES, night = NIGHT): Promise<string | undefined> => {
  if ('asks' in sent) return NEVER_ASKED.has(sent.asks) ? 'nothing is asked overnight' : undefined
  const command = 'command' in sent ? sent.command : ''
  const tool = 'command' in sent ? 'Bash' : sent.tool
  const input = 'command' in sent ? { command } : sent.input
  const commands = command ? readCommands(command) : []
  const over = judgeNight(
    night,
    commands,
    dirsOf(commands, WORKTREE, HOME, command).map(d => (d === null ? null : { defaultBranch: 'main', currentBranch: 'fix-5964', scripts: null, own: 'o/r' })),
    HOME,
    command,
  )
  if (over) return over.deny
  const change = command ? undefined : connectorChange(tool, input)
  const closed = change === undefined ? undefined : judgeNightChange(night, change, 'o/r')
  if (closed) return closed.deny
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
  issues: [{ command: 'gh issue edit 5 --add-label bug' }, { command: 'gh issue comment 5 --body hi' }, { command: 'gh run rerun 9 --failed' }],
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
  deploy: [
    { sent: { command: 'npx wrangler deploy' }, why: /o\/r may merge overnight but never deploy/ },
    { sent: { command: 'supabase functions deploy hello' }, why: /o\/r may merge overnight but never deploy/ },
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
  test('a statement through the connector that only reads is no database change, and runs wherever the session is (#5964)', async () => {
    const reads: Sent = { tool: 'mcp__claude_ai_Supabase__execute_sql', input: { query: 'select count(*) from t' } }
    for (const night of [NIGHT, WAITS, ON_NO_LIST]) expect(await everyJudge(reads, READER_PASSES, night)).toBeUndefined()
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
