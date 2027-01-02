import { expect, mock } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import type { On, Register } from 'claude-code'
import type {} from '../types/index.d.ts'

const DIR = `${'/Users'}/x/.claude/state/sessions`
const MIN = 60_000

// A consumer standing in for the collision guard, the job watcher and the goal tracker: Bash
// commands it is handed are calls on $.sessions, and it answers with what came back. The engine
// requires a noun to be called in place ($.sessions.list()), never held in a variable.
const consumer: { name: string; register: Register } = {
  name: 'consumer',
  register: on => {
    on('tool.call', { tool: 'Bash' }, async ($, e) => {
      const [verb, arg] = String((e as { command?: string }).command).split(' ')
      if (verb === 'list') {
        try {
          return { deny: JSON.stringify(await $.sessions.list()) }
        } catch (err) {
          return { deny: `list failed: ${err instanceof Error ? err.message : String(err)}` }
        }
      }
      if (verb === 'edit') await $.sessions.noteEdit({ path: arg as string })
      if (verb === 'extra') await $.sessions.setExtra({ key: 'jobs', value: [arg] })
      return { deny: 'done' }
    })
  },
}
// Claude Code's built-in security default, as it sat on both Macs until each was given a managed
// settings file (#751, #876). It seats itself outermost for a Team or Enterprise organization and
// sends every classic hook event past the tier a person's own plugins load in, so no mod of ours
// sees one wherever that file is missing. This is its own code for
// that event, copied from the 2.1.292 binary: `e("classic.*",(n,o,t)=>t.to(o,"append"))`. The
// debug log of a real /clear on 2026-10-06 said the same of this mod: "classic.SessionStart
// bypassed by cc-plugin-sec-default (tier user); beneath runs".
const secDefault: { name: string; tier: 'prepend'; register: Register } = {
  name: 'sec-default-stand-in',
  tier: 'prepend',
  register: on => {
    on('classic.*', ($, e, next) => next.to(e, 'append'))
  },
}
const withConsumer = { plugins: [secDefault, consumer] }

// This Mac beneath the registry: a filesystem in memory, git, the session's id, the clock. A file's
// modification time is the one opts.mtimes gives it, else a stamp moved on by every write and carried
// by a move, as a real file's is; the folder listing answers it, as Claude Code's does.
type WorldOpts = {
  files?: Record<string, string>
  id?: () => string
  mtimes?: Record<string, number>
  mvThrows?: boolean
  during?: (command: string) => Promise<void>
  // A listing with no modification times in it.
  noMtimes?: boolean
  // Runs as each mv starts, before anything moves, so an owner's write can land in between.
  beforeMv?: (argv: string[]) => void
  // A check of whether a file is there that fails, by path, as one did under heavy load (#1636).
  existsFails?: Record<string, string>
  // The search for a transcript by its id refused (as a run cut off at its timeout is), or failing.
  findFails?: { deny: string } | { exitCode: number; stderr: string }
  // The folder Claude Code says the caller is working in.
  cwd?: () => string
  // A read of a file that is there and fails, by path, for as long as the path is named here.
  readFails?: Record<string, string>
  ps?: Record<number, string> | { deny: string } | { exitCode: number; stdout: string } | { hangs: (limitMs: number) => Promise<void> }
  isUnrecorded?: boolean
  writeFails?: () => boolean
}
const PROCESSES = `${'/Users'}/x/.claude/sessions`
const OWN_PROCESS = `${PROCESSES}/40.json`
const OWN_BEGAN = 'Thu Jan  1 01:39:00 1970'
const world = (on: On, opts: WorldOpts = {}) => {
  const files: Record<string, string> = { ...(opts.files ?? {}) }
  const isRecordedByTest = Object.keys(files).some(p => p.startsWith(`${PROCESSES}/`) && files[p]?.includes('"s1"'))
  if (!opts.isUnrecorded && !isRecordedByTest) files[OWN_PROCESS] = 'as Claude Code keeps it'
  const ownProcess = () => JSON.stringify({ sessionId: (opts.id ?? (() => 's1'))(), procStart: OWN_BEGAN, kind: 'interactive' })
  const stamps: Record<string, number> = {}
  let tick = 0
  const stampOf = (p: string) => opts.mtimes?.[p] ?? stamps[p] ?? 100 * MIN
  const logs: string[] = []
  const removed: string[] = []
  const writes: string[] = []
  const reads: string[] = []
  const finds: string[] = []
  const asksOfPs: string[][] = []
  // Each command run and the timeout it was given, so a bound can be asserted (#802).
  const bounds: [string, number | undefined][] = []
  mock.env(on, { HOME: `${'/Users'}/x` })
  const clock = mock.clock(on, { now: 100 * MIN })
  const put = (p: string, text: string) => {
    files[p] = text
    stamps[p] = 100 * MIN + ++tick / 1000
  }
  on('fs.write', ($, e) => {
    writes.push(e.path)
    if (opts.writeFails?.()) return { deny: 'the disk is full' } as never
    put(e.path, e.text)
    return { value: undefined }
  })
  // A read of the path given to hang() does not answer until unhang().
  let hangs: string | undefined
  // A read of the path given to vanish() finds it moved away just after the listing named it.
  let vanishing: string | undefined
  let unhang = () => undefined as void
  const hung = new Promise<void>(r => (unhang = r))
  let reached = () => undefined as void
  const hangReached = new Promise<void>(r => (reached = r))
  on('fs.read', async ($, e) => {
    reads.push(e.path)
    if (e.path === hangs) {
      reached()
      await hung
    }
    if (e.path === vanishing) delete files[e.path]
    if (!(e.path in files)) throw new Error(`no file ${e.path}`)
    const failed = opts.readFails?.[e.path]
    if (failed !== undefined) throw new Error(failed)
    if (e.path === OWN_PROCESS) return { value: ownProcess() }
    return { value: files[e.path] as string }
  })
  // Every path asked about, in the order asked (#3673).
  const exists: string[] = []
  on('fs.exists', ($, e) => {
    exists.push(e.path)
    const failed = opts.existsFails?.[e.path]
    // Refused, which is how a check the engine could not finish reaches the mod.
    if (failed !== undefined) return { deny: failed } as never
    return { value: e.path in files } as never
  })
  on('fs.stat', ($, e) => {
    if (!(e.path in files)) throw new Error(`no file ${e.path}`)
    return { value: { kind: 'file', size: 1, mtimeMs: stampOf(e.path), isLink: false } } as never
  })
  const lists: string[] = []
  const listFailures: Record<string, string[]> = {}
  let listHangs: string | undefined
  let unhangList = () => undefined as void
  const listHung = new Promise<void>(r => (unhangList = r))
  let listReached = () => undefined as void
  const listHangReached = new Promise<void>(r => (listReached = r))
  const heldLists: Record<string, { fail?: string; arrive: () => void; gate: Promise<void> }[]> = {}
  const holdList = (p: string, fail?: string) => {
    let release = () => undefined as void
    const gate = new Promise<void>(r => (release = r))
    let arrive = () => undefined as void
    const reached = new Promise<void>(r => (arrive = r))
    heldLists[p] = [...(heldLists[p] ?? []), { ...(fail === undefined ? {} : { fail }), arrive, gate }]
    return { reached, release: () => release() }
  }
  on('fs.list', async ($, e) => {
    lists.push(e.path)
    const held = heldLists[e.path]?.shift()
    if (held) {
      held.arrive()
      await held.gate
      if (held.fail !== undefined) return { deny: held.fail } as never
    }
    const failed = listFailures[e.path]?.shift()
    if (failed !== undefined) return { deny: failed } as never
    if (e.path === listHangs) {
      listReached()
      await listHung
    }
    const names = new Map<string, 'file' | 'dir'>()
    for (const p of Object.keys(files)) {
      if (!p.startsWith(e.path + '/')) continue
      const rest = p.slice(e.path.length + 1)
      const cut = rest.indexOf('/')
      names.set(cut < 0 ? rest : rest.slice(0, cut), cut < 0 ? 'file' : 'dir')
    }
    return {
      value: [...names].map(([name, kind]) => {
        const p = `${e.path}/${name}`
        const isFile = kind === 'file'
        return { name, kind, size: isFile ? (files[p] as string).length : 0, mtimeMs: isFile && !opts.noMtimes ? stampOf(p) : 0, isLink: false }
      }),
    } as never
  })
  // A gate the test can close to hold every move into place, so a save can be caught part way.
  // `only` holds just the moves it picks, so a start can be held in its cleanup while a save lands.
  const gate = { held: false, only: undefined as ((argv: string[]) => boolean) | undefined, release: () => undefined as void, wait: Promise.resolve() }
  let atGate = () => undefined as void
  const gateReached = new Promise<void>(r => (atGate = r))
  const hold = (only?: (argv: string[]) => boolean) => {
    gate.held = true
    gate.only = only
    gate.wait = new Promise<void>(r => (gate.release = () => { gate.held = false; r() }))
  }
  on('process.run', async ($, e) => {
    if (e.argv[0] === 'mv' && gate.held && (gate.only?.(e.argv as string[]) ?? true)) {
      atGate()
      await gate.wait
    }
    bounds.push([e.argv[0] as string, (e.init as { timeoutMs?: number } | undefined)?.timeoutMs])
    // Refused, which is how a run the engine cut off at its timeout reaches the mod.
    if (e.argv[0] === 'mv' && opts.mvThrows) return { deny: 'mv did not answer within 5 seconds' } as never
    const [cmd, ...rest] = e.argv
    const [a, b] = rest.filter(x => !x.startsWith('-'))
    const ok = (stdout = '') => ({ value: { exitCode: 0, stdout, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } })
    if (cmd === 'mkdir') return ok()
    if (cmd === 'rm') {
      const tree = rest.some(x => /^-[a-z]*r/.test(x))
      for (const f of rest.filter(x => !x.startsWith('-'))) {
        removed.push(f)
        for (const p of Object.keys(files)) if (p === f || (tree && p.startsWith(f + '/'))) delete files[p]
      }
      return ok()
    }
    // mv [-f|-n] SOURCE... DEST, where a DEST ending in / is a folder the sources go into, by name.
    if (cmd === 'mv' && a && b) {
      opts.beforeMv?.(e.argv as string[])
      const args = rest.filter(x => !x.startsWith('-'))
      const dest = args[args.length - 1] as string
      let missing = ''
      for (const src of args.slice(0, -1)) {
        const to = dest.endsWith('/') ? dest + src.split('/').pop() : dest
        if (!(src in files)) {
          missing += `mv: ${src}: No such file or directory\n`
          continue
        }
        if (rest.includes('-n') && to in files) continue
        files[to] = files[src] as string
        stamps[to] = stampOf(src)
        delete files[src]
        delete stamps[src]
      }
      return missing ? { value: { exitCode: 1, stdout: '', stderr: missing, isStdoutTruncated: false, isStderrTruncated: false } } : ok()
    }
    if (cmd === 'git') return ok('/repo\n')
    if (e.argv.includes('/bin/ps')) {
      asksOfPs.push(e.argv as string[])
      const ps = opts.ps ?? {}
      if ('hangs' in ps) {
        const limit = (e.init as { timeoutMs: number }).timeoutMs
        await ps.hangs(limit)
        return { deny: `ps did not answer within ${limit / 1000} seconds` } as never
      }
      if ('deny' in ps) return { deny: ps.deny } as never
      if ('exitCode' in ps) return { value: { ...ps, stderr: 'ps: it failed', isStdoutTruncated: false, isStderrTruncated: false } } as never
      const started: Record<number, string> = { 1: 'Wed Dec 31 00:00:00 1969', 40: OWN_BEGAN, ...ps }
      const wanted = String(e.argv[e.argv.length - 1]).split(',').map(Number)
      return ok(wanted.filter(pid => pid in started).map(pid => `${String(pid).padStart(5)} ${started[pid]}    \n`).join(''))
    }
    if (cmd === 'find' && a) {
      finds.push(rest[rest.indexOf('-name') + 1] as string)
      const ff = opts.findFails
      if (ff && 'deny' in ff) return { deny: ff.deny } as never
      if (ff) return { value: { exitCode: ff.exitCode, stdout: '', stderr: ff.stderr, isStdoutTruncated: false, isStderrTruncated: false } }
      const name = rest[rest.indexOf('-name') + 1] as string
      return ok(Object.keys(files).filter(p => p.startsWith(a + '/') && p.endsWith('/' + name)).map(p => p + '\n').join(''))
    }
    return { value: { exitCode: 1, stdout: '', stderr: 'unexpected', isStdoutTruncated: false, isStderrTruncated: false } }
  })
  on('session.id', () => ({ value: (opts.id ?? (() => 's1'))() }) as never)
  on('session.cwd', () => ({ value: (opts.cwd ?? (() => '/repo/app'))() }) as never)
  // A /clear or a /resume as Claude Code runs one: the session ends inside the command (the debug
  // log of a real /clear: session.end settled, then the command), and the command finishes under
  // whatever id the session then has. opts.during is what happens inside it.
  on('command.run', async ($, e) => {
    if (e.command === 'clear' || e.command === 'resume') await opts.during?.(e.command)
    return { text: '' } as never
  })
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  on('session.end', ($, e) => ({ sessionId: e.sessionId }) as never)
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  const transcript: string[] = []
  on('ui.log', ($, e) => {
    logs.push(e.text)
    if (e.to !== 'debug') transcript.push(e.text)
    return { value: undefined }
  })
  const own =(id = 's1') => JSON.parse(files[`${DIR}/${id}.json`] ?? 'null')
  // A file written by someone other than the registry (its owner in another session, or the test).
  const touch = put
  const failList = (p: string, ...whys: string[]) => void (listFailures[p] = [...(listFailures[p] ?? []), ...whys])
  return { files, writes, reads, finds, asksOfPs, lists, exists, logs, transcript, removed, bounds, clock, own, touch, hang: (p: string) => void (hangs = p), vanish: (p: string) => void (vanishing = p), unhang: () => unhang(), hangReached, hold, gateReached, release: () => gate.release(), failList, holdList, hangList: (p: string) => void (listHangs = p), unhangList: () => unhangList(), listHangReached }
}

const start = ($: { session: { start: (e: never) => Promise<unknown> } }) =>
  $.session.start({ cwd: '/repo/app', surface: 'terminal', isInteractive: true } as never)
const startHeadless = ($: Parameters<typeof start>[0]) => $.session.start({ cwd: '/repo/app', surface: null, isInteractive: false } as never)
const call = async ($: { tool: { call: (e: never) => Promise<unknown> } }, command: string) => {
  const r = (await $.tool.call({ tool: 'Bash', command } as never)) as { deny?: string; text?: string }
  return r.deny ?? r.text ?? ''
}

