// The background job watcher's rules, apart from the hooks (claude-config#611).

import { taskFinished, tasksIn } from './mod-kit/inflight.ts'

// A job started in the background names itself and its output file ("running in background with ID:
// X. Output is being written to: Y."), and so does a foreground command Claude Code moved there at its
// timeout ("Command did not complete within its 120s timeout and was moved to the background (ID: X).
// Output is being written to: Y.", seen in a session on 2026-10-04; #706). A command's own output can
// quote either text (a cat of a test file, a grep of this mod), so a start is read only where it is
// Claude Code's own: a call that asked for the background, or a result that opens with those words.
//
// #1302, #4005: Claude Code moves a foreground call to the background in five ways, not one, each in
// words of its own, read from the function that writes them in the 2.1.335 build (2026-12-03): at
// its timeout; at the limit Claude Code itself puts on the foreground commands of an agent run in
// the background, where that is shorter than the timeout the call asked for ("Command was moved to
// the background (ID: X) after running for 180s. Output is being written to: Y."); so a message that
// arrived can reach Claude; by the user; and, in the background start's own words, when its turn is
// stopped. A way the watcher does not read is a command it never records: not listed, not named on
// tool results, and nothing an agent's stop is held for. All five are read the same way: opening the
// result, or, where the result itself names the task it started (backgroundTaskId), wherever the
// notice naming that task stands.
const STARTED = /background with ID: (\S+?)\.?\s+Output is being written to: (\S+?)\.?(?:\s|$)/
const OUTPUT = String.raw`\.?\s+Output is being written to: (\S+?)\.?(?:\s|$)`
const MOVES = [
  String.raw`Command running in background with ID: (\S+?)`,
  String.raw`Command was manually backgrounded by user with ID: (\S+?)`,
  String.raw`Command did not complete within its \S+ timeout and was moved to the background \(ID: ([^\s)]+)\)`,
  // The seconds are that limit's, a number the build holds rather than the call (180 in 2.1.335),
  // so any whole number is read and a build that changes the limit is still read.
  String.raw`Command was moved to the background \(ID: ([^\s)]+)\) after running for \d+s`,
  String.raw`Command was moved to the background \(ID: ([^\s)]+)\) so that a message that arrived while it was running can reach you; it was not interrupted`,
]
const MOVED_OPENING = MOVES.map(m => new RegExp(`^${m}${OUTPUT}`))
const MOVED_ANYWHERE = MOVES.map(m => new RegExp(`${m}${OUTPUT}`, 'g'))
// The same lines this many times running, at the end of the output, are a job repeating itself.
const REPEAT_MIN = 20
// A pass of up to this many lines, repeated: a loop printing its error and then "retrying" on every
// pass never repeats one line, and is as stuck as one that does (#706).
const CYCLE_MAX = 4
// No new output for this long is a job gone silent (the spec's ten minutes).
const SILENT_MS = 10 * 60_000

// taskId: the task Claude Code's result says the call started (backgroundTaskId), when it says one.
export const startedJob = (resultText: string, call: { inBackground: boolean; taskId?: string }): { id: string; outputPath: string } | undefined => {
  const job = (m: RegExpExecArray | null | undefined) => (m ? { id: m[1] as string, outputPath: m[2] as string } : undefined)
  // The result names its task, so only the notice naming that task is its start; any other is a quote.
  if (call.taskId !== undefined) {
    for (const re of MOVED_ANYWHERE) for (const m of resultText.matchAll(re)) if (m[1] === call.taskId) return { id: m[1], outputPath: m[2] as string }
    // A call that asked for the background is read as it always was, by the looser start, so naming
    // its task can only narrow which notice is believed, never lose a start (lessons review of #1302).
    const started = call.inBackground ? job(STARTED.exec(resultText)) : undefined
    return started?.id === call.taskId ? started : undefined
  }
  if (call.inBackground) return job(STARTED.exec(resultText))
  const opening = resultText.trimStart()
  for (const re of MOVED_OPENING) {
    const found = job(re.exec(opening))
    if (found) return found
  }
  return undefined
}

