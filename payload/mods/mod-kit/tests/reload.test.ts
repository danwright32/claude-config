import { expect, mock } from 'claude-code/testing'
import { test } from './hang-ceiling.ts'
import type { On, Register } from 'claude-code'

// #960, measured 2026-10-08 with throwaway mods in a session this suite never touches: when one
// delivery changes mod-kit AND a mod that starts using something mod-kit only now provides (the
// steps card hooking modkit.press, #946), an open session reloads the changed mods dependents first.
// That mod is then built against the mod-kit still loaded, which lacks the new member, so Claude Code
// unloads it (its tools go, "MCP server removed from the configuration") while its notice says "the
// previous version stays loaded". Nothing retries it once mod-kit has reloaded. A busy session
// reloads the whole delivery at its turn's end in that same order, so writing mod-kit first does not
// help. A save to the mod's folder after mod-kit has reloaded loads it again, and that is what
// mod-kit does here, from its own reload: it touches every mod that depends on it and changed since
// mod-kit last started in this session.

const T0 = 1_791_000_000_000
const MIN = 60_000

type Mod = { deps?: string[]; mtimeMs: number; manifest?: string; touchedAt?: number; noHooks?: boolean; noManifest?: boolean; manifestUnreadable?: boolean; nestedMs?: number; hooksUnreadable?: boolean; rootUnreadable?: boolean; size?: number; isSplit?: boolean; testMs?: number; generatedMs?: number }

// The mods folder beneath mod-kit: each mod's manifest and its files' times, wherever the folder is.
const world = (on: On, init: { mods: Record<string, Mod>; touchFails?: string[]; homeUnreadable?: boolean; duringTouch?: (name: string, now: number) => void }) => {
  const mods = init.mods
  const touched: string[] = []
  const argv: string[][] = []
  const reads: string[] = []
  const logs: string[] = []
  const clock = mock.clock(on, { now: T0 })
  let disk = 0
  const modOf = (path: string) => {
    const parts = path.split('/')
    const at = parts.findIndex(p => p in mods)
    return at < 0 ? undefined : { name: parts[at] as string, rest: parts.slice(at + 1).join('/') }
  }
  on('fs.list', ($, e) => {
    const m = modOf(e.path)
    if (!m) {
      if (init.homeUnreadable) throw new Error(`EACCES: permission denied, scandir '${e.path}'`)
      // The folder holding every mod: one directory per mod, and a stray file beside them.
      return { value: [...Object.keys(mods).map(name => ({ name, kind: 'dir' as const, size: 0, mtimeMs: 0, isLink: false })), { name: 'account-room-nicknames.json', kind: 'file' as const, size: 1, mtimeMs: T0 + 9 * MIN, isLink: false }] } as never
    }
    const mod = mods[m.name] as Mod
    const file = (name: string, mtimeMs: number) => ({ name, kind: 'file' as const, size: 1, mtimeMs, isLink: false })
    const dir = (name: string) => ({ name, kind: 'dir' as const, size: 0, mtimeMs: 0, isLink: false })
    if (m.rest === '' && mod.rootUnreadable) throw new Error(`EACCES: permission denied, scandir '${e.path}'`)
    if (m.rest === '') return { value: [dir('.claude-plugin'), dir('hooks'), dir('tests')] } as never
    if (m.rest === 'tests') return { value: [file('register.test.ts', mod.testMs ?? T0 - 99 * MIN)] } as never
    if (m.rest === '.claude-plugin/types') return { value: [file('index.d.ts', mod.generatedMs ?? T0 - 99 * MIN)] } as never
    if (m.rest === '.claude-plugin') return { value: [{ name: 'plugin.json', kind: 'file', size: 1, mtimeMs: mod.touchedAt ?? mod.mtimeMs, isLink: false }, { name: 'types', kind: 'dir', size: 0, mtimeMs: 0, isLink: false }] } as never
    if (m.rest === 'hooks' && mod.hooksUnreadable) throw new Error(`EACCES: permission denied, scandir '${e.path}'`)
    if (m.rest === 'hooks' && mod.noHooks) throw new Error(`ENOENT: no such file or directory, scandir '${e.path}'`)
    // A module may keep code in a folder of its own beneath hooks (#966): lib/, with one file.
    const lib = mod.nestedMs === undefined ? [] : [{ name: 'lib', kind: 'dir', size: 0, mtimeMs: 0, isLink: false }]
    if (m.rest === 'hooks') return { value: [{ name: 'hooks.json', kind: 'file', size: 1, mtimeMs: T0 - 99 * MIN, isLink: false }, { name: 'register.ts', kind: 'file', size: mod.size ?? 1, mtimeMs: mod.mtimeMs, isLink: false }, ...(mod.isSplit ? [file('parts.ts', T0 - 99 * MIN)] : []), ...lib] } as never
    if (m.rest === 'hooks/lib' && mod.nestedMs !== undefined) return { value: [{ name: 'parts.ts', kind: 'file', size: 1, mtimeMs: mod.nestedMs, isLink: false }] } as never
    throw new Error(`ENOENT: ${e.path}`)
  })
  on('fs.exists', ($, e) => {
    const m = modOf(e.path)
    const mod = m && (mods[m.name] as Mod)
    return { value: !!mod && !(m.rest === 'hooks' && mod.noHooks) && !(m.rest === '.claude-plugin/plugin.json' && mod.noManifest) } as never
  })
  on('fs.stat', ($, e) => {
    const m = modOf(e.path)
    const mod = m && (mods[m.name] as Mod)
    if (!mod || m.rest !== '.claude-plugin/plugin.json' || mod.noManifest) throw new Error(`ENOENT: ${e.path}`)
    return { value: { kind: 'file', size: 1, mtimeMs: mod.touchedAt ?? mod.mtimeMs, isLink: false } } as never
  })
  on('fs.read', ($, e) => {
    const m = modOf(e.path)
    if (!m || m.rest !== '.claude-plugin/plugin.json') throw new Error(`ENOENT: ${e.path}`)
    reads.push(m.name)
    const mod = mods[m.name] as Mod
    if (mod.noManifest) throw new Error(`ENOENT: ${e.path}`)
    if (mod.manifestUnreadable) throw new Error(`EACCES: permission denied, open '${e.path}'`)
    return { value: mod.manifest ?? JSON.stringify({ name: m.name, version: '0.1.0', ...(mod.deps ? { dependencies: mod.deps } : {}) }) } as never
  })
  on('process.run', async ($, e) => {
    const r = (exitCode: number, stderr = '') => ({ value: { exitCode, stdout: '', stderr, isStdoutTruncated: false, isStderrTruncated: false } })
    argv.push([...e.argv])
    if (e.argv[0] !== 'touch') return r(1, 'unexpected')
    const path = e.argv[e.argv.length - 1] as string
    if (init.touchFails?.some(name => path.includes(`/${name}/`))) return r(1, `touch: ${path}: Permission denied`)
    touched.push(path)
    // A touch takes a few milliseconds and stamps the manifest with the time it ran, after mod-kit
    // read the clock at its start: the mocked clock stands still unless moved, the disk's does not.
    // The disk's time is kept apart rather than moving the mocked clock, which a touch made from a
    // timer (a turn's look, #966) cannot move from inside the advance that runs it.
    disk = Math.max(disk, clock.now()) + 5
    const m = modOf(path)
    if (m) (mods[m.name] as Mod).touchedAt = disk
    if (m) init.duringTouch?.(m.name, disk)
    return r(0)
  })
  on('ui.log', ($, e) => {
    logs.push(String((e as { text?: string }).text))
    return { value: undefined } as never
  })
  on('command.register', ($, e) => ({ value: { command: e.name } }) as never)
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  on('turn.start', ($, e) => ({ turnId: e.turnId }))
  // Which of the mods a touch reached, by name, each time one did.
  const reached = () => touched.map(p => modOf(p)?.name + ':' + modOf(p)?.rest)
  return { mods, touched, argv, reads, reached, logs, clock }
}

