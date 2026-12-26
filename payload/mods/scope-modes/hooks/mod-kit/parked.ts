type Io = {
  home: () => Promise<string | undefined>
  list: (dir: string) => Promise<readonly { name: string; kind: string }[]>
  read: (path: string) => Promise<string>
}
export type Parked = { ids: Set<string>; unread?: string }

const why = (err: unknown) => (err instanceof Error ? err.message : String(err))

export const parkedIn = async (io: Io): Promise<Parked> => {
  let home: string | undefined
  try {
    home = await io.home()
  } catch (err) {
    return { ids: new Set(), unread: `the sessions folder (${why(err)})` }
  }
  if (!home) return { ids: new Set(), unread: 'the sessions folder (HOME is not set)' }
  const dir = `${home}/.claude/sessions`
  let names: string[]
  try {
    names = (await io.list(dir)).map(e => e.name).filter(n => /^\d+\.json$/.test(n))
  } catch (err) {
    return { ids: new Set(), unread: `${dir} (${why(err)})` }
  }
  const parked = new Set<string>()
  const live = new Set<string>()
  const unread: string[] = []
  await Promise.all(
    names.map(async name => {
      try {
        const p = JSON.parse(await io.read(`${dir}/${name}`)) as { sessionId?: unknown; parkedJobId?: unknown } | null
        if (typeof p?.sessionId !== 'string') return
        const isParked = typeof p.parkedJobId === 'string' && p.parkedJobId !== ''
        ;(isParked ? parked : live).add(p.sessionId)
      } catch {
        unread.push(name)
      }
    }),
  )
  const ids = new Set([...parked].filter(id => !live.has(id)))
  return unread.length ? { ids, unread: `${unread.sort().join(', ')} in ${dir}` } : { ids }
}