// #1326: background work a call starts that is no Bash job, by the task id Claude Code lists it under
// in a stop's background_tasks: a Monitor's task, and an agent run in the background, whose task id
// is its agent id. The shapes are the 2.1.302 build's, read from real transcripts (2026-10-19): a
// Monitor's result carries taskId and opens "Monitor started (task X, ...", and an agent run in the
// background answers isAsync with its agentId. A Monitor is read from its words when the result
// carries no task field; an agent is read from its result alone.
const MONITOR_STARTED = /^Monitor started \(task ([^\s,)]+)/
export const startedTask = (tool: string, result: unknown, text: string): string | undefined => {
  const r = typeof result === 'object' && result !== null ? (result as Record<string, unknown>) : {}
  if (tool === 'Monitor') return typeof r.taskId === 'string' && r.taskId ? r.taskId : MONITOR_STARTED.exec(text.trimStart())?.[1]
  if (tool === 'Agent' && r.isAsync === true && typeof r.agentId === 'string' && r.agentId) return r.agentId
  return undefined
}

// One entry of the background work Claude Code sends with a stop (background_tasks): the whole
// session's work in flight, whoever started it. Undefined when the list is missing or is not a list,
// so a caller can tell an unreadable list from an empty one (L10); an entry naming no task is passed over.
// Read through mod-kit's one list of what is in flight (hooks/mod-kit/inflight.ts, #3770), the
// reader the close this session card reads the same list with.
export type InFlight = { id: string; what: string }
export const inFlight = (raw: unknown): InFlight[] | undefined => tasksIn(raw, shortCommand)?.map(({ id, what }) => ({ id, what }))

// #1517: what Claude Code says of each task in the same list, by id: its status, or '' when an entry
// names a task but no status, so a task listed without one is still listed, never read as missing.
// Undefined when the list is missing or is not a list, which is no reading at all (L10).
export const listedStatuses = (raw: unknown): Map<string, string> | undefined => {
  if (!Array.isArray(raw)) return undefined
  const out = new Map<string, string>()
  for (const t of raw) {
    const e = typeof t === 'object' && t !== null ? (t as Record<string, unknown>) : {}
    if (typeof e.id === 'string' && e.id) out.set(e.id, typeof e.status === 'string' ? e.status : '')
  }
  return out
}
// Whether Claude Code has finished a task, from what it last said of it: a status it ends tasks with
// (TaskStop's "is not running (status: completed)", measured on 2.1.309), or 'unlisted', the task
// left out of a list that had to name it. Any other status, unknown ones included, is not finished.
// The statuses are mod-kit's one list's (#3770).
export const harnessFinished = (said: string): boolean => said === 'unlisted' || taskFinished(said)

// What a subagent is told when its stop is refused for the work it still holds (#1326).
export const holdRefusal = (held: InFlight[]): string =>
  `You still hold background work you started: ${held.map(t => `${t.id} (${t.what})`).join(', ')}. ` +
  'A dispatched agent never ends its turn to wait on its own background work, since nothing reads its report until it hands back. ' +
  'Either wait for it in the foreground (a Bash call that waits on it, not run in the background), finish what it was for, or stop it with TaskStop; then hand back your report for the main session to merge (#2344).'

// The jobs a notice from Claude Code reports on, by id: "<task-id>X</task-id>" (seen in a session on
// 2026-10-04). Only ever a prompt to look again; the watcher drops a job on its own evidence.
// #1579: each with the status its block gives it, read as the in flight list's status is (#1517).
// Measured over this Mac's transcripts on 2026-10-24 (1,380 distinct blocks, 2.1.278 to 2.1.309):
// every block closed, never two in one message and never two statuses in one; several ids share one
// block, and its one status, only for the tasks a previous session left; a Monitor event carries no
// status, so it gives none, never a finished one. A status is read only inside its own block.
export type Notified = { id: string; status: string | undefined }
const NOTIFICATION = /<task-notification>([\s\S]*?)<\/task-notification>/g
export const notifiedTasks = (text: string): Notified[] => {
  const blocks = [...text.matchAll(NOTIFICATION)].map(m => m[1] as string)
  return (blocks.length ? blocks : [text]).flatMap(block => {
    const statuses = [...block.matchAll(/<status>([^<]*)<\/status>/g)].map(m => (m[1] as string).trim())
    const status = statuses.length === 1 && statuses[0] ? statuses[0] : undefined
    return [...block.matchAll(/<task-id>([^<\s]+)<\/task-id>/g)].map(m => ({ id: m[1] as string, status }))
  })
}