type Starter = { session: { start: (e: never) => Promise<unknown> } }
const start = ($: unknown) => ($ as Starter).session.start({ cwd: '/repo', surface: 'terminal', isInteractive: true } as never)
const reload = ($: unknown, w: { mods: Record<string, Mod>; clock: { now: () => number } }) => {
  ;(w.mods['mod-kit'] as Mod).mtimeMs = w.clock.now()
  return start($)
}
type Turner = { turn: { start: (e: { text: string; turnId: string }) => Promise<unknown> } }
let turns = 0
// A turn begins, and what it set going after it began is let run (the clock does not move).
const turn = async ($: unknown, clock: { settle: () => Promise<void> }) => {
  turns += 1
  const r = await ($ as Turner).turn.start({ text: 'go on', turnId: `t${turns}` })
  await clock.settle()
  return r
}

// The delivery of #946: mod-kit and the steps card changed together, minutes after the session began.
const delivery = (): Record<string, Mod> => ({
  'mod-kit': { mtimeMs: T0 + 5 * MIN },
  'manual-steps': { deps: ['mod-kit'], mtimeMs: T0 + 5 * MIN },
  'is-it-live': { deps: ['mod-kit'], mtimeMs: T0 - 60 * MIN },
  'session-registry': { mtimeMs: T0 + 5 * MIN },
  'goal-tracker': { deps: ['session-registry'], mtimeMs: T0 + 5 * MIN },
})

test("mod-kit's reload makes a mod that depends on it and changed since its last start load again", async ($, on) => {
  const w = world(on, { mods: delivery() })
  await start($)
  await w.clock.advance(10 * MIN)
  await reload($, w)
  // Exactly once, and only the steps card: is-it-live has not changed since mod-kit started, and
  // goal-tracker depends on another mod, so neither is reloaded for nothing.
  expect(w.reached()).toEqual(['manual-steps:.claude-plugin/plugin.json'])
  // A touch that changes only the time, so the sync sees no difference to carry and nothing a
  // delivery just wrote can be overwritten with an older copy.
  expect(w.touched.every(p => p.endsWith('/manual-steps/.claude-plugin/plugin.json'))).toBe(true)
})

test('the touch is a time change alone, never a rewrite of the file', async ($, on) => {
  const w = world(on, { mods: delivery() })
  await start($)
  await w.clock.advance(10 * MIN)
  await reload($, w)
  expect(w.argv.length).toBe(1)
  expect(w.argv[0]?.slice(0, 2)).toEqual(['touch', '-c'])
})

test("the session's own start loads every mod as it is on disk, so it touches nothing", async ($, on) => {
  const w = world(on, { mods: delivery() })
  await w.clock.advance(10 * MIN)
  await start($)
  expect(w.touched).toEqual([])
})

test('a second reload with nothing new since the first touches nothing more', async ($, on) => {
  const w = world(on, { mods: delivery() })
  await start($)
  await w.clock.advance(10 * MIN)
  await reload($, w)
  await w.clock.advance(10 * MIN)
  await reload($, w)
  expect(w.reached()).toEqual(['manual-steps:.claude-plugin/plugin.json'])
})

test('a touch that fails is said, naming the mod and that a new session brings it back, and the rest are still touched', async ($, on) => {
  const mods = { ...delivery(), handoff: { deps: ['mod-kit'], mtimeMs: T0 + 5 * MIN } }
  const w = world(on, { mods, touchFails: ['manual-steps'] })
  await start($)
  await w.clock.advance(10 * MIN)
  await reload($, w)
  expect(w.reached()).toEqual(['handoff:.claude-plugin/plugin.json'])
  const said = w.logs.filter(l => l.includes('manual-steps'))
  expect(said.length).toBe(1)
  expect(said[0]).toContain('Permission denied')
  expect(said[0]).toContain('new session')
})

test("a mod whose manifest cannot be read is said and skipped, and the session's start still completes", async ($, on) => {
  const mods = { ...delivery(), 'half-written': { deps: ['mod-kit'], mtimeMs: T0 + 5 * MIN, manifest: '{ "name": "half-wr' } }
  const w = world(on, { mods })
  await start($)
  await w.clock.advance(10 * MIN)
  const r = (await reload($, w)) as { cwd?: string }
  expect(r.cwd).toBe('/repo')
  expect(w.reached()).toEqual(['manual-steps:.claude-plugin/plugin.json'])
  expect(w.logs.filter(l => l.includes('half-written')).length).toBe(1)
})

test('a mods folder that cannot be listed is said, and the start still completes', async ($, on) => {
  const w = world(on, { mods: delivery(), homeUnreadable: true })
  await start($)
  await w.clock.advance(10 * MIN)
  const r = (await reload($, w)) as { cwd?: string }
  expect(r.cwd).toBe('/repo')
  expect(w.touched).toEqual([])
  // The kit turns a throwing answer into a missing one, so the reason it gives is its own.
  expect(w.logs.filter(l => l.includes('mods folder') && l.includes('could not be read') && l.includes('new session')).length).toBe(1)
})

