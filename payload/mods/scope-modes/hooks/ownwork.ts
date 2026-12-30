import { NUMBER, PULL, record } from './adminmerge.ts'
import type { Cmd } from './nobuild.ts'

export type OwnWork = { at: number | null; unread: string[] }
export type MergedHere = { number: number | null; repo: string | null | undefined; dir: string | null }

export const NO_WORK: OwnWork = { at: null, unread: [] }

const COMMITTING = new Set(['commit', 'merge', 'cherry-pick', 'revert', 'rebase', 'am', 'pull'])

export const mayBeOwnWork = (raw: string): boolean =>
  (/\bgit\b/.test(raw) && /\b(commit|merge|cherry-pick|revert|rebase|am|pull)\b/.test(raw)) || (/\bgh\b/.test(raw) && /\bmerge\b/.test(raw)) || /merge-when-ready/i.test(raw)

const ASSIGNED = /(?:^|[\s;&|(])([A-Za-z_]\w*)=(?:"([^"$`\\]*)"|'([^'$`\\]*)'|([^\s;&|()"'$`\\]*))(?=$|[\s;&|)])/g
const PLAIN_PATH = /^[\w./~@+ -]+$/

export const writtenOut = (raw: string, home: string): string => {
  const homed = raw.replace(/\$\{HOME\}|\$HOME(?!\w)/g, () => home)
  const values = new Map<string, string>()
  for (const m of homed.matchAll(ASSIGNED)) {
    const value = m[2] ?? m[3] ?? m[4] ?? ''
    const isSetOnce = [...homed.matchAll(new RegExp(`\\b${m[1]}\\+?=`, 'g'))].length === 1 && !new RegExp(`\\b(?:for|read|unset|mapfile|readarray|getopts|printf)\\b[^\\n;&|]*?(?<![$\\w{])${m[1]}(?![\\w=])`).test(homed)
    if (isSetOnce && PLAIN_PATH.test(value)) values.set(m[1] as string, value)
  }
  let out = homed
  for (const [name, value] of values) out = out.replace(new RegExp(`\\$\\{${name}\\}|\\$${name}(?!\\w)`, 'g'), () => value)
  return out
}

export const commitFolders = (commands: readonly Cmd[], dirs: readonly (string | null)[]): (string | null)[] =>
  commands.flatMap((c, i) => (c.git?.sub !== undefined && COMMITTING.has(c.git.sub) ? [dirs[i] ?? null] : []))

export const mergesRun = (commands: readonly Cmd[], dirs: readonly (string | null)[]): MergedHere[] =>
  commands.flatMap((c, i) => {
    const merge = c.mergeHelper ?? (c.gh?.sub === 'pr' && c.gh.act === 'merge' ? c.gh : undefined)
    if (!merge) return []
    const numbers = merge.positionals.flatMap(p => (NUMBER.test(p) ? [Number(p)] : PULL.test(p) ? [Number(PULL.exec(p)?.[1])] : []))
    const number = !merge.unreadable && numbers.length === 1 ? (numbers[0] as number) : null
    return [{ number, repo: merge.named === undefined ? c.ghRepoSet : merge.named, dir: dirs[i] ?? null }]
  })

export const commitsRead = (stdout: string): OwnWork => {
  const rows = stdout.split('\n').map(l => l.split('\t'))
  const seconds = rows.flatMap(([kind, value]) => (kind === 'commit' && /^\d+$/.test(value ?? '') ? [Number(value)] : []))
  return {
    at: seconds.length ? Math.max(...seconds) * 1000 : null,
    unread: rows.flatMap(([kind, folder]) => (kind === 'unread' && folder ? [`the commits in ${folder} could not be read`] : [])),
  }
}

export const parsed = (text: string): unknown => {
  try {
    return JSON.parse(text) as unknown
  } catch {
    return undefined
  }
}

export const mergedAtOf = (json: unknown): number | null => {
  const at = record(json)?.merged_at
  const ms = typeof at === 'string' ? Date.parse(at) : Number.NaN
  return Number.isFinite(ms) ? ms : null
}

export const newestOf = (all: readonly OwnWork[]): OwnWork => {
  const times = all.flatMap(w => (w.at === null ? [] : [w.at]))
  return { at: times.length ? Math.max(...times) : null, unread: all.flatMap(w => w.unread) }
}
