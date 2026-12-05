import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { DECISIONS, DIR_ENV, ERRORS, EVENTS, FORMAT, PAGE_ABSENT, PAGE_OVER, PAGE_READ_SCRIPT, READ_SCRIPT, ROTATE_BYTES, ROTATE_SCRIPT, appendArgv, lineOf, linesIn, pageMost, readArgv, readPage, readRecords, recordFolder, rotateArgv, rotationStamp } from '../hooks/records.ts'
import { TWO } from './fixtures.ts'
import { DIR, HOME, KIT, T0, ask, handed, offer, start, world, type T$ } from './world.ts'

test('the records are kept in a folder beside ~/.claude, never inside it', () => {
  expect(recordFolder(HOME, undefined)).toEqual({ dir: `${HOME}/.claude-bigger-is-better`, shown: '~/.claude-bigger-is-better' })
  expect(DIR_ENV).toBe('CLAUDE_BIGGER_IS_BETTER_DIR')
  expect([DECISIONS, EVENTS, ERRORS]).toEqual(['decisions.jsonl', 'events.jsonl', 'errors.jsonl'])
})

test('the folder the variable names is used whole, and named as it is', () => {
  expect(recordFolder(HOME, '/tmp/proof-run')).toEqual({ dir: '/tmp/proof-run', shown: '/tmp/proof-run' })
  expect(recordFolder(HOME, '/tmp/proof-run///')).toEqual({ dir: '/tmp/proof-run', shown: '/tmp/proof-run' })
})

test('an empty variable is unset, as a shell default reads it', () => {
  expect(recordFolder(HOME, '')).toEqual({ dir: `${HOME}/.claude-bigger-is-better`, shown: '~/.claude-bigger-is-better' })
})

test('a folder that is no absolute path is refused, never resolved and never replaced by the real one', () => {
  expect(recordFolder(HOME, 'proof-run')).toEqual({ why: 'CLAUDE_BIGGER_IS_BETTER_DIR names proof-run, which is not an absolute path' })
  expect(recordFolder(HOME, '~/proof-run')).toEqual({ why: 'CLAUDE_BIGGER_IS_BETTER_DIR names ~/proof-run, which is not an absolute path' })
})

test('with no home and no variable there is nowhere to write, and that is said', () => {
  expect(recordFolder('', undefined)).toEqual({ why: 'HOME is not set' })
})

test('every line carries its format version, its time, its session and whether the session was headless', () => {
  const at = Date.UTC(2026, 11, 2, 15, 0, 0)
  expect(lineOf('picked', at, 's1', false, { offer: 'o1' })).toEqual({ v: FORMAT, kind: 'picked', at: '2026-12-02T15:00:00.000Z', session: 's1', headless: false, offer: 'o1' })
  expect(lineOf('loaded', at, 's1', true, {}).headless).toBe(true)
  expect(lineOf('loaded', at, 's1', null, {}).headless).toBeNull()
})

test('nothing a line is about can replace its version, kind, time, session or headless', () => {
  const at = Date.UTC(2026, 11, 2, 15, 0, 0)
  const l = lineOf('picked', at, 's1', false, { v: 9, kind: 'offered', at: 'never', session: 'other', headless: true })
  expect(l).toEqual({ v: FORMAT, kind: 'picked', at: '2026-12-02T15:00:00.000Z', session: 's1', headless: false })
})

test('an append names the folder to make and the file to add to, and the events file rotates at 4 MB', () => {
  const a = appendArgv('/x/records', DECISIONS)
  expect(a.slice(0, 2)).toEqual(['/bin/sh', '-c'])
  expect(a.slice(3)).toEqual(['bigger-is-better', '/x/records', '/x/records/decisions.jsonl'])
  expect(ROTATE_BYTES).toBe(4 * 1024 * 1024)
  expect(rotateArgv('/x/records', 'stamp').slice(3)).toEqual(['bigger-is-better', '/x/records', 'stamp', String(4 * 1024 * 1024)])
})

