import { spawnSync } from 'node:child_process'
import { closeSync, openSync, readFileSync, readSync, readdirSync, realpathSync, statSync, type Stats } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { askAtEnd, askingIn, questionAtEnd, questionAtStop, type Ask } from '../payload/mods/manual-steps/hooks/question.ts'
import { recordsIn, textOf, turnIn, turnReadArgv, type Rec } from '../payload/mods/manual-steps/hooks/turn.ts'
import { fromTilde, turnsOf } from './steps-phrase-count.ts'

const USAGE = `Usage: node tools/question-hold-count.ts [--projects <folder>] [--sleep <folder>] [--days <n>] [--where]

Counts the turns the manual steps mod would hold for ending on a plain text question to Dan
(claude-config#6073), over the session records of this Mac, judged by the mod's own reader and its
own check. It prints counts only, and with --where the file name, turn and turn end of each hold
and of each turn end that holds a question mark and passes, never a word of a reply.

  --projects  the folder Claude Code keeps session records in (default ~/.claude/projects)
  --sleep     the folder holding one record a night of sleep mode (default ~/.claude/state/sleep/ended)
  --days      count the records last written in that many days (default 7)

A record of a headless run, and one that names no entrypoint, is passed over: the mod holds
nothing where nobody is at the prompt. A turn end inside a night of sleep mode is left alone.
Exit codes: 0 counted, 2 bad arguments, 3 the projects folder could not be read, 4 perl could not be run.`

const ENTRY = '"entrypoint":"'
const CHUNK = 1 << 20

export const entrypointOf = (path: string): string | null => {
  const fd = openSync(path, 'r')
  try {
    const buf = Buffer.alloc(CHUNK + ENTRY.length + 64)
    let kept = ''
    let at = 0
    for (;;) {
      const n = readSync(fd, buf, 0, CHUNK, at)
      if (n <= 0) return null
      const text = kept + buf.toString('latin1', 0, n)
      const found = /"entrypoint":"([^"]*)"/.exec(text)
      if (found) return found[1] as string
      kept = text.slice(-(ENTRY.length + 64))
      at += n
    }
  } finally {
    closeSync(fd)
  }
}

export const isHeadless = (entrypoint: string): boolean => entrypoint.startsWith('sdk-')

export type Night = { since: number; woke: number }

export const nightsIn = (folder: string): { nights: Night[]; unread: number } | null => {
  let names: string[]
  try {
    names = readdirSync(folder)
  } catch {
    return null
  }
  let unread = 0
  const nights = names.flatMap(name => {
    const ended = /^(\d+)-(?:woke|limit)-.*\.json$/.exec(name)?.[1]
    if (ended === undefined) return []
    try {
      const since = (JSON.parse(readFileSync(join(folder, name), 'utf8')) as { since?: unknown }).since
      if (typeof since === 'number' && Number.isFinite(since)) return [{ since, woke: Number(ended) }]
    } catch {}
    unread++
    return []
  })
  return { nights, unread }
}

const statOf = (path: string): Stats | null => {
  try {
    return statSync(path)
  } catch {
    return null
  }
}

type End = { lines: string[]; at: number | null }

const firstOf = (line: string): Rec | null => recordsIn(line)[0] ?? null

export const endsOf = (lines: readonly string[]): { ends: End[]; isInterrupted: boolean } => {
  const ends: End[] = []
  let at: number | null = null
  let isInterrupted = false
  let isWrittenSince = false
  lines.forEach((line, i) => {
    const r = firstOf(line)
    if (!r) return
    if (r.type === 'assistant' && r.isSidechain !== true && textOf(r) !== null) {
      const t = typeof r.timestamp === 'string' ? Date.parse(r.timestamp) : Number.NaN
      at = Number.isFinite(t) ? t : at
      isWrittenSince = true
    }
    if (r.type !== 'user') return
    if (r.isInterrupt === true) isInterrupted = true
    if (r.isHook === true && isWrittenSince) {
      ends.push({ lines: lines.slice(0, i), at })
      isWrittenSince = false
    }
  })
  if (!isInterrupted && isWrittenSince) ends.push({ lines: [...lines], at })
  return { ends, isInterrupted }
}