// A line that reports a failure. A waiting loop is stopped by itself only when the line it keeps
// repeating is one of these (decided with Dan, 2026-10-04): a loop repeating "waiting" may just be
// patient, and is only reported.
const ERROR_LINE = /\b(error|errors|fail(s|ed|ure)?|fatal|exception|traceback|refused|denied|not found|no matches|no such|cannot|can't|couldn't|unable|unreachable|invalid|timed out)\b|^[a-z]+: \(\d+\)/i
// A count of zero or a negation reports no failure ("0 failed, 3 pending", "no errors yet", "built
// without errors", "errors: 0"), so those phrases are taken out before the line is read; a real
// failure beside one still reads as an error (lessons review of #634).
const NO_FAILURE = /\b0\s+(errors?|fail(s|ed|ures?)?)\b|\b(no|without|zero)\s+(errors?|failures?)\b|\b(errors?|failures?|failed)\s*[:=]\s*0\b/gi
export const isErrorLine = (line: string): boolean => ERROR_LINE.test(line.replace(NO_FAILURE, ' '))

// A loop that waits for something by trying again after a sleep: the 2026-09-22 loop was one.
export const isPollLoop = (command: string): boolean => /\b(until|while)\b[\s\S]*\bdo\b[\s\S]*\bsleep\b/.test(command)

// #1583: a command piped into tail writes nothing until its input ends, and into head nothing after
// its first lines, so its silence says nothing about whether it works (a merge helper piped through
// tail -6 read as stalled while it waited, healthy, in the merge queue). A single pipe, |& included,
// never ||. Quoting is not parsed: a quoted pipe counts too, which only means the job is judged by
// whether it runs rather than by its output, the harmless way to be wrong (L648).
export const holdsOutputBack = (command: string): boolean => /(?:^|[^|])\|&?\s*(?:tail|head)\b/.test(command)

// #1976: what a quiet spell's words add for a job that sends its output to logs of its own (a
// redirect of standard output, read by mod-kit's write reader): the logs read, which were quiet too,
// and those that could not be read, which say nothing (L11). Empty for a job with none.
export const logClause = (read: readonly string[], unread: readonly string[]): string => {
  const its = (paths: readonly string[], last: string) =>
    `${paths.length === 1 ? 'its log' : 'its logs'} ${paths.length < 2 ? (paths[0] ?? '') : `${paths.slice(0, -1).join(', ')} ${last} ${paths[paths.length - 1]}`}`
  const quiet = read.length ? `, in its output or in ${its(read, 'or')}` : ''
  const lost = unread.length ? `, and ${its(unread, 'and')} could not be read` : ''
  return quiet + lost
}

export type Sample = {
  /** The end of the job's output file. */
  tail: string
  size: number
  /** When the output file last grew. */
  lastGrowth: number
  /** Kept by Claude with a reason and marked as quiet by design: never silent. */
  quietByDesign?: boolean
}
/**
 * repeating: `lines` is the pass it keeps printing, in the order it last ran; `line` names it, its
 * first error line when it has one (what decides a poll loop's stop), else its last line.
 */
export type Assessment = { state: 'running' } | { state: 'repeating'; line: string; lines: string[] } | { state: 'silent'; forMs: number }

// The shortest pass the end of the output is made of, over its last REPEAT_MIN lines; none when no
// pass of up to CYCLE_MAX lines fits.
const repeatedPass = (lines: string[]): string[] | undefined => {
  if (lines.length < REPEAT_MIN) return undefined
  const end = lines.slice(-REPEAT_MIN)
  for (let n = 1; n <= CYCLE_MAX; n++) if (end.every((l, i) => i < n || l === end[i - n])) return end.slice(-n)
  return undefined
}

export const assess = (s: Sample, now: number): Assessment => {
  const pass = repeatedPass(s.tail.split('\n').map(l => l.trim()).filter(Boolean))
  if (pass) return { state: 'repeating', line: pass.find(isErrorLine) ?? (pass[pass.length - 1] as string), lines: pass }
  if (!s.quietByDesign && now - s.lastGrowth > SILENT_MS) return { state: 'silent', forMs: now - s.lastGrowth }
  return { state: 'running' }
}

// What a repeating job keeps printing, as a notice quotes it: one line, or a pass's lines in turn.
export const repeated = (a: { lines: string[] }): string => a.lines.map(shortLine).join('" then "')

// Leftover jobs from closed sessions (Dan, 2026-10-04): a model judges each, and Dan sees one dim
// line naming what was stopped and what was left.

export type Verdict = { stop: boolean; name: string }
const NAME_MAX = 60

// Each balanced {...} span of a reply, in order, braces inside JSON strings not counted.
const objectsIn = function* (text: string): Generator<string> {
  for (let start = text.indexOf('{'); start !== -1; start = text.indexOf('{', start + 1)) {
    let depth = 0
    let inString = false
    for (let i = start; i < text.length; i++) {
      const c = text[i]
      if (inString) {
        if (c === '\\') i++
        else if (c === '"') inString = false
      } else if (c === '"') inString = true
      else if (c === '{') depth++
      else if (c === '}' && --depth === 0) {
        yield text.slice(start, i + 1)
        break
      }
    }
  }
}