test('a session that starts writes its own record', withConsumer, async ($, on) => {
  const w = world(on)
  await start($)
  expect(w.own()).toEqual({
    v: 1,
    sessionId: 's1',
    cwd: '/repo/app',
    repoRoot: '/repo',
    startedAt: 100 * MIN,
    lastSeen: 100 * MIN,
    closedAt: null,
    transcriptPath: null,
    edits: [],
    extra: {},
  })
})

test('the record is written whole, never in place, so a reader cannot see half of it', withConsumer, async ($, on) => {
  const w = world(on)
  await start($)
  expect(w.writes.length).toBeGreaterThan(0)
  expect(w.writes.every(p => p !== `${DIR}/s1.json`)).toBe(true)
})

test("the save's move and the repository lookup are bounded under a noun's 10 s (#802)", withConsumer, async ($, on) => {
  const w = world(on)
  await start($)
  const of = (cmd: string) => w.bounds.filter(([c]) => c === cmd).map(([, t]) => t)
  expect(of('mv').length).toBeGreaterThan(0)
  expect(of('mv').every(t => t === 5_000)).toBe(true)
  expect(of('git').length).toBeGreaterThan(0)
  expect(of('git').every(t => t === 5_000)).toBe(true)
})

test('after a /clear, the new record\'s repository lookup is bounded too (#802)', withConsumer, async ($, on) => {
  let id = 's1'
  let before = 0
  const w = world(on, {
    id: () => id,
    during: async c => {
      await $.session.end({ reason: c, sessionId: id } as never)
      before = w.bounds.length
      id = 's2'
    },
  })
  await start($)
  await run($ as never, 'clear')
  const after = w.bounds.slice(before).filter(([c]) => c === 'git').map(([, t]) => t)
  expect(after.length).toBeGreaterThan(0)
  expect(after.every(t => t === 5_000)).toBe(true)
})