test('a rotated file is named for the time and the session, in characters safe in a file name', () => {
  expect(rotationStamp(Date.UTC(2026, 11, 2, 15, 0, 0), 'abc/../1 2')).toBe('2026-12-02T15-00-00-000Z-abc----1-2')
})

test('a record file is read by one call that names the file and nothing else', () => {
  expect(readArgv('/d', DECISIONS)).toEqual(['/bin/sh', '-c', READ_SCRIPT, 'bigger-is-better', '/d/decisions.jsonl'])
})

test('the lines of a record file come back oldest first, each as it was written, a larger format included', () => {
  const text = [JSON.stringify({ v: 1, kind: 'offered', offer: 'o1' }), '', JSON.stringify({ v: 2, kind: 'picked', offer: 'o1', later: true })].join('\n') + '\n'
  expect(linesIn(text)).toEqual({ lines: [{ v: 1, kind: 'offered', offer: 'o1' }, { v: 2, kind: 'picked', offer: 'o1', later: true }], unread: 0 })
})

test('a line that is not one JSON object is counted as unread, never dropped unseen', () => {
  expect(linesIn(['{"v":1,"kind":"loaded"}', '{"v":1,"kind":"off', '[1]', '7', 'null'].join('\n'))).toEqual({ lines: [{ v: 1, kind: 'loaded' }], unread: 4 })
  expect(linesIn('')).toEqual({ lines: [], unread: 0 })
})

// ---- What a feature calls, through the engine ----

const AT = new Date(T0).toISOString()
const FAILED = 'The bigger is better guard could not '
const kinds = (lines: Record<string, unknown>[]) => lines.map(l => l.kind)
/** An accepted offer and the call it handed the session. */
const offered = async ($: T$, input: object = TWO, id = 'o1') => handed(await offer($, input, id))

test('a session start logs that the mod loaded, with the format version and that somebody is at the prompt', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  expect(w.events()).toEqual([{ v: 1, kind: 'loaded', at: AT, session: 's1', headless: false, cwd: '/w/app' }])
  expect(w.logs).toEqual([])
})

test('a session with nobody at the prompt says so on every line it writes', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w, false)
  await offer($, TWO)
  expect(w.events().map(l => l.headless)).toEqual([true])
  expect(w.decisions().map(l => l.headless)).toEqual([true])
})

test('a line written before any start has said is marked as not known, never as somebody at the prompt', KIT, async ($, on) => {
  const w = world($, on)
  await offer($, TWO)
  expect(w.decisions().map(l => l.headless)).toEqual([null])
})

test('the events file is moved aside at a start once it is over 4 MB, and the decisions file is never named', KIT, async ($, on) => {
  const w = world($, on)
  w.seedEvents(ROTATE_BYTES)
  await start($, w)
  const rotation = w.ran.find(a => a[2] === ROTATE_SCRIPT)
  expect(rotation?.slice(4)).toEqual([DIR, '2026-12-02T15-00-00-000Z-s1', String(ROTATE_BYTES)])
  expect(Object.keys(w.ctl.rotated)).toEqual([`${DIR}/rotated/2026-12-02T15-00-00-000Z-s1.events.jsonl`])
  expect(ROTATE_SCRIPT).not.toContain('decisions')
  expect(ROTATE_SCRIPT).not.toContain('errors')
  expect(w.logs).toEqual([])
})

test('R13: a rotation that fails says so, loses nothing and keeps its error', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.rotateFails = 'mv: rename: Permission denied'
  await start($, w)
  expect(w.logs).toHaveLength(1)
  expect(w.logs[0]).toContain(`${FAILED}rotate its events file (mv: rename: Permission denied), so the file stays where it was and nothing was lost; the error is kept in ~/.claude-bigger-is-better/errors.jsonl.`)
  expect(w.errors().map(l => [l.kind, l.error])).toEqual([['error', 'mv: rename: Permission denied']])
  expect(kinds(w.events())).toEqual(['loaded'])
})

