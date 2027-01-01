import { existsSync, lstatSync, readFileSync, readdirSync, realpathSync, statSync } from 'node:fs'
import { homedir } from 'node:os'
import { basename, dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { linesOf } from './picker-check-count.ts'
import { pipelineIn } from '../payload/mods/mod-kit/hooks/writes.ts'
import { ADDED_READS_MAX, ADDED_TEXT_MAX, filledLine, loopFills, scriptOf, scriptPath } from '../payload/mods/design-round-guard/hooks/rules.ts'
import { plainSuiteRun, suiteReadInFull } from '../payload/mods/design-round-guard/hooks/suiterun.ts'

const USAGE = `suite-run-count: counts, over the Bash calls in this Mac's session records, the calls that run a test file plainly (claude-config#3602).
Such a call starts without the design question and the design round guard checks afterward whether a screen file of the checkout changed.

  node tools/suite-run-count.ts [--projects <folder>] [--days <n>] [--until <ISO time>] [--where]

--projects  the folder Claude Code keeps session records in (default ~/.claude/projects); subagent records are read too, a workflow's agents' among them.
--days      how many days back from --until to count (default 14).
--until     the end of the window (default now).
--where     adds one line for each refused call that ran a test file plainly, and each refused call in that shape whose test file is gone or is read in full: the record's file and line, never the command.

A plain run is judged by the guard's own rule (plainSuiteRun in payload/mods/design-round-guard/hooks/suiterun.ts) on the command as typed, against the files on the disk now.
A test file whose text names the plugin store or the guard's record, or cannot be read, is read in full by the guard as before, by the guard's own rule again (suiteReadInFull in the same file) on the file's text as it is on the disk now. A call that runs one is counted apart and is none of the plain runs.
A call is counted once by its tool id however many records hold it: a resumed session copies its history into a new record. The records are read in the order of their names, and --where names the record a refused call was first read as refused in.
It prints counts only. Exit codes: 0 counted, 2 bad arguments, 3 the folder could not be read.`

const PLUGINS_ASKED = /^\s*Permission to use \S+ denied by plugins? [^:]*:/
const HELD_BEFORE_IT_RAN = /^\s*(?:<tool_use_error>\s*)?Blocked: [\s\S]*(?:design round guard|no design round Dan has settled)/
export const guardRefused = (text: string): boolean => HELD_BEFORE_IT_RAN.test(text.replace(PLUGINS_ASKED, ''))

export type BashCall = { id: string; line: number; at: number | undefined; cwd: string | undefined; command: string; subagent: boolean; refused: boolean }

const textOf = (content: unknown): string =>
  typeof content === 'string'
    ? content
    : Array.isArray(content)
      ? content.map(part => (typeof part === 'string' ? part : typeof (part as { text?: unknown })?.text === 'string' ? (part as { text: string }).text : '')).join('\n')
      : ''

export function* bashCallsIn(record: Iterable<string>, subagentFile = false): Generator<BashCall> {
  const sent = new Map<string, BashCall>()
  let k = 0
  for (const raw of record) {
    k++
    if (!raw.includes('"Bash"') && !(sent.size && raw.includes('tool_result'))) continue
    let e: Record<string, unknown>
    try {
      e = JSON.parse(raw) as Record<string, unknown>
    } catch {
      continue
    }
    if (typeof e !== 'object' || e === null || (e.type !== 'assistant' && e.type !== 'user')) continue
    const content = (e.message as { content?: unknown } | undefined)?.content
    if (!Array.isArray(content)) continue
    for (const item of content as Record<string, unknown>[]) {
      if (typeof item !== 'object' || item === null) continue
      if (item.type === 'tool_use' && item.name === 'Bash' && typeof item.id === 'string') {
        const command = (item.input as { command?: unknown } | null)?.command
        if (typeof command !== 'string') continue
        const at = typeof e.timestamp === 'string' ? Date.parse(e.timestamp) : Number.NaN
        sent.set(item.id, { id: item.id, line: k, at: Number.isNaN(at) ? undefined : at, cwd: typeof e.cwd === 'string' ? e.cwd : undefined, command, subagent: subagentFile || e.isSidechain === true, refused: false })
      } else if (item.type === 'tool_result' && typeof item.tool_use_id === 'string') {
        const call = sent.get(item.tool_use_id)
        if (!call) continue
        sent.delete(item.tool_use_id)
        yield { ...call, refused: item.is_error === true && guardRefused(textOf(item.content)) }
      }
    }
  }
  yield* sent.values()
}

const trees = new Map<string, string | null>()
export const treeOf = (folder: string): string | null => {
  const seen: string[] = []
  let at = folder
  let found: string | null = null
  for (;;) {
    const known = trees.get(at)
    if (known !== undefined) {
      found = known
      break
    }
    seen.push(at)
    if (existsSync(join(at, '.git'))) {
      found = at
      break
    }
    const up = dirname(at)
    if (up === at) break
    at = up
  }
  for (const one of seen) trees.set(one, found)
  return found
}

const readInFull = new Map<string, boolean>()
const readInFullNow = (path: string): boolean => {
  const known = readInFull.get(path)
  if (known !== undefined) return known
  let text: string | undefined
  try {
    text = readFileSync(path, 'utf8')
  } catch {
    text = undefined
  }
  const full = suiteReadInFull(text)
  readInFull.set(path, full)
  return full
}

export const plainRunsIn = (command: string, cwd: string, home: string): { plain: string[]; gone: number; full: number } => {
  const plain: string[] = []
  let gone = 0
  let full = 0
  const judged = new Set<string>()
  const judge = (c: ReturnType<typeof pipelineIn>[number], line: string, filled: boolean) => {
    if (c.second) return
    const run = scriptOf(c)
    const folder = typeof c.folder === 'string' ? c.folder : undefined
    if (!run || folder === undefined) return
    const path = scriptPath(run.word, line, folder, home)
    if (path === undefined || !plainSuiteRun(c, run, path, command)) return
    if (filled && judged.has(path)) return
    judged.add(path)
    let kind: ReturnType<typeof lstatSync> | undefined
    try {
      kind = lstatSync(path)
    } catch (err) {
      const code = (err as NodeJS.ErrnoException).code
      if (code !== 'ENOENT' && code !== 'ENOTDIR') throw err
      gone++
      return
    }
    if (!kind.isFile()) return
    const tree = treeOf(dirname(path))
    if (tree === null || !existsSync(folder) || tree !== treeOf(folder)) return
    if (readInFullNow(path)) full++
    else plain.push(path)
  }
  const typed = pipelineIn(command, cwd, home)
  for (const c of typed) judge(c, command, false)
  const fillings = new Set<string>()
  for (const c of typed) for (const fill of loopFills(typed, c)) fillings.add(filledLine(command, fill))
  let text = 0
  for (const line of [...fillings].slice(0, ADDED_READS_MAX)) {
    text += line.length
    if (text > ADDED_TEXT_MAX) break
    for (const c of pipelineIn(line, cwd, home)) judge(c, line, true)
  }
  return { plain, gone, full }
}

type Totals = {
  calls: number
  subagent: number
  undated: number
  unplaced: number
  unparsed: number
  plain: number
  plainSubagent: number
  suites: number
  refused: number
  refusedPlain: number
  gone: number
  goneRefused: number
  full: number
  fullRefused: number
  repeats: number
  counted: Map<string, boolean>
  where: string[]
}

export const countInto = (totals: Totals, file: string, calls: Iterable<BashCall>, from: number, until: number, home: string): void => {
  for (const call of calls) {
    if (call.at !== undefined && (call.at < from || call.at > until)) continue
    const before = totals.counted.get(call.id)
    const first = before === undefined
    const refusedNow = call.refused && before !== true
    if (!first) totals.repeats++
    if (!first && !refusedNow) continue
    totals.counted.set(call.id, call.refused || before === true)
    if (call.at === undefined) {
      if (first) totals.undated++
      continue
    }
    if (first) {
      totals.calls++
      if (call.subagent) totals.subagent++
    }
    if (refusedNow) totals.refused++
    if (call.cwd === undefined) {
      if (first) totals.unplaced++
      continue
    }
    let runs: { plain: string[]; gone: number; full: number }
    try {
      runs = plainRunsIn(call.command, call.cwd, home)
    } catch {
      if (first) totals.unparsed++
      continue
    }
    if (runs.full) {
      if (first) totals.full++
      if (refusedNow) {
        totals.fullRefused++
        totals.where.push(`${file} line ${call.line} (test file read in full)`)
      }
      continue
    }
    if (runs.gone && !runs.plain.length) {
      if (first) totals.gone++
      if (refusedNow) {
        totals.goneRefused++
        totals.where.push(`${file} line ${call.line} (test file gone now)`)
      }
    }
    if (!runs.plain.length) continue
    if (first) {
      totals.plain++
      if (call.subagent) totals.plainSubagent++
      totals.suites += runs.plain.length
    }
    if (!refusedNow) continue
    totals.refusedPlain++
    totals.where.push(`${file} line ${call.line}`)
  }
}

export const newTotals = (): Totals => ({
  calls: 0,
  subagent: 0,
  undated: 0,
  unplaced: 0,
  unparsed: 0,
  plain: 0,
  plainSubagent: 0,
  suites: 0,
  refused: 0,
  refusedPlain: 0,
  gone: 0,
  goneRefused: 0,
  full: 0,
  fullRefused: 0,
  repeats: 0,
  counted: new Map(),
  where: [],
})

type SessionRecord = { path: string; name: string; subagent: boolean }

const lookedAt = (path: string): { dir: boolean; mtimeMs: number } | 'absent' | 'unseen' => {
  try {
    lstatSync(path)
  } catch (err) {
    const code = (err as NodeJS.ErrnoException).code
    return code === 'ENOENT' || code === 'ENOTDIR' ? 'absent' : 'unseen'
  }
  try {
    const found = statSync(path)
    return { dir: found.isDirectory(), mtimeMs: found.mtimeMs }
  } catch {
    return 'unseen'
  }
}

export const recordsUnder = (projects: string, from: number): { records: SessionRecord[]; unseen: number } => {
  const records: SessionRecord[] = []
  let unseen = 0
  const listed = (dir: string, recursive: boolean): string[] => {
    try {
      return readdirSync(dir, { recursive, encoding: 'utf8' })
    } catch {
      unseen++
      return []
    }
  }
  const take = (dir: string, names: readonly string[], subagent: boolean, label: string) => {
    for (const name of names) {
      if (!name.endsWith('.jsonl') || (subagent && !basename(name).startsWith('agent-'))) continue
      const path = join(dir, name)
      const found = lookedAt(path)
      if (typeof found === 'string') unseen++
      else if (found.mtimeMs >= from) records.push({ path, name: `${label}${name}`, subagent })
    }
  }
  for (const project of readdirSync(projects)) {
    const dir = join(projects, project)
    const found = lookedAt(dir)
    if (typeof found === 'string') unseen++
    if (typeof found === 'string' || !found.dir) continue
    const entries = listed(dir, false)
    take(dir, entries, false, `${project}/`)
    for (const session of entries) {
      const agents = join(dir, session, 'subagents')
      const there = lookedAt(agents)
      if (there === 'unseen') unseen++
      else if (there !== 'absent' && there.dir) take(agents, listed(agents, true), true, `${project}/${session}/subagents/`)
    }
  }
  return { records: records.sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0)), unseen }
}

