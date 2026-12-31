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
export const HANDED_UNFINISHED = '_unfinished'
export const REPORT_WAIT_MINUTES = 15
export type RowKind = 'rows' | 'asks'
export const rowsKey = (kind: RowKind, row: RowPlace): string => `${kind}_${repoKey(row.repo)}__${row.by ?? '_none'}`

export const mainFolderOf = (dir: string): string => dir.replace(/\/\.claude\/worktrees\/.*$/, '')

export const LEFT_LISTED = 40
export const LEFT_CHARS = 240
export type LeftRow = RowPlace & { text: string }
export type LeftToOthers = { said: string; rows: string[] }

const repoSaid = (r: RowPlace): string => r.repo ?? 'no one repository'
const countsSaid = (rows: readonly RowPlace[]): string => {
  const counts = new Map<string, number>()
  for (const r of rows) counts.set(repoSaid(r), (counts.get(repoSaid(r)) ?? 0) + 1)
  return [...counts].map(([repo, n]) => `${repo}: ${n}`).join('; ')
}
const cut = (text: string): string => (text.length > LEFT_CHARS ? `${text.slice(0, LEFT_CHARS - 3)}...` : text)

export const leftToOthersSaid = (rows: readonly LeftRow[], seatsRead = true): LeftToOthers => {
  const one = rows.length === 1
  const it = one ? 'it' : 'them'
  const where = countsSaid(rows)
  const owner = seatsRead
    ? `${one ? 'is' : 'are'} put to Dan by a session open in the repository ${one ? 'it is' : 'each is'} about, or by the one that noted it, not by this one (${where})`
    : `${one ? 'is' : 'are'} not asked here (${where}), since which sessions are open could not be read: the session that noted ${one ? 'it' : 'each'} asks ${it}, or the next one opened in that repository`
  const groups = new Map<string, LeftRow[]>()
  for (const r of [...rows].sort((a, b) => Number(a.repo !== null) - Number(b.repo !== null))) {
    const key = `${repoSaid(r)}\n${r.text.split(/\s+/).filter(Boolean).join(' ')}`
    groups.set(key, [...(groups.get(key) ?? []), r])
  }
  const all = [...groups.values()]
  const past = all.slice(LEFT_LISTED).flat()
  const more = past.length
    ? ` Only the first ${LEFT_LISTED} are listed. The other ${past.length} (${countsSaid(past)}) are under the report's Needs a look, Parked and failed or Questions for you: a row there about one of these repositories that this prompt does not number is one of them, so never ask it here either.`
    : ''
  return {
    said: `${rows.length} of the night's rows ${owner}. ${one ? 'It is' : 'They are'} numbered 13.n in the block below by ${one ? 'its' : 'their'} words, and the night's report lists ${it} too: never ask one here, whether from this prompt or from the report, and tell him in one line how many went where.${more}`,
    rows: all.slice(0, LEFT_LISTED).map(g => `${repoSaid(g[0] as LeftRow)}: ${cut((g[0] as LeftRow).text)}${g.length > 1 ? ` (${g.length} rows in the same words)` : ''}`),
  }
}

export const unreadRowsKey = (repo: string): string => `_unread_${repo}`
export type UnreadNight = { why: string; report: string }
const rowsUnread = (nights: readonly UnreadNight[]): string =>
  `Rows of ${nights.length} earlier night${nights.length === 1 ? "'s report" : "s' reports"} could not be read (${[...new Set(nights.map(n => n.why))].join('; ')})`
export const rowsUnreadSaid = (repo: string, nights: readonly UnreadNight[]): string =>
  `${rowsUnread(nights)}, so any about ${repo} are not listed here: tell Dan in one line that ${nights.length === 1 ? 'that report' : 'those reports'} may hold some (${nights.map(n => n.report).join(', ')}).`
export const rowsUnreadTold = (repo: string, nights: readonly UnreadNight[]): string =>
  `${rowsUnread(nights)}, so any about ${repo} were not put to you: they are still in ${nights.map(n => n.report).join(', ')}.`

export type NotOffered = { proposals: readonly string[]; questions: readonly string[]; rows: readonly string[]; reports: readonly string[] }
export const notOfferedTold = (repo: string, why: string, o: NotOffered): string | null => {
  const listed = (texts: readonly string[], one: string, many: string) => (texts.length ? [`${texts.length} ${texts.length === 1 ? one : many} (${texts.map(cut).join('; ')})`] : [])
  const what = [...listed(o.proposals, 'proposed issue', 'proposed issues'), ...listed(o.questions, 'question', 'questions'), ...listed(o.rows, 'row of its report', 'rows of its report')]
  return what.length ? `What an earlier night left for ${repo} could not be put to you (${why}), and no session offers it again: ${what.join('; ')}. It is all still in ${o.reports.join(', ')}.` : null
}

export type NightRow = { by: string | null; repo: string | null; cwd: string | null; text: string; skipped?: unknown; settled?: string }
export type RowIo = {
  claim: (generation: string, key: string) => Promise<'linked' | 'own' | 'taken' | { error: string }>
  repoOf: (dir: string) => Promise<string | null>
  log: (text: string) => void
}
export type Taking = { generation: string | null; self: string; waker: boolean; seats: readonly Seat[] | null; later?: { repo: string; rest: boolean }; whole?: boolean }

export const rowTaker = (io: RowIo, o: Taking) => {
  const claims = new Map<string, Promise<boolean>>()
  const left: LeftRow[] = []
  const taken: LeftRow[] = []
  let marked: Promise<void> | undefined
  const mark = async (generation: string): Promise<void> => {
    const got = await io.claim(generation, SPLIT_BY_REPOSITORY).catch((err: unknown) => ({ error: err instanceof Error ? err.message : String(err) }))
    if (typeof got !== 'string') io.log(`that the night's rows are shared out could not be noted (${got.error}), so a session opened later looks for that again`)
  }
  const claim = async (generation: string, key: string): Promise<boolean> => {
    const got = await io.claim(generation, key)
    if (typeof got === 'string') return got === 'linked' || (got === 'own' && !o.later)
    io.log(`the night's rows for ${key} could not be claimed (${got.error}), so ${o.later ? 'they wait for a later session' : 'this session asks them, and another may too'}`)
    return !o.later
  }
  const shares = async (): Promise<void> => {
    if (!o.later && o.generation !== null) await (marked ??= mark(o.generation))
  }
  const takes = async (kind: RowKind, r: NightRow): Promise<boolean> => {
    await shares()
    const isWhole = o.whole === true && kind === 'rows'
    const row: RowPlace = { by: r.by, repo: r.repo ?? (r.cwd ? await io.repoOf(r.cwd) : null) }
    const waker = o.waker || (o.later?.rest === true && row.repo === null)
    const here = o.later === undefined || row.repo === null || repoKey(row.repo) === repoKey(o.later.repo)
    let mine = isWhole || (here && handsOver(row, { self: o.self, waker, seats: o.seats }))
    if (mine && o.generation !== null) {
      const key = rowsKey(kind, row)
      if (!claims.has(key)) claims.set(key, claim(o.generation, key))
      mine = (await claims.get(key)) === true || isWhole
    }
    if (mine) taken.push({ ...row, text: r.text })
    else if (r.skipped === undefined && r.settled === undefined) left.push({ ...row, text: r.text })
    return mine
  }
  return { shares, takes, taken, left }
}