export type Judged = {
  lines: number
  ends: number
  isInterrupted: boolean
  hold: { at: string; isAfterRefusal: boolean; kind: Ask['kind'] } | null
  asleep: number
  answered: number
  passes: string[]
  shown: number
  refused: number
  unanswered: number
}

export const judge = (lines: readonly string[], at: string, nights: readonly Night[]): { id: string; judged: Judged } | null => {
  const id = turnIn(lines.join('\n')).promptId
  if (id === null) return null
  const { ends, isInterrupted } = endsOf(lines)
  const whole = askingIn(lines.join('\n'))
  const judged: Judged = { lines: lines.length, ends: ends.length, isInterrupted, hold: null, asleep: 0, answered: 0, passes: [], shown: whole.shown, refused: whole.refused, unanswered: whole.unanswered }
  for (const [k, end] of ends.entries()) {
    const out = end.lines.join('\n')
    const verdict = questionAtStop(out, null)
    const last = turnIn(out).texts.at(-1) ?? ''
    const isAsleep = end.at !== null && nights.some(n => end.at !== null && end.at >= n.since && end.at <= n.woke)
    if (verdict.does === 'hold' && isAsleep) judged.asleep++
    else if (verdict.does === 'hold') {
      judged.hold = { at: `${at} end ${k + 1}`, isAfterRefusal: askingIn(out).refused > 0, kind: askAtEnd(last)?.kind ?? 'ends' }
      break
    } else if (questionAtEnd(last) !== null) judged.answered++
    else if (last.includes('?')) judged.passes.push(`${at} end ${k + 1}`)
  }
  return { id, judged }
}

export const takeRecord = (seen: Map<string, Judged>, file: string, out: string, nights: readonly Night[]): number => {
  let copies = 0
  turnsOf(out).forEach((lines, k) => {
    const j = judge(lines, `${file} turn ${k + 1}`, nights)
    if (!j) return
    const was = seen.get(j.id)
    if (was) copies++
    if (!was || j.judged.lines > was.lines) seen.set(j.id, j.judged)
  })
  return copies
}

const plural = (n: number, one: string, many: string) => `${n} ${n === 1 ? one : many}`

