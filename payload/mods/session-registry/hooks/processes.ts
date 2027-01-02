export type Processes = { running: Map<string, number | null>; ended: Set<string>; records: number | null; unread: string | null; isFolderGone: boolean }
export type ProcessIo = {
  list: (dir: string) => Promise<readonly { name: string }[]>
  read: (path: string) => Promise<string>
  exists: (path: string) => Promise<boolean>
  run: (argv: string[]) => Promise<{ exitCode: number; stdout: string; isStdoutTruncated: boolean }>
  clock: { after: (ms: number, fn: () => void) => { cancel: () => void } }
}

export const DEAD_MS = 5 * 60_000
export type KnownToRun = { asker: string | null; stamped: Iterable<string> }

export const NOT_LOOKED: Processes = { running: new Map(), ended: new Set(), records: null, unread: null, isFolderGone: false }
export const answeredFor = (processes: Processes, dir: string, known: KnownToRun): Processes => {
  if (processes.unread !== null) return processes
  const without = (id: string, why: string): Processes => ({ ...processes, unread: `Claude Code's process records ${dir} name no running process for session ${id}, which ${why}` })
  if (known.asker !== null && !processes.running.has(known.asker)) return without(known.asker, 'is the one asking')
  const missing = [...known.stamped].filter(id => id !== known.asker && !processes.running.has(id) && !processes.ended.has(id)).sort()[0]
  return missing === undefined ? processes : without(missing, `the session registry saw within the last ${DEAD_MS / 60_000} minutes`)
}
export type Unrecorded = { found: 'folder gone' | 'not in it'; says: string }
export const whyUnrecorded = (processes: Processes, dir: string): Unrecorded | null => {
  if (processes.isFolderGone)
    return {
      found: 'folder gone',
      says: `Claude Code's folder of records of running sessions, ${dir}, is not there. An update of Claude Code may have moved it, or something may have deleted it. While it is not there,`,
    }
  if (processes.records === null) return null
  const nameless = processes.records === 0 ? `${dir} holds no file named for a process number` : `none of the ${processes.records} in ${dir} names it with its process running`
  return {
    found: 'not in it',
    says: `Claude Code's own records of running sessions do not show this one (${processes.unread ?? nameless}). An update of Claude Code may have changed them. Until they show it,`,
  }
}
export const mayRun = (processes: Processes, sessionId: string): boolean => processes.running.has(sessionId) || processes.unread !== null
export const mayHaveStamped = (processes: Processes, sessionId: string, at: number): boolean => {
  const began = processes.running.get(sessionId)
  return began === undefined ? processes.unread !== null : began === null || began <= at
}

const LOOK_MS = 5_000
const PS_MARGIN_MS = 1_000
export const PS_MS = LOOK_MS - PS_MARGIN_MS
const RECORD_NAME = /^([1-9][0-9]*)\.json$/
const SESSION_ID = /^[A-Za-z0-9-]+$/
const START = /^[A-Z][a-z]{2} [A-Z][a-z]{2} [0-9]{1,2} [0-9]{2}:[0-9]{2}:[0-9]{2} [0-9]{4}$/
const ALWAYS_RUNNING = '1'
const NOT_THERE = /(?:^|: )ENOENT(?::|$)/

const unread = (why: string): Processes => ({ ...NOT_LOOKED, unread: why })
const startOf = (text: unknown): string | null => {
  const words = typeof text === 'string' ? text.trim().split(/\s+/).join(' ') : ''
  return START.test(words) ? words : null
}
const timeOf = (start: string | null): number | null => {
  const ms = start === null ? NaN : Date.parse(`${start} UTC`)
  return Number.isFinite(ms) ? ms : null
}
const earlier = (a: number | null, b: number | null): number | null => (a === null || b === null ? null : Math.min(a, b))

const startsOf = async (io: ProcessIo, pids: string[]): Promise<Map<string, string> | null> => {
  const argv = ['/usr/bin/env', 'LC_ALL=C', 'TZ=UTC0', '/bin/ps', '-o', 'pid=,lstart=', '-p', [ALWAYS_RUNNING, ...pids].join(',')]
  const ps = await io.run(argv).catch(() => null)
  if (ps === null || ps.exitCode !== 0 || ps.isStdoutTruncated) return null
  const starts = new Map<string, string>()
  for (const row of ps.stdout.split('\n')) {
    const [, pid, start] = /^\s*([0-9]+)\s+(.*)$/.exec(row) ?? []
    if (pid !== undefined && start !== undefined) starts.set(pid, start)
  }
  return starts.has(ALWAYS_RUNNING) ? starts : null
}

const recordOf = (text: string): { sessionId: string; procStart: unknown } | null => {
  try {
    const r = JSON.parse(text) as { sessionId?: unknown; procStart?: unknown } | null
    return typeof r?.sessionId === 'string' && SESSION_ID.test(r.sessionId) ? { sessionId: r.sessionId, procStart: r.procStart } : null
  } catch {
    return null
  }
}

const look = async (io: ProcessIo, dir: string): Promise<Processes> => {
  let pids: string[]
  try {
    pids = (await io.list(dir)).flatMap(e => RECORD_NAME.exec(e.name)?.[1] ?? [])
  } catch (err) {
    const why = err instanceof Error ? err.message : String(err)
    return { ...unread(`${dir} could not be listed (${why})`), isFolderGone: NOT_THERE.test(why) }
  }
  if (!pids.length) return { ...NOT_LOOKED, records: 0 }
  const pathOf = (pid: string) => `${dir}/${pid}.json`
  const [starts, texts] = await Promise.all([startsOf(io, pids), Promise.all(pids.map(pid => io.read(pathOf(pid)).catch(() => null)))])
  if (starts === null) return unread('ps did not say which processes run')
  const running = new Map<string, number | null>()
  const ended = new Set<string>()
  const doubts: string[] = []
  for (const [i, pid] of pids.entries()) {
    const start = starts.get(pid)
    const text = texts[i] ?? null
    if (start === undefined) {
      const left = text === null ? null : recordOf(text)
      if (left !== null) ended.add(left.sessionId)
      continue
    }
    if (text === null) {
      if (await io.exists(pathOf(pid)).catch(() => true)) doubts.push(`${pathOf(pid)} could not be read`)
      continue
    }
    const record = recordOf(text)
    if (record === null) {
      doubts.push(`${pathOf(pid)} names no session`)
      continue
    }
    const recorded = startOf(record.procStart)
    const actual = startOf(start)
    if (recorded !== null && actual !== null && recorded !== actual) continue
    const began = timeOf(recorded ?? actual)
    const known = running.get(record.sessionId)
    running.set(record.sessionId, known === undefined ? began : earlier(known, began))
  }
  return { ...NOT_LOOKED, running, ended, records: pids.length, unread: doubts.length ? doubts.join('; ') : null }
}

export const processesIn = async (io: ProcessIo, dir: string): Promise<Processes> => {
  let timer: { cancel: () => void } | undefined
  const late = new Promise<Processes>(resolve => {
    timer = io.clock.after(LOOK_MS, () => resolve(unread(`${dir} and ps gave no answer within ${LOOK_MS / 1000} seconds`)))
  })
  return Promise.race([look(io, dir), late]).finally(() => timer?.cancel())
}