// #967 review: a mod whose touch failed, or that went unexamined because the folder could not be
// listed, is still unloaded, so the next reload must try it again rather than count it as done.
test('a mod whose touch failed is tried again at the next reload', async ($, on) => {
  const init = { mods: delivery(), touchFails: ['manual-steps'] }
  const w = world(on, init)
  await start($)
  await w.clock.advance(10 * MIN)
  await reload($, w)
  expect(w.reached()).toEqual([])
  init.touchFails = []
  await w.clock.advance(10 * MIN)
  await reload($, w)
  expect(w.reached()).toEqual(['manual-steps:.claude-plugin/plugin.json'])
})

test('a mods folder that could not be listed is listed again at the next reload', async ($, on) => {
  const init = { mods: delivery(), homeUnreadable: true }
  const w = world(on, init)
  await start($)
  await w.clock.advance(10 * MIN)
  await reload($, w)
  expect(w.reached()).toEqual([])
  init.homeUnreadable = false
  await w.clock.advance(10 * MIN)
  await reload($, w)
  expect(w.reached()).toEqual(['manual-steps:.claude-plugin/plugin.json'])
})

// #967 review, second round: one mod that keeps failing must not make the others' own touches
// read as changes at every later reload, and a dependent with no hooks folder has no module, so no
// tools to lose: it is passed over, not counted as a failure.
test('while one mod keeps failing, a mod touched at one reload is not touched again at the next', async ($, on) => {
  const mods = { ...delivery(), handoff: { deps: ['mod-kit'], mtimeMs: T0 + 5 * MIN } }
  const w = world(on, { mods, touchFails: ['handoff'] })
  await start($)
  for (let i = 0; i < 3; i++) {
    await w.clock.advance(10 * MIN)
    await reload($, w)
  }
  expect(w.reached()).toEqual(['manual-steps:.claude-plugin/plugin.json'])
  // The failing one is still tried, and said, at every reload.
  expect(w.logs.filter(l => l.includes('handoff')).length).toBe(3)
})

test('a dependent with no hooks folder is passed over without a failure, and holds nothing back', async ($, on) => {
  const mods = { ...delivery(), 'no-hooks': { deps: ['mod-kit'], mtimeMs: T0 + 5 * MIN, noHooks: true } }
  const w = world(on, { mods })
  await start($)
  await w.clock.advance(10 * MIN)
  await reload($, w)
  await w.clock.advance(10 * MIN)
  await reload($, w)
  expect(w.reached()).toEqual(['manual-steps:.claude-plugin/plugin.json'])
  expect(w.logs.filter(l => l.includes('no-hooks'))).toEqual([])
})

// #967 review, third round. A manifest that is there but cannot be read is a mod that may be
// unloaded, not a folder that is no mod: it is said and asked again. And a delivery landing while a
// reload is still asking must not be lost: the next reload compares against the time the pass began.
test('a manifest that is there but cannot be read is said and asked again; a folder with none stays silent', async ($, on) => {
  const mods = { ...delivery(), locked: { deps: ['mod-kit'], mtimeMs: T0 + 5 * MIN, manifestUnreadable: true }, 'not-a-mod': { mtimeMs: T0 + 5 * MIN, noManifest: true } }
  const w = world(on, { mods })
  await start($)
  await w.clock.advance(10 * MIN)
  await reload($, w)
  // The kit turns a throwing answer into a missing one, so the reason in the line is its own.
  // #977 review: the line says what was measured, that the manifest could not be read, and claims
  // no reload or ask that did not happen.
  const lockedSaid = w.logs.filter(l => l.includes('locked'))
  expect(lockedSaid.length).toBe(1)
  expect(lockedSaid[0]).toContain("locked's manifest could not be read")
  expect(lockedSaid[0]).not.toContain('could not be asked')
  expect(w.logs.filter(l => l.includes('not-a-mod'))).toEqual([])
  ;(mods.locked as Mod).manifestUnreadable = false
  await w.clock.advance(10 * MIN)
  await reload($, w)
  expect(w.reached()).toEqual(['manual-steps:.claude-plugin/plugin.json', 'locked:.claude-plugin/plugin.json'])
})

test('a delivery that lands while a reload is asking is still asked about at the next reload', async ($, on) => {
  const mods: Record<string, Mod> = { 'a-steps': { deps: ['mod-kit'], mtimeMs: T0 - 60 * MIN }, ...delivery() }
  // a-steps is looked at first and is unchanged; while manual-steps is being touched, a delivery
  // writes a-steps' module.
  const w = world(on, { mods, duringTouch: (name, now) => { if (name === 'manual-steps') (mods['a-steps'] as Mod).mtimeMs = now } })
  await start($)
  await w.clock.advance(10 * MIN)
  await reload($, w)
  expect(w.reached()).toEqual(['manual-steps:.claude-plugin/plugin.json'])
  await w.clock.advance(10 * MIN)
  await reload($, w)
  expect(w.reached()).toEqual(['manual-steps:.claude-plugin/plugin.json', 'a-steps:.claude-plugin/plugin.json'])
})

// #967 review: a module may keep code beneath hooks in a folder of its own, and a change there is a
// change to the mod.
test('a change only in a folder beneath hooks counts as the mod changing', async ($, on) => {
  const mods = { ...delivery(), 'deep-mod': { deps: ['mod-kit'], mtimeMs: T0 - 60 * MIN, nestedMs: T0 + 5 * MIN } }
  const w = world(on, { mods })
  await start($)
  await w.clock.advance(10 * MIN)
  await reload($, w)
  expect(w.reached()).toEqual(['manual-steps:.claude-plugin/plugin.json', 'deep-mod:.claude-plugin/plugin.json'])
})

// #966, measured 2026-10-08 (2.1.295) with throwaway mods in a session of their own: the same loss
// happens to a mod that depends on a provider other than mod-kit (prov, the shape of
// session-registry, and pdep depending on it alone, goal-tracker's shape). pdep was unloaded, prov
// reloaded, and nothing raised mod-kit's session.start, so nothing asked pdep again, even after a
// turn. Another provider cannot be watched reloading, so mod-kit looks at each turn's start: a
// provider whose files changed since the last look has reloaded by then (a busy session reloads at
// its turn's end, an idle one at once), and its dependents that changed with it are asked again.
test("at a turn's start, a provider other than mod-kit that changed has its dependents that changed with it load again", async ($, on) => {
  const w = world(on, { mods: delivery() })
  await start($)
  await w.clock.advance(10 * MIN)
  await turn($, w.clock)
  // goal-tracker depends on session-registry, which changed. manual-steps depends on mod-kit, which
  // did not reload here (its own reload asks for its dependents at once), and is-it-live is unchanged.
  expect(w.reached()).toEqual(['goal-tracker:.claude-plugin/plugin.json'])
  expect(w.argv.every(a => a[0] === 'touch' && a[1] === '-c')).toBe(true)
})

