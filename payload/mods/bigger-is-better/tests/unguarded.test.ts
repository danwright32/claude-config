import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { SETTLED_MS, UNGUARDED_KEY, sessionsIn, startMs, unguardedLine } from '../hooks/unguarded.ts'
import { KIT, OWN_PROCESS, T0, start, world, type T$, type W } from './world.ts'

type On = Parameters<typeof world>[1]
const FAILED = 'The bigger is better guard could not '
const NOT_LOADED = 'The bigger is better guard is not loaded in '

// A session as Claude Code's own record of it reads: the fields are the ones its file holds for a
// session in a terminal (read from 11 records on 2026-12-12), and every value here is invented.
const record = (pid: number, sessionId: string, procStart: string, over: Record<string, unknown> = {}) => ({
  pid,
  sessionId,
  cwd: '/w/shop',
  procStart,
  version: '2.1.320',
  kind: 'interactive',
  entrypoint: 'cli',
  name: 'Shop checkout fix',
  ...over,
})
// A `claude -p` run as its record reads: the kind of a session at the prompt, and an entry point of its own.
const RUN = { kind: 'interactive', entrypoint: 'sdk-cli' }
const OLD_START = 'Mon Nov 30 14:05:00 2026'
// The record keeps the start as ps pads it, with two spaces ahead of a day of one figure.
const OLD = record(500, 'old-1', OLD_START)
const OWN = record(OWN_PROCESS.pid, 's1', 'Wed Dec  2 14:00:00 2026', { name: 'This one' })

// A Mac with this session, and one more that was open before the guard arrived and still runs.
const mac = ($: T$, on: On, sessions: unknown[] = [OWN, OLD], running: Record<number, string> = { 500: OLD_START }) => {
  const w = world($, on)
  w.ctl.sessions = sessions
  w.ctl.running = running
  return w
}
const said = (w: W) => w.logs.filter(l => l.startsWith(NOT_LOADED))
const failures = (w: W) => w.logs.filter(l => l.startsWith(FAILED))
const lines = (w: W) => w.events().filter(l => l.kind === 'unguarded')
// A line another session's guard wrote, as the record files hold one.
const lineOfSession = (w: W, session: string, into = `${w.dir}/events.jsonl`) => {
  const line = JSON.stringify({ v: 1, kind: 'loaded', at: new Date(T0 - 60_000).toISOString(), session, headless: false, cwd: '/w/shop' }) + '\n'
  if (into.includes('/rotated/')) w.ctl.rotated[into] = (w.ctl.rotated[into] ?? '') + line
  else w.appended[into] = (w.appended[into] ?? '') + line
}

test('a session open before the guard arrived is named at the next session start with somebody at the prompt: by its name, its folder and when it opened, with what to do about it', KIT, async ($, on) => {
  const w = mac($, on)
  await start($, w)
  expect(said(w)).toEqual([unguardedLine(sessionsIn([OLD]).sessions)])
  expect(said(w)[0]).toContain('is not loaded in 1 session still open on this Mac')
  expect(said(w)[0]).toContain('"Shop checkout fix" in /w/shop, open since November 30, 9:05 AM ET')
  expect(said(w)[0]).toContain('Nothing it changes is refused or recorded until it is restarted')
  expect(said(w)[0]).toContain('claude --resume')
  expect(said(w)[0]).not.toContain('This one')
  expect(lines(w)).toHaveLength(1)
  expect(lines(w)[0]).toMatchObject({ named: [{ id: 'old-1', pid: 500, started: 'Mon Nov 30 14:05:00 2026', cwd: '/w/shop', release: '2.1.320' }] })
  expect(w.store[UNGUARDED_KEY]).toMatchObject({ v: 1, said: [{ id: 'old-1', started: 'Mon Nov 30 14:05:00 2026' }] })
  expect(failures(w)).toEqual([])
})

test('a session is named once on a Mac: a later start says nothing more of it, and names only a session that has appeared since', KIT, async ($, on) => {
  const w = mac($, on)
  await start($, w)
  await start($, w)
  expect(said(w)).toHaveLength(1)
  expect(lines(w)).toHaveLength(1)
  w.ctl.sessions = [OWN, OLD, record(501, 'old-2', 'Tue Dec  1 09:00:00 2026', { name: 'Notes tidy', cwd: '/w/notes' })]
  w.ctl.running = { 500: OLD_START, 501: 'Tue Dec 1 09:00:00 2026' }
  await start($, w)
  expect(said(w)).toHaveLength(2)
  expect(said(w)[1]).toContain('"Notes tidy" in /w/notes')
  expect(said(w)[1]).not.toContain('Shop checkout fix')
  expect((w.store[UNGUARDED_KEY] as { said: unknown[] }).said).toHaveLength(2)
})

