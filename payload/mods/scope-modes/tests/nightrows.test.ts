import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { handsOver, leftToOthersSaid, rowTaker, type NightRow, type RowIo, type Seat, type Taking } from '../hooks/nightrows.ts'

const row = (repo: string | null, by: string | null = null, cwd: string | null = null): NightRow => ({ repo, by, cwd })
const SEATS: Seat[] = [
  { id: 'wake', repo: 'o/one' },
  { id: 'two', repo: 'o/two' },
  { id: 'nowhere', repo: null },
]

const night = (o: { fails?: boolean } = {}) => {
  const claimed = new Map<string, string>()
  const logs: string[] = []
  const ioOf = (self: string): RowIo => ({
    claim: async (generation, key) => {
      if (o.fails) return { error: 'No space left on device' }
      const at = `${generation}/${key}`
      const by = claimed.get(at)
      if (by !== undefined) return by === self ? 'own' : 'taken'
      claimed.set(at, self)
      return 'linked'
    },
    repoOf: async dir => (dir === '/w/two' ? 'o/two' : null),
    log: text => void logs.push(text),
  })
  const taken = async (self: string, rows: readonly NightRow[], over: Partial<Taking> = {}) => {
    const t = rowTaker(ioOf(self), { generation: 'g0', self, waker: self === 'wake', seats: SEATS, ...over })
    const out: number[] = []
    for (const [i, r] of rows.entries()) if (await t.takes('rows', r)) out.push(i)
    return { out, left: t.left }
  }
  return { taken, claimed, logs }
}

describe('each night row goes to one session: one open in its repository, or the one that ended the night (#4931)', () => {
  const ROWS = [row('o/one'), row('O/Two'), row('o/three'), row(null), row(null, 'closed', '/w/two'), row('o/three', 'two')]

  test('sessions in two repositories and rows for three: each gets only its own, and the third repository and no repository go once, to the session that ended the night', async () => {
    const n = night()
    expect((await n.taken('two', ROWS)).out).toEqual([1, 4])
    expect((await n.taken('nowhere', ROWS)).out).toEqual([])
    const wake = await n.taken('wake', ROWS)
    expect(wake.out).toEqual([0, 2, 3, 5])
    expect(wake.left.map(r => r.repo)).toEqual(['O/Two', 'o/two'])
  })

  test('of two sessions in one repository, the one that noted a row takes it, and a row neither noted goes to one of them only', async () => {
    const seats: Seat[] = [...SEATS, { id: 'two-b', repo: 'o/two' }]
    const rows = [row('o/two', 'two-b'), row('o/two', 'closed')]
    const n = night()
    expect((await n.taken('two', rows, { seats })).out).toEqual([1])
    expect((await n.taken('two-b', rows, { seats })).out).toEqual([0])
  })

  test('a row about no repository goes to the session that noted it while it is open', () => {
    expect(handsOver({ by: 'two', repo: null }, { self: 'two', waker: false, seats: SEATS })).toBe(true)
    expect(handsOver({ by: 'two', repo: null }, { self: 'wake', waker: true, seats: SEATS })).toBe(false)
    expect(handsOver({ by: 'closed', repo: null }, { self: 'wake', waker: true, seats: SEATS })).toBe(true)
  })

  test('a morning asked again takes the same rows, and a claim that cannot be written never loses a row', async () => {
    const n = night()
    expect((await n.taken('wake', ROWS)).out).toEqual([0, 2, 3, 5])
    expect((await n.taken('wake', ROWS)).out).toEqual([0, 2, 3, 5])
    const full = night({ fails: true })
    expect((await full.taken('wake', ROWS)).out).toEqual([0, 2, 3, 5])
    expect(full.logs.join('\n')).toContain('could not be claimed (No space left on device), so this session asks them, and another may too')
  })

  test('with the open sessions unread, a session asks what it noted, and the one that ended the night what nobody noted', async () => {
    const rows = [row('o/one', 'wake'), row('o/two', 'two'), row('o/three')]
    const n = night()
    expect((await n.taken('wake', rows, { seats: null })).out).toEqual([0, 2])
    expect((await n.taken('two', rows, { seats: null })).out).toEqual([1])
  })

  test('a later session takes only what nobody claimed: rows about its own repository, and about no repository once the night is a day old', async () => {
    const seats: Seat[] = [{ id: 'later', repo: 'o/three' }]
    const rows = [row('o/one'), row('o/three'), row(null)]
    const n = night()
    expect((await n.taken('later', rows, { waker: false, seats, later: { repo: 'o/three', rest: false } })).out).toEqual([1])
    expect((await n.taken('later', rows, { waker: false, seats, later: { repo: 'o/three', rest: true } })).out).toEqual([2])
    const claimed = night()
    await claimed.taken('wake', rows, { seats: [{ id: 'wake', repo: 'o/one' }] })
    expect((await claimed.taken('later', rows, { waker: false, seats, later: { repo: 'o/three', rest: true } })).out).toEqual([])
  })

  test('the session that ended the night is told how many rows went where, and to ask none of them', () => {
    expect(leftToOthersSaid([{ by: null, repo: 'o/two' }, { by: null, repo: 'o/two' }, { by: 'nowhere', repo: null }])).toBe(
      "3 of the night's rows are put to Dan by a session open in the repository each is about, not by this one (o/two: 2; no one repository: 1). The night's report lists them too: ask none of them here, and tell him in one line how many went where.",
    )
    expect(leftToOthersSaid([{ by: 'two', repo: 'o/two' }], false)).toContain('is not asked here (o/two: 1), since which sessions are open could not be read')
  })
})