test("the look at a turn's start runs after the turn has begun, so it never holds the turn back", async ($, on) => {
  const w = world(on, { mods: delivery() })
  await start($)
  await w.clock.advance(10 * MIN)
  turns += 1
  await ($ as Turner).turn.start({ text: 'go on', turnId: `t${turns}` })
  expect(w.argv).toEqual([])
  await w.clock.settle()
  expect(w.reached()).toEqual(['goal-tracker:.claude-plugin/plugin.json'])
})

test('a second turn with nothing new since the first touches nothing more', async ($, on) => {
  const w = world(on, { mods: delivery() })
  await start($)
  await w.clock.advance(10 * MIN)
  await turn($, w.clock)
  await w.clock.advance(10 * MIN)
  await turn($, w.clock)
  expect(w.reached()).toEqual(['goal-tracker:.claude-plugin/plugin.json'])
})

test('a dependent that changed while its provider did not is left alone at a turn', async ($, on) => {
  // scope-modes changed, but is-it-live, the provider it depends on here, did not; goal-tracker in
  // the same delivery shows the look did run.
  const mods = { ...delivery(), 'scope-modes': { deps: ['is-it-live'], mtimeMs: T0 + 5 * MIN } }
  const w = world(on, { mods })
  await start($)
  await w.clock.advance(10 * MIN)
  await turn($, w.clock)
  expect(w.reached()).toEqual(['goal-tracker:.claude-plugin/plugin.json'])
})

test('a provider still being written when the turn began is judged at the next turn, with its dependents', async ($, on) => {
  const mods = delivery()
  const w = world(on, { mods })
  await start($)
  await w.clock.advance(10 * MIN)
  // session-registry lands at the very moment the turn begins, so it has not reloaded yet: a busy
  // session reloads it at this turn's end. goal-tracker landed minutes before.
  ;(mods['session-registry'] as Mod).mtimeMs = w.clock.now()
  await turn($, w.clock)
  expect(w.reached()).toEqual([])
  await w.clock.advance(10 * MIN)
  await turn($, w.clock)
  expect(w.reached()).toEqual(['goal-tracker:.claude-plugin/plugin.json'])
})

test("a mod mod-kit's reload could not ask is asked again at the next turn, without waiting for mod-kit", async ($, on) => {
  const init = { mods: delivery(), touchFails: ['manual-steps'] }
  const w = world(on, init)
  await start($)
  await w.clock.advance(10 * MIN)
  await reload($, w)
  expect(w.reached()).toEqual([])
  init.touchFails = []
  await w.clock.advance(MIN)
  await turn($, w.clock)
  expect(w.reached()).toEqual(['manual-steps:.claude-plugin/plugin.json', 'goal-tracker:.claude-plugin/plugin.json'])
})

test('a touch that keeps failing at each turn is tried every turn but said once', async ($, on) => {
  const w = world(on, { mods: delivery(), touchFails: ['goal-tracker'] })
  await start($)
  for (let i = 0; i < 3; i++) {
    await w.clock.advance(10 * MIN)
    await turn($, w.clock)
  }
  expect(w.argv.filter(a => String(a[a.length - 1]).includes('/goal-tracker/')).length).toBe(3)
  const said = w.logs.filter(l => l.includes('goal-tracker'))
  expect(said.length).toBe(1)
  expect(said[0]).toContain('session-registry')
  expect(said[0]).toContain('Permission denied')
  expect(said[0]).toContain('new session')
})

test('a mods folder that cannot be listed at a turn is said once, and listed again at the next', async ($, on) => {
  const init = { mods: delivery(), homeUnreadable: false }
  const w = world(on, init)
  await start($)
  init.homeUnreadable = true
  for (let i = 0; i < 2; i++) {
    await w.clock.advance(10 * MIN)
    await turn($, w.clock)
  }
  expect(w.logs.filter(l => l.includes('mods folder') && l.includes('could not be read') && l.includes('new session')).length).toBe(1)
  init.homeUnreadable = false
  await w.clock.advance(10 * MIN)
  await turn($, w.clock)
  expect(w.reached()).toEqual(['goal-tracker:.claude-plugin/plugin.json'])
})

test('a turn in a session where mod-kit has not started records where to look from and touches nothing', async ($, on) => {
  const w = world(on, { mods: delivery() })
  await w.clock.advance(10 * MIN)
  await turn($, w.clock)
  expect(w.argv).toEqual([])
  await w.clock.advance(10 * MIN)
  await turn($, w.clock)
  expect(w.argv).toEqual([])
})

// #977 review: a provider whose folder cannot be read is not judged, which is said once; it is
// never touched itself, since that would reload a mod that was never unloaded, and once it can be
// read its dependents that changed are asked again.
test('a provider whose folder cannot be read is said once, never touched, and judged once it can be read', async ($, on) => {
  const mods = delivery()
  ;(mods['session-registry'] as Mod).hooksUnreadable = true
  const w = world(on, { mods })
  await start($)
  for (let i = 0; i < 2; i++) {
    await w.clock.advance(10 * MIN)
    await turn($, w.clock)
  }
  expect(w.argv).toEqual([])
  expect(w.logs.filter(l => l.includes('session-registry')).length).toBe(1)
  ;(mods['session-registry'] as Mod).hooksUnreadable = false
  await w.clock.advance(10 * MIN)
  await turn($, w.clock)
  expect(w.reached()).toEqual(['goal-tracker:.claude-plugin/plugin.json'])
})

// #2100: a touch reloads the mod, and a reload cancels every wait of the copy it replaces, so a
// Compact, a sent prompt or a question the mod was waiting on is dropped with nothing said (#2082:
// mod-kit's reload touched the status bar 31 s into the compaction it had started). A mod waiting on
// such work holds its touch through $.modkit.hold; a held mod is asked again at the next pass once it
// lets go, and a hold past its time no longer holds the touch back, which is then said, naming the
// wait that may have been dropped. A stand in mod turns Bash commands into the calls.
const holder: { name: string; register: Register } = {
  name: 'holder',
  register: on => {
    on('tool.call', { tool: 'Bash' }, async ($, e) => {
      const [verb, mod = '', id = '', ms = '', ...what] = String((e as { command?: string }).command).split(' ')
      try {
        if (verb === 'hold') await $.modkit.hold({ mod, id, what: what.join(' '), ms: Number(ms) })
        if (verb === 'release') await $.modkit.release({ mod, id })
      } catch (err) {
        return { deny: `refused: ${String((err as Error).message ?? err)}` }
      }
      return { deny: 'done' }
    })
  },
}
const withHolder = { plugins: [holder] }
type Caller = { tool: { call: (e: never) => Promise<unknown> } }
const run = async ($: unknown, command: string) => String(((await ($ as Caller).tool.call({ tool: 'Bash', command } as never)) as { deny?: string }).deny)

