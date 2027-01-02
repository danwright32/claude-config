import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { expandCommands } from '../hooks/nightbans.ts'
import { asksReader, connectorChange, databaseCard, databaseDeny, heldMark, markOf, namesClient, otherCase, readAnswer, readerArgv, readerFailed, readerPayload, unreadChange } from '../hooks/nightdatabase.ts'
import { readCommands } from './read.ts'
import { DATABASE_CHANGE_CASES } from './database-change-cases.ts'

const asks = (tool: string, raw = '') => asksReader(tool, raw, raw ? readCommands(raw) : [])
const answer = (stdout: string, exitCode = 0, stderr = '') => readAnswer({ exitCode, stdout, stderr })

describe('which calls the night reader of deletes is asked about (#5964)', () => {
  test('a command that names the Supabase CLI or psql, however it is quoted', () => {
    for (const c of ['supabase db push', 'cd app && npx supabase db push --linked', `psql "$URL" -c 'delete from t'`, 'su""pabase db push', `eval 'supa''base db push'`, 'bash -c "psql -f a.sql"', '/opt/homebrew/bin/supabase migration up', 'SUPABASE db push'])
      expect({ c, asked: asks('Bash', c) }).toEqual({ c, asked: true })
  })
  test('a command that names neither starts no reader', () => {
    for (const c of ['ls', 'git status', 'gh pr merge 5 --squash', 'npm test', 'sqlite3 a.db "delete from t"', 'git push -u origin fix']) expect({ c, asked: asks('Bash', c) }).toEqual({ c, asked: false })
    expect(asks('Bash')).toBe(false)
    expect(asks('Edit')).toBe(false)
  })
  test('a statement or a migration sent through a Supabase server, and no other tool', () => {
    expect(asks('mcp__claude_ai_Supabase__execute_sql')).toBe(true)
    expect(asks('mcp__claude_ai_Supabase__apply_migration')).toBe(true)
    expect(asks('mcp__plugin_supabase_supabase__execute_sql')).toBe(true)
    expect(asks('mcp__claude_ai_Supabase__list_tables')).toBe(false)
    expect(asks('mcp__claude_ai_Snowflake__execute_sql')).toBe(false)
    expect(asks('mcp__claude_ai_Slack__slack_send_message_draft')).toBe(false)
  })
  test('a client typed in another case is one that cannot be told, since this Mac runs it all the same', () => {
    expect(otherCase(readCommands('SUPABASE db push'))).toEqual({ what: 'run a database command', why: 'SUPABASE is a database client typed in another case, which this reader cannot read', deletes: false, retry: false })
    expect(otherCase(readCommands('cd app && Psql -c "delete from t"'))?.why).toMatch(/^Psql is a database client/)
    expect(otherCase(readCommands('supabase db push'))).toBeUndefined()
    expect(otherCase(readCommands('grep -r Supabase src'))).toBeUndefined()
  })
})

describe('what is handed to the reader (#5964)', () => {
  test('the installed reader, run apart from the user site and the environment', () => {
    expect(readerArgv(`${'/Users'}/x`)).toEqual(['python3', '-I', '-B', '-S', `${'/Users'}/x/.claude/hooks/lib/sql-deletes-data.py`, 'night'])
  })
  test('a command as its text, another tool as its arguments, with the session, its transcript and the agent', () => {
    expect(JSON.parse(readerPayload({ tool: 'Bash', raw: 'supabase db push --dry-run', args: { command: 'supabase db push --dry-run', description: 'd' }, cwd: '/repo', session: 's1', transcript: '/t/s1.jsonl', agent: undefined, commands: readCommands('supabase db push --dry-run') }))).toEqual({
      tool: 'Bash',
      input: { command: 'supabase db push --dry-run' },
      cwd: '/repo',
      session_id: 's1',
      transcript_path: '/t/s1.jsonl',
    })
    expect(JSON.parse(readerPayload({ tool: 'mcp__claude_ai_Supabase__execute_sql', raw: '', args: { project_id: 'p', query: 'delete from t' }, cwd: '/repo', session: 's1', transcript: null, agent: 'a1b2', commands: [] }))).toEqual({
      tool: 'mcp__claude_ai_Supabase__execute_sql',
      input: { project_id: 'p', query: 'delete from t' },
      cwd: '/repo',
      session_id: 's1',
      transcript_path: null,
      agent_id: 'a1b2',
    })
  })
})