const main = (): number => {
  const args = process.argv.slice(2)
  let projects = join(homedir(), '.claude', 'projects')
  let sleep = join(homedir(), '.claude', 'state', 'sleep', 'ended')
  let days = 7
  let where = false
  for (let i = 0; i < args.length; i++) {
    if (args[i] === '--where') where = true
    else if (args[i] === '--projects' && args[i + 1] !== undefined) projects = args[++i] as string
    else if (args[i] === '--sleep' && args[i + 1] !== undefined) sleep = args[++i] as string
    else if (args[i] === '--days' && /^[1-9]\d{0,3}$/.test(args[i + 1] ?? '')) days = Number(args[++i])
    else {
      console.error(`question-hold-count: "${args[i]}" is not understood.\n${USAGE}`)
      return 2
    }
  }
  const since = Date.now() - days * 86_400_000
  const read = nightsIn(sleep)
  const nights = read?.nights ?? []
  const seen = new Map<string, Judged>()
  let files = 0
  let headless = 0
  let unnamed = 0
  let unread = 0
  let copies = 0
  try {
    for (const project of readdirSync(projects).sort()) {
      const dir = join(projects, project)
      const folder = statOf(dir)
      if (folder === null) unread++
      if (!folder?.isDirectory()) continue
      for (const name of readdirSync(dir).sort()) {
        if (!name.endsWith('.jsonl')) continue
        const path = join(dir, name)
        const stat = statOf(path)
        if (stat === null) unread++
        if (stat === null || stat.mtimeMs < since) continue
        let entrypoint: string | null
        try {
          entrypoint = entrypointOf(path)
        } catch {
          unread++
          continue
        }
        if (entrypoint === null) {
          unnamed++
          continue
        }
        if (isHeadless(entrypoint)) {
          headless++
          continue
        }
        const [cmd, ...argv] = turnReadArgv(path, stat.size + 1)
        const r = spawnSync(cmd as string, argv, { encoding: 'utf8', maxBuffer: 2 ** 31 - 1 })
        if (r.error && (r.error as { code?: string }).code === 'ENOENT') {
          console.error('question-hold-count: perl could not be run, so no session record was read.')
          return 4
        }
        if (r.error || r.status !== 0) {
          unread++
          continue
        }
        files++
        copies += takeRecord(seen, name, r.stdout, nights)
      }
    }
  } catch (err) {
    console.error(fromTilde(`question-hold-count: ${projects} could not be read (${err instanceof Error ? err.message : String(err)}), so nothing was counted.`))
    return 3
  }
  const turns = [...seen.values()]
  const sum = (of: (j: Judged) => number) => turns.reduce((n, j) => n + of(j), 0)
  const holds = turns.flatMap(j => (j.hold ? [j.hold] : []))
  const passes = turns.flatMap(j => j.passes)
  console.log(
    `question-hold-count: ${plural(files, 'session record', 'session records')} of a session at the prompt, last written in ${days} days, read in ${fromTilde(projects)}; ${headless} headless and ${unnamed} naming no entrypoint passed over${unread ? `, ${unread} more could not be read` : ''}.`,
  )
  console.log(
    `${plural(turns.length, 'turn', 'turns')} of the main conversation, ${copies} more kept in a second record; ${plural(sum(j => j.ends), 'turn end', 'turn ends')}, ${plural(turns.filter(j => j.isInterrupted).length, 'turn', 'turns')} interrupted.`,
  )
  const ofKind = (kind: Ask['kind']) => holds.filter(h => h.kind === kind).length
  console.log(`The check would hold ${plural(holds.length, 'turn', 'turns')}, in ${holds.filter(h => h.isAfterRefusal).length} of them after a picker was refused.`)
  console.log(`Of those, ${ofKind('ends')} end on the question and ${ofKind('then-more')} on a question with a sentence after it.`)
  if (where) for (const h of holds) console.log(`  hold ${h.at} (${h.kind})`)
  console.log(
    `Not held: ${plural(sum(j => j.asleep), 'turn end', 'turn ends')} in sleep mode ${sum(j => j.asleep) === 1 ? 'ends' : 'end'} on a question and ${sum(j => j.asleep) === 1 ? 'is' : 'are'} left alone${read === null ? ` (no night of sleep mode was read: ${fromTilde(sleep)} could not be listed)` : ` (${plural(nights.length, 'night', 'nights')} read${read.unread ? `, ${plural(read.unread, 'night record', 'night records')} could not be read` : ''})`}; ${sum(j => j.answered)} ${sum(j => j.answered) === 1 ? 'ends' : 'end'} on a question whose picker Dan answered or that a hold already covered; ${passes.length} more hold a question mark and pass.`,
  )
  if (where) for (const p of passes) console.log(`  pass ${p}`)
  console.log(
    `The pickers the reader found in these turns: ${sum(j => j.shown)} shown to Dan, ${sum(j => j.refused)} refused by a guard and ${sum(j => j.unanswered)} that closed while he was away or came back empty. The first two at 0 over many turns means the reader no longer finds them, and the figures above are then too high.`,
  )
  console.log('Whether a held turn asked Dan something he had to answer is not in the count: only reading the turn says.')
  return 0
}

const isRunAsTool = (): boolean => {
  try {
    return process.argv[1] !== undefined && realpathSync(process.argv[1]) === realpathSync(fileURLToPath(import.meta.url))
  } catch {
    return false
  }
}

if (isRunAsTool()) process.exitCode = main()