test('a mod holding work it waits on is not reloaded by a reload of mod-kit, and is once it lets go, at the next turn (#2100)', withHolder, async ($, on) => {
  const w = world(on, { mods: delivery() })
  await start($)
  expect(await run($, `hold manual-steps compact ${30 * MIN} the Compact it started`)).toBe('done')
  await w.clock.advance(10 * MIN)
  // The reload a delivery brings, in the middle of the wait: the steps card is not touched.
  await reload($, w)
  expect(w.reached()).toEqual([])
  // Holding is not a failure: only the debug line naming the wait, no failure and no dropped wait.
  expect(w.logs.filter(l => l.includes('manual-steps') && !l.startsWith('These mods load again'))).toEqual(['manual-steps did not load again yet, as it is waiting on the Compact it started; it is asked again once it lets go.'])
  // A turn while it still holds touches it no more than the reload did.
  await w.clock.advance(MIN)
  await turn($, w.clock)
  expect(w.reached().filter(r => r.startsWith('manual-steps'))).toEqual([])
  expect(await run($, 'release manual-steps compact')).toBe('done')
  await w.clock.advance(MIN)
  await turn($, w.clock)
  expect(w.reached().filter(r => r.startsWith('manual-steps'))).toEqual(['manual-steps:.claude-plugin/plugin.json'])
})

test('a hold past its time holds nothing back, and the reload says which wait may have been dropped (#2100)', withHolder, async ($, on) => {
  const w = world(on, { mods: delivery() })
  await start($)
  // A copy that took a hold and was cancelled before it let go: the hold is left behind.
  expect(await run($, `hold manual-steps compact ${5 * MIN} the Compact it started`)).toBe('done')
  await w.clock.advance(10 * MIN)
  await reload($, w)
  expect(w.reached()).toEqual(['manual-steps:.claude-plugin/plugin.json'])
  const said = w.logs.filter(l => l.includes('manual-steps') && l.includes('the Compact it started'))
  expect(said.length).toBe(1)
  // Said once: the expired hold is gone, so the next reload says nothing more of it.
  await w.clock.advance(10 * MIN)
  await reload($, w)
  expect(w.logs.filter(l => l.includes('the Compact it started')).length).toBe(1)
})

test('a hold with no mod, no id, nothing named or no time is refused, so it can never hold for good (#2100)', withHolder, async ($, on) => {
  world(on, { mods: delivery() })
  await start($)
  expect(await run($, `hold manual-steps compact ${MIN}`)).toMatch(/^refused: /)
  expect(await run($, `hold manual-steps compact 0 the Compact`)).toMatch(/^refused: /)
  expect(await run($, `hold manual-steps compact ${2 * 60 * MIN} the Compact`)).toMatch(/^refused: /)
  expect(await run($, `hold  compact ${MIN} the Compact`)).toMatch(/^refused: /)
  // Letting go of a hold never taken is fine.
  expect(await run($, 'release manual-steps compact')).toBe('done')
})

const sharingTheFolder = (on: On, names: readonly string[]) => {
  const kept = new Map(names.map(name => [name, new Map<string, { value: unknown; version: number }>()]))
  let current = names[0] as string
  const own = () => kept.get(current) as Map<string, { value: unknown; version: number }>
  const isKit = (e: unknown) => (e as { plugin?: string }).plugin === 'mod-kit'
  const at = (e: unknown) => `${(e as { key: string }).key}/${(e as { id?: string }).id ?? ''}`
  on('state.get', async ($, e, next) => (isKit(e) ? ({ value: own().get(at(e)) ?? { value: undefined, version: 0 } } as never) : next(e)))
  on('state.set', async ($, e, next) => {
    if (!isKit(e)) return next(e)
    const { value, ifVersion } = e as unknown as { value: unknown; ifVersion?: number }
    const version = own().get(at(e))?.version ?? 0
    if (ifVersion !== undefined && ifVersion !== version) return { value: { isSet: false, version } } as never
    own().set(at(e), { value: structuredClone(value), version: version + 1 })
    return { value: { isSet: true, version: version + 1 } } as never
  })
  return {
    as: async (name: string, fn: () => Promise<unknown>) => {
      current = name
      await fn()
    },
    forget: (name: string, key: string) => kept.get(name)?.delete(`${key}/`),
  }
}

const SESSIONS = ['first', 'second', 'third'] as const
const settledStart = async ($: unknown, clock: { settle: () => Promise<void> }) => {
  const r = await start($)
  await clock.settle()
  return r
}
const settledReload = async ($: unknown, w: ReturnType<typeof world>) => {
  const r = await reload($, w)
  await w.clock.settle()
  return r
}
const unchanged = (): Record<string, Mod> => ({
  'mod-kit': { mtimeMs: T0 - 60 * MIN },
  'manual-steps': { deps: ['mod-kit'], mtimeMs: T0 - 60 * MIN },
  'is-it-live': { deps: ['mod-kit'], mtimeMs: T0 - 60 * MIN },
  'goal-box': { deps: ['mod-kit', 'is-it-live'], mtimeMs: T0 - 60 * MIN },
  'session-registry': { mtimeMs: T0 - 60 * MIN },
  'goal-tracker': { deps: ['session-registry'], mtimeMs: T0 - 60 * MIN },
})
const openAll = async ($: unknown, w: ReturnType<typeof world>, s: ReturnType<typeof sharingTheFolder>) => {
  for (const name of SESSIONS) await s.as(name, () => settledStart($, w.clock))
  await w.clock.advance(MIN)
}
const everySessionTurns = async ($: unknown, w: ReturnType<typeof world>, s: ReturnType<typeof sharingTheFolder>, rounds: number) => {
  for (let i = 0; i < rounds; i++)
    for (const name of SESSIONS) {
      await w.clock.advance(MIN)
      await s.as(name, () => turn($, w.clock))
    }
}
const everySessionStartsModKitAgain = async ($: unknown, w: ReturnType<typeof world>, s: ReturnType<typeof sharingTheFolder>, rounds: number) => {
  for (let i = 0; i < rounds; i++)
    for (const name of SESSIONS) {
      await w.clock.advance(MIN)
      await s.as(name, () => settledStart($, w.clock))
    }
}
const everySessionReloadsModKit = async ($: unknown, w: ReturnType<typeof world>, s: ReturnType<typeof sharingTheFolder>, rounds: number) => {
  for (let i = 0; i < rounds; i++) {
    ;(w.mods['mod-kit'] as Mod).mtimeMs = w.clock.now()
    await everySessionStartsModKitAgain($, w, s, 1)
  }
}
const perMod = (w: ReturnType<typeof world>) => {
  const counts: Record<string, number> = {}
  for (const r of w.reached()) counts[r.split(':')[0] as string] = (counts[r.split(':')[0] as string] ?? 0) + 1
  return counts
}