describe('a call the night judge counts as a database change always reaches the reader, which is told so (#5964)', () => {
  const sent = (raw: string) => {
    const commands = readCommands(raw)
    return { asked: asksReader('Bash', raw, commands), database: (JSON.parse(readerPayload({ tool: 'Bash', raw, args: { command: raw }, cwd: '/repo', session: 's1', transcript: null, agent: undefined, commands })) as { database?: string[] }).database }
  }
  test('a push or a migration up, by name, by a path, through npx, and with words after a bare --', () => {
    for (const c of ['supabase db push', 'cd app && supabase db push --linked', './node_modules/.bin/supabase db push', '/opt/homebrew/Cellar/supabase/2.50.0/bin/supabase db push', 'npx supabase db push', 'supabase db push -- --dry-run'])
      expect({ c, ...sent(c) }).toEqual({ c, asked: true, database: ['apply database changes with supabase db push'] })
    expect(sent('supabase migration up')).toEqual({ asked: true, database: ['apply database changes with supabase migration up'] })
  })
  test('a dry run, a read and a statement are asked about without being counted as one', () => {
    for (const c of ['supabase db push --dry-run', 'supabase migration list', `psql "$URL" -c 'delete from t'`, 'supabase inspect db bloat --linked']) expect({ c, ...sent(c) }).toEqual({ c, asked: true, database: undefined })
  })
  test('a push asked only for its help is asked about without being counted, and one whose help word follows a bare -- is counted', () => {
    for (const c of ['supabase db push --help', 'supabase db push -h', 'supabase migration up --help', 'npx supabase db push --help']) expect({ c, ...sent(c) }).toEqual({ c, asked: true, database: undefined })
    expect(sent('supabase db push -- --help')).toEqual({ asked: true, database: ['apply database changes with supabase db push'] })
  })
  const carried = async (raw: string) => {
    const commands = await expandCommands(readCommands(raw), async text => readCommands(text))
    return { asked: asksReader('Bash', raw, commands), odd: otherCase(commands)?.why, database: (JSON.parse(readerPayload({ tool: 'Bash', raw, args: { command: raw }, cwd: '/repo', session: 's1', transcript: null, agent: undefined, commands })) as { database?: string[] }).database }
  }
  const PUSH = 'apply database changes with supabase db push'
  test('a push inside another command is counted from the commands as the merge judge reads them, once each', async () => {
    for (const c of ['chronic supabase db push', 'timeout 60 supabase db push', 'bash -c "supabase db push"', `bash -c 'sup"a"base db push'`, 'pnpm supabase db push', 'chronic timeout 60 supabase db push'])
      expect({ c, ...(await carried(c)) }).toEqual({ c, asked: true, odd: undefined, database: [PUSH] })
    expect((await carried('npx supabase db push')).database).toEqual([PUSH])
    expect((await carried('chronic npx supabase db push')).database).toEqual([PUSH])
    for (const c of DATABASE_CHANGE_CASES) expect({ c, counted: (await carried(c)).database?.length }).toEqual({ c, counted: 1 })
    for (const c of DATABASE_CHANGE_CASES) expect({ c, counted: (await carried(`chronic ${c}`)).database?.length }).toEqual({ c, counted: 1 })
    expect((await carried('supabase db push && chronic supabase db push')).database).toEqual([PUSH, PUSH])
    expect((await carried('supabase migration up --local && chronic supabase db push')).database).toEqual(['apply database changes with supabase migration up', PUSH])
    expect((await carried('chronic supabase db push --dry-run')).database).toBeUndefined()
  })
  test('a tool that is no command is never counted as one', () => {
    expect(JSON.parse(readerPayload({ tool: 'mcp__claude_ai_Supabase__execute_sql', raw: '', args: { query: 'select 1' }, cwd: '/repo', session: 's1', transcript: null, agent: undefined, commands: [] }))).not.toHaveProperty('database')
  })
})

describe('a connector tool whose statements are not in the call cannot be told, and is refused with no reader (#5964)', () => {
  test('a branch merged or rebased, and a saved notebook run, on any Supabase server', () => {
    expect(unreadChange('mcp__claude_ai_Supabase__merge_branch')).toEqual({ what: 'merge a database branch with merge_branch', why: 'it applies the migrations of a branch to its production project, and those are not in the call for the reader of what it deletes to read', deletes: false, retry: false })
    expect(unreadChange('mcp__claude_ai_Supabase__rebase_branch')).toEqual({ what: 'rebase a database branch with rebase_branch', why: "it runs production's newer migrations on a branch, and those are not in the call for the reader of what it deletes to read", deletes: false, retry: false })
    expect(unreadChange('mcp__plugin_supabase_supabase__run_notebook')).toEqual({ what: 'run a saved notebook with run_notebook', why: 'it runs the statements saved in a notebook, and those are not in the call for the reader of what it deletes to read', deletes: false, retry: false })
  })
  test('no other tool, and no other server', () => {
    for (const tool of ['mcp__claude_ai_Supabase__execute_sql', 'mcp__claude_ai_Supabase__apply_migration', 'mcp__claude_ai_Supabase__list_branches', 'mcp__claude_ai_Supabase__get_notebook', 'mcp__neon__merge_branch', 'Bash']) expect({ tool, refused: unreadChange(tool) }).toEqual({ tool, refused: undefined })
  })
})