test('R13: when the error cannot be kept either, the line says that too', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  w.ctl.appendFails = ['decisions.jsonl', 'errors.jsonl']
  w.ctl.answer = 'As asked'
  await ask($, call)
  expect(w.logs).toHaveLength(1)
  expect(w.logs[0]).toBe(
    `${FAILED}write the decisions line for Dan's choice on offer o1 (the record could not be written: No space left on device), so his choice stands in the guard's store and is missing from decisions.jsonl; the error could not be kept in ~/.claude-bigger-is-better/errors.jsonl either, for the same reason.`,
  )
  expect(w.debug.join('\n')).toContain('No space left on device')
})

test('R13: an error that cannot be kept for a reason of its own has that reason said', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  w.ctl.getFails = true
  w.ctl.appendFails = ['errors.jsonl']
  await ask($, call)
  expect(w.logs).toEqual([
    `${FAILED}check the picker for offer o1 (the store could not be read), so the picker went ahead unchecked and its answer is not recorded; the error could not be kept in ~/.claude-bigger-is-better/errors.jsonl either (the record could not be written: No space left on device).`,
  ])
})

test('with the variable unset every file is kept in the folder beside ~/.claude', KIT, async ($, on) => {
  const w = world($, on)
  await start($, w)
  const call = await offered($)
  w.ctl.getFails = true
  await ask($, call)
  expect(w.written().sort()).toEqual([`${HOME}/.claude-bigger-is-better/decisions.jsonl`, `${HOME}/.claude-bigger-is-better/errors.jsonl`, `${HOME}/.claude-bigger-is-better/events.jsonl`])
})

test('the folder the variable names takes every write, the errors file and the rotation included, and nothing lands under HOME', KIT, async ($, on) => {
  const w = world($, on, { dir: '/tmp/proof-run' })
  w.ctl.rotateFails = 'mv: rename: Permission denied'
  await start($, w)
  await offer($, TWO)
  expect(w.written().sort()).toEqual(['/tmp/proof-run/decisions.jsonl', '/tmp/proof-run/errors.jsonl', '/tmp/proof-run/events.jsonl'])
  expect(w.ran.filter(a => a[0] === '/bin/sh').every(a => a[4] === '/tmp/proof-run')).toBe(true)
  expect(w.logs[0]).toContain('the error is kept in /tmp/proof-run/errors.jsonl')
})

test('a folder that is no absolute path takes no write at all: the offer stands, and the line says why', KIT, async ($, on) => {
  const w = world($, on, { dir: 'proof-run' })
  await start($, w)
  const r = await offer($, TWO)
  expect(w.written()).toEqual([])
  expect(w.ran).toEqual([])
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
  expect(handed(r).metadata).toEqual({ source: 'bigger-is-better:o1' })
  expect(w.logs.length).toBeGreaterThanOrEqual(1)
  for (const line of w.logs) expect(line).toContain('CLAUDE_BIGGER_IS_BETTER_DIR names proof-run, which is not an absolute path')
})

// ---- A file read back ----
//
// readRecords is called here directly, which proves the read call by itself: the engine below
// holds only what a read asks (HOME, the folder variable, and one run, answered as the test says),
// so a read that asked for anything more would fail here.
const reading = (answer: { exitCode?: number; stdout?: string; stderr?: string; isStdoutTruncated?: boolean }, dir?: string) => {
  const ran: string[][] = []
  const $ = {
    env: { get: async (name: string) => (name === 'HOME' ? HOME : name === 'CLAUDE_BIGGER_IS_BETTER_DIR' ? dir : undefined) },
    process: { run: async (argv: string[]) => (ran.push(argv), { exitCode: 0, stdout: '', stderr: '', isStdoutTruncated: false, ...answer }) },
  }
  const read = async (file: string): Promise<unknown> => {
    try {
      return await readRecords($ as never, file)
    } catch (err) {
      return `threw: ${err instanceof Error ? err.message : String(err)}`
    }
  }
  return { ran, read }
}