test('a save whose move throws is said in the debug log, and the session goes on (#802)', withConsumer, async ($, on) => {
  const w = world(on, { mvThrows: true })
  await start($)
  expect(w.logs.some(l => /^session-registry: could not save this session's record: .*mv did not answer within 5 seconds/.test(l))).toBe(true)
})

test('it beats every minute while the session runs', withConsumer, async ($, on) => {
  const w = world(on)
  await start($)
  await w.clock.advance(MIN + 1)
  // The beat fires on the minute, and stamps the time it fired.
  expect(w.own().lastSeen).toBe(101 * MIN)
})

test('a second start does not double the beat (lessons review)', withConsumer, async ($, on) => {
  const w = world(on)
  await start($)
  await start($)
  const before = w.writes.length
  await w.clock.advance(MIN + 1)
  // One beat in the minute is one write; a doubled timer would write twice.
  expect(w.writes.length - before).toBe(1)
})

test('a clean end marks it closed', withConsumer, async ($, on) => {
  const w = world(on)
  await start($)
  await $.session.end({ reason: 'other', sessionId: 's1' } as never)
  expect(w.own().closedAt).toBe(100 * MIN)
})

test('an edit is noted once, newest last', withConsumer, async ($, on) => {
  const w = world(on)
  await start($)
  await call($, 'edit /repo/a.ts')
  await call($, 'edit /repo/b.ts')
  await call($, 'edit /repo/a.ts')
  expect(w.own().edits).toEqual(['/repo/b.ts', '/repo/a.ts'])
})

test('other mods keep their own keys on the record', withConsumer, async ($, on) => {
  const w = world(on)
  await start($)
  await call($, 'extra job-1')
  expect(w.own().extra).toEqual({ jobs: ['job-1'] })
})

// #1703: the engine fires session.start again at every fresh load of the mod (once per process, then
// once per fresh load, never at /clear), with the session going on. A start that wrote a blank record
// then dropped this session's start time, its edits (which the collision guard warns other sessions
// by) and every other mod's keys (the job watcher's jobs for the leftover judge, the goal tracker's
// list) from the one record other sessions read.
test("a reload of the mod keeps this session's record: its start, its edits and other mods' keys (#1703)", withConsumer, async ($, on) => {
  const w = world(on)
  await start($)
  await call($, 'edit /repo/a.ts')
  await call($, 'extra job-1')
  await w.clock.advance(3 * MIN)
  // A hot reload: a second session.start in this process, the session going on.
  await start($)
  const own = w.own()
  expect(own.startedAt).toBe(100 * MIN)
  expect(own.edits).toEqual(['/repo/a.ts'])
  expect(own.extra).toEqual({ jobs: ['job-1'] })
  expect(own.closedAt).toBeNull()
})

const QUIET_RECORD = JSON.stringify({ v: 1, sessionId: 's1', cwd: '/repo/app', repoRoot: '/repo', startedAt: 80 * MIN, lastSeen: 90 * MIN, closedAt: null, transcriptPath: null, edits: ['/repo/old.ts'], extra: {} })
for (const [what, text] of [
  ['a damaged record', '{ not a record'],
  ['a record a crashed process left quiet', QUIET_RECORD],
] as const) {
  test(`${what} under this id is never taken up: the start writes a record of its own (#1703)`, withConsumer, async ($, on) => {
    const w = world(on, { files: { [`${DIR}/s1.json`]: text } })
    await start($)
    expect(w.own().startedAt).toBe(100 * MIN)
    expect(w.own().edits).toEqual([])
  })
}

test('a session started again under the id of a record that has closed starts a record of its own (#1703)', withConsumer, async ($, on) => {
  const w = world(on)
  await start($)
  await call($, 'edit /repo/a.ts')
  await $.session.end({ reason: 'other', sessionId: 's1' } as never)
  await w.clock.advance(3 * MIN)
  await start($)
  const own = w.own()
  expect(own.startedAt).toBe(103 * MIN)
  expect(own.edits).toEqual([])
  expect(own.closedAt).toBeNull()
})

test('the list sorts sessions into open and closed, and names what it cannot read', withConsumer, async ($, on) => {
  const rec = (id: string, lastSeen: number, closedAt: number | null) =>
    JSON.stringify({ v: 1, sessionId: id, cwd: '/repo', repoRoot: '/repo', startedAt: 0, lastSeen, closedAt, transcriptPath: null, edits: [], extra: {} })
  const w = world(on, {
    files: {
      [`${DIR}/fresh.json`]: rec('fresh', 99 * MIN, null),
      [`${DIR}/quiet.json`]: rec('quiet', 94 * MIN, null),
      [`${DIR}/ended.json`]: rec('ended', 99 * MIN, 99 * MIN),
      [`${DIR}/broken.json`]: '{ half a rec',
      [`${PROCESSES}/41.json`]: processOf('fresh'),
    },
    ps: running,
  })
  await start($)
  const l = JSON.parse(await call($, 'list')) as { open: { sessionId: string }[]; closed: { sessionId: string }[]; unreadable: string[]; selfId: string }
  expect(l.open.map(s => s.sessionId).sort()).toEqual(['fresh', 's1'])
  expect(l.closed.map(s => s.sessionId).sort()).toEqual(['ended', 'quiet'])
  expect(l.unreadable).toEqual(['broken.json'])
  expect(l.selfId).toBe('s1')
  void w
})

test('after a /clear the process carries on under its new id, with a record of its own', withConsumer, async ($, on) => {
  let id = 's1'
  const w = world(on, { id: () => id })
  await start($)
  await $.session.end({ reason: 'clear', sessionId: 's1' } as never)
  id = 's2'
  await w.clock.advance(MIN + 1)
  expect(w.own('s1').closedAt).toBe(100 * MIN)
  expect(w.own('s2').closedAt).toBe(null)
  expect(w.own('s2').sessionId).toBe('s2')
})

// A slash command typed at the prompt, run through every plugin as the REPL runs it.
const run = ($: { command: { run: (e: never) => Promise<unknown> } }, command: string) => $.command.run({ command, args: '' } as never)
type Classic = { classic: { SessionStart: (e: never) => Promise<unknown> } }

// The control for the stand-in (L159): a classic hook of a person's own plugin runs without it and
// is sent past with it, so a test that passes beside it cannot be leaning on a classic hook.
const probe: { name: string; register: Register } = {
  name: 'probe',
  register: on => {
    on('classic.SessionStart', async ($, e, next) => {
      await $.ui.log('probe ran', { to: 'debug' })
      return next(e)
    })
  },
}
const probeRan = async ($: unknown, on: On) => {
  const logs: string[] = []
  on('ui.log', ($, e) => {
    logs.push(e.text)
    return { value: undefined }
  })
  on('classic.SessionStart', () => ({}) as never)
  await ($ as Classic).classic.SessionStart({ source: 'clear' } as never)
  return logs.includes('probe ran')
}
test("a person's own classic SessionStart hook runs where no security default is seated (#751)", { plugins: [probe] }, async ($, on) => {
  expect(await probeRan($, on)).toBe(true)
})
test("the security default's stand-in sends that hook past, as the real one does (#751)", { plugins: [secDefault, probe] }, async ($, on) => {
  expect(await probeRan($, on)).toBe(false)
})

// #751: where the security default above is seated no classic hook of ours runs, so the look that
// settles a /clear comes from the /clear itself: once its command has run, the session has ended and
// its id has switched, and the new conversation has its record before any beat. No clock moves.
// What happens inside a /clear or a /resume: the session ends under the id it has, then takes `to`.
type Ender = { session: { end: (e: never) => Promise<unknown> } }
const ends = ($: Ender, ids: { id: string }, to?: string) => async (command: string) => {
  await $.session.end({ reason: command, sessionId: ids.id } as never)
  if (to) ids.id = to
}
test('with the security default seated, a /clear makes the new record as its command finishes, before any beat (#751)', withConsumer, async ($, on) => {
  const ids = { id: 's1' }
  const w = world(on, { id: () => ids.id, during: ends($, ids, 's2') })
  await start($)
  await run($ as never, 'clear')
  expect(w.own('s1').closedAt).toBe(100 * MIN)
  expect(w.own('s2')).toMatchObject({ sessionId: 's2', closedAt: null, cwd: '/repo/app', edits: [], extra: {} })
})

// #735: the new conversation's record is made when its id is first seen, never at the next beat, so
// for that minute /goals does not miss it and the goal tracker and job watcher do not write into
// the record session.end just closed. No clock moves in these two.
test('after a /clear a write from the new conversation lands on its own record at once, never on the closed one (#735)', withConsumer, async ($, on) => {
  let id = 's1'
  const w = world(on, { id: () => id })
  await start($)
  await call($, 'extra job-1')
  await $.session.end({ reason: 'clear', sessionId: 's1' } as never)
  id = 's2'
  await call($, 'extra job-2')
  await call($, 'edit /repo/b.ts')
  expect(w.own('s1')).toMatchObject({ closedAt: 100 * MIN, extra: { jobs: ['job-1'] }, edits: [] })
  expect(w.own('s2')).toMatchObject({ closedAt: null, extra: { jobs: ['job-2'] }, edits: ['/repo/b.ts'] })
})

test('after a /clear the list names the new conversation as this session at once (#735)', withConsumer, async ($, on) => {
  let id = 's1'
  world(on, { id: () => id })
  await start($)
  await $.session.end({ reason: 'clear', sessionId: 's1' } as never)
  id = 's2'
  const l = JSON.parse(await call($, 'list')) as { open: { sessionId: string }[]; closed: { sessionId: string }[]; selfId: string }
  expect(l.selfId).toBe('s2')
  expect(l.open.map(s => s.sessionId)).toEqual(['s2'])
  expect(l.closed.map(s => s.sessionId)).toEqual(['s1'])
})

// #739: after a /clear the write path asks for the session's id, and a lookup that fails must not
// fail the write for the collision guard, the goal tracker and the job watcher. Nor may the write go
// to the record session.end just closed, which no reader counts as open (lessons review of #739).
const throwing = () => {
  throw new Error('no id to give')
}
test('after a /clear, writes made while the id cannot be read are held for the new record, said once in the debug log (#739)', withConsumer, async ($, on) => {
  let id: () => string = () => 's1'
  const w = world(on, { id: () => id() })
  await start($)
  await $.session.end({ reason: 'clear', sessionId: 's1' } as never)
  id = throwing
  await call($, 'edit /repo/a.ts')
  await call($, 'extra job-1')
  expect(w.own('s1')).toMatchObject({ closedAt: 100 * MIN, edits: [], extra: {} })
  // Two writes, one line: the engine hands the reason on as its own (no implementation once the
  // hook beneath throws), so the line is found by what the registry says.
  expect(w.logs.filter(l => l.includes("could not read this session's id"))).toHaveLength(1)
  // Once the id can be read, the next write makes the new conversation's record, the held ones on it.
  id = () => 's2'
  await call($, 'edit /repo/b.ts')
  expect(w.own('s2')).toMatchObject({ sessionId: 's2', closedAt: null, edits: ['/repo/a.ts', '/repo/b.ts'], extra: { jobs: ['job-1'] } })
  expect(w.own('s1')).toMatchObject({ edits: [], extra: {} })
})

test('writes held while the id cannot be read land on the record it has once the /resume has run and finds it unchanged (#739)', withConsumer, async ($, on) => {
  let id: () => string = () => 's1'
  let during: string[] = []
  const w = world(on, {
    id: () => id(),
    during: async c => {
      await $.session.end({ reason: c, sessionId: 's1' } as never)
      id = throwing
      await call($, 'edit /repo/a.ts')
      during = w.own('s1').edits
      id = () => 's1'
    },
  })
  await start($)
  await run($ as never, 'resume')
  expect(during).toEqual([])
  expect(w.own('s1').edits).toEqual(['/repo/a.ts'])
})

test('a /clear that keeps the same id stops asking for it once its command has run and looked (#739)', withConsumer, async ($, on) => {
  let asks = 0
  let before = 0
  world(on, {
    id: () => {
      asks++
      return 's1'
    },
    during: async c => {
      await $.session.end({ reason: c, sessionId: 's1' } as never)
      before = asks
    },
  })
  await start($)
  await run($ as never, 'clear')
  expect(asks - before).toBe(1)
  await call($, 'edit /repo/a.ts')
  await call($, 'extra job-1')
  await call($, 'list')
  expect(asks - before).toBe(1)
})

// A read can come while the /clear is still under way (a pane drawn) and find the old id; it must
// not settle the question, or the new conversation's writes go to the closed record.
test("after a /clear, a read before the id changes does not stop the command's own look making the new record (#739)", withConsumer, async ($, on) => {
  let id = 's1'
  const w = world(on, {
    id: () => id,
    during: async c => {
      await $.session.end({ reason: c, sessionId: 's1' } as never)
      await call($, 'list')
      id = 's2'
    },
  })
  await start($)
  await run($ as never, 'clear')
  expect(w.own('s2')).toMatchObject({ sessionId: 's2', closedAt: null })
})

test('after a /clear, a read before the id changes does not stop a write after it reaching the new record (#739)', withConsumer, async ($, on) => {
  let id = 's1'
  const w = world(on, { id: () => id })
  await start($)
  await $.session.end({ reason: 'clear', sessionId: 's1' } as never)
  await call($, 'list')
  id = 's2'
  await call($, 'edit /repo/b.ts')
  expect(w.own('s2')).toMatchObject({ sessionId: 's2', closedAt: null, edits: ['/repo/b.ts'] })
  expect(w.own('s1').edits).toEqual([])
})

test('after a /clear, an edit queued before the switch lands on the old record, never the new (lessons review)', withConsumer, async ($, on) => {
  let id = 's1'
  const w = world(on, { id: () => id })
  await start($)
  // Hold one save part way, queue an edit behind it, then let the session id change and the beat
  // run before anything is released: the edit was made under s1 and must stay there.
  w.hold()
  const first = call($, 'edit /repo/first.ts')
  const second = call($, 'edit /repo/second.ts')
  id = 's2'
  // The beat runs, and finds its id changed, while the first save is still held.
  await w.clock.advance(MIN + 1)
  w.release()
  await Promise.all([first, second])
  await w.clock.advance(1)
  expect(w.own('s1').edits).toEqual(['/repo/first.ts', '/repo/second.ts'])
  expect(w.own('s2').edits).toEqual([])
})

// #751: session.end closes the record before anyone knows whether the id will change. When it does
// not (a resume of this same session), the conversation goes on under that record, so the look
// that settles it reopens the record; a read or a write during the /clear never does, since it can
// see the old id before the switch.
test('an end that keeps its id reopens the record once its command has run and finds the id unchanged (#751)', withConsumer, async ($, on) => {
  let closed: number | null = null
  const w = world(on, {
    during: async c => {
      await $.session.end({ reason: c, sessionId: 's1' } as never)
      closed = w.own('s1').closedAt
    },
  })
  await start($)
  await run($ as never, 'resume')
  expect(closed).toBe(100 * MIN)
  expect(w.own('s1').closedAt).toBe(null)
  const l = JSON.parse(await call($, 'list')) as { open: { sessionId: string }[] }
  expect(l.open.map(s => s.sessionId)).toEqual(['s1'])
})

test('an end that keeps its id is reopened by the beat too, when no command looks (#751)', withConsumer, async ($, on) => {
  const w = world(on)
  await start($)
  await $.session.end({ reason: 'clear', sessionId: 's1' } as never)
  await w.clock.advance(MIN + 1)
  expect(w.own('s1').closedAt).toBe(null)
})

test('a read or a write during the /clear never reopens the record, though it sees the old id (#751)', withConsumer, async ($, on) => {
  const w = world(on)
  await start($)
  await $.session.end({ reason: 'clear', sessionId: 's1' } as never)
  await call($, 'list')
  await call($, 'edit /repo/a.ts')
  expect(w.own('s1').closedAt).toBe(100 * MIN)
})

test('an end that is not a /clear or a resume is never reopened by the beat (#751)', withConsumer, async ($, on) => {
  const w = world(on)
  await start($)
  await $.session.end({ reason: 'other', sessionId: 's1' } as never)
  await w.clock.advance(MIN + 1)
  expect(w.own('s1').closedAt).toBe(100 * MIN)
})

test('a record reopened before the id switched is closed again when the new conversation gets its own (#751)', withConsumer, async ($, on) => {
  const ids = { id: 's1' }
  const w = world(on, { id: () => ids.id, during: ends($, ids) })
  await start($)
  // Should the id switch only after the /clear's command has finished, its look sees the old id
  // and reopens the record.
  await run($ as never, 'clear')
  expect(w.own('s1').closedAt).toBe(null)
  ids.id = 's2'
  await w.clock.advance(MIN + 1)
  expect(w.own('s1').closedAt).toBe(101 * MIN)
  expect(w.own('s2')).toMatchObject({ sessionId: 's2', closedAt: null })
})

test('the look once a /clear or a /resume has run says in the debug log which id it saw against the one session.end closed (#751)', withConsumer, async ($, on) => {
  const ids = { id: 's1' }
  let to: string | undefined = 's2'
  const w = world(on, { id: () => ids.id, during: c => ends($, ids, to)(c) })
  await start($)
  await run($ as never, 'clear')
  expect(w.logs).toContain('session-registry: once the /clear had run, the session id read s2; session.end had closed s1, so the id had already switched.')
  to = undefined
  await run($ as never, 'resume')
  expect(w.logs).toContain('session-registry: once the /resume had run, the session id read s2; session.end had closed s2, so the id had not changed.')
})

// The look is the /clear's or the /resume's own: any other command leaves the record as it is.
test('a command that is not a /clear or a /resume never looks for a new id (#751)', withConsumer, async ($, on) => {
  let asks = 0
  world(on, {
    id: () => {
      asks++
      return 's1'
    },
  })
  await start($)
  const before = asks
  await run($ as never, 'compact')
  expect(asks - before).toBe(0)
})

// The transcript path never reaches a module from the start hook (live check of #605, 2026-10-04:
// every record on this Mac had none), so the registry works it out where it is read, from Claude
// Code's own layout, and hands it on only when that file is really there.
const other = (id: string, cwd: string) =>
  JSON.stringify({ v: 1, sessionId: id, cwd, repoRoot: '/repo', startedAt: 0, lastSeen: 100 * MIN, closedAt: null, transcriptPath: null, edits: [], extra: {} })
const openOf = async ($: Parameters<typeof call>[0], id: string) =>
  (JSON.parse(await call($, 'list')) as { open: { sessionId: string; transcriptPath: string | null }[] }).open.find(r => r.sessionId === id)

test("an open session's transcript is found in Claude Code's folder for its working directory", withConsumer, async ($, on) => {
  const T = `${'/Users'}/x/.claude/projects/-Users-x-my-app-v2/s2.jsonl`
  world(on, { files: { [`${DIR}/s2.json`]: other('s2', `${'/Users'}/x/my_app.v2`), [T]: '' } })
  await start($)
  expect((await openOf($, 's2'))?.transcriptPath).toBe(T)
})

test('a transcript filed under another folder is found by the session id (a session that changed folder)', withConsumer, async ($, on) => {
  const T = `${'/Users'}/x/.claude/projects/-Users-x-elsewhere/s2.jsonl`
  world(on, { files: { [`${DIR}/s2.json`]: other('s2', `${'/Users'}/x/app`), [T]: '' } })
  await start($)
  expect((await openOf($, 's2'))?.transcriptPath).toBe(T)
})

test('a transcript that is nowhere is handed on as none, never as a guessed path', withConsumer, async ($, on) => {
  world(on, { files: { [`${DIR}/s2.json`]: other('s2', `${'/Users'}/x/app`) } })
  await start($)
  const r = await openOf($, 's2')
  expect(r).toBeDefined()
  expect(r?.transcriptPath).toBeNull()
})

test('a transcript that is nowhere is searched for once a minute, not on every read', withConsumer, async ($, on) => {
  const w = world(on, { files: { [`${DIR}/s2.json`]: other('s2', `${'/Users'}/x/app`) } })
  await start($)
  const ofS2 = () => w.finds.filter(f => f === 's2.jsonl').length
  await openOf($, 's2')
  await openOf($, 's2')
  expect(ofS2()).toBe(1)
  await w.clock.advance(MIN + 1)
  await openOf($, 's2')
  expect(ofS2()).toBe(2)
})

test('a session id that is not an id is never put into a path or a search', withConsumer, async ($, on) => {
  const w = world(on, { files: { [`${DIR}/s2.json`]: other('../*', `${'/Users'}/x/app`) } })
  await start($)
  const r = (JSON.parse(await call($, 'list')) as { open: { sessionId: string; transcriptPath: string | null }[] }).open.find(x => x.sessionId === '../*')
  expect(r?.transcriptPath).toBeNull()
  // Only this session's own record (s1) was searched for.
  expect(w.finds).toEqual(['s1.jsonl'])
})

// #1636: under a load average past 100, /sleep was told this session's transcript was not found
// while the file was there: a check that failed, or a search cut off at its timeout, was read as no
// file. A lookup that fails is said, with why, and never remembered as a miss (L10, L11).
const unreadOf = async ($: Parameters<typeof call>[0], id: string) =>
  (JSON.parse(await call($, 'list')) as { open: { sessionId: string; transcriptPath: string | null; transcriptUnread?: string }[] }).open.find(r => r.sessionId === id)

test('a transcript lookup whose checks fail is said as unread with why, never as not found (#1636)', withConsumer, async ($, on) => {
  const T = `${'/Users'}/x/.claude/projects/-Users-x-app/s2.jsonl`
  world(on, { files: { [`${DIR}/s2.json`]: other('s2', `${'/Users'}/x/app`), [T]: '' }, existsFails: { [T]: 'fs.exists did not answer within 10 seconds' }, findFails: { deny: 'find did not answer within 5 seconds' } })
  await start($)
  const r = await unreadOf($, 's2')
  expect(r?.transcriptPath).toBeNull()
  expect(r?.transcriptUnread).toMatch(new RegExp(`^whether ${T} is there could not be checked \\(.*fs.exists did not answer within 10 seconds\\); the search for s2.jsonl failed \\(.*find did not answer within 5 seconds\\)$`))
})

test('a search for a transcript that exits with an error and finds nothing is said as unread, never as not found (#1636)', withConsumer, async ($, on) => {
  world(on, { files: { [`${DIR}/s2.json`]: other('s2', `${'/Users'}/x/app`) }, findFails: { exitCode: 1, stderr: `find: ${'/Users'}/x/.claude/projects/-a: Permission denied` } })
  await start($)
  const r = await unreadOf($, 's2')
  expect(r?.transcriptPath).toBeNull()
  expect(r?.transcriptUnread).toBe(`the search for s2.jsonl failed (find: ${'/Users'}/x/.claude/projects/-a: Permission denied)`)
})

test('a lookup that failed is not remembered as a miss: the next read searches again (#1636)', withConsumer, async ($, on) => {
  const w = world(on, { files: { [`${DIR}/s2.json`]: other('s2', `${'/Users'}/x/app`) }, findFails: { deny: 'find did not answer within 5 seconds' } })
  await start($)
  const ofS2 = () => w.finds.filter(f => f === 's2.jsonl').length
  await unreadOf($, 's2')
  await unreadOf($, 's2')
  expect(ofS2()).toBe(2)
})

test('a check that fails on one place is passed over when the transcript is found at another, with nothing said (#1636)', withConsumer, async ($, on) => {
  const T = `${'/Users'}/x/.claude/projects/-Users-x-elsewhere/s2.jsonl`
  world(on, { files: { [`${DIR}/s2.json`]: other('s2', `${'/Users'}/x/app`), [T]: '' }, existsFails: { [`${'/Users'}/x/.claude/projects/-Users-x-app/s2.jsonl`]: 'EIO' } })
  await start($)
  const r = await unreadOf($, 's2')
  expect(r?.transcriptPath).toBe(T)
  expect(r?.transcriptUnread).toBeUndefined()
})

// #1725: Claude Code spells a folder past 200 characters as its first 200, a hyphen and a hash of
// the path (measured on the real engine, 2.1.310, 2026-10-25), so the cut spelling is looked for in
// its own right, never left to the search by id, which can fail under load (#1636).
const LONG_CWD =
  '/private/var/folders/kd/98c3xw516598081hs59hbkt80000gn/T/measure-long.27sZoY/' +
  Array.from({ length: 22 }, (_, i) => `segment.${String(i + 1).padStart(3, '0')}/`).join('') +
  'end.x'
const LONG_T =
  `${'/Users'}/x/.claude/projects/-private-var-folders-kd-98c3xw516598081hs59hbkt80000gn-T-measure-long-27sZoY-segment-001-segment-002-segment-003-segment-004-segment-005-segment-006-segment-007-segment-008-segment-009-segment-010-seg-20wnth/s2.jsonl`
test("a session in a folder past 200 characters has its transcript found under Claude Code's cut spelling, without the search by id (#1725)", withConsumer, async ($, on) => {
  const w = world(on, { files: { [`${DIR}/s2.json`]: other('s2', LONG_CWD), [LONG_T]: '' }, findFails: { deny: 'find did not answer within 5 seconds' } })
  await start($)
  const r = await unreadOf($, 's2')
  expect(r?.transcriptPath).toBe(LONG_T)
  expect(r?.transcriptUnread).toBeUndefined()
  expect(w.finds.filter(f => f === 's2.jsonl')).toEqual([])
})
test('a session in a folder of ordinary length is never looked for by listing the folder of transcripts (#1725)', withConsumer, async ($, on) => {
  const T = `${'/Users'}/x/.claude/projects/-Users-x-app/s2.jsonl`
  const w = world(on, { files: { [`${DIR}/s2.json`]: other('s2', `${'/Users'}/x/app`), [T]: '' } })
  await start($)
  expect((await unreadOf($, 's2'))?.transcriptPath).toBe(T)
  expect(w.lists.filter(p => p === `${'/Users'}/x/.claude/projects`)).toEqual([])
})

test('a transcript that is truly nowhere carries no unread reason (#1636)', withConsumer, async ($, on) => {
  world(on, { files: { [`${DIR}/s2.json`]: other('s2', `${'/Users'}/x/app`) } })
  await start($)
  const r = await unreadOf($, 's2')
  expect(r?.transcriptPath).toBeNull()
  expect(r?.transcriptUnread).toBeUndefined()
})

// Decided with Dan (2026-10-04, #633): a closed session's record is kept 7 days, then deleted at
// session start; a damaged record older than that is deleted too, with one grey line naming it.
// Since #911 a record that ended over an hour ago waits out those 7 days in the archive beside the
// sessions folder, in a folder for the day it ended (UTC), which goes once that whole day is 7 days
// past. The mock clock stands at 01:40 on 1970-01-01, so 6 days back is 1969-12-26.
const DAY = 24 * 60 * MIN
const HOUR = 60 * MIN
const NOW = 100 * MIN
const ARCH = `${'/Users'}/x/.claude/state/sessions-archive`
const recOf = (id: string, over: Record<string, unknown>) =>
  JSON.stringify({ v: 1, sessionId: id, cwd: '/repo', repoRoot: '/repo', startedAt: NOW - 9 * DAY, lastSeen: NOW, closedAt: null, transcriptPath: null, edits: [], extra: {}, ...over })

test('a record closed more than 7 days ago is gone after session start, a newer one is kept', withConsumer, async ($, on) => {
  const recent = recOf('recent', { closedAt: NOW - 6 * DAY, lastSeen: NOW - 6 * DAY })
  const w = world(on, {
    files: {
      [`${DIR}/old.json`]: recOf('old', { closedAt: NOW - 8 * DAY, lastSeen: NOW - 8 * DAY }),
      [`${DIR}/recent.json`]: recent,
    },
  })
  await start($)
  expect(Object.keys(w.files).filter(p => p.endsWith('/old.json'))).toEqual([])
  expect(w.files[`${ARCH}/1969-12-26/recent.json`]).toBe(recent)
  expect(w.logs.filter(l => l.includes('old.json'))).toEqual([])
})

test('a crashed session, never closed and silent more than 7 days, is gone too', withConsumer, async ($, on) => {
  const w = world(on, { files: { [`${DIR}/crashed.json`]: recOf('crashed', { lastSeen: NOW - 8 * DAY }) } })
  await start($)
  expect(Object.keys(w.files).filter(p => p.endsWith('/crashed.json'))).toEqual([])
})

test('a damaged record older than 7 days is deleted and named in one line; a newer one is left to block', withConsumer, async ($, on) => {
  const w = world(on, {
    files: { [`${DIR}/broken-old.json`]: '{not json', [`${DIR}/broken-new.json`]: '{not json' },
    mtimes: { [`${DIR}/broken-old.json`]: NOW - 8 * DAY, [`${DIR}/broken-new.json`]: NOW - DAY },
  })
  await start($)
  expect(w.removed).toEqual([`${DIR}/broken-old.json`])
  expect(w.logs.filter(l => l.includes('broken-old.json')).length).toBe(1)
  const list = JSON.parse(await call($, 'list')) as { unreadable: string[] }
  expect(list.unreadable).toEqual(['broken-new.json'])
})

test('an open session is never deleted or archived however long ago it started', withConsumer, async ($, on) => {
  const w = world(on, { files: { [`${DIR}/live.json`]: recOf('live', { startedAt: NOW - 30 * DAY, lastSeen: NOW - MIN }) } })
  await start($)
  expect(w.removed).toEqual([])
  expect(`${DIR}/live.json` in w.files).toBe(true)
})

test('a record whose closed time is not a number counts as damaged, so a recent one is kept', withConsumer, async ($, on) => {
  const w = world(on, {
    files: { [`${DIR}/odd.json`]: recOf('odd', { closedAt: 'yesterday' }) },
    mtimes: { [`${DIR}/odd.json`]: NOW - DAY },
  })
  await start($)
  expect(w.removed).toEqual([])
})

test('the list and the cleanup agree on what is damaged: a non-number closed time is unreadable to both', withConsumer, async ($, on) => {
  world(on, { files: { [`${DIR}/odd.json`]: recOf('odd', { closedAt: 'yesterday' }) }, mtimes: { [`${DIR}/odd.json`]: NOW - DAY } })
  await start($)
  const list = JSON.parse(await call($, 'list')) as { unreadable: string[] }
  expect(list.unreadable).toEqual(['odd.json'])
})

// #911: on 2026-10-07 the folder held 1,337 records, 2 of them open, and the list read every one on
// every call; under a load near 200 it passed the collision guard's 10 second budget every time, and
// the guard, failing closed as it must, refused every file write for over an hour.
type SessionLike = { sessionId: string; lastSeen: number; edits: string[]; extra: Record<string, unknown> }
type Listed = { open: SessionLike[]; closed: SessionLike[]; unreadable: string[]; selfId: string | null }
const listed = async ($: Parameters<typeof call>[0]) => {
  const text = await call($, 'list')
  if (!text.startsWith('{')) throw new Error(text)
  return JSON.parse(text) as Listed
}
const ids = (rs: SessionLike[]) => rs.map(r => r.sessionId).sort()
// What a list costs is what it asks of the filesystem: every record it reads and every folder it
// lists. On 2026-10-07 those requests, under load, were the ten seconds, so they are what the #911
// test counts, from the record the world above keeps of them. Until #3333 it read a clock. First
// the runner's 5,000 ms judged it, a fixed number that measured the machine: on 2026-10-09 it ran
// in 600 ms on a quiet Mac and failed three times out of three beside 96 processes burning the CPU,
// with nothing broken (#1016). Then it timed each list against a yardstick list timed in the same
// run, the median of five against the median of three (L224, L656), and that ratio still moved
// with load: on 2026-11-20 it failed once at a load average of 164 on 12 cores and passed alone at
// about 60, again with nothing broken. Measured on 2026-11-21 over five runs at load averages of
// 130 to 216: the yardstick list took 160 to 471 ms and the list after the archive 0.9 to 7.3 ms,
// while the first made 2,003 requests and the second 4 in every run. The count is the thing the
// time stood in for, and it does not move with load (L290). A list that never answers still fails,
// at the two minutes every mod test has from mod-kit's tests/hang-ceiling.ts (#1577), which `test`
// above comes from.
const asked = (w: { reads: string[]; lists: string[] }) => w.reads.length + w.lists.length
const job = { id: 'b1', command: 'npm run dev', outputPath: '/tmp/b1.output', pgid: 4242, startedAt: NOW - 3 * HOUR }

test('2,000 closed records and 2 open ones are listed with under a tenth of the requests a list of every record makes (#911)', withConsumer, async ($, on) => {
  const ended = NOW - 2 * HOUR
  const open = { [`${DIR}/o1.json`]: recOf('o1', { lastSeen: NOW - MIN }), [`${DIR}/o2.json`]: recOf('o2', { lastSeen: NOW - MIN }) }
  const w = world(on, { files: { ...open } })
  const pile = (tag: string) => {
    for (const p of Object.keys(w.files)) if (p.startsWith(`${DIR}/`) && !(p in open)) delete w.files[p]
    for (let i = 0; i < 2000; i++) w.files[`${DIR}/${tag}${i}.json`] = recOf(`${tag}${i}`, { closedAt: ended, lastSeen: ended })
  }
  const requests = async (f: () => Promise<unknown>) => {
    const before = asked(w)
    await f()
    return asked(w) - before
  }
  // The yardstick: a list that must read all 2,002 records, the work every list did before #911.
  // Three piles under names never seen, so nothing one list remembers can serve the next.
  const yard: number[] = []
  for (const tag of ['a', 'b', 'c']) {
    pile(tag)
    yard.push(await requests(() => listed($)))
  }
  // The yardstick is what it is named for, a read of every record each time, or a tenth of it
  // would be a tenth of nothing much (L1).
  for (const n of yard) expect(n).toBeGreaterThanOrEqual(2002)
  // Pile c, closed two hours ago, is what a session finds when it starts, as on 2026-10-07.
  await start($)
  const after: number[] = []
  for (let i = 0; i < 5; i++) after.push(await requests(() => listed($)))
  // Every list after the start, against the cheapest yardstick list.
  expect(Math.max(...after) * 10).toBeLessThan(Math.min(...yard))
  const l = await listed($)
  expect(ids(l.open)).toEqual(['o1', 'o2', 's1'])
  expect(l.unreadable).toEqual([])
  // Moved, never deleted: every one of the 2,000 is in the archive.
  expect(Object.keys(w.files).filter(p => p.startsWith(`${ARCH}/1969-12-31/c`)).length).toBe(2000)
})

test('a record that ended over an hour ago is moved to the archive, never deleted; a newer one stays (#911)', withConsumer, async ($, on) => {
  const gone = recOf('gone', { closedAt: NOW - 2 * HOUR, lastSeen: NOW - 2 * HOUR })
  const quiet = recOf('quiet', { lastSeen: NOW - 2 * HOUR })
  const w = world(on, {
    files: { [`${DIR}/gone.json`]: gone, [`${DIR}/quiet.json`]: quiet, [`${DIR}/fresh.json`]: recOf('fresh', { closedAt: NOW - 30 * MIN, lastSeen: NOW - 30 * MIN }) },
  })
  await start($)
  expect(w.files[`${ARCH}/1969-12-31/gone.json`]).toBe(gone)
  expect(w.files[`${ARCH}/1969-12-31/quiet.json`]).toBe(quiet)
  expect(`${DIR}/gone.json` in w.files).toBe(false)
  expect(`${DIR}/quiet.json` in w.files).toBe(false)
  expect(`${DIR}/fresh.json` in w.files).toBe(true)
  expect(ids((await listed($)).closed)).toEqual(['fresh'])
})

test('a closed record still naming background jobs stays for the job watcher until its 7 days are up (#911)', withConsumer, async ($, on) => {
  const w = world(on, {
    files: {
      [`${DIR}/j1.json`]: recOf('j1', { closedAt: NOW - 2 * HOUR, lastSeen: NOW - 2 * HOUR, extra: { jobs: [job] } }),
      [`${DIR}/j8.json`]: recOf('j8', { closedAt: NOW - 8 * DAY, lastSeen: NOW - 8 * DAY, extra: { jobs: [job] } }),
    },
  })
  await start($)
  expect(`${DIR}/j1.json` in w.files).toBe(true)
  expect(Object.keys(w.files).filter(p => p.endsWith('/j8.json'))).toEqual([])
  expect(ids((await listed($)).closed)).toEqual(['j1'])
})

test('archiving changes nothing a reader reads: the open sessions, the unreadable, this session, and the closed records with jobs (#911)', withConsumer, async ($, on) => {
  const w = world(on, {
    files: {
      [`${DIR}/o1.json`]: recOf('o1', { lastSeen: NOW - MIN }),
      [`${DIR}/r1.json`]: recOf('r1', { closedAt: NOW - 10 * MIN, lastSeen: NOW - 10 * MIN }),
      [`${DIR}/c1.json`]: recOf('c1', { closedAt: NOW - 2 * HOUR, lastSeen: NOW - 2 * HOUR }),
      [`${DIR}/k1.json`]: recOf('k1', { lastSeen: NOW - 3 * HOUR }),
      [`${DIR}/j1.json`]: recOf('j1', { closedAt: NOW - 2 * HOUR, lastSeen: NOW - 2 * HOUR, extra: { jobs: [job] } }),
      [`${DIR}/b1.json`]: '{ half a rec',
      [`${PROCESSES}/41.json`]: processOf('o1'),
    },
    mtimes: { [`${DIR}/b1.json`]: NOW - MIN },
    ps: running,
  })
  const withJobs = (l: Listed) => ids(l.closed.filter(r => Array.isArray(r.extra.jobs) && r.extra.jobs.length > 0))
  const before = await listed($)
  await start($)
  const after = await listed($)
  // Something was archived, so the comparison below is over a real change (L159).
  expect(`${ARCH}/1969-12-31/c1.json` in w.files && `${ARCH}/1969-12-31/k1.json` in w.files).toBe(true)
  expect(ids(after.open).filter(id => id !== 's1')).toEqual(ids(before.open))
  expect(after.unreadable).toEqual(before.unreadable)
  expect(withJobs(after)).toEqual(withJobs(before))
  expect(withJobs(after)).toEqual(['j1'])
  expect([...after.open, ...after.closed].some(r => r.sessionId === after.selfId)).toBe(true)
})

test('a record its owner wrote again just as it was archived is put back, so a live session is never hidden (#911)', withConsumer, async ($, on) => {
  let wrote = false
  const w = world(on, {
    files: { [`${DIR}/k1.json`]: recOf('k1', { lastSeen: NOW - 2 * HOUR }) },
    beforeMv: argv => {
      if (wrote || !argv.includes(`${DIR}/k1.json`)) return
      wrote = true
      w.touch(`${DIR}/k1.json`, recOf('k1', { lastSeen: NOW }))
    },
  })
  await start($)
  expect(wrote).toBe(true)
  expect(JSON.parse(w.files[`${DIR}/k1.json`] ?? 'null')?.lastSeen).toBe(NOW)
  expect(ids((await listed($)).open)).toEqual(['k1', 's1'])
})

// Lessons review of #913: the read back after the move was unbounded, so on the first start after
// this shipped a loaded Mac would read all 1,337 moved records again inside session.start.
test('the read back of records just archived is bounded like the first read: one that never answers holds the start no longer than the limit (#911)', withConsumer, async ($, on) => {
  const w = world(on, { files: { [`${DIR}/k1.json`]: recOf('k1', { lastSeen: NOW - 2 * HOUR }) } })
  w.hang(`${ARCH}/1969-12-31/k1.json`)
  let started = false
  const starting = start($).then(() => (started = true))
  await w.hangReached
  await w.clock.advance(9_000)
  await starting
  w.unhang()
  expect(started).toBe(true)
  expect(`${ARCH}/1969-12-31/k1.json` in w.files).toBe(true)
  expect(w.own()).toMatchObject({ sessionId: 's1', closedAt: null })
})

test("an archive folder for a day 7 days past is removed; a later day's, and anything not named for a day, are kept (#911)", withConsumer, async ($, on) => {
  const w = world(on, {
    files: { [`${ARCH}/1969-12-24/a.json`]: recOf('a', {}), [`${ARCH}/1969-12-26/b.json`]: recOf('b', {}), [`${ARCH}/notes/c.json`]: 'mine' },
  })
  await start($)
  expect(`${ARCH}/1969-12-24/a.json` in w.files).toBe(false)
  expect(`${ARCH}/1969-12-26/b.json` in w.files).toBe(true)
  expect(`${ARCH}/notes/c.json` in w.files).toBe(true)
})

test('a list reads again only the records whose file changed since the last, by the time the folder listing gives (#911)', withConsumer, async ($, on) => {
  const files: Record<string, string> = { [`${DIR}/o1.json`]: recOf('o1', { lastSeen: NOW - MIN }) }
  for (let i = 0; i < 50; i++) files[`${DIR}/c${i}.json`] = recOf(`c${i}`, { closedAt: NOW - 10 * MIN, lastSeen: NOW - 10 * MIN })
  const w = world(on, { files })
  await start($)
  await listed($)
  const first = w.reads.length
  await listed($)
  // The open sessions are read every time; a closed record whose file is as it was is not.
  expect(w.reads.slice(first).sort()).toEqual([`${DIR}/o1.json`, `${DIR}/s1.json`])
  w.touch(`${DIR}/c7.json`, recOf('c7', { closedAt: NOW - 5 * MIN, lastSeen: NOW - 5 * MIN, edits: ['/repo/x.ts'] }))
  const second = w.reads.length
  const l = await listed($)
  expect(w.reads.slice(second).sort()).toEqual([`${DIR}/c7.json`, `${DIR}/o1.json`, `${DIR}/s1.json`])
  expect(l.closed.find(r => r.sessionId === 'c7')?.edits).toEqual(['/repo/x.ts'])
  expect(l.closed.length).toBe(50)
})

test('a folder listing with no modification times has every record read on every list, said once in the debug log (#911, L289)', withConsumer, async ($, on) => {
  const files: Record<string, string> = {}
  for (let i = 0; i < 3; i++) files[`${DIR}/c${i}.json`] = recOf(`c${i}`, { closedAt: NOW - 10 * MIN, lastSeen: NOW - 10 * MIN })
  const w = world(on, { files, noMtimes: true })
  await start($)
  const first = w.reads.length
  await listed($)
  await listed($)
  expect(w.reads.slice(first).filter(p => p === `${DIR}/c0.json`).length).toBe(2)
  expect(w.logs.filter(l => l.includes('no modification times')).length).toBe(1)
})

test('a list that cannot read every record within its own time refuses, naming how many it read, before the 10 second budget (#911)', withConsumer, async ($, on) => {
  const w = world(on, { files: { [`${DIR}/o1.json`]: recOf('o1', { lastSeen: NOW - MIN }), [`${DIR}/slow.json`]: recOf('slow', { lastSeen: NOW - MIN }) } })
  await start($)
  w.hang(`${DIR}/slow.json`)
  const pending = call($, 'list')
  // Waits on the read having started, never on a fixed time (L290).
  await w.hangReached
  await w.clock.advance(9_000)
  const said = await pending
  w.unhang()
  expect(said).toMatch(/^list failed: session-registry read 2 of 3 session records within 8 seconds/)
})

// #3673: every step of a list is a question put to Claude Code's main thread, which every agent of a
// session shares, and Claude Code ends the whole list at 10 seconds however little of that the
// registry itself used. On the personal MacBook, 2026-11-20 to 2026-11-27, 26 calls the collision
// guard refused had the list ended that way; around them 59 of 82 quick calls by any agent of the
// same session took 5 seconds or more (ordinarily 0.9 seconds at the middle), and one process's
// main thread was seen at 90% or more of a processor for 6 seconds on end. Each step taken one
// after another waits its own turn on that thread, so the look for each open session's transcript,
// where an earlier list found it, is begun with the read of that session's record, not once every
// record has been read: three steps in turn where there were four, whenever every open session's
// transcript is remembered. One that is not, and the first list after a start, still take four.
test("a list looks for an open session's transcript while its record is being read, not in a step after (#3673)", withConsumer, async ($, on) => {
  const T = `${'/Users'}/x/.claude/projects/-Users-x-app/o1.jsonl`
  const w = world(on, { files: { [`${DIR}/o1.json`]: other('o1', `${'/Users'}/x/app`), [`${DIR}/slow.json`]: other('slow', `${'/Users'}/x/slow`), [T]: '' } })
  await start($)
  // A first list finds where o1's transcript is, and the registry remembers it.
  expect((await openOf($, 'o1'))?.transcriptPath).toBe(T)
  const first = w.exists.length
  w.hang(`${DIR}/slow.json`)
  const pending = call($, 'list')
  await w.hangReached
  // One record's read is still out, and the transcript already known has been looked for.
  const early = w.exists.slice(first).filter(p => p === T).length
  w.unhang()
  const l = JSON.parse(await pending) as { open: { sessionId: string; transcriptPath: string | null }[] }
  expect(early).toBe(1)
  expect(l.open.find(r => r.sessionId === 'o1')?.transcriptPath).toBe(T)
  // Looked for once in this list, never a second time in a step of its own.
  expect(w.exists.slice(first).filter(p => p === T).length).toBe(1)
})

test('a transcript gone since the last list is still looked for where its folder puts it, and never handed on from memory (#3673)', withConsumer, async ($, on) => {
  const OLD = `${'/Users'}/x/.claude/projects/-Users-x-elsewhere/o1.jsonl`
  const NEW = `${'/Users'}/x/.claude/projects/-Users-x-app/o1.jsonl`
  const w = world(on, { files: { [`${DIR}/o1.json`]: other('o1', `${'/Users'}/x/app`), [OLD]: '' } })
  await start($)
  expect((await openOf($, 'o1'))?.transcriptPath).toBe(OLD)
  // The file the registry remembers is gone and the session's transcript is now in its own folder.
  delete w.files[OLD]
  w.files[NEW] = ''
  expect((await openOf($, 'o1'))?.transcriptPath).toBe(NEW)
  // And one that is nowhere is said to be nowhere.
  delete w.files[NEW]
  expect((await openOf($, 'o1'))?.transcriptPath).toBeNull()
})

test('a look for a remembered transcript that fails is said on the record, as a failed look in its own step was (#3673, #1636)', withConsumer, async ($, on) => {
  const T = `${'/Users'}/x/.claude/projects/-Users-x-app/o1.jsonl`
  const fails: Record<string, string> = {}
  const w = world(on, { files: { [`${DIR}/o1.json`]: other('o1', `${'/Users'}/x/app`), [T]: '' }, existsFails: fails })
  await start($)
  expect((await openOf($, 'o1'))?.transcriptPath).toBe(T)
  fails[T] = 'EIO'
  delete w.files[T]
  const r = (JSON.parse(await call($, 'list')) as { open: { sessionId: string; transcriptPath: string | null; transcriptUnread?: string }[] }).open.find(o => o.sessionId === 'o1')
  expect(r?.transcriptPath).toBeNull()
  expect(r?.transcriptUnread).toContain(`whether ${T} is there could not be checked (session-registry: $.fs.exists: EIO)`)
})

// The test above cannot see an early look's failure being swallowed: its remembered path is also the
// one the session's folder spells, so a fresh look at that same path fails the same way and says the
// same words. Here the remembered path is in another folder, so only the early look can say it.
test('a failed look begun before the reads, at a remembered path in another folder, is said on the record, never read as no file (#3673, #1636)', withConsumer, async ($, on) => {
  const OLD = `${'/Users'}/x/.claude/projects/-Users-x-elsewhere/o1.jsonl`
  const fails: Record<string, string> = {}
  const w = world(on, { files: { [`${DIR}/o1.json`]: other('o1', `${'/Users'}/x/app`), [OLD]: '' }, existsFails: fails })
  await start($)
  expect((await openOf($, 'o1'))?.transcriptPath).toBe(OLD)
  fails[OLD] = 'EIO'
  delete w.files[OLD]
  const first = w.exists.length
  const r = (JSON.parse(await call($, 'list')) as { open: { sessionId: string; transcriptPath: string | null; transcriptUnread?: string }[] }).open.find(o => o.sessionId === 'o1')
  // Looked at once in this list, by the look begun before the reads.
  expect(w.exists.slice(first).filter(p => p === OLD).length).toBe(1)
  expect(r?.transcriptPath).toBeNull()
  expect(r?.transcriptUnread).toContain(`whether ${OLD} is there could not be checked (session-registry: $.fs.exists: EIO)`)
})

// A known difference from the list before #3673, kept on purpose. A remembered transcript's presence
// is judged by the look begun before the records are read, so one deleted while they are still being
// read is handed on as there. The list before looked only once every record was read and said none.
// Matching that means a second look at every remembered transcript on every list, which is the step
// #3673 takes away; the window is the time the reads take, at most the registry's 8 second limit.
test('a transcript deleted while the records are still being read is handed on as there, judged as of the start of the list (#3673, a known difference)', withConsumer, async ($, on) => {
  const T = `${'/Users'}/x/.claude/projects/-Users-x-app/o1.jsonl`
  const w = world(on, { files: { [`${DIR}/o1.json`]: other('o1', `${'/Users'}/x/app`), [`${DIR}/slow.json`]: other('slow', `${'/Users'}/x/slow`), [T]: '' } })
  await start($)
  expect((await openOf($, 'o1'))?.transcriptPath).toBe(T)
  w.hang(`${DIR}/slow.json`)
  const pending = call($, 'list')
  await w.hangReached
  delete w.files[T]
  w.unhang()
  const l = JSON.parse(await pending) as { open: { sessionId: string; transcriptPath: string | null }[] }
  expect(l.open.find(r => r.sessionId === 'o1')?.transcriptPath).toBe(T)
  // The next list looks again and says it is gone.
  expect((await openOf($, 'o1'))?.transcriptPath).toBeNull()
})

test('a record moved away between the listing and its read is left out, never named unreadable (#911)', withConsumer, async ($, on) => {
  const w = world(on, { files: { [`${DIR}/o1.json`]: recOf('o1', { lastSeen: NOW - MIN }), [`${DIR}/moved.json`]: recOf('moved', { lastSeen: NOW - MIN }) } })
  await start($)
  w.vanish(`${DIR}/moved.json`)
  const l = await listed($)
  expect(l.unreadable).toEqual([])
  expect(ids(l.open)).toEqual(['o1', 's1'])
})

// #4476: the registry never answers a caller without saying which session is asking. The module
// keeps this session's record in a variable, which a fresh load of the mod (a hot reload) leaves
// empty until session.start has run again, and for good where that start fails. A list then named no
// session, so a reader leaving itself out by that id took this session's own record for another's
// (#4383), and a write was dropped with nothing said. `own4476` is this session's record as the
// module before the reload left it.
const own4476 = (over: Record<string, unknown> = {}) => recOf('s1', { cwd: '/repo/app', startedAt: 10 * MIN, lastSeen: 99 * MIN, edits: ['/repo/a.ts'], ...over })
// A record that ended long ago, which the start's cleanup moves to the archive, and the hold on
// that one move: the start stays in its cleanup while every other move goes through.
const ENDED = { [`${DIR}/old.json`]: recOf('old', { lastSeen: MIN, closedAt: MIN }) }
const toArchive = (argv: string[]) => String(argv[argv.length - 1]).startsWith(ARCH)
const noId = (): string => {
  throw new Error('session.id did not answer within 10000ms')
}
// A start whose hook may fail: the engine may hand the failure on or say the hook was skipped.
const tried = ($: Parameters<typeof start>[0]) => start($).catch(() => undefined)

test('while a freshly loaded mod is still starting, a list names this session by the id Claude Code gives and goes on with its own record (#4476)', withConsumer, async ($, on) => {
  const w = world(on, { files: { [`${DIR}/s1.json`]: own4476(), ...ENDED } })
  w.hold(toArchive)
  const starting = start($)
  await w.gateReached
  const during = await listed($)
  expect(during.selfId).toBe('s1')
  expect(ids(during.open)).toEqual(['s1'])
  // Taken up as a start takes it: stamped as seen now, with what it held.
  expect(w.own()).toMatchObject({ startedAt: 10 * MIN, lastSeen: 100 * MIN, edits: ['/repo/a.ts'] })
  w.release()
  await starting
  expect((await listed($)).selfId).toBe('s1')
  expect(w.own()).toMatchObject({ startedAt: 10 * MIN, edits: ['/repo/a.ts'], closedAt: null })
  // One beat, though the list began it and the start came after.
  const before = w.writes.length
  await w.clock.advance(MIN + 1)
  expect(w.writes.length - before).toBe(1)
})

test("an edit noted while a freshly loaded mod is still starting lands on this session's record, and the start keeps it (#4476)", withConsumer, async ($, on) => {
  const w = world(on, { files: { [`${DIR}/s1.json`]: own4476(), ...ENDED } })
  w.hold(toArchive)
  const starting = start($)
  await w.gateReached
  await call($, 'edit /repo/b.ts')
  expect(w.own().edits).toEqual(['/repo/a.ts', '/repo/b.ts'])
  w.release()
  await starting
  expect(w.own()).toMatchObject({ startedAt: 10 * MIN, edits: ['/repo/a.ts', '/repo/b.ts'], closedAt: null })
})

test("a list that comes before a new session's start has finished names the session and makes no record of its own (#4476)", withConsumer, async ($, on) => {
  const w = world(on, { files: { ...ENDED } })
  w.hold(toArchive)
  const starting = start($)
  await w.gateReached
  const during = await listed($)
  expect(during.selfId).toBe('s1')
  expect(during.open).toEqual([])
  expect(w.own()).toBeNull()
  w.release()
  await starting
  expect(w.own()).toMatchObject({ sessionId: 's1', cwd: '/repo/app', startedAt: 100 * MIN })
})

test("a write that comes before a new session's start has finished makes the session's record, and the start gives it the folder the session started in (#4476)", withConsumer, async ($, on) => {
  // The caller is a subagent in a worktree; the session started in /repo/app.
  const w = world(on, { files: { ...ENDED }, cwd: () => '/repo/app/.claude/worktrees/agent-1' })
  w.hold(toArchive)
  const starting = start($)
  await w.gateReached
  await call($, 'extra job-1')
  expect(w.own()).toMatchObject({ sessionId: 's1', cwd: '/repo/app/.claude/worktrees/agent-1', closedAt: null, extra: { jobs: ['job-1'] } })
  w.release()
  await starting
  expect(w.own()).toMatchObject({ sessionId: 's1', cwd: '/repo/app', startedAt: 100 * MIN, closedAt: null, extra: { jobs: ['job-1'] } })
})

test("a mod whose start failed goes on with this session's record at the next call, notes its edits and keeps it open (#4476)", withConsumer, async ($, on) => {
  let id = noId
  const w = world(on, { files: { [`${DIR}/s1.json`]: own4476() }, id: () => id() })
  await tried($)
  id = () => 's1'
  const l = await listed($)
  expect(l.selfId).toBe('s1')
  expect(ids(l.open)).toEqual(['s1'])
  await call($, 'edit /repo/b.ts')
  expect(w.own()).toMatchObject({ startedAt: 10 * MIN, edits: ['/repo/a.ts', '/repo/b.ts'] })
  const before = w.writes.length
  await w.clock.advance(MIN + 1)
  expect(w.writes.length - before).toBe(1)
  await w.clock.advance(5 * MIN)
  const later = await listed($)
  expect(later.selfId).toBe('s1')
  expect(ids(later.open)).toEqual(['s1'])
})

test('a list that cannot tell which session is asking refuses in its own words, never answering with no session named (#4476)', withConsumer, async ($, on) => {
  const w = world(on, { files: { [`${DIR}/s1.json`]: own4476() }, id: noId })
  await tried($)
  const answer = await call($, 'list')
  expect(answer).toContain('list failed: ')
  expect(answer).toContain('session-registry cannot say which session is asking')
  // The record is as the module before the reload left it: nothing was taken up under a guess.
  expect(w.own().lastSeen).toBe(99 * MIN)
})

test('a list refuses a session id that is empty, never answering it as this session (#4476)', withConsumer, async ($, on) => {
  world(on, { id: () => '' })
  await tried($)
  const answer = await call($, 'list')
  expect(answer).toContain('list failed: ')
  expect(answer).toContain('session-registry cannot say which session is asking')
})

test("writes made while a mod whose start failed cannot read the session's id are held, said once in the debug log, and land once it reads (#4476)", withConsumer, async ($, on) => {
  let id = noId
  const w = world(on, { files: { [`${DIR}/s1.json`]: own4476() }, id: () => id() })
  await tried($)
  expect(await call($, 'edit /repo/b.ts')).toBe('done')
  expect(await call($, 'extra job-1')).toBe('done')
  expect(w.own()).toMatchObject({ edits: ['/repo/a.ts'], extra: {} })
  expect(w.logs.filter(l => l.includes("could not read this session's id"))).toHaveLength(1)
  id = () => 's1'
  await call($, 'edit /repo/c.ts')
  expect(w.own()).toMatchObject({ edits: ['/repo/a.ts', '/repo/b.ts', '/repo/c.ts'], extra: { jobs: ['job-1'] } })
})

test('a record a crashed process left quiet is never taken up by a call either: a list names the session and leaves that record as it is, and a write makes a new one (#4476, #1703)', withConsumer, async ($, on) => {
  let id = noId
  const w = world(on, { files: { [`${DIR}/s1.json`]: QUIET_RECORD }, id: () => id() })
  await tried($)
  id = () => 's1'
  const l = await listed($)
  expect(l.selfId).toBe('s1')
  expect(ids(l.open)).toEqual(['s1'])
  expect(w.own().edits).toEqual(['/repo/old.ts'])
  await call($, 'edit /repo/b.ts')
  expect(w.own()).toMatchObject({ sessionId: 's1', cwd: '/repo/app', repoRoot: '/repo', startedAt: 100 * MIN, closedAt: null, edits: ['/repo/b.ts'] })
})

test("a record of this session that is there and cannot be read is neither gone on with nor written over by a call: the list still names the session, and a write is held until it reads (#4476)", withConsumer, async ($, on) => {
  let id = noId
  const readFails: Record<string, string> = {}
  const w = world(on, { files: { [`${DIR}/s1.json`]: own4476() }, id: () => id(), readFails })
  await tried($)
  id = () => 's1'
  readFails[`${DIR}/s1.json`] = 'the read did not answer within 10000ms'
  const l = await listed($)
  expect(l.selfId).toBe('s1')
  expect(l.unreadable).toEqual(['s1.json'])
  expect(await call($, 'edit /repo/b.ts')).toBe('done')
  expect(await call($, 'edit /repo/c.ts')).toBe('done')
  // Still the record the module before the reload left, never a blank one in its place.
  expect(w.own()).toMatchObject({ startedAt: 10 * MIN, lastSeen: 99 * MIN, edits: ['/repo/a.ts'] })
  expect(w.logs.filter(t => t.includes('is there and could not be read'))).toHaveLength(1)
  delete readFails[`${DIR}/s1.json`]
  await call($, 'edit /repo/d.ts')
  expect(w.own()).toMatchObject({ startedAt: 10 * MIN, edits: ['/repo/a.ts', '/repo/b.ts', '/repo/c.ts', '/repo/d.ts'] })
})

test("a write that needs a new record while the caller's folder cannot be read is held, said in the debug log, and lands once it reads (#4476)", withConsumer, async ($, on) => {
  let id = noId
  let cwd = (): string => {
    throw new Error('session.cwd did not answer within 10000ms')
  }
  const w = world(on, { id: () => id(), cwd: () => cwd() })
  await tried($)
  id = () => 's1'
  expect(await call($, 'edit /repo/a.ts')).toBe('done')
  expect(w.own()).toBeNull()
  expect(w.logs.filter(t => t.includes("could not make this session's record"))).toHaveLength(1)
  cwd = () => '/repo/app'
  await call($, 'edit /repo/b.ts')
  expect(w.own()).toMatchObject({ sessionId: 's1', cwd: '/repo/app', edits: ['/repo/a.ts', '/repo/b.ts'] })
})

test('a start that works after one that failed keeps the record a call went on with, and does not double the beat that call began (#4476)', withConsumer, async ($, on) => {
  let id = noId
  const w = world(on, { files: { [`${DIR}/s1.json`]: own4476() }, id: () => id() })
  await tried($)
  id = () => 's1'
  await call($, 'edit /repo/b.ts')
  await start($)
  expect(w.own()).toMatchObject({ startedAt: 10 * MIN, edits: ['/repo/a.ts', '/repo/b.ts'], closedAt: null })
  const before = w.writes.length
  await w.clock.advance(MIN + 1)
  expect(w.writes.length - before).toBe(1)
})

test("a write held while a mod still starting could not read the session's id lands on the record the start makes (#4476)", withConsumer, async ($, on) => {
  let id = noId
  const w = world(on, { files: { ...ENDED }, id: () => id() })
  w.hold(toArchive)
  const starting = start($)
  await w.gateReached
  expect(await call($, 'edit /repo/a.ts')).toBe('done')
  expect(w.own()).toBeNull()
  id = () => 's1'
  w.release()
  await starting
  expect(w.own()).toMatchObject({ sessionId: 's1', cwd: '/repo/app', edits: ['/repo/a.ts'] })
})

const listingsOf = (w: { lists: string[] }) => w.lists.filter(p => p === DIR).length
const refusedListing = (why: string) => `session-registry: $.fs.list: ${why}`
const SECOND_TIMED_OUT = `list failed: session-registry listed the sessions folder again after a first listing failed (${refusedListing('EIO: the disk did not answer')}), and the second did not answer before the list's 8 seconds were up, so it cannot say which sessions are open`
const NO_TIME_LEFT = `list failed: session-registry's first listing of the sessions folder failed (${refusedListing('EIO: the disk did not answer')}) and left none of the list's 8 seconds to list it again, so it cannot say which sessions are open`

test('a listing of the sessions folder that fails once is asked again, and the list answers from the second (#4785)', withConsumer, async ($, on) => {
  const w = world(on, { files: { [`${DIR}/o1.json`]: recOf('o1', { lastSeen: NOW - MIN }), [`${DIR}/broken.json`]: '{ half a rec' } })
  await start($)
  const before = listingsOf(w)
  w.failList(DIR, 'EIO: the disk did not answer')
  const l = await listed($)
  expect(listingsOf(w) - before).toBe(2)
  expect(ids(l.open)).toEqual(['o1', 's1'])
  expect(l.unreadable).toEqual(['broken.json'])
  expect(l.selfId).toBe('s1')
  expect(w.logs).toContain(`session-registry: the first listing of the sessions folder failed (${refusedListing('EIO: the disk did not answer')}), and the second answered`)
})

test('a listing of the sessions folder that fails twice is named unreadable with why, after two listings and no third (#4785)', withConsumer, async ($, on) => {
  const w = world(on, { files: { [`${DIR}/o1.json`]: recOf('o1', { lastSeen: NOW - MIN }) } })
  await start($)
  const before = listingsOf(w)
  const reads = w.reads.length
  w.failList(DIR, 'EIO: the disk did not answer', 'EACCES: permission denied')
  const l = await listed($)
  expect(listingsOf(w) - before).toBe(2)
  expect(l.unreadable).toEqual([`the sessions folder (listed twice: ${refusedListing('EIO: the disk did not answer')}, then ${refusedListing('EACCES: permission denied')})`])
  expect(l.open).toEqual([])
  expect(l.closed).toEqual([])
  expect(l.selfId).toBe('s1')
  expect(w.reads.length).toBe(reads)
  expect(ids((await listed($)).open)).toEqual(['o1', 's1'])
})

test('two failed listings that give the same reason say it once (#4785)', withConsumer, async ($, on) => {
  const w = world(on)
  await start($)
  w.failList(DIR, 'EIO: the disk did not answer', 'EIO: the disk did not answer')
  expect((await listed($)).unreadable).toEqual([`the sessions folder (listed twice: ${refusedListing('EIO: the disk did not answer')})`])
})

test("a failed listing's reason is said as its first line, cut at 200 characters (#4785)", withConsumer, async ($, on) => {
  const w = world(on)
  await start($)
  w.failList(DIR, `${'x'.repeat(300)}\nand a second line`, 'short')
  expect((await listed($)).unreadable).toEqual([`the sessions folder (listed twice: ${refusedListing('x'.repeat(300)).slice(0, 200)}, then ${refusedListing('short')})`])
})

test('a second listing that never answers, after a first that failed, ends the list at its own time limit (#4785)', withConsumer, async ($, on) => {
  const w = world(on, { files: { [`${DIR}/o1.json`]: recOf('o1', { lastSeen: NOW - MIN }) } })
  await start($)
  const before = listingsOf(w)
  w.failList(DIR, 'EIO: the disk did not answer')
  w.hangList(DIR)
  const pending = call($, 'list')
  await w.listHangReached
  await w.clock.advance(9_000)
  w.unhangList()
  expect(await pending).toBe(SECOND_TIMED_OUT)
  expect(listingsOf(w) - before).toBe(2)
})

test("a first listing that is only slow is never ended by the registry's own limit, so Claude Code's 10 seconds still ends it in the words the collision guard asks again after (#3673, #4785)", withConsumer, async ($, on) => {
  const w = world(on, { files: { [`${DIR}/o1.json`]: recOf('o1', { lastSeen: NOW - MIN }) } })
  await start($)
  const before = listingsOf(w)
  w.hangList(DIR)
  const pending = call($, 'list')
  await w.listHangReached
  await w.clock.advance(9_000)
  w.unhangList()
  expect(ids((JSON.parse(await pending) as Listed).open)).toEqual(['o1', 's1'])
  expect(listingsOf(w) - before).toBe(1)
})

const SLOW_FILES = { [`${DIR}/o1.json`]: recOf('o1', { lastSeen: NOW - MIN }), [`${DIR}/slow.json`]: recOf('slow', { lastSeen: NOW - MIN }) }

test('after a first listing failed, the reads have only what the second listing left of the one 8 seconds, counted from when the first was asked (#4785)', withConsumer, async ($, on) => {
  const w = world(on, { files: SLOW_FILES })
  await start($)
  w.failList(DIR, 'EIO: the disk did not answer')
  w.hangList(DIR)
  w.hang(`${DIR}/slow.json`)
  const pending = call($, 'list')
  await w.listHangReached
  await w.clock.advance(5_000)
  w.unhangList()
  await w.hangReached
  await w.clock.advance(3_001)
  w.unhang()
  expect(await pending).toMatch(/^list failed: session-registry read 2 of 3 session records within 8 seconds/)
})

test('after a first listing failed, a second that was slow and reads that finish inside the one 8 seconds still answer (#4785)', withConsumer, async ($, on) => {
  const w = world(on, { files: SLOW_FILES })
  await start($)
  w.failList(DIR, 'EIO: the disk did not answer')
  w.hangList(DIR)
  w.hang(`${DIR}/slow.json`)
  const pending = call($, 'list')
  await w.listHangReached
  await w.clock.advance(5_000)
  w.unhangList()
  await w.hangReached
  await w.clock.advance(2_999)
  w.unhang()
  expect(ids((JSON.parse(await pending) as Listed).open)).toEqual(['o1', 's1', 'slow'])
})

test('a first listing that took the whole 8 seconds to fail refuses at once with its reason, and the folder is not listed again (#4785)', withConsumer, async ($, on) => {
  const w = world(on, { files: SLOW_FILES })
  await start($)
  const before = listingsOf(w)
  const first = w.holdList(DIR, 'EIO: the disk did not answer')
  const pending = call($, 'list')
  await first.reached
  await w.clock.advance(8_000)
  first.release()
  expect(await pending).toBe(NO_TIME_LEFT)
  expect(listingsOf(w) - before).toBe(1)
})

test('a second listing that never answers is ended 8 seconds after the first was asked, however long the first took to fail (#4785)', withConsumer, async ($, on) => {
  const w = world(on, { files: SLOW_FILES })
  await start($)
  const first = w.holdList(DIR, 'EIO: the disk did not answer')
  const second = w.holdList(DIR)
  const pending = call($, 'list')
  await first.reached
  await w.clock.advance(3_000)
  first.release()
  await second.reached
  await w.clock.advance(5_001)
  second.release()
  expect(await pending).toBe(SECOND_TIMED_OUT)
})

const BEGAN = 'Thu Jan  1 00:10:00 1970'
const BEGAN_AGAIN = OWN_BEGAN
const processOf = (sessionId: string, over: Record<string, unknown> = {}) => JSON.stringify({ sessionId, procStart: 'Thu Jan 1 00:10:00 1970', kind: 'interactive', ...over })
const looksOf = (w: { lists: string[] }) => w.lists.filter(p => p === PROCESSES).length
const quietRecords = {
  [`${DIR}/brief.json`]: recOf('brief', { lastSeen: NOW - 30 * MIN }),
  [`${DIR}/long.json`]: recOf('long', { lastSeen: NOW - 2 * HOUR }),
  [`${DIR}/week.json`]: recOf('week', { lastSeen: NOW - 8 * DAY }),
}
const quietProcesses = { [`${PROCESSES}/41.json`]: processOf('brief'), [`${PROCESSES}/42.json`]: processOf('long'), [`${PROCESSES}/43.json`]: processOf('week') }
const whereIs = (w: { files: Record<string, string> }, id: string) =>
  `${DIR}/${id}.json` in w.files ? 'sessions' : Object.keys(w.files).some(p => p.startsWith(`${ARCH}/`) && p.endsWith(`/${id}.json`)) ? 'archive' : 'nowhere'

test('just after the Mac wakes, a session still running is listed open and its record is not archived, however long it slept (#5990)', withConsumer, async ($, on) => {
  const w = world(on, { files: { ...quietRecords, ...quietProcesses }, ps: { 41: BEGAN, 42: BEGAN, 43: BEGAN } })
  await start($)
  expect(['brief', 'long', 'week'].map(id => whereIs(w, id))).toEqual(['sessions', 'sessions', 'sessions'])
  const l = await listed($)
  expect(ids(l.open)).toEqual(['brief', 'long', 's1', 'week'])
  expect(ids(l.closed)).toEqual([])
  expect(l.unreadable).toEqual([])
})

test('a session found open by its running process has its transcript looked up like any other open one (#5990)', withConsumer, async ($, on) => {
  const transcript = `${'/Users'}/x/.claude/projects/-repo/brief.jsonl`
  world(on, { files: { ...quietRecords, ...quietProcesses, [transcript]: '{}' }, ps: { 41: BEGAN } })
  const brief = (await listed($)).open.find(r => r.sessionId === 'brief') as unknown as { transcriptPath: string | null } | undefined
  expect(brief?.transcriptPath).toBe(transcript)
})

for (const [what, files, ps] of [
  ['no process record', {}, {}],
  ['a process record whose process is gone', quietProcesses, {}],
  ['a process number now used by another program', quietProcesses, { 41: BEGAN_AGAIN, 42: BEGAN_AGAIN, 43: BEGAN_AGAIN }],
  ['a damaged process record whose process is gone', { [`${PROCESSES}/41.json`]: '{ half', [`${PROCESSES}/42.json`]: '{ half' }, {}],
] as const) {
  test(`a quiet session with ${what} is closed, and archived once an hour has passed, as before (#5990)`, withConsumer, async ($, on) => {
    const w = world(on, { files: { ...quietRecords, ...files }, ps })
    await start($)
    expect(whereIs(w, 'brief')).toBe('sessions')
    expect(whereIs(w, 'long')).toBe('archive')
    expect(whereIs(w, 'week')).toBe('nowhere')
    const l = await listed($)
    expect(ids(l.open)).toEqual(['s1'])
    expect(ids(l.closed)).toEqual(['brief'])
    expect(w.logs.filter(t => t.includes('process'))).toEqual([])
  })
}

test('a session that closed cleanly stays closed and is archived though its process still runs (#5990)', withConsumer, async ($, on) => {
  const w = world(on, {
    files: {
      [`${DIR}/brief.json`]: recOf('brief', { lastSeen: NOW - 30 * MIN, closedAt: NOW - 30 * MIN }),
      [`${DIR}/long.json`]: recOf('long', { lastSeen: NOW - 2 * HOUR, closedAt: NOW - 2 * HOUR }),
      ...quietProcesses,
    },
    ps: { 41: BEGAN, 42: BEGAN },
  })
  await start($)
  expect(whereIs(w, 'long')).toBe('archive')
  const l = await listed($)
  expect(ids(l.open)).toEqual(['s1'])
  expect(ids(l.closed)).toEqual(['brief'])
})

const running = { 41: BEGAN, 42: BEGAN, 43: BEGAN }
const TOLD = 'session-registry: which quiet sessions are still running could not be told'
for (const [what, over, why] of [
  ['a running process whose record is damaged', { files: { ...quietProcesses, [`${PROCESSES}/42.json`]: '{ half' }, ps: running }, '42.json names no session'],
  ['a running process whose record holds no session id', { files: { ...quietProcesses, [`${PROCESSES}/42.json`]: '{"procStart":"Thu Jan 1 00:10:00 1970"}' }, ps: running }, '42.json names no session'],
  ['a running process whose record cannot be read', { files: quietProcesses, ps: running, readFails: { [`${PROCESSES}/42.json`]: 'EIO: the disk did not answer' } }, '42.json could not be read'],
  ['a ps that fails', { files: quietProcesses, ps: { exitCode: 1, stdout: '' } }, 'ps did not say which processes run'],
  ['a ps that is refused', { files: quietProcesses, ps: { deny: 'ps did not answer within 5 seconds' } }, 'ps did not say which processes run'],
  ['a ps that answers without the one process that always runs', { files: quietProcesses, ps: { exitCode: 0, stdout: '' } }, 'ps did not say which processes run'],
] as const) {
  test(`with ${what}, no quiet session is archived or called closed, and the debug log says why once (#5990)`, withConsumer, async ($, on) => {
    const { files, ...rest } = over
    const w = world(on, { files: { ...quietRecords, ...files }, ...rest } as WorldOpts)
    await start($)
    expect(['brief', 'long', 'week'].map(id => whereIs(w, id))).toEqual(['sessions', 'sessions', 'sessions'])
    expect(ids((await listed($)).open)).toEqual(['brief', 'long', 's1', 'week'])
    const told = w.logs.filter(t => t.startsWith(TOLD))
    expect(told.length).toBe(1)
    expect(told[0]).toContain(why)
  })
}

test("with the folder of Claude Code's process records unreadable, no quiet session is archived or called closed, and one that closed cleanly still is (#5990)", withConsumer, async ($, on) => {
  const w = world(on, { files: { ...quietRecords, [`${DIR}/shut.json`]: recOf('shut', { closedAt: NOW - 2 * HOUR, lastSeen: NOW - 2 * HOUR }) } })
  w.failList(PROCESSES, 'ENOENT: no such folder', 'ENOENT: no such folder')
  await start($)
  expect(['brief', 'long', 'week', 'shut'].map(id => whereIs(w, id))).toEqual(['sessions', 'sessions', 'sessions', 'archive'])
  expect(ids((await listed($)).open)).toEqual(['brief', 'long', 's1', 'week'])
  expect(w.logs.filter(t => t.startsWith(TOLD) && t.includes(`${PROCESSES} could not be listed`)).length).toBe(1)
  expect(w.asksOfPs).toEqual([])
})

for (const [what, over, ps] of [
  ['its record names no start', { procStart: undefined }, running],
  ['its record names a start in no form known', { procStart: 1767000000 }, running],
  ['ps gives a start in no form known', {}, { 41: 'jeu. 1 janv. 00:10:00 1970', 42: 'jeu. 1 janv. 00:10:00 1970' }],
] as const) {
  test(`a session whose process runs is open and not archived where ${what} (#5990)`, withConsumer, async ($, on) => {
    const w = world(on, { files: { ...quietRecords, [`${PROCESSES}/41.json`]: processOf('brief', over), [`${PROCESSES}/42.json`]: processOf('long', over) }, ps })
    await start($)
    expect(whereIs(w, 'long')).toBe('sessions')
    expect(ids((await listed($)).open)).toEqual(['brief', 'long', 's1'])
  })
}

test('a process that ended between the listing and the read of its record leaves nothing in doubt (#5990)', withConsumer, async ($, on) => {
  const w = world(on, { files: { ...quietRecords, [`${PROCESSES}/42.json`]: processOf('long') }, ps: running })
  w.vanish(`${PROCESSES}/42.json`)
  await start($)
  expect(whereIs(w, 'long')).toBe('archive')
  expect(w.logs.filter(t => t.startsWith(TOLD))).toEqual([])
})

test('a look at the running processes that never answers holds a start no longer than its own limit, and archives no quiet session (#5990)', withConsumer, async ($, on) => {
  const w = world(on, { files: { ...quietRecords, ...quietProcesses }, ps: running })
  w.hangList(PROCESSES)
  const starting = start($)
  await w.listHangReached
  await w.clock.advance(5_001)
  await starting
  w.unhangList()
  expect(whereIs(w, 'long')).toBe('sessions')
  expect(w.logs.filter(t => t.startsWith(TOLD) && t.includes('no answer within 5 seconds')).length).toBe(1)
})

test('a ps that never answers is cut off before the look is, so the debug log says it was ps, also where the listing before it was slow (#5990)', withConsumer, async ($, on) => {
  let reached = (_limitMs: number) => undefined as void
  const limitOfPs = new Promise<number>(resolve => (reached = resolve))
  let cutOff = () => undefined as void
  const isCutOff = new Promise<void>(resolve => (cutOff = resolve))
  const hangs = (limitMs: number) => {
    reached(limitMs)
    return isCutOff
  }
  const w = world(on, { files: { ...quietRecords, ...quietProcesses }, ps: { hangs } })
  const listing = w.holdList(PROCESSES)
  const starting = start($)
  await listing.reached
  await w.clock.advance(900)
  listing.release()
  await w.clock.advance(await limitOfPs)
  cutOff()
  await starting
  expect(whereIs(w, 'long')).toBe('sessions')
  expect(w.logs.filter(t => t.startsWith(TOLD)).map(t => t.includes('ps did not say which processes run'))).toEqual([true])
})

const OWN_UNLOADED = { [`${DIR}/s1.json`]: QUIET_RECORD, [`${DIR}/slow.json`]: recOf('slow', { lastSeen: NOW - MIN }), [`${PROCESSES}/41.json`]: processOf('s1') }

test("a list from a mod loaded afresh has one 8 seconds for the look at its own quiet record and for its reads, so it refuses in its own words before Claude Code's 10 (#5990)", withConsumer, async ($, on) => {
  const w = world(on, { files: OWN_UNLOADED, ps: running })
  w.hangList(PROCESSES)
  w.hang(`${DIR}/slow.json`)
  const pending = call($, 'list')
  await w.listHangReached
  await w.clock.advance(5_001)
  await w.hangReached
  await w.clock.advance(3_000)
  w.unhang()
  expect(await pending).toMatch(/^list failed: session-registry read \d of 2 session records within 8 seconds/)
  w.unhangList()
})

test('a list from a mod loaded afresh whose look and reads end inside the one 8 seconds still answers (#5990)', withConsumer, async ($, on) => {
  const w = world(on, { files: OWN_UNLOADED, ps: running })
  w.hangList(PROCESSES)
  w.hang(`${DIR}/slow.json`)
  const pending = call($, 'list')
  await w.listHangReached
  await w.clock.advance(5_001)
  await w.hangReached
  await w.clock.advance(2_900)
  w.unhang()
  expect(ids((JSON.parse(await pending) as Listed).open)).toEqual(['s1', 'slow'])
  w.unhangList()
})

test('a list from a mod loaded afresh that cannot read its own record in 8 seconds says that is what it was waiting for (#5990)', withConsumer, async ($, on) => {
  const w = world(on, { files: OWN_UNLOADED, ps: running })
  w.hang(`${DIR}/s1.json`)
  const pending = call($, 'list')
  await w.hangReached
  await w.clock.advance(8_001)
  w.unhang()
  expect(await pending).toBe("list failed: session-registry could not go on with this session's own record within 8 seconds, so it gives no list")
})

test('a list cut off while it asks which quiet sessions still run says that is what it was waiting for (#5990)', withConsumer, async ($, on) => {
  const w = world(on, { files: { [`${DIR}/brief.json`]: quietRecords[`${DIR}/brief.json`] as string, ...quietProcesses }, ps: running })
  w.hang(`${DIR}/brief.json`)
  w.hangList(PROCESSES)
  const pending = call($, 'list')
  await w.hangReached
  await w.clock.advance(4_000)
  w.unhang()
  await w.listHangReached
  await w.clock.advance(4_001)
  expect(await pending).toBe('list failed: session-registry read all 1 session records but could not tell which quiet sessions are still running within 8 seconds')
  w.unhangList()
})

test('neither the cleanup at a start nor a list looks at the running processes while every open record was stamped within five minutes (#5990)', withConsumer, async ($, on) => {
  const files: Record<string, string> = { ...quietProcesses }
  for (let i = 0; i < 40; i++) files[`${DIR}/o${i}.json`] = recOf(`o${i}`, { lastSeen: NOW - 4 * MIN })
  for (let i = 0; i < 40; i++) files[`${DIR}/c${i}.json`] = recOf(`c${i}`, { closedAt: NOW - 2 * HOUR, lastSeen: NOW - 2 * HOUR })
  const w = world(on, { files, ps: running })
  await start($)
  await listed($)
  expect(looksOf(w)).toBe(0)
  expect(w.asksOfPs).toEqual([])
})

test('one ps answers for every quiet session at once, a list within the minute asks nothing again, and the beat never asks (#5990)', withConsumer, async ($, on) => {
  const files: Record<string, string> = {}
  const ps: Record<number, string> = {}
  for (let i = 0; i < 40; i++) {
    files[`${DIR}/q${i}.json`] = recOf(`q${i}`, { lastSeen: NOW - 2 * HOUR })
    files[`${PROCESSES}/${100 + i}.json`] = processOf(`q${i}`)
    ps[100 + i] = BEGAN
  }
  const w = world(on, { files, ps })
  await startHeadless($)
  for (let i = 0; i < 5; i++) expect((await listed($)).open.length).toBe(41)
  expect(looksOf(w)).toBe(1)
  expect(w.asksOfPs).toEqual([['/usr/bin/env', 'LC_ALL=C', 'TZ=UTC0', '/bin/ps', '-o', 'pid=,lstart=', '-p', ['1', ...Object.keys(ps), '40'].join(',')]])
  await w.clock.advance(3 * MIN)
  expect(looksOf(w)).toBe(1)
  await listed($)
  expect(looksOf(w)).toBe(2)
})

const sleeper: { name: string; register: Register } = {
  name: 'sleeper',
  register: on => {
    let sleptFor = 0
    on('command.run', { command: 'sleep-two-hours' }, async ($, e, next) => {
      sleptFor += 2 * 60 * 60_000
      return next(e)
    })
    on('clock.now',async ($, e, next) => ({ value: ((await next(e)) as unknown as { value: number }).value + sleptFor }) as never)
  },
}
test("a start fired again just after the Mac wakes goes on with this session's own record, which the module still holds (#5990)", { plugins: [secDefault, consumer, sleeper] }, async ($, on) => {
  const w = world(on)
  await start($)
  await call($, 'edit /repo/a.ts')
  await call($, 'extra job-1')
  await run($, 'sleep-two-hours')
  await start($)
  expect(w.own()).toMatchObject({ startedAt: 100 * MIN, lastSeen: 100 * MIN + 2 * HOUR, edits: ['/repo/a.ts'], extra: { jobs: ['job-1'] }, closedAt: null })
})

const OWN_QUIET = { [`${DIR}/s1.json`]: QUIET_RECORD }
test("a mod loaded afresh just after the Mac wakes goes on with this session's own quiet record, whose process has run since before its last stamp (#5990)", withConsumer, async ($, on) => {
  const w = world(on, { files: { ...OWN_QUIET, [`${PROCESSES}/41.json`]: processOf('s1') }, ps: running })
  await start($)
  expect(w.own()).toMatchObject({ startedAt: 80 * MIN, lastSeen: 100 * MIN, edits: ['/repo/old.ts'] })
})

test('a session resumed after a crash, whose process began after the last stamp, still starts a record of its own (#5990, #1703)', withConsumer, async ($, on) => {
  const w = world(on, { files: { ...OWN_QUIET, [`${PROCESSES}/41.json`]: processOf('s1', { procStart: BEGAN_AGAIN }) }, ps: { 41: BEGAN_AGAIN } })
  await start($)
  expect(w.own()).toMatchObject({ startedAt: 100 * MIN, edits: [] })
})

test('a session resumed over an hour after a crash has the crashed record archived before its own is made, never written over (#5990)', withConsumer, async ($, on) => {
  const crashed = recOf('s1', { lastSeen: NOW - 2 * HOUR, edits: ['/repo/old.ts'] })
  const w = world(on, { files: { [`${DIR}/s1.json`]: crashed, [`${PROCESSES}/41.json`]: processOf('s1', { procStart: BEGAN_AGAIN }) }, ps: { 41: BEGAN_AGAIN } })
  await start($)
  expect(w.files[`${ARCH}/1969-12-31/s1.json`]).toBe(crashed)
  expect(w.own()).toMatchObject({ startedAt: 100 * MIN, edits: [] })
})

test("a call to a mod whose start failed just after the Mac wakes goes on with this session's own quiet record (#5990, #4476)", withConsumer, async ($, on) => {
  let id = noId
  const w = world(on, { files: { ...OWN_QUIET, [`${PROCESSES}/41.json`]: processOf('s1') }, id: () => id(), ps: running })
  await tried($)
  id = () => 's1'
  await call($, 'edit /repo/b.ts')
  expect(w.own()).toMatchObject({ startedAt: 80 * MIN, edits: ['/repo/old.ts', '/repo/b.ts'] })
})

test("this session's own quiet record is not written over while what is running cannot be read (#5990)", withConsumer, async ($, on) => {
  const w = world(on, { files: { ...OWN_QUIET, [`${PROCESSES}/41.json`]: '{ half' }, ps: running, isUnrecorded: true })
  await start($)
  expect(w.own()).toMatchObject({ startedAt: 80 * MIN, edits: ['/repo/old.ts'] })
  const told = w.logs.filter(t => t.startsWith(TOLD))
  expect(told.length).toBe(1)
  expect(told[0]).toContain('41.json names no session')
})

for (const [what, files, why] of [
  ['there and empty', {}, 'name no running process for session s1, which is the one asking'],
  ['holding only names the registry does not know', { [`${PROCESSES}/s1.json`]: processOf('s1'), [`${PROCESSES}/41.0a1b.key`]: '0a1b' }, 'name no running process for session s1, which is the one asking'],
  ["holding another session's record and not this one's", { [`${PROCESSES}/41.json`]: processOf('older') }, 'name no running process for session s1, which is the one asking'],
] as const) {
  test(`with the folder of Claude Code's process records ${what}, no quiet session is archived or called closed, and the debug log says why once (#6115)`, withConsumer, async ($, on) => {
    const w = world(on, { files: { ...quietRecords, [`${DIR}/shut.json`]: recOf('shut', { closedAt: NOW - 2 * HOUR, lastSeen: NOW - 2 * HOUR }), ...files }, ps: running, isUnrecorded: true })
    await start($)
    expect(['brief', 'long', 'week', 'shut'].map(id => whereIs(w, id))).toEqual(['sessions', 'sessions', 'sessions', 'archive'])
    expect(ids((await listed($)).open)).toEqual(['brief', 'long', 's1', 'week'])
    const told = w.logs.filter(t => t.startsWith(TOLD))
    expect(told.length).toBe(1)
    expect(told[0]).toContain(why)
  })
}

test('a session stamped just now that no process record names leaves the quiet ones in doubt, at a start and in a list (#6115)', withConsumer, async ($, on) => {
  const w = world(on, { files: { ...quietRecords, [`${DIR}/newer.json`]: recOf('newer', { lastSeen: NOW - MIN }) } })
  await start($)
  expect(whereIs(w, 'long')).toBe('sessions')
  expect(ids((await listed($)).open)).toEqual(['brief', 'long', 'newer', 's1', 'week'])
  expect(w.logs.filter(t => t.startsWith(TOLD) && t.includes('for session newer, which the session registry saw within the last 5 minutes')).length).toBe(1)
})

test("this session's own quiet record is not written over while no process record names it (#6115)", withConsumer, async ($, on) => {
  const w = world(on, { files: OWN_QUIET, isUnrecorded: true })
  await start($)
  expect(w.own()).toMatchObject({ startedAt: 80 * MIN, edits: ['/repo/old.ts'] })
})

test('a session begun since the last look is looked for again, never read as unrecorded from what was remembered (#6115)', withConsumer, async ($, on) => {
  const w = world(on, { files: quietRecords, ps: running })
  await start($)
  expect(ids((await listed($)).closed)).toEqual(['brief'])
  expect(looksOf(w)).toBe(1)
  w.touch(`${DIR}/newer.json`, recOf('newer', { lastSeen: NOW }))
  w.touch(`${PROCESSES}/41.json`, processOf('newer'))
  const l = await listed($)
  expect(ids(l.open)).toEqual(['newer', 's1'])
  expect(ids(l.closed)).toEqual(['brief'])
  expect(looksOf(w)).toBe(2)
})

const UNRECORDED = "Claude Code's own records of running sessions do not show this one"
for (const [what, files, why] of [
  ['the folder of them is empty', {}, `${PROCESSES} holds no file named for a process number`],
  ['they name only other sessions', { [`${PROCESSES}/41.json`]: processOf('older') }, `none of the 1 in ${PROCESSES} names it with its process running`],
  ['they hold the session under another key', { [`${PROCESSES}/41.json`]: '{"session":"s1"}' }, `${PROCESSES}/41.json names no session`],
] as const) {
  test(`a session Claude Code's process records do not show says so in the transcript, once, two minutes after it starts, where ${what} (#6115)`, withConsumer, async ($, on) => {
    const w = world(on, { files, ps: running, isUnrecorded: true })
    await start($)
    await w.clock.advance(MIN + 1)
    expect(w.transcript).toEqual([])
    await w.clock.advance(MIN + 1)
    expect(w.transcript.length).toBe(1)
    expect(w.transcript[0]).toContain(UNRECORDED)
    expect(w.transcript[0]).toContain(why)
    await start($)
    await w.clock.advance(10 * MIN)
    expect(w.transcript.length).toBe(1)
  })
}

test("a session its process records do not show says so even where that it was said cannot be saved, and the failed save is logged as one (#6115)", withConsumer, async ($, on) => {
  let isFull = false
  const w = world(on, { isUnrecorded: true, writeFails: () => isFull })
  await start($)
  isFull = true
  await w.clock.advance(2 * MIN + 1)
  expect(w.transcript.length).toBe(1)
  expect(w.transcript[0]).toContain(UNRECORDED)
  expect(w.logs.filter(l => l.includes('could not be saved')).length).toBe(1)
  expect(w.logs.filter(l => l.includes('could not be asked'))).toEqual([])
})

test("a mod loaded afresh in a session that has said Claude Code's records do not show it does not say it again (#6115)", withConsumer, async ($, on) => {
  const said = recOf('s1', { lastSeen: NOW - MIN, extra: { 'session-registry': { saidUnrecorded: true } } })
  const w = world(on, { files: { [`${DIR}/s1.json`]: said }, isUnrecorded: true })
  await start($)
  await w.clock.advance(5 * MIN)
  expect(w.transcript).toEqual([])
})

test("a look that throws between two that find this session unrecorded is logged and does not keep the line back (#6115)", withConsumer, async ($, on) => {
  let id = () => 's1'
  const w = world(on, { isUnrecorded: true, id: () => id() })
  await start($)
  await w.clock.advance(MIN + 1)
  id = noId
  await w.clock.advance(MIN)
  expect(w.logs.filter(l => l.includes('could not be asked')).length).toBe(1)
  expect(w.transcript).toEqual([])
  id = () => 's1'
  await w.clock.advance(MIN)
  expect(w.transcript.length).toBe(1)
  expect(w.transcript[0]).toContain(UNRECORDED)
})

test("a look that throws every time is made five times and no more, and says nothing in the transcript (#6115)", withConsumer, async ($, on) => {
  let id = () => 's1'
  const w = world(on, { isUnrecorded: true, id: () => id() })
  await start($)
  id = noId
  await w.clock.advance(10 * MIN)
  expect(w.logs.filter(l => l.includes('could not be asked')).length).toBe(5)
  expect(w.transcript).toEqual([])
})

test("a session whose process record is there says nothing, and one written a minute late says nothing either (#6115)", withConsumer, async ($, on) => {
  const w = world(on, { isUnrecorded: true, ps: running })
  await start($)
  await w.clock.advance(MIN + 1)
  expect(looksOf(w)).toBe(1)
  w.touch(`${PROCESSES}/41.json`, processOf('s1'))
  await w.clock.advance(10 * MIN)
  expect(looksOf(w)).toBe(2)
  expect(w.transcript).toEqual([])
})

test("a session whose process record is there is looked for once and says nothing (#6115)", withConsumer, async ($, on) => {
  const w = world(on)
  await start($)
  await w.clock.advance(10 * MIN)
  expect(looksOf(w)).toBe(1)
  expect(w.transcript).toEqual([])
})

test("a headless session never looks for its own process record, since nobody reads what it would say (#6115)", withConsumer, async ($, on) => {
  const w = world(on, { isUnrecorded: true })
  await startHeadless($)
  await w.clock.advance(10 * MIN)
  expect(looksOf(w)).toBe(0)
  expect(w.transcript).toEqual([])
})

test("a look for this session's own process record that could not be made says nothing in the transcript (#6115)", withConsumer, async ($, on) => {
  const w = world(on, { files: { [`${PROCESSES}/41.json`]: processOf('older') }, ps: { exitCode: 1, stdout: '' }, isUnrecorded: true })
  await start($)
  await w.clock.advance(10 * MIN)
  expect(looksOf(w)).toBe(5)
  expect(w.transcript).toEqual([])
})

const FOLDER_GONE = `Claude Code's folder of records of running sessions, ${PROCESSES}, is not there`
type LookFinds = 'gone' | 'not in it' | 'there' | 'no ps' | 'EIO: the disk did not answer' | 'EACCES' | 'ENOTDIR'
const FAR_PAST_LAST_LOOK = 10 * MIN
for (const [what, finds, said] of [
  ['is gone at both of the first two looks', ['gone', 'gone'], { at: 2, line: FOLDER_GONE }],
  ['is gone at one look and back at the next', ['gone', 'there'], null],
  ['is gone at one look and the four after it fail', ['gone', 'EIO: the disk did not answer', 'no ps', 'EIO: the disk did not answer', 'no ps'], null],
  ['is gone at two looks with a failed one between', ['gone', 'EIO: the disk did not answer', 'gone'], { at: 3, line: FOLDER_GONE }],
  ['is gone at two looks with one between that ps did not answer', ['gone', 'no ps', 'gone'], { at: 3, line: FOLDER_GONE }],
  ['is there without the session at one look and gone at the next two', ['not in it', 'gone', 'gone'], { at: 3, line: FOLDER_GONE }],
  ['is gone at one look and there without the session at the next two', ['gone', 'not in it', 'not in it'], { at: 3, line: UNRECORDED }],
  ['is there without the session, then gone, then there with it', ['not in it', 'gone', 'there'], null],
  ['may not be read at any look', ['EACCES', 'EACCES', 'EACCES', 'EACCES', 'EACCES'], null],
  ['is a file at every look', ['ENOTDIR', 'ENOTDIR', 'ENOTDIR', 'ENOTDIR', 'ENOTDIR'], null],
] as [string, LookFinds[], { at: number; line: string } | null][]) {
  test(`what a session says at its start where Claude Code's folder of process records ${what} (#6157)`, withConsumer, async ($, on) => {
    const opts: WorldOpts = { isUnrecorded: true, ps: running }
    const w = world(on, opts)
    await start($)
    await w.clock.advance(1)
    const linesAfterEachLook: number[] = []
    for (const found of finds) {
      delete w.files[`${PROCESSES}/41.json`]
      opts.ps = found === 'no ps' ? { exitCode: 1, stdout: '' } : running
      if (found === 'there') w.touch(`${PROCESSES}/41.json`, processOf('s1'))
      else if (found === 'no ps') w.touch(`${PROCESSES}/41.json`, processOf('older'))
      else if (found === 'gone') w.failList(PROCESSES, 'ENOENT')
      else if (found !== 'not in it') w.failList(PROCESSES, found)
      await w.clock.advance(MIN)
      linesAfterEachLook.push(w.transcript.length)
    }
    await w.clock.advance(FAR_PAST_LAST_LOOK)
    expect(linesAfterEachLook).toEqual(finds.map((_, i) => (said !== null && i + 1 >= said.at ? 1 : 0)))
    expect(w.transcript.length).toBe(said === null ? 0 : 1)
    if (said !== null) expect(w.transcript[0]).toContain(said.line)
    expect(looksOf(w)).toBe(finds.length)
  })
}

test("a session that said Claude Code's folder of process records is gone names what follows and what to do, and does not say it again when its start fires again (#6157)", withConsumer, async ($, on) => {
  const w = world(on, { isUnrecorded: true })
  w.failList(PROCESSES, ...Array<string>(20).fill('ENOENT'))
  await start($)
  await w.clock.advance(FAR_PAST_LAST_LOOK)
  expect(w.transcript.length).toBe(1)
  expect(w.transcript[0]).toContain('sleep mode hands out no new issues')
  expect(w.transcript[0]).toContain('If the next new session says this too, ask it to file an issue on claude-config.')
  expect(w.own()).toMatchObject({ extra: { 'session-registry': { saidUnrecorded: true } } })
  await start($)
  await w.clock.advance(FAR_PAST_LAST_LOOK)
  expect(w.transcript.length).toBe(1)
  expect(looksOf(w)).toBe(2)
})

test("a mod loaded afresh in a session that has said its line does not say Claude Code's folder of process records is gone (#6157)", withConsumer, async ($, on) => {
  const said = recOf('s1', { lastSeen: NOW - MIN, extra: { 'session-registry': { saidUnrecorded: true } } })
  const w = world(on, { files: { [`${DIR}/s1.json`]: said }, isUnrecorded: true })
  w.failList(PROCESSES, ...Array<string>(20).fill('ENOENT'))
  await start($)
  await w.clock.advance(FAR_PAST_LAST_LOOK)
  expect(looksOf(w)).toBe(2)
  expect(w.transcript).toEqual([])
})

test("a headless session says nothing where Claude Code's folder of process records is gone (#6157)", withConsumer, async ($, on) => {
  const w = world(on, { isUnrecorded: true })
  w.failList(PROCESSES, ...Array<string>(20).fill('ENOENT'))
  await startHeadless($)
  await w.clock.advance(FAR_PAST_LAST_LOOK)
  expect(looksOf(w)).toBe(0)
  expect(w.transcript).toEqual([])
})

test("a look that fails between two that find this session unrecorded does not keep the line back (#6115)", withConsumer, async ($, on) => {
  const w = world(on, { isUnrecorded: true })
  await start($)
  await w.clock.advance(MIN + 1)
  w.failList(PROCESSES, 'EIO: the disk did not answer')
  await w.clock.advance(MIN)
  expect(w.transcript).toEqual([])
  await w.clock.advance(MIN)
  expect(w.transcript.length).toBe(1)
})
