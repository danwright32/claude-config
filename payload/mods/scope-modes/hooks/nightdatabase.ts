import { databaseChange, type Cmd } from './nobuild.ts'

export const READER_MS = 7_000

const CLIENT = /supabase|psql/i
const PROGRAM = /^(?:supabase|psql)$/
const PROGRAM_ANY_CASE = /^(?:supabase|psql)$/i
const SERVER = /supabase/i
const NIGHT_TOOLS = new Set(['execute_sql', 'apply_migration'])
const KEPT = ' This session keeps it and takes it up when sleep mode ends, asking Dan only if it needs him, so there is no need to note it or keep it anywhere else.'

export type DatabaseRefusal = { what: string; why: string; deletes: boolean; retry: boolean }

const base = (w: string | undefined) => (w ?? '').split('/').pop() ?? ''

export const asksReader = (tool: string, raw: string, commands: readonly Cmd[]): boolean => {
  if (tool.startsWith('mcp__')) {
    const cut = tool.lastIndexOf('__')
    return SERVER.test(tool.slice(0, cut)) && NIGHT_TOOLS.has(tool.slice(cut + 2))
  }
  return raw !== '' && (CLIENT.test(raw) || commands.some(c => c.words.some(w => CLIENT.test(w))) || countedChange(commands) !== undefined)
}

const countedChange = (commands: readonly Cmd[]): string | undefined => commands.map(c => databaseChange(c.words)).find(what => what !== undefined)

export const otherCase = (commands: readonly Cmd[]): DatabaseRefusal | undefined => {
  const typed = commands.map(c => base(c.words[0])).find(p => PROGRAM_ANY_CASE.test(p) && !PROGRAM.test(p))
  return typed === undefined ? undefined : { what: 'run a database command', why: `${typed} is a database client typed in another case, which this reader cannot read`, deletes: false, retry: false }
}

export const readerArgv = (home: string): string[] => ['python3', '-I', '-B', '-S', `${home}/.claude/hooks/lib/sql-deletes-data.py`, 'night']

export const readerPayload = (call: { tool: string; raw: string; args: Record<string, unknown>; cwd: string; session: string; transcript: string | null; agent: string | undefined; commands: readonly Cmd[] }): string => {
  const database = call.raw ? countedChange(call.commands) : undefined
  return JSON.stringify({
    tool: call.tool,
    input: call.raw ? { command: call.raw } : call.args,
    cwd: call.cwd,
    session_id: call.session,
    transcript_path: call.transcript,
    ...(call.agent !== undefined ? { agent_id: call.agent } : {}),
    ...(database !== undefined ? { database } : {}),
  })
}

export const readerFailed = (how: string): DatabaseRefusal => ({ what: 'run a database command', why: `the reader of what it deletes could not run (${how}), so whether it deletes data cannot be told`, deletes: false, retry: false })

export const readAnswer = (r: { exitCode: number; stdout: string; stderr: string }): DatabaseRefusal | undefined => {
  if (r.exitCode !== 0) return readerFailed(r.stderr.trim().split('\n').pop()?.trim() || `it ended with exit code ${r.exitCode}`)
  let said: unknown
  try {
    said = JSON.parse(r.stdout)
  } catch {
    return readerFailed('its answer could not be read')
  }
  if (typeof said !== 'object' || said === null || Array.isArray(said)) return readerFailed('its answer could not be read')
  const a = said as Record<string, unknown>
  if (a.verdict === 'pass') return undefined
  if (a.verdict !== 'refuse') return readerFailed('its answer could not be read')
  if (typeof a.what !== 'string' || !a.what.trim() || typeof a.why !== 'string' || !a.why.trim()) return { what: 'run a database command', why: 'the reader of what it deletes gave no reason', deletes: false, retry: false }
  return { what: a.what, why: a.why, deletes: a.deletes === true, retry: a.retry === true && a.deletes !== true }
}

const sentence = (why: string) => why.trim().replace(/[.\s]+$/, '')

export const databaseDeny = (r: DatabaseRefusal, kept: boolean): string => {
  if (r.retry)
    return `Refused: sleep mode is on, and this did not ${r.what} yet: ${sentence(r.why)}. Nothing waits for Dan while that can settle it: do as it says, and if the push is refused again for a file that deletes data or cannot be told, leave it for the morning.`
  const waits = r.deletes ? 'A database change that deletes data waits for Dan.' : 'A database change that cannot be told to delete nothing waits for Dan.'
  const next = kept ? `${KEPT} Leave it for the morning and carry on with other work` : ' Leave it for the morning, note it for the morning report, and carry on with other work'
  return `Refused: sleep mode is on, and this did not ${r.what}: ${sentence(r.why)}. ${waits}${next}; do not make the change another way.`
}

export const databaseCard = (r: DatabaseRefusal): { guard: string; reason: string; safeWay: string } =>
  r.retry
    ? { guard: 'Sleep mode', reason: `Dan is asleep, so this would not ${r.what} as it was sent.`, safeWay: 'Claude sends it again the way the refusal says.' }
    : { guard: 'Sleep mode', reason: `Dan is asleep, so this would not ${r.what}: ${r.deletes ? 'it deletes data' : 'whether it deletes data cannot be told'}.`, safeWay: 'Claude leaves it for the morning and carries on.' }