test('a feature reads back every line of a file by one call, and a file not there yet is no lines', async () => {
  const text = `${JSON.stringify({ v: 1, kind: 'offered', offer: 'o1' })}\n${JSON.stringify({ v: 1, kind: 'picked', offer: 'o1' })}\n`
  const full = reading({ stdout: text })
  expect(await full.read(DECISIONS)).toEqual({ lines: [{ v: 1, kind: 'offered', offer: 'o1' }, { v: 1, kind: 'picked', offer: 'o1' }], unread: 0 })
  expect(full.ran).toEqual([['/bin/sh', '-c', READ_SCRIPT, 'bigger-is-better', `${DIR}/decisions.jsonl`]])
  expect(await reading({ stdout: '' }).read(EVENTS)).toEqual({ lines: [], unread: 0 })
})

test('a read goes to the folder the variable names', async () => {
  const r = reading({}, '/tmp/proof-run')
  await r.read(EVENTS)
  expect(r.ran.map(argv => argv[4])).toEqual(['/tmp/proof-run/events.jsonl'])
})

test('a file that cannot be read, or comes back cut short, is a throw and never fewer lines', async () => {
  expect(await reading({ exitCode: 1, stderr: 'Permission denied\nmore' }).read(EVENTS)).toBe('threw: events.jsonl could not be read: Permission denied')
  expect(await reading({ exitCode: 2 }).read(EVENTS)).toBe('threw: events.jsonl could not be read: exit 2')
  expect(await reading({ stdout: '{"v":1}\n{"v":1,"ki', isStdoutTruncated: true }).read(EVENTS)).toBe('threw: events.jsonl holds more than could be read whole')
})

// readPage called directly on the same bare engine: one run, answered as the test says.
const pageReading = async (page: string, answer: { exitCode?: number; stdout?: string; stderr?: string; isStdoutTruncated?: boolean }) => {
  const ran: string[][] = []
  const $ = {
    env: { get: async (name: string) => (name === 'HOME' ? HOME : undefined) },
    process: { run: async (argv: string[]) => (ran.push(argv), { exitCode: 0, stdout: '', stderr: '', isStdoutTruncated: false, ...answer }) },
  }
  try {
    return { ran, got: (await readPage($ as never, 'o1', page)) as unknown }
  } catch (err) {
    return { ran, got: `threw: ${err instanceof Error ? err.message : String(err)}` as unknown }
  }
}

test('the read of a page is handed one more than the most bytes the page can be, three for each character, with one exit for a file not there and another for a file over that', async () => {
  const page = '<main>é</main>'
  const r = await pageReading(page, { stdout: page })
  expect(r.got).toBe(page)
  expect(pageMost(page)).toBe(42)
  expect(r.ran).toEqual([['/bin/sh', '-c', PAGE_READ_SCRIPT, 'bigger-is-better', `${DIR}/pages/o1.html`, String(PAGE_ABSENT), '43', String(PAGE_OVER)]])
  expect(PAGE_OVER).not.toBe(PAGE_ABSENT)
  expect(PAGE_OVER).toBeGreaterThan(1)
})

test('a file over the most the page can be is answered as that, with the most in bytes, and a file not there as undefined: neither is a throw', async () => {
  expect((await pageReading('abcd', { exitCode: PAGE_OVER })).got).toEqual({ over: 12 })
  expect((await pageReading('abcd', { exitCode: PAGE_ABSENT })).got).toBeUndefined()
})

test('a page that cannot be read, or comes back cut short though no larger than the page can be, is a throw', async () => {
  expect((await pageReading('abcd', { exitCode: 1, stderr: 'Permission denied\nmore' })).got).toBe('threw: the page could not be read: Permission denied')
  expect((await pageReading('abcd', { stdout: 'ab', isStdoutTruncated: true })).got).toBe('threw: the page holds more than could be read whole')
})

test('a read with nowhere to read from says why, and runs nothing', async () => {
  const r = reading({}, 'proof-run')
  expect(await r.read(EVENTS)).toBe('threw: CLAUDE_BIGGER_IS_BETTER_DIR names proof-run, which is not an absolute path, so the record has nowhere to go')
  expect(r.ran).toEqual([])
})