test('a start with nobody at the prompt says nothing and keeps nothing, so the next start with somebody there names the session', KIT, async ($, on) => {
  const w = mac($, on)
  await start($, w, false)
  expect(said(w)).toEqual([])
  expect(lines(w)).toEqual([])
  expect(w.store[UNGUARDED_KEY]).toBeUndefined()
  await start($, w)
  expect(said(w)).toHaveLength(1)
})

test('a session that has a line in the events file is guarded and is not named, and neither is one whose only lines are in a rotated file', KIT, async ($, on) => {
  const w = mac($, on, [OWN, OLD, record(501, 'kept-2', 'Tue Dec  1 09:00:00 2026')], { 500: OLD_START, 501: 'Tue Dec 1 09:00:00 2026' })
  lineOfSession(w, 'old-1')
  lineOfSession(w, 'kept-2', `${w.dir}/rotated/2026-12-01T10-00-00-000Z-kept-2.events.jsonl`)
  await start($, w)
  expect(said(w)).toEqual([])
  expect(lines(w)).toEqual([])
  expect(failures(w)).toEqual([])
})

test('a line that only names a session inside it, as the line that named it does, never makes that session guarded', KIT, async ($, on) => {
  const w = mac($, on)
  w.appended[`${w.dir}/events.jsonl`] = JSON.stringify({ v: 1, kind: 'elsewhere', at: new Date(T0).toISOString(), session: 'other', headless: false, asking: { session: 'old-1' } }) + '\n'
  await start($, w)
  expect(said(w)).toHaveLength(1)
})

test('a record that outlived its process, one whose process number now belongs to a process started at another time, a run with nobody at its prompt and a record of another kind are not named', KIT, async ($, on) => {
  const w = mac(
    $,
    on,
    [
      OWN,
      record(500, 'ended', OLD_START),
      record(501, 'reused', 'Tue Dec  1 09:00:00 2026'),
      record(502, 'a-run', 'Tue Dec  1 09:30:00 2026', RUN),
      record(503, 'another-kind', 'Tue Dec  1 09:40:00 2026', { kind: 'background' }),
    ],
    { 501: 'Sat Dec 5 08:00:00 2026', 502: 'Tue Dec 1 09:30:00 2026', 503: 'Tue Dec 1 09:40:00 2026' },
  )
  await start($, w)
  expect(said(w)).toEqual([])
  expect(lines(w)).toEqual([])
  expect(w.store[UNGUARDED_KEY]).toBeUndefined()
  expect(failures(w)).toEqual([])
})

test('a session that has only just started is not named, since it may not have written its first line yet, and is named once it has been open for the wait and still has none', KIT, async ($, on) => {
  const justNow = 'Wed Dec  2 14:55:00 2026'
  const w = mac($, on, [OWN, record(504, 'new-1', justNow, { name: 'Just opened' })], { 504: 'Wed Dec 2 14:55:00 2026' })
  expect(T0 - (startMs(justNow) as number)).toBeLessThan(SETTLED_MS)
  await start($, w)
  expect(said(w)).toEqual([])
  expect(w.store[UNGUARDED_KEY]).toBeUndefined()
  await w.clock.advance(SETTLED_MS)
  await start($, w)
  expect(said(w)).toHaveLength(1)
  expect(said(w)[0]).toContain('"Just opened"')
})

test('with no record of any other session, nothing is said, nothing is written and no process is asked about', KIT, async ($, on) => {
  const none = mac($, on, [])
  await start($, none)
  expect(said(none)).toEqual([])
  expect(none.store[UNGUARDED_KEY]).toBeUndefined()
  expect(none.looked.filter(pid => pid !== OWN_PROCESS.pid)).toEqual([])
  expect(failures(none)).toEqual([])
})