const main = (): number => {
  const args = process.argv.slice(2)
  let projects = join(homedir(), '.claude', 'projects')
  let days = 14
  let until = Date.now()
  let where = false
  for (let i = 0; i < args.length; i++) {
    const value = args[i + 1]
    if (args[i] === '--where') where = true
    else if (args[i] === '--projects' && value !== undefined) projects = args[++i] as string
    else if (args[i] === '--days' && value !== undefined && /^\d+$/.test(value) && Number(value) > 0) days = Number(args[++i])
    else if (args[i] === '--until' && value !== undefined && !Number.isNaN(Date.parse(value))) until = Date.parse(args[++i] as string)
    else {
      console.error(`suite-run-count: "${args[i]}" is not understood, or its value is missing or malformed.\n\n${USAGE}`)
      return 2
    }
  }
  const from = until - days * 86_400_000
  const totals = newTotals()
  let files = 0
  let unread = 0
  try {
    const { records, unseen } = recordsUnder(projects, from)
    unread = unseen
    for (const record of records) {
      try {
        countInto(totals, record.name, bashCallsIn(linesOf(record.path), record.subagent), from, until, homedir())
        files++
      } catch {
        unread++
      }
    }
  } catch (err) {
    console.error(`suite-run-count: ${projects} could not be read (${err instanceof Error ? err.message : String(err)}), so nothing was counted.`)
    return 3
  }
  console.log(`suite-run-count: ${files} session records changed in the ${days} days to ${new Date(until).toISOString()} read in ${projects}${unread ? `, ${unread} more could not be read` : ''}.`)
  console.log(`Bash calls in the window: ${totals.calls} (${totals.subagent} by subagents); the design round guard refused ${totals.refused} of them.`)
  console.log(`Repeats skipped: ${totals.repeats} calls in the window that a second record holds again under the same tool id, as a resumed session copies its history into a new record. Each call is counted once, in every figure here.`)
  console.log(`Calls that run a test file plainly, which start unasked and get the check afterward: ${totals.plain} (${totals.plainSubagent} by subagents), running ${totals.suites} test files in all.`)
  console.log(`Of those, calls the design round guard refused, which are the holds that can go away: ${totals.refusedPlain}. Each one still waits where something beside the test file is held, so read each (--where).`)
  console.log(`Read in full as before: ${totals.full} calls that run a test file plainly whose text names the plugin store or the design round guard's record, or could not be read, of which the design round guard refused ${totals.fullRefused}. The guard reads such a test file in full and may still hold the call, so these are none of the plain runs above and none of the holds that can go away.`)
  console.log(`Not judged: ${totals.gone} calls in the shape of a plain run whose test file is gone from the disk now, of which the design round guard refused ${totals.goneRefused} (holds that may go away too: the file may have lain outside the checkout), ${totals.unplaced} with no folder recorded, ${totals.unparsed} the reader failed on or whose test file could not be looked at, ${totals.undated} with no time recorded. A loop over test files the call names is counted, since the reader fills the loop's word in as the guard does.`)
  if (where) for (const line of totals.where) console.log(`  ${line}`)
  return 0
}

const startedAsThis = (): boolean => {
  try {
    return process.argv[1] !== undefined && realpathSync(process.argv[1]) === realpathSync(fileURLToPath(import.meta.url))
  } catch {
    return false
  }
}
if (startedAsThis()) process.exitCode = main()