describe("which connector calls are a database change the night's repository lists decide (#5964)", () => {
  test('a migration always, and a statement unless it only reads', () => {
    expect(connectorChange('mcp__claude_ai_Supabase__apply_migration', { name: 'x', query: 'create table t (id int)' })).toBe('apply a migration with apply_migration')
    expect(connectorChange('mcp__claude_ai_Supabase__apply_migration', { name: 'x', query: 'select 1' })).toBe('apply a migration with apply_migration')
    for (const query of ['update t set a = 1', 'insert into t values (1)', 'create table t (id int)', 'with d as (delete from t returning *) select * from d', 5]) expect({ query, what: connectorChange('mcp__claude_ai_Supabase__execute_sql', { query }) }).toEqual({ query, what: 'change a database with execute_sql' })
    expect(connectorChange('mcp__claude_ai_Supabase__execute_sql', {})).toBe('change a database with execute_sql')
    for (const query of ['select 1', 'select * from t where a = 1', 'explain select 1']) expect({ query, what: connectorChange('mcp__claude_ai_Supabase__execute_sql', { query }) }).toEqual({ query, what: undefined })
  })
  test('no other tool, and no other server', () => {
    for (const tool of ['mcp__claude_ai_Supabase__list_tables', 'mcp__claude_ai_Supabase__merge_branch', 'mcp__claude_ai_Snowflake__execute_sql', 'mcp__claude_ai_Slack__slack_send_message_draft', 'Bash', 'Edit']) expect({ tool, what: connectorChange(tool, { query: 'update t set a = 1' }) }).toEqual({ tool, what: undefined })
  })
})

describe('the reader answer, read so that anything but a clear pass refuses (#5964)', () => {
  test('a pass is no refusal', () => {
    expect(answer('{"verdict": "pass"}\n')).toBeUndefined()
  })
  test('a refusal carries what, why, whether it deletes and whether a dry run settles it', () => {
    expect(answer(JSON.stringify({ verdict: 'refuse', deletes: true, what: 'run supabase db push', why: '003_drop.sql deletes data: it drops a column', retry: false }))).toEqual({
      what: 'run supabase db push',
      why: '003_drop.sql deletes data: it drops a column',
      deletes: true,
      retry: false,
    })
    expect(answer(JSON.stringify({ verdict: 'refuse', deletes: false, what: 'run supabase db push', why: 'no dry run', retry: true }))?.retry).toBe(true)
  })
  test('a reader that is missing, has no python3, fails or runs out of time refuses, and says which', () => {
    expect(answer('', 2, `python3: can't open file '~/.claude/hooks/lib/sql-deletes-data.py': [Errno 2] No such file or directory\n`)).toEqual(readerFailed(`python3: can't open file '~/.claude/hooks/lib/sql-deletes-data.py': [Errno 2] No such file or directory`))
    expect(answer('', -1, 'spawn python3 ENOENT')).toEqual(readerFailed('spawn python3 ENOENT'))
    expect(answer('', 1, '')).toEqual(readerFailed('it ended with exit code 1'))
    expect(readerFailed('x')).toEqual({ what: 'run a database command', why: 'the reader of what it deletes could not run (x), so whether it deletes data cannot be told', deletes: false, retry: false, unjudged: true })
  })
  test('an answer that cannot be read refuses: no text, text that is not JSON, a verdict it does not know, a refusal with parts missing', () => {
    for (const stdout of ['', 'Traceback (most recent call last):', '[]', 'null', '{}', '{"verdict": "allow"}', '{"verdict": "PASS"}', '{"verdict": "pass"} trailing']) expect({ stdout, refused: answer(stdout)?.why }).toEqual({ stdout, refused: readerFailed('its answer could not be read').why })
    expect(answer('{"verdict": "refuse"}')).toEqual({ what: 'run a database command', why: 'the reader of what it deletes gave no reason', deletes: false, retry: false })
    expect(answer('{"verdict": "refuse", "what": 5, "why": "", "deletes": "yes", "retry": "yes"}')).toEqual({ what: 'run a database command', why: 'the reader of what it deletes gave no reason', deletes: false, retry: false })
  })
})