test('R13: where the events files cannot be read, no session is named and the failure is said as the guard own', KIT, async ($, on) => {
  const w = mac($, on)
  w.ctl.seenFails = 'Permission denied'
  await start($, w)
  expect(said(w)).toEqual([])
  expect(w.store[UNGUARDED_KEY]).toBeUndefined()
  expect(failures(w).filter(l => l.includes('find the sessions still open from before it arrived'))).toHaveLength(1)
  expect(failures(w)[0]).toContain('Permission denied')
})

test('R13: where the records of the sessions cannot be read, no session is named and the failure is said as the guard own', KIT, async ($, on) => {
  const unread = mac($, on)
  unread.ctl.sessionsFail = 'Operation not permitted'
  await start($, unread)
  expect(said(unread)).toEqual([])
  expect(failures(unread).filter(l => l.includes('find the sessions still open from before it arrived') && l.includes('Operation not permitted'))).toHaveLength(1)
})

test('R13: where ps cannot say whether a session still runs, it is not named, nothing is kept and the failure is said', KIT, async ($, on) => {
  const w = mac($, on)
  w.ctl.psFails = { pid: 500, says: 'ps: operation not permitted' }
  await start($, w)
  expect(said(w)).toEqual([])
  expect(w.store[UNGUARDED_KEY]).toBeUndefined()
  expect(failures(w).filter(l => l.includes('find the sessions still open from before it arrived'))).toHaveLength(1)
})

test('assume it runs twice: a start that finds another start has named the session since it read the record says nothing', KIT, async ($, on) => {
  const w = mac($, on)
  // Another session's start keeps its naming of the same session while this one asks ps about it.
  w.ctl.onLook = pid => {
    if (pid === 500 && w.store[UNGUARDED_KEY] === undefined) w.land(UNGUARDED_KEY, { v: 1, said: [{ id: 'old-1', started: 'Mon Nov 30 14:05:00 2026', at: new Date(T0).toISOString() }] })
  }
  await start($, w)
  expect(said(w)).toEqual([])
  expect(lines(w)).toEqual([])
  expect(failures(w)).toEqual([])
})

test('the kept list of sessions named drops one whose record is gone, so it does not grow for ever', KIT, async ($, on) => {
  const w = mac($, on)
  await start($, w)
  w.ctl.sessions = [OWN, record(501, 'old-2', 'Tue Dec  1 09:00:00 2026')]
  w.ctl.running = { 501: 'Tue Dec 1 09:00:00 2026' }
  await start($, w)
  expect((w.store[UNGUARDED_KEY] as { said: { id: string }[] }).said.map(s => s.id)).toEqual(['old-2'])
})

test('sessionsIn reads each session a record names whole, counts a record it cannot read, and unguardedLine names many sessions by a few and a count', () => {
  const read = sessionsIn([
    OLD,
    { pid: 'x', sessionId: 'bad' },
    record(7, 'unnamed-7-session', 'Tue Dec  1 09:00:00 2026', { name: undefined }),
    'not a record',
    record(8, 'an id; with a shell word', OLD_START),
    record(9, 'no-start', 'some time ago'),
    record(10, 'a-run', OLD_START, RUN),
  ])
  expect(read.sessions.map(s => s.id)).toEqual(['old-1', 'unnamed-7-session', 'a-run'])
  expect(read.unread).toBe(4)
  expect(read.sessions[0]).toMatchObject({ pid: 500, started: 'Mon Nov 30 14:05:00 2026', startedMs: Date.UTC(2026, 10, 30, 14, 5, 0), isAtPrompt: true, cwd: '/w/shop' })
  expect(read.sessions[2]).toMatchObject({ isAtPrompt: false })
  expect(startMs('Wed Dec  2 05:10:03 2026')).toBe(Date.UTC(2026, 11, 2, 5, 10, 3))
  expect(startMs('Wed Foo  2 05:10:03 2026')).toBeNull()
  const one = unguardedLine([read.sessions[1] as never])
  expect(one).toContain('a session with no name (unnamed-) in /w/shop, open since December 1, 4:00 AM ET')
  const many = unguardedLine(Array.from({ length: 8 }, (_, i) => sessionsIn([record(600 + i, `s-${i}`, OLD_START, { name: `Job ${i}` })]).sessions[0] as never))
  expect(many).toContain('is not loaded in 8 sessions still open on this Mac')
  expect(many).toContain('"Job 4"')
  expect(many).not.toContain('"Job 5"')
  expect(many).toContain('and 3 more')
  expect(many).toContain('Nothing they change is refused or recorded until each is restarted')
})