test("sessions sharing one mods folder: a provider changed once has its dependent touched once by each session, and later turns add none (#6147)", async ($, on) => {
  const mods = unchanged()
  const w = world(on, { mods })
  const s = sharingTheFolder(on, SESSIONS)
  await openAll($, w, s)
  ;(mods['session-registry'] as Mod).mtimeMs = w.clock.now()
  ;(mods['goal-tracker'] as Mod).mtimeMs = w.clock.now()
  await everySessionTurns($, w, s, 5)
  expect(perMod(w)).toEqual({ 'goal-tracker': 3 })
})

test("sessions sharing one mods folder: mod-kit reloading in each, over and over, touches a mod that changed once at most once a session (#6147)", async ($, on) => {
  const mods = unchanged()
  const w = world(on, { mods })
  const s = sharingTheFolder(on, SESSIONS)
  await openAll($, w, s)
  ;(mods['manual-steps'] as Mod).mtimeMs = w.clock.now()
  await everySessionReloadsModKit($, w, s, 5)
  expect(perMod(w)).toEqual({ 'manual-steps': 3 })
})

test("a session opened after every change touches nothing when its hooks worker is replaced or mod-kit reloads, whatever another session has touched since (#6147)", async ($, on) => {
  const mods = unchanged()
  const w = world(on, { mods })
  const s = sharingTheFolder(on, SESSIONS)
  await s.as('first', () => settledStart($, w.clock))
  await w.clock.advance(MIN)
  for (const name of ['manual-steps', 'is-it-live', 'goal-box']) (mods[name] as Mod).mtimeMs = w.clock.now()
  await w.clock.advance(MIN)
  await s.as('second', () => settledStart($, w.clock))
  await w.clock.advance(MIN)
  await s.as('first', () => settledReload($, w))
  const byFirst = w.touched.length
  expect(byFirst).toBe(3)
  await w.clock.advance(MIN)
  await s.as('second', () => settledStart($, w.clock))
  await w.clock.advance(MIN)
  await s.as('second', () => settledReload($, w))
  await w.clock.advance(MIN)
  await s.as('second', () => turn($, w.clock))
  expect(w.reached().slice(byFirst)).toEqual([])
})

test("a provider another session only touched is not taken for one that reloaded with a change (#6147)", async ($, on) => {
  const mods = unchanged()
  const w = world(on, { mods })
  const s = sharingTheFolder(on, SESSIONS)
  await openAll($, w, s)
  for (const name of ['is-it-live', 'goal-box']) (mods[name] as Mod).touchedAt = w.clock.now()
  await everySessionTurns($, w, s, 3)
  await everySessionReloadsModKit($, w, s, 2)
  expect(w.reached()).toEqual([])
})

test('a delivery that changes mod-kit, a provider and what depends on them is bounded over many sessions, turns and starts (#6147)', async ($, on) => {
  const mods = unchanged()
  const w = world(on, { mods })
  const s = sharingTheFolder(on, SESSIONS)
  await openAll($, w, s)
  for (const mod of Object.values(mods)) mod.mtimeMs = w.clock.now()
  await everySessionReloadsModKit($, w, s, 1)
  await everySessionTurns($, w, s, 2)
  const settled = perMod(w)
  expect(settled).toEqual({ 'manual-steps': 3, 'is-it-live': 3, 'goal-box': 6, 'goal-tracker': 3 })
  await everySessionReloadsModKit($, w, s, 4)
  await everySessionTurns($, w, s, 4)
  expect(perMod(w)).toEqual(settled)
})

test('a session idle while a delivery landed and other sessions touched it still has its mods load again (#6147)', async ($, on) => {
  const mods = unchanged()
  const w = world(on, { mods })
  const s = sharingTheFolder(on, SESSIONS)
  await openAll($, w, s)
  for (const name of ['session-registry', 'goal-tracker', 'manual-steps']) (mods[name] as Mod).mtimeMs = w.clock.now()
  for (const name of ['first', 'second']) {
    await w.clock.advance(MIN)
    await s.as(name, () => settledReload($, w))
    await s.as(name, () => turn($, w.clock))
  }
  const before = w.touched.length
  await w.clock.advance(300 * MIN)
  await s.as('third', () => settledReload($, w))
  await s.as('third', () => turn($, w.clock))
  expect(w.reached().slice(before)).toEqual(['manual-steps:.claude-plugin/plugin.json', 'goal-tracker:.claude-plugin/plugin.json'])
})

test("a change to a manifest's own text is a change, once, even with another session's touch over it (#6147)", async ($, on) => {
  const mods = unchanged()
  const w = world(on, { mods })
  const s = sharingTheFolder(on, SESSIONS)
  await openAll($, w, s)
  const steps = mods['manual-steps'] as Mod
  steps.manifest = JSON.stringify({ name: 'manual-steps', version: '0.2.0', dependencies: ['mod-kit'] })
  steps.touchedAt = w.clock.now()
  await everySessionReloadsModKit($, w, s, 4)
  expect(perMod(w)).toEqual({ 'manual-steps': 3 })
})

test('a manifest written again with the same bytes is no change (#6147)', async ($, on) => {
  const mods = unchanged()
  const w = world(on, { mods })
  await settledStart($, w.clock)
  await w.clock.advance(MIN)
  ;(mods['manual-steps'] as Mod).touchedAt = w.clock.now()
  await w.clock.advance(MIN)
  await settledReload($, w)
  expect(w.reached()).toEqual([])
})