describe('what a refused database change is told (#5964)', () => {
  const KEPT = ' This session keeps it and asks Dan about it when sleep mode ends, whatever it would recommend, so there is no need to note it or keep it anywhere else.'
  test('one that deletes data waits for Dan', () => {
    expect(databaseDeny({ what: 'run supabase db push', why: '003_drop.sql deletes data: it drops a column.', deletes: true, retry: false }, true)).toBe(
      `Refused: sleep mode is on, and this did not run supabase db push: 003_drop.sql deletes data: it drops a column. A database change that deletes data waits for Dan.${KEPT} Leave it for the morning and carry on with other work; do not make the change another way.`,
    )
  })
  test('one that cannot be told waits for Dan too, and says it was not kept when it was not', () => {
    expect(databaseDeny({ what: 'run a statement with psql', why: 'it cannot be told to delete nothing: it runs dynamic SQL', deletes: false, retry: false }, false)).toBe(
      'Refused: sleep mode is on, and this did not run a statement with psql: it cannot be told to delete nothing: it runs dynamic SQL. A database change that cannot be told to delete nothing waits for Dan. Leave it for the morning, note it for the morning report, and carry on with other work; do not make the change another way.',
    )
  })
  test('one a dry run would settle says to do that and send it again, and nothing waits', () => {
    expect(databaseDeny({ what: 'run supabase db push', why: 'no dry run of /repo was found in this session. Run `supabase db push --dry-run` in that directory first, then send the push again', deletes: false, retry: true }, false)).toBe(
      'Refused: sleep mode is on, and this did not run supabase db push yet: no dry run of /repo was found in this session. Run `supabase db push --dry-run` in that directory first, then send the push again. Nothing waits for Dan while that can settle it: do as it says, and if the push is refused again for a file that deletes data or cannot be told, leave it for the morning.',
    )
  })
  test('one a rewriting would settle is told so in words that fit a call with no push in it', () => {
    expect(databaseDeny({ what: 'run a database command', why: 'line 2 holds a # this reader cannot tell from a comment. Write the command on one line', deletes: false, retry: true }, false)).toBe(
      'Refused: sleep mode is on, and this did not run a database command yet: line 2 holds a # this reader cannot tell from a comment. Write the command on one line. Nothing waits for Dan while that can settle it: do as it says, and if it is then refused as one that deletes data or cannot be told, leave it for the morning.',
    )
    expect(databaseDeny({ what: 'run supabase migration up', why: 'it goes to a database that is not on this Mac; use `supabase db push`, after its dry run', deletes: false, retry: true }, false)).not.toMatch(/if the push is refused again/)
  })
  test('the card says the same in fewer words', () => {
    expect(databaseCard({ what: 'run supabase db push', why: 'x', deletes: true, retry: false })).toEqual({ guard: 'Sleep mode', reason: 'Dan is asleep, so this would not run supabase db push: it deletes data.', safeWay: 'Claude leaves it for the morning and carries on.' })
    expect(databaseCard({ what: 'run supabase db push', why: 'x', deletes: false, retry: false })).toEqual({ guard: 'Sleep mode', reason: 'Dan is asleep, so this would not run supabase db push: whether it deletes data cannot be told.', safeWay: 'Claude leaves it for the morning and carries on.' })
    expect(databaseCard({ what: 'run supabase db push', why: 'x', deletes: false, retry: true })).toEqual({ guard: 'Sleep mode', reason: 'Dan is asleep, so this would not run supabase db push as it was sent.', safeWay: 'Claude sends it again the way the refusal says.' })
  })
})

