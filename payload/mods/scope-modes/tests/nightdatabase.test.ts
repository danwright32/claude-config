import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { asksReader, databaseCard, databaseDeny, otherCase, readAnswer, readerArgv, readerFailed, readerPayload } from '../hooks/nightdatabase.ts'
import { readCommands } from './read.ts'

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
    return { asked: asksReader('Bash', raw, commands), database: (JSON.parse(readerPayload({ tool: 'Bash', raw, args: { command: raw }, cwd: '/repo', session: 's1', transcript: null, agent: undefined, commands })) as { database?: string }).database }
  }
  test('a push or a migration up, by name, by a path, through npx, and with words after a bare --', () => {
    for (const c of ['supabase db push', 'cd app && supabase db push --linked', './node_modules/.bin/supabase db push', '/opt/homebrew/Cellar/supabase/2.50.0/bin/supabase db push', 'npx supabase db push', 'supabase db push -- --dry-run'])
      expect({ c, ...sent(c) }).toEqual({ c, asked: true, database: 'apply database changes with supabase db push' })
    expect(sent('supabase migration up')).toEqual({ asked: true, database: 'apply database changes with supabase migration up' })
  })
  test('a dry run, a read and a statement are asked about without being counted as one', () => {
    for (const c of ['supabase db push --dry-run', 'supabase migration list', `psql "$URL" -c 'delete from t'`, 'supabase inspect db bloat --linked']) expect({ c, ...sent(c) }).toEqual({ c, asked: true, database: undefined })
  })
  test('a push asked only for its help is asked about without being counted, and one whose help word follows a bare -- is counted', () => {
    for (const c of ['supabase db push --help', 'supabase db push -h', 'supabase migration up --help', 'npx supabase db push --help']) expect({ c, ...sent(c) }).toEqual({ c, asked: true, database: undefined })
    expect(sent('supabase db push -- --help')).toEqual({ asked: true, database: 'apply database changes with supabase db push' })
  })
  test('a tool that is no command is never counted as one', () => {
    expect(JSON.parse(readerPayload({ tool: 'mcp__claude_ai_Supabase__execute_sql', raw: '', args: { query: 'select 1' }, cwd: '/repo', session: 's1', transcript: null, agent: undefined, commands: [] }))).not.toHaveProperty('database')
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
    expect(answer('', 2, `python3: can't open file '/Users/x/.claude/hooks/lib/sql-deletes-data.py': [Errno 2] No such file or directory\n`)).toEqual(readerFailed(`python3: can't open file '/Users/x/.claude/hooks/lib/sql-deletes-data.py': [Errno 2] No such file or directory`))
    expect(answer('', -1, 'spawn python3 ENOENT')).toEqual(readerFailed('spawn python3 ENOENT'))
    expect(answer('', 1, '')).toEqual(readerFailed('it ended with exit code 1'))
    expect(readerFailed('x')).toEqual({ what: 'run a database command', why: 'the reader of what it deletes could not run (x), so whether it deletes data cannot be told', deletes: false, retry: false })
  })
  test('an answer that cannot be read refuses: no text, text that is not JSON, a verdict it does not know, a refusal with parts missing', () => {
    for (const stdout of ['', 'Traceback (most recent call last):', '[]', 'null', '{}', '{"verdict": "allow"}', '{"verdict": "PASS"}', '{"verdict": "pass"} trailing']) expect({ stdout, refused: answer(stdout)?.why }).toEqual({ stdout, refused: readerFailed('its answer could not be read').why })
    expect(answer('{"verdict": "refuse"}')).toEqual({ what: 'run a database command', why: 'the reader of what it deletes gave no reason', deletes: false, retry: false })
    expect(answer('{"verdict": "refuse", "what": 5, "why": "", "deletes": "yes", "retry": "yes"}')).toEqual({ what: 'run a database command', why: 'the reader of what it deletes gave no reason', deletes: false, retry: false })
  })
})

describe('what a refused database change is told (#5964)', () => {
  const KEPT = ' This session keeps it and takes it up when sleep mode ends, asking Dan only if it needs him, so there is no need to note it or keep it anywhere else.'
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
  test('the card says the same in fewer words', () => {
    expect(databaseCard({ what: 'run supabase db push', why: 'x', deletes: true, retry: false })).toEqual({ guard: 'Sleep mode', reason: 'Dan is asleep, so this would not run supabase db push: it deletes data.', safeWay: 'Claude leaves it for the morning and carries on.' })
    expect(databaseCard({ what: 'run supabase db push', why: 'x', deletes: false, retry: false })).toEqual({ guard: 'Sleep mode', reason: 'Dan is asleep, so this would not run supabase db push: whether it deletes data cannot be told.', safeWay: 'Claude leaves it for the morning and carries on.' })
    expect(databaseCard({ what: 'run supabase db push', why: 'x', deletes: false, retry: true })).toEqual({ guard: 'Sleep mode', reason: 'Dan is asleep, so this would not run supabase db push as it was sent.', safeWay: 'Claude sends it again the way the refusal says.' })
  })
})