test("a module file written again, whatever its bytes, still counts as its mod changing (#6147)", async ($, on) => {
  const mods = unchanged()
  const w = world(on, { mods })
  await settledStart($, w.clock)
  await w.clock.advance(MIN)
  ;(mods['manual-steps'] as Mod).mtimeMs = w.clock.now()
  await w.clock.advance(MIN)
  await settledReload($, w)
  expect(w.reached()).toEqual(['manual-steps:.claude-plugin/plugin.json'])
})

test("a session with no record of the manifests, as one opened on an older mod-kit has none, asks by the time once and then never again (#6147)", async ($, on) => {
  const mods = unchanged()
  const w = world(on, { mods })
  const s = sharingTheFolder(on, SESSIONS)
  await openAll($, w, s)
  for (const name of SESSIONS) s.forget(name, 'manifests')
  ;(mods['manual-steps'] as Mod).touchedAt = w.clock.now()
  await everySessionReloadsModKit($, w, s, 5)
  expect(perMod(w)).toEqual({ 'manual-steps': 3 })
})

test("the start of a session is not held for the reading of the manifests, and a mod whose manifest could not be read then is judged by its time (#6147)", async ($, on) => {
  const mods = unchanged()
  ;(mods['manual-steps'] as Mod).manifestUnreadable = true
  const w = world(on, { mods })
  await start($)
  expect(w.reads).toEqual([])
  await w.clock.settle()
  expect(w.reads.sort()).toEqual(['goal-box', 'goal-tracker', 'is-it-live', 'manual-steps', 'session-registry'])
  expect(w.logs.filter(l => l.includes('manual-steps'))).toEqual([])
  ;(mods['manual-steps'] as Mod).manifestUnreadable = false
  await w.clock.advance(MIN)
  ;(mods['manual-steps'] as Mod).touchedAt = w.clock.now()
  await w.clock.advance(MIN)
  await settledReload($, w)
  expect(w.reached()).toEqual(['manual-steps:.claude-plugin/plugin.json'])
})

test("another session touching every mod while this one is asking adds nothing to this session's next start or turn (#6147)", async ($, on) => {
  const mods = unchanged()
  const w = world(on, {
    mods,
    duringTouch: (_name, now) => {
      for (const mod of Object.values(mods)) mod.touchedAt = now
    },
  })
  await settledStart($, w.clock)
  await w.clock.advance(MIN)
  ;(mods['manual-steps'] as Mod).mtimeMs = w.clock.now()
  await w.clock.advance(MIN)
  await settledReload($, w)
  expect(w.reached()).toEqual(['manual-steps:.claude-plugin/plugin.json'])
  await w.clock.advance(MIN)
  await turn($, w.clock)
  await w.clock.advance(MIN)
  await settledReload($, w)
  expect(w.reached()).toEqual(['manual-steps:.claude-plugin/plugin.json'])
})

test('a record of the manifests that cannot be read is said, and the mod that changed is asked once it can be (#6147)', async ($, on) => {
  const mods = unchanged()
  let isRefused = false
  on('state.get', async ($, e, next) => (isRefused && (e as { key?: string }).key === 'manifests' ? ({ deny: 'state store unavailable' } as never) : next(e)))
  const w = world(on, { mods })
  await settledStart($, w.clock)
  await w.clock.advance(MIN)
  ;(mods['manual-steps'] as Mod).mtimeMs = w.clock.now()
  await w.clock.advance(MIN)
  isRefused = true
  await settledReload($, w)
  expect(w.reached()).toEqual([])
  expect(w.logs.filter(l => l.includes('could not check which mods to load again') && l.includes('new session')).length).toBe(1)
  isRefused = false
  await w.clock.advance(MIN)
  await settledReload($, w)
  expect(w.reached()).toEqual(['manual-steps:.claude-plugin/plugin.json'])
})

const kitOf = (w: { mods: Record<string, Mod> }) => w.mods['mod-kit'] as Mod
const stepsOf = (w: { mods: Record<string, Mod> }) => w.mods['manual-steps'] as Mod
const STEPS = 'manual-steps:.claude-plugin/plugin.json'
const openedBeforeADependentChanged = async ($: unknown, w: ReturnType<typeof world>) => {
  await settledStart($, w.clock)
  await w.clock.advance(MIN)
  stepsOf(w).mtimeMs = w.clock.now()
  await w.clock.advance(MIN)
}

test('mod-kit started again on the same files asks for no mod, whatever changed beside it, and says so in the debug log (#6147)', async ($, on) => {
  const w = world(on, { mods: unchanged() })
  await openedBeforeADependentChanged($, w)
  for (let i = 0; i < 3; i++) {
    await settledStart($, w.clock)
    await w.clock.advance(MIN)
  }
  expect(w.argv).toEqual([])
  expect(w.logs).toEqual(Array(3).fill('mod-kit started again on the files it last started on, so it asked no mod to load again.'))
})

test('a mod that changed before mod-kit was started again on the same files is still asked once mod-kit really changes (#6147)', async ($, on) => {
  const w = world(on, { mods: unchanged() })
  await openedBeforeADependentChanged($, w)
  await settledStart($, w.clock)
  expect(w.reached()).toEqual([])
  await w.clock.advance(MIN)
  await settledReload($, w)
  expect(w.reached()).toEqual([STEPS])
})

test('a mod the last reload could not ask is left alone when mod-kit is started again on the same files, and asked at the next turn (#6147)', async ($, on) => {
  const init = { mods: unchanged(), touchFails: ['manual-steps'] }
  const w = world(on, init)
  await openedBeforeADependentChanged($, w)
  await settledReload($, w)
  init.touchFails = []
  await w.clock.advance(MIN)
  await settledStart($, w.clock)
  expect(w.reached()).toEqual([])
  await turn($, w.clock)
  expect(w.reached()).toEqual([STEPS])
})

const waysToChange: Record<string, (kit: Mod, now: number) => void> = {
  'a newer time': (kit, now) => void (kit.mtimeMs = now),
  'an older time': kit => void (kit.mtimeMs -= 30 * MIN),
  'another size at the same time': kit => void (kit.size = 2),
  'a file added with an old time': kit => void (kit.isSplit = true),
  'a file in a folder beneath hooks': kit => void (kit.nestedMs = T0 - 99 * MIN),
  'its manifest': (kit, now) => void (kit.touchedAt = now),
  'a file outside hooks': kit => void (kit.testMs = T0 - 98 * MIN),
}
for (const [way, change] of Object.entries(waysToChange))
  test(`mod-kit changed by ${way} has the mods that changed with it load again (#6147)`, async ($, on) => {
    const w = world(on, { mods: unchanged() })
    await openedBeforeADependentChanged($, w)
    change(kitOf(w), w.clock.now())
    await settledStart($, w.clock)
    expect(w.reached()).toEqual([STEPS])
  })

