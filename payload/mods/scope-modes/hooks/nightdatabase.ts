import { CLOSES, OPENS } from './nightbans.ts'
import { KEPT_AND_ASKED, type HeldDatabase } from './nightheld.ts'
import { databaseChange, dbToolRefusal, type Cmd } from './nobuild.ts'

export const READER_MS = 7_000

const CLIENT = /supabase|psql/i
const PROGRAM = /^(?:supabase|psql)$/
const PROGRAM_ANY_CASE = /^(?:supabase|psql)$/i
const SERVER = /supabase/i
const NIGHT_TOOLS = new Set(['execute_sql', 'apply_migration'])
const UNREAD = ' and those are not in the call for the reader of what it deletes to read'
const UNREAD_TOOLS: Record<string, { what: string; does: string }> = {
  merge_branch: { what: 'merge a database branch with merge_branch', does: 'it applies the migrations of a branch to its production project,' },
  rebase_branch: { what: 'rebase a database branch with rebase_branch', does: "it runs production's newer migrations on a branch," },
  run_notebook: { what: 'run a saved notebook with run_notebook', does: 'it runs the statements saved in a notebook,' },
}

export type DatabaseRefusal = { what: string; why: string; deletes: boolean; retry: boolean; unjudged?: true }

const base = (w: string | undefined) => (w ?? '').split('/').pop() ?? ''

const serverTool = (tool: string): string | undefined => {
  if (!tool.startsWith('mcp__')) return undefined
  const cut = tool.lastIndexOf('__')
  return SERVER.test(tool.slice(0, cut)) ? tool.slice(cut + 2) : undefined
}

export const asksReader = (tool: string, raw: string, commands: readonly Cmd[]): boolean => {
  if (tool.startsWith('mcp__')) return NIGHT_TOOLS.has(serverTool(tool) ?? '')
  return raw !== '' && (CLIENT.test(raw) || commands.some(c => c.words.some(w => CLIENT.test(w))))
}

export const namesClient = (tool: string, raw: string): boolean => asksReader(tool, raw.replace(/\\\n|\$(?=["'])|["'\\]/g, ''), [])

export const unreadChange = (tool: string): DatabaseRefusal | undefined => {
  const unread = UNREAD_TOOLS[serverTool(tool) ?? '']
  return unread === undefined ? undefined : { what: unread.what, why: `${unread.does}${UNREAD}`, deletes: false, retry: false }
}

export const connectorChange = (tool: string, input: Record<string, unknown>): string | undefined => {
  const name = serverTool(tool)
  if (name === 'apply_migration') return 'apply a migration with apply_migration'
  if (name === 'execute_sql') return dbToolRefusal(tool, input) === 'reads' ? undefined : 'change a database with execute_sql'
  return undefined
}

const countedChanges = (commands: readonly Cmd[]): string[] => {
  const counted: string[] = []
  const inside: boolean[] = [false]
  const latest: boolean[] = [false]
  for (const c of commands) {
    if (c === OPENS) {
      inside.push(inside.at(-1) === true || latest.at(-1) === true)
      latest.push(false)
    } else if (c === CLOSES) {
      if (inside.length > 1) {
        inside.pop()
        latest.pop()
      }
    } else {
      const what = databaseChange(c.words)
      latest[latest.length - 1] = what !== undefined
      if (what !== undefined && inside.at(-1) !== true) counted.push(what)
    }
  }
  return counted
}

export const otherCase = (commands: readonly Cmd[]): DatabaseRefusal | undefined => {
  const typed = commands.map(c => base(c.words[0])).find(p => PROGRAM_ANY_CASE.test(p) && !PROGRAM.test(p))
  return typed === undefined ? undefined : { what: 'run a database command', why: `${typed} is a database client typed in another case, which this reader cannot read`, deletes: false, retry: false }
}

export const readerArgv = (home: string): string[] => ['python3', '-I', '-B', '-S', `${home}/.claude/hooks/lib/sql-deletes-data.py`, 'night']

export const readerPayload = (call: { tool: string; raw: string; args: Record<string, unknown>; cwd: string; session: string; transcript: string | null; agent: string | undefined; commands: readonly Cmd[] }): string => {
  const database = call.raw ? countedChanges(call.commands) : []
  return JSON.stringify({
    tool: call.tool,
    input: call.raw ? { command: call.raw } : call.args,
    cwd: call.cwd,
    session_id: call.session,
    transcript_path: call.transcript,
    ...(call.agent !== undefined ? { agent_id: call.agent } : {}),
    ...(database.length ? { database } : {}),
  })
}

export const readerFailed = (how: string): DatabaseRefusal => ({ what: 'run a database command', why: `the reader of what it deletes could not run (${how}), so whether it deletes data cannot be told`, deletes: false, retry: false, unjudged: true })

export const markOf = (r: DatabaseRefusal): HeldDatabase => ({ deletes: r.deletes === true, why: r.why, ...(r.unjudged === true && r.deletes !== true ? { unjudged: true as const } : {}) })

export const heldMark = (r: DatabaseRefusal | undefined): HeldDatabase | undefined => (r ? markOf(r) : undefined)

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
  const retry = a.retry === true && a.deletes !== true
  return { what: a.what, why: a.why, deletes: a.deletes === true, retry, ...(retry ? { unjudged: true as const } : {}) }
}

const sentence = (why: string) => why.trim().replace(/[.\s]+$/, '')

export const databaseDeny = (r: DatabaseRefusal, kept: boolean): string => {
  if (r.retry) {
    const again = /\bpush\b/.test(r.what) ? 'if the push is refused again for a file that deletes data or cannot be told' : 'if it is then refused as one that deletes data or cannot be told'
    return `Refused: sleep mode is on, and this did not ${r.what} yet: ${sentence(r.why)}. Nothing waits for Dan while that can settle it: do as it says, and ${again}, leave it for the morning.`
  }
  const waits = r.deletes ? 'A database change that deletes data waits for Dan.' : 'A database change that cannot be told to delete nothing waits for Dan.'
  const next = kept ? `${KEPT_AND_ASKED} Leave it for the morning and carry on with other work` : ' Leave it for the morning, note it for the morning report, and carry on with other work'
  return `Refused: sleep mode is on, and this did not ${r.what}: ${sentence(r.why)}. ${waits}${next}; do not make the change another way.`
}

export const databaseCard = (r: DatabaseRefusal): { guard: string; reason: string; safeWay: string } =>
  r.retry
    ? { guard: 'Sleep mode', reason: `Dan is asleep, so this would not ${r.what} as it was sent.`, safeWay: 'Claude sends it again the way the refusal says.' }
    : { guard: 'Sleep mode', reason: `Dan is asleep, so this would not ${r.what}: ${r.deletes ? 'it deletes data' : 'whether it deletes data cannot be told'}.`, safeWay: 'Claude leaves it for the morning and carries on.' }
