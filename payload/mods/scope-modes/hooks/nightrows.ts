import { repoKey } from './wake.ts'

export type Seat = { id: string; repo: string | null }
export type RowPlace = { by: string | null; repo: string | null }

export const handsOver = (row: RowPlace, o: { self: string; waker: boolean; seats: readonly Seat[] | null }): boolean => {
  if (o.seats === null) return row.by === o.self || (o.waker && row.by === null)
  const repo = row.repo
  if (repo === null) return row.by !== null && o.seats.some(s => s.id === row.by) ? row.by === o.self : o.waker
  const there = o.seats.filter(s => s.repo !== null && repoKey(s.repo) === repoKey(repo)).map(s => s.id)
  if (!there.length) return o.waker
  return row.by !== null && there.includes(row.by) ? row.by === o.self : there.includes(o.self)
}

export const SPLIT_BY_REPOSITORY = '_rows'
export type RowKind = 'rows' | 'asks'
export const rowsKey = (kind: RowKind, row: RowPlace): string => `${kind}_${repoKey(row.repo)}__${row.by ?? '_none'}`

export const mainFolderOf = (dir: string): string => dir.replace(/\/\.claude\/worktrees\/.*$/, '')

export const leftToOthersSaid = (rows: readonly RowPlace[], seatsRead = true): string => {
  const counts = new Map<string, number>()
  for (const r of rows) counts.set(r.repo ?? 'no one repository', (counts.get(r.repo ?? 'no one repository') ?? 0) + 1)
  const one = rows.length === 1
  const it = one ? 'it' : 'them'
  const where = [...counts].map(([repo, n]) => `${repo}: ${n}`).join('; ')
  const owner = seatsRead
    ? `${one ? 'is' : 'are'} put to Dan by a session open in the repository ${one ? 'it is' : 'each is'} about, not by this one (${where})`
    : `${one ? 'is' : 'are'} not asked here (${where}), since which sessions are open could not be read: the session that noted ${one ? 'it' : 'each'} asks ${it}, or the next one opened in that repository`
  return `${rows.length} of the night's rows ${owner}. The night's report lists ${it} too: ask none of ${it} here, and tell him in one line how many went where.`
}

export const rowsUnreadSaid = (repo: string, nights: readonly { why: string; report: string }[]): string => {
  const one = nights.length === 1
  return `Rows of ${nights.length} earlier night${one ? "'s report" : "s' reports"} could not be read (${[...new Set(nights.map(n => n.why))].join('; ')}), so any about ${repo} are not listed here: tell Dan in one line that ${one ? 'that report' : 'those reports'} may hold some (${nights.map(n => n.report).join(', ')}).`
}

export type NightRow = { by: string | null; repo: string | null; cwd: string | null; skipped?: unknown }
export type RowIo = {
  claim: (generation: string, key: string) => Promise<'linked' | 'own' | 'taken' | { error: string }>
  repoOf: (dir: string) => Promise<string | null>
  log: (text: string) => void
}
export type Taking = { generation: string | null; self: string; waker: boolean; seats: readonly Seat[] | null; later?: { repo: string; rest: boolean } }

export const rowTaker = (io: RowIo, o: Taking) => {
  const claims = new Map<string, Promise<boolean>>()
  const left: RowPlace[] = []
  let marked: Promise<unknown> | undefined
  const claim = async (generation: string, key: string): Promise<boolean> => {
    const got = await io.claim(generation, key)
    if (typeof got === 'string') return got === 'linked' || (got === 'own' && !o.later)
    io.log(`the night's rows for ${key} could not be claimed (${got.error}), so ${o.later ? 'they wait for a later session' : 'this session asks them, and another may too'}`)
    return !o.later
  }
  const takes = async (kind: RowKind, r: NightRow): Promise<boolean> => {
    if (!o.later && o.generation !== null) await (marked ??= io.claim(o.generation, SPLIT_BY_REPOSITORY))
    const row: RowPlace = { by: r.by, repo: r.repo ?? (r.cwd ? await io.repoOf(r.cwd) : null) }
    const waker = o.waker || (o.later?.rest === true && row.repo === null)
    const here = o.later === undefined || row.repo === null || repoKey(row.repo) === repoKey(o.later.repo)
    let mine = here && handsOver(row, { self: o.self, waker, seats: o.seats })
    if (mine && o.generation !== null) {
      const key = rowsKey(kind, row)
      if (!claims.has(key)) claims.set(key, claim(o.generation, key))
      mine = (await claims.get(key)) === true
    }
    if (!mine && r.skipped === undefined) left.push(row)
    return mine
  }
  return { takes, left }
}