test('mod-kit changed by a file removed has the mods that changed with it load again (#6147)', async ($, on) => {
  const w = world(on, { mods: unchanged() })
  kitOf(w).isSplit = true
  await openedBeforeADependentChanged($, w)
  kitOf(w).isSplit = false
  await settledStart($, w.clock)
  expect(w.reached()).toEqual([STEPS])
})

test("the types Claude Code writes beside mod-kit's manifest by itself are no change to mod-kit (#6147)", async ($, on) => {
  const w = world(on, { mods: unchanged() })
  await openedBeforeADependentChanged($, w)
  kitOf(w).generatedMs = w.clock.now()
  await settledStart($, w.clock)
  expect(w.reached()).toEqual([])
})

test('a session with no record of the files mod-kit last started on, as one opened on an older mod-kit has none, asks once and then never again (#6147)', async ($, on) => {
  const w = world(on, { mods: unchanged() })
  const s = sharingTheFolder(on, ['only'])
  await openedBeforeADependentChanged($, w)
  s.forget('only', 'startedOn')
  await settledStart($, w.clock)
  expect(w.reached()).toEqual([STEPS])
  expect(w.logs.filter(l => l.includes('last started on'))).toEqual([])
  await w.clock.advance(MIN)
  stepsOf(w).mtimeMs = w.clock.now()
  await w.clock.advance(MIN)
  await settledStart($, w.clock)
  expect(w.reached()).toEqual([STEPS])
})

const unreadable: Record<string, unknown> = { 'that is refused': { deny: 'state store unavailable' }, 'that is no list of files': { value: { value: 7, version: 1 } } }
for (const [how, answer] of Object.entries(unreadable))
  test(`a record of mod-kit's files ${how} is said, and mod-kit counts as changed (#6147)`, async ($, on) => {
    let isBroken = false
    on('state.get', async ($, e, next) => (isBroken && (e as { key?: string }).key === 'startedOn' ? (answer as never) : next(e)))
    const w = world(on, { mods: unchanged() })
    await openedBeforeADependentChanged($, w)
    isBroken = true
    await settledStart($, w.clock)
    expect(w.reached()).toEqual([STEPS])
    expect(w.logs.filter(l => l.includes('could not read which files it last started on')).length).toBe(1)
  })

test('mod-kit whose own files cannot be listed counts as changed, says so, and counts as changed at the next start too (#6147)', async ($, on) => {
  const w = world(on, { mods: unchanged() })
  await openedBeforeADependentChanged($, w)
  kitOf(w).rootUnreadable = true
  await settledStart($, w.clock)
  expect(w.reached()).toEqual([STEPS])
  expect(w.logs.filter(l => l.includes('could not list its own files')).length).toBe(1)
  kitOf(w).rootUnreadable = false
  await w.clock.advance(MIN)
  stepsOf(w).mtimeMs = w.clock.now()
  await w.clock.advance(MIN)
  await settledStart($, w.clock)
  expect(w.reached()).toEqual([STEPS, STEPS])
})

test('a reload cut off before it finished asking leaves no record of its files, so the next start on them asks again (#6147)', async ($, on) => {
  let isCut = false
  on('state.set', async ($, e, next) => (isCut && (e as { key?: string }).key === 'askAgain' ? ({ deny: 'the worker went away' } as never) : next(e)))
  const w = world(on, { mods: unchanged() })
  await openedBeforeADependentChanged($, w)
  isCut = true
  await settledReload($, w)
  isCut = false
  const before = w.touched.length
  await w.clock.advance(MIN)
  await settledStart($, w.clock)
  expect(w.reached().slice(before)).toEqual([STEPS])
})

test('mod-kit changed again while it was still asking counts as changed at its next start (#6147)', async ($, on) => {
  const mods = unchanged()
  const w = world(on, {
    mods,
    duringTouch: (_name, now) => {
      ;(mods['mod-kit'] as Mod).mtimeMs = now
      ;(mods['manual-steps'] as Mod).mtimeMs = now
    },
  })
  await openedBeforeADependentChanged($, w)
  await settledReload($, w)
  await w.clock.advance(MIN)
  await settledStart($, w.clock)
  expect(w.reached()).toEqual([STEPS, STEPS])
})

test('mod-kit changed while its start was under way counts as changed at its next start (#6147)', async ($, on) => {
  let land: (() => void) | undefined
  on('state.get', async ($, e, next) => {
    land?.()
    land = undefined
    return next(e)
  })
  const w = world(on, { mods: unchanged() })
  land = () => void (kitOf(w).mtimeMs = T0 + 1)
  await openedBeforeADependentChanged($, w)
  await settledStart($, w.clock)
  expect(w.reached()).toEqual([STEPS])
})

test('sessions sharing one mods folder: mod-kit started again in each on the same files touches nothing, and one real change is asked for once by each (#6147)', async ($, on) => {
  const w = world(on, { mods: unchanged() })
  const s = sharingTheFolder(on, SESSIONS)
  await openAll($, w, s)
  stepsOf(w).mtimeMs = w.clock.now()
  await everySessionStartsModKitAgain($, w, s, 4)
  expect(w.reached()).toEqual([])
  kitOf(w).mtimeMs = w.clock.now()
  await everySessionStartsModKitAgain($, w, s, 4)
  expect(perMod(w)).toEqual({ 'manual-steps': 3 })
})

test("mod-kit whose own files could not be listed at the session's own start counts as changed at its next (#6147)", async ($, on) => {
  const w = world(on, { mods: unchanged() })
  kitOf(w).rootUnreadable = true
  await openedBeforeADependentChanged($, w)
  kitOf(w).rootUnreadable = false
  expect(w.logs.filter(l => l.includes('could not list its own files')).length).toBe(1)
  await settledStart($, w.clock)
  expect(w.reached()).toEqual([STEPS])
})

test('a reload that could not list the mods folder leaves no record of its files, so the next start on them asks (#6147)', async ($, on) => {
  const init = { mods: unchanged(), homeUnreadable: false }
  const w = world(on, init)
  await openedBeforeADependentChanged($, w)
  init.homeUnreadable = true
  await settledReload($, w)
  expect(w.reached()).toEqual([])
  init.homeUnreadable = false
  await w.clock.advance(MIN)
  await settledStart($, w.clock)
  expect(w.reached()).toEqual([STEPS])
})