describe('the mark a held call keeps of what the reader of deletes said of it (#6116)', () => {
  test('a reader that says it deletes marks it as deleting, with the reader reason', () => {
    expect(heldMark({ what: 'run supabase db push', why: 'a.sql deletes data: it drops a table', deletes: true, retry: false })).toEqual({ deletes: true, why: 'a.sql deletes data: it drops a table' })
  })
  test('a call the reader was not asked about, or cleared, carries no mark', () => {
    expect(heldMark(undefined)).toBeUndefined()
    expect(heldMark(readAnswer({ exitCode: 0, stdout: '{"verdict": "pass"}\n', stderr: '' }))).toBeUndefined()
  })
  test('anything else is marked as one that could not be told, with the reason: a missing dry run, a reader that failed, an answer that could not be read, a tool it cannot read', () => {
    expect(heldMark({ what: 'run supabase db push', why: 'no dry run of /repo was found in this session', deletes: false, retry: true })).toEqual({ deletes: false, why: 'no dry run of /repo was found in this session' })
    expect(heldMark(readerFailed('it timed out'))).toEqual({ deletes: false, why: 'the reader of what it deletes could not run (it timed out), so whether it deletes data cannot be told', unjudged: true })
    expect(heldMark(readAnswer({ exitCode: 0, stdout: 'Traceback', stderr: '' }))).toEqual({ deletes: false, why: 'the reader of what it deletes could not run (its answer could not be read), so whether it deletes data cannot be told', unjudged: true })
    expect(heldMark(unreadChange('mcp__claude_ai_Supabase__merge_branch'))?.deletes).toBe(false)
  })
  test('a refusal says the reader never judged the change only where it failed, gave no readable answer, or wanted another form or a dry run first, and the mark carries that as a field of its own (#6133)', () => {
    const refusal = (said: Record<string, unknown>) => readAnswer({ exitCode: 0, stdout: JSON.stringify({ verdict: 'refuse', what: 'run supabase db push', ...said }), stderr: '' })
    const never = [
      readerFailed('it timed out'),
      readAnswer({ exitCode: 1, stdout: '', stderr: 'boom' }),
      readAnswer({ exitCode: 0, stdout: 'Traceback', stderr: '' }),
      readAnswer({ exitCode: 0, stdout: '{"verdict": "allow"}', stderr: '' }),
      refusal({ why: 'no dry run of /repo was found in this session', deletes: false, retry: true }),
    ]
    for (const r of never) expect({ why: r?.why, unjudged: r?.unjudged, mark: heldMark(r)?.unjudged }).toEqual({ why: r?.why, unjudged: true, mark: true })
    const judged = [
      refusal({ why: 'supabase/migrations/004_do.sql holds a DO block this reader cannot read', deletes: false, retry: false }),
      refusal({ why: 'a.sql deletes data: it drops a table', deletes: true, retry: false }),
      refusal({ why: 'a.sql deletes data: it drops a table', deletes: true, retry: true }),
      readAnswer({ exitCode: 0, stdout: '{"verdict": "refuse"}', stderr: '' }),
      otherCase(readCommands('SUPABASE db push')),
      unreadChange('mcp__claude_ai_Supabase__merge_branch'),
    ]
    for (const r of judged) expect({ why: r?.why, said: r !== undefined && 'unjudged' in r, mark: r !== undefined && 'unjudged' in markOf(r) }).toEqual({ why: r?.why, said: false, mark: false })
    const failed = 'the reader of what it deletes could not run (x), so whether it deletes data cannot be told'
    expect(markOf({ what: 'run supabase db push', why: failed, deletes: false, retry: false })).toEqual({ deletes: false, why: failed })
    expect(markOf({ what: 'run supabase db push', why: 'a.sql deletes data', deletes: true, retry: false, unjudged: true })).toEqual({ deletes: true, why: 'a.sql deletes data' })
  })
})

describe('whether a call that could not be read could name a database client (#6116)', () => {
  test('a client spelled plainly, in any case, in quotes, split by quotes or a backslash, or across a continued line is one', () => {
    for (const raw of ['supabase db push', 'cd /repo && PSQL -f a.sql', 'su""pabase db push', "p's'ql -c 'drop table t'", 'ps\\ql -f a.sql', 'supa\\\nbase db reset', "su$''pabase db push", 'npx "supabase" migration up'])
      expect([raw, namesClient('Bash', raw)]).toEqual([raw, true])
  })
  test('a call with no such word is none, and a connector tool is one only where it changes a database', () => {
    for (const raw of ['echo hi', 'git status', 'cd /quiet && bash ~/.claude/hooks/lib/merge-when-ready.sh 5 --squash', '']) expect([raw, namesClient('Bash', raw)]).toEqual([raw, false])
    expect(namesClient('mcp__claude_ai_Supabase__apply_migration', '')).toBe(true)
    expect(namesClient('mcp__claude_ai_Supabase__execute_sql', '')).toBe(true)
    expect(namesClient('mcp__claude_ai_Supabase__list_tables', '')).toBe(false)
    expect(namesClient('mcp__claude_ai_Slack__slack_search_public', 'supabase')).toBe(false)
  })
})