// A model's verdict: the first JSON object in the reply with a boolean stop and a name. Anything
// else is no verdict, so the next model is asked rather than a guess made from prose. A second
// object or a stray brace after it never hides it (lessons review of #634).
export const parseVerdict = (text: string): Verdict | undefined => {
  for (const candidate of objectsIn(text)) {
    try {
      const v = JSON.parse(candidate) as { stop?: unknown; name?: unknown }
      const name = typeof v.name === 'string' ? v.name.trim().replace(/\s+/g, ' ') : ''
      if (typeof v.stop !== 'boolean' || !name) continue
      return { stop: v.stop, name: name.length > NAME_MAX ? `${name.slice(0, NAME_MAX - 3)}...` : name }
    } catch {
      // Not JSON: the next candidate is tried.
    }
  }
  return undefined
}

// A job's command as one short line: what names it in every notice Claude reads, a leftover Dan's
// line could not name from a verdict, and the status bar's label for a job nobody kept. The whole
// command never rides on a tool result (lessons review of #634).
// A repeated output line is cut the same way, longer, since it is the evidence a notice names.
const cut = (text: string, max: number): string => {
  const line = text.trim().replace(/\s+/g, ' ')
  return line.length > max ? `${line.slice(0, max - 3)}...` : line
}
export const shortCommand = (command: string): string => cut(command, 40)
export const shortLine = (line: string): string => cut(line, 120)

// How long a job has run, as the status bar writes it: "14m", "2h 14m".
export const runFor = (ms: number): string => {
  const mins = Math.max(0, Math.floor(ms / 60_000))
  return mins < 60 ? `${mins}m` : `${Math.floor(mins / 60)}h ${mins % 60}m`
}

export type Outcome = { kind: 'stopped' | 'left' | 'unjudged' | 'stopFailed'; name: string; why?: string; session: string }

const plural = (n: number, one: string, many: string) => (n === 1 ? one : many)

// The one line Dan sees, or undefined when there is nothing to say. Each kind of outcome has words
// of its own (L11): a job left on a verdict, a job left because nothing could judge it, and a stop
// that failed are three different things. The settled line is "Stopped 1 leftover job from a
// closed session (...); left 1 running (...)"; the other three are the bare fact (Dan, 2026-10-04).
export const leftoverLine = (outcomes: Outcome[], unreadable: string[]): string | undefined => {
  const sessions = new Set(outcomes.map(o => o.session)).size
  const parts: string[] = []
  const lead = (n: number) => `${n} leftover ${plural(n, 'job', 'jobs')} from ${plural(sessions, 'a closed session', 'closed sessions')}`
  const jobs = (n: number) => `${n} leftover ${plural(n, 'job', 'jobs')}`
  const add = (kind: Outcome['kind'], first: (n: number, names: string) => string, later: (n: number, names: string) => string) => {
    const of = outcomes.filter(o => o.kind === kind)
    if (!of.length) return
    const names = of.map(o => o.name).join(', ')
    parts.push(parts.length ? later(of.length, names) : first(of.length, names))
  }
  add('stopped', (n, x) => `Stopped ${lead(n)} (${x})`, (n, x) => `stopped ${n} (${x})`)
  add('left', (n, x) => `Left ${lead(n)} running (${x})`, (n, x) => `left ${n} running (${x})`)
  const notJudged = (n: number, x: string) => `${jobs(n)} not judged, left running (${x})`
  add('unjudged', notJudged, notJudged)
  const notStopped = (n: number, x: string) => `${jobs(n)} could not be stopped (${x})`
  add('stopFailed', notStopped, notStopped)
  // What could not be read is named (#753, L11): a record by its file, whose jobs alone went
  // unchecked, or the folder itself as the registry names it, which leaves every leftover unchecked.
  const records = unreadable.filter(u => u.endsWith('.json'))
  const other = unreadable.filter(u => !u.endsWith('.json'))
  if (records.length === 1) parts.push(`session record ${records[0]} could not be read, so its leftover jobs were not checked`)
  else if (records.length) parts.push(`${records.length} session records could not be read (${records.join(', ')}), so their leftover jobs were not checked`)
  for (const u of other) parts.push(`${u} could not be read, so leftover jobs were not checked`)
  if (!parts.length) return undefined
  const line = parts.join('; ')
  return `${line.charAt(0).toUpperCase()}${line.slice(1)}.`
}
