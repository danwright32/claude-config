import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { DECISIONS, DIR_ENV, ERRORS, EVENTS, FORMAT, PAGE_ABSENT, PAGE_OVER, PAGE_READ_SCRIPT, READ_SCRIPT, ROTATE_BYTES, ROTATE_SCRIPT, appendArgv, lineOf, linesIn, pageMost, readArgv, errorKept, readPage, readRecords, recordFolder, rotateArgv, rotationStamp, shapeOf } from '../hooks/records.ts'
import { TWO } from './fixtures.ts'
import { FORMAT_1_RESULT_ASKED, FORMAT_4_JUDGE } from './stored-format-4.ts'
import { DIR, HOME, KIT, T0, ask, engine, handed, offer, start, world, type T$ } from './world.ts'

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

test('an append names the folder to make and the file to add to, and the events and errors files rotate at 4 MB', () => {
  const a = appendArgv('/x/records', DECISIONS)
  expect(a.slice(0, 2)).toEqual(['/bin/sh', '-c'])
  expect(a.slice(3)).toEqual(['bigger-is-better', '/x/records', '/x/records/decisions.jsonl'])
  expect(ROTATE_BYTES).toBe(4 * 1024 * 1024)
  for (const file of [EVENTS, ERRORS] as const) expect(rotateArgv('/x/records', 'stamp', file).slice(3)).toEqual(['bigger-is-better', '/x/records', 'stamp', String(4 * 1024 * 1024), file])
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

test('#5606: the events file and the errors file are each moved aside whole at a start once over 4 MB, and the decisions file is never named, however big', KIT, async ($, on) => {
  const w = world($, on)
  w.seedEvents(ROTATE_BYTES)
  const errors = `${JSON.stringify({ v: 1, kind: 'error', doing: 'x'.repeat(ROTATE_BYTES) })}\n`
  w.appended[`${DIR}/errors.jsonl`] = errors
  w.appended[`${DIR}/decisions.jsonl`] = errors
  await start($, w)
  const rotations = w.ran.filter(a => a[2] === ROTATE_SCRIPT)
  expect(rotations.map(a => a.slice(4))).toEqual(['errors.jsonl', 'events.jsonl'].map(file => [DIR, '2026-12-02T15-00-00-000Z-s1', String(ROTATE_BYTES), file]))
  expect(Object.keys(w.ctl.rotated).sort()).toEqual([`${DIR}/rotated/2026-12-02T15-00-00-000Z-s1.errors.jsonl`, `${DIR}/rotated/2026-12-02T15-00-00-000Z-s1.events.jsonl`])
  expect(w.ctl.rotated[`${DIR}/rotated/2026-12-02T15-00-00-000Z-s1.errors.jsonl`] === errors).toBe(true)
  expect(w.errors()).toEqual([])
  expect(w.appended[`${DIR}/decisions.jsonl`] === errors).toBe(true)
  expect(ROTATE_SCRIPT).not.toContain('decisions')
  expect(w.logs).toEqual([])
})

test('#5606: a rotation of one record file that fails says which file it was, does not stop the rotation of the other, and keeps its error in the errors file its line names', KIT, async ($, on) => {
  const w = world($, on)
  w.seedEvents(ROTATE_BYTES)
  w.appended[`${DIR}/errors.jsonl`] = `${JSON.stringify({ v: 1, kind: 'error', doing: 'x'.repeat(ROTATE_BYTES) })}\n`
  w.ctl.rotateFails = { 'events.jsonl': 'mv: rename: Permission denied' }
  await start($, w)
  expect(Object.keys(w.ctl.rotated)).toEqual([`${DIR}/rotated/2026-12-02T15-00-00-000Z-s1.errors.jsonl`])
  expect(w.logs).toHaveLength(1)
  expect(w.logs[0]).toContain(`${FAILED}rotate its events file (mv: rename: Permission denied)`)
  expect(w.errors().map(l => l.doing)).toEqual(['rotate its events file'])
  w.appended[`${DIR}/errors.jsonl`] = `${JSON.stringify({ v: 1, kind: 'error', doing: 'x'.repeat(ROTATE_BYTES) })}\n`
  w.ctl.rotated = {}
  w.ctl.rotateFails = { 'errors.jsonl': 'mv: rename: No space left on device' }
  await start($, w)
  expect(Object.keys(w.ctl.rotated)).toEqual([`${DIR}/rotated/2026-12-02T15-00-00-000Z-s1.events.jsonl`])
  expect(w.logs.at(-1)).toContain(`${FAILED}rotate its errors file (mv: rename: No space left on device), so the file stays where it was and nothing was lost`)
  expect(w.errors().at(-1)).toMatchObject({ kind: 'error', doing: 'rotate its errors file', error: 'mv: rename: No space left on device' })
})

test('R13: a rotation that fails says so, loses nothing and keeps its error', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.rotateFails = { 'events.jsonl': 'mv: rename: Permission denied' }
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
  w.ctl.rotateFails = { 'events.jsonl': 'mv: rename: Permission denied' }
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

const HIS_WORDS = 'does the quokka ledger still run each tuesday'
const PIECES = ['quokka', 'ledger', 'tuesday', 'run each']
const TYPED_ENTRY = { ...FORMAT_4_JUDGE.parts.typed[0], words: HIS_WORDS }
const UNREAD_OWED = { ...FORMAT_4_JUDGE, kind: 'mislaid', parts: { ...FORMAT_4_JUDGE.parts, typed: [TYPED_ENTRY] } }
const WHOLE = JSON.stringify(UNREAD_OWED)
const CUT_OFF = WHOLE.slice(0, WHOLE.indexOf('ledger') + 'ledger'.length)
const nested = (depth: number, inside: unknown): unknown => (depth === 0 ? inside : { held: nested(depth - 1, inside) })
const HOLDING: readonly (readonly [string, unknown])[] = [
  ['a question with typed entries where its format keeps them', UNREAD_OWED],
  ['the record beside a result with typed entries', { ...FORMAT_1_RESULT_ASKED, offer: 'o9', typed: [{ ...TYPED_ENTRY, step: 'judge' }] }],
  ['a record cut off as text', CUT_OFF],
  ['his words alone', HIS_WORDS],
  ['a list of his words', [HIS_WORDS, [HIS_WORDS], { said: HIS_WORDS }]],
  ['his words under a field no format has', { v: 4, typed: HIS_WORDS, parts: { header: HIS_WORDS, typed: { words: HIS_WORDS } } }],
  ['his words as the name of a field', { v: 4, [HIS_WORDS]: 1, parts: { [`${HIS_WORDS}?`]: { [HIS_WORDS]: [HIS_WORDS] } } }],
  ['his words deeper than the shape goes', nested(40, { typed: [TYPED_ENTRY] })],
  ['his words in more fields than the shape lists', Object.fromEntries(Array.from({ length: 5000 }, (_, i) => [`f${i}`, [HIS_WORDS, { words: HIS_WORDS }]]))],
]

test('#5579: the shape of a stored value holds none of its text, wherever the text stands in it', () => {
  for (const [what, value] of HOLDING) {
    const shape = JSON.stringify(shapeOf(value))
    for (const piece of PIECES) expect(`${what}: ${shape.includes(piece) ? `holds "${piece}"` : 'clean'}`).toBe(`${what}: clean`)
  }
  for (const [what, value] of HOLDING) expect(`${what}: ${JSON.stringify(value).includes('quokka')}`).toBe(`${what}: true`)
})

test('#5579: the shape says enough to find the fault: the names of the fields, the type of each, each length, and each number and true or false as it is', () => {
  expect(shapeOf(UNREAD_OWED)).toEqual({
    v: 4,
    id: 'string of 2',
    kind: 'string of 7',
    subject: 'string of 23',
    main: 'string of 6',
    branch: 'string of 16',
    lasting: true,
    shown: 'string of 23',
    at: 'string of 24',
    session: 'string of 2',
    headless: false,
    offer: 'string of 2',
    due: { at: 'string of 24', by: 'string of 5' },
    called: 'string of 38',
    parts: {
      header: 'string of 6',
      about: { kind: 'string of 6', sentence: 'string of 56', label: 'string of 20', day: 'string of 10' },
      facts: ['string of 61', 'string of 42', 'string of 60'],
      question: 'string of 30',
      answers: [
        { chose: 'string of 3', label: 'string of 14', does: 'string of 42', tells: 'string of 37' },
        { chose: 'string of 7', label: 'string of 12', does: 'string of 56', tells: 'string of 31' },
      ],
      step: 'string of 5',
      recommend: { chose: 'string of 7', why: 'string of 52', at: 'string of 24', session: 'string of 2' },
      typed: [{ at: 'string of 24', day: 'string of 10', words: `string of ${HIS_WORDS.length}`, wording: 1, reply: { at: 'string of 24', text: 'string of 64' } }],
      wording: 2,
      lastAsked: { at: 'string of 24', wording: 1, session: 'string of 2' },
    },
  })
  expect(shapeOf(CUT_OFF)).toBe(`string of ${CUT_OFF.length}`)
  expect(shapeOf(null)).toBe(null)
  expect(shapeOf([1, null, true, 'x', []])).toEqual([1, null, true, 'string of 1', []])
})

test('#5579: a field is named only where its name is one bare name, and any other is shown by its place and its length', () => {
  expect(shapeOf({ kindOfWork: 'x', 'two words': 'x', [HIS_WORDS]: 'x', under_score: 'x', ['a'.repeat(33)]: 'x', '': 'x' })).toEqual({
    kindOfWork: 'string of 1',
    '(field 2, a name of 9 characters)': 'string of 1',
    [`(field 3, a name of ${HIS_WORDS.length} characters)`]: 'string of 1',
    '(field 4, a name of 11 characters)': 'string of 1',
    '(field 5, a name of 33 characters)': 'string of 1',
    '(field 6, a name of 0 characters)': 'string of 1',
  })
  const own = JSON.parse('{"__proto__":"x","constructor":"y"}') as unknown
  expect(JSON.stringify(shapeOf(own))).toBe('{"(field 1, a name of 9 characters)":"string of 1","constructor":"string of 1"}')
})

test('#5579: the shape has a size limit: past its depth a record or a list is its count, and past its count the rest is a number', () => {
  const deep = JSON.stringify(shapeOf(nested(40, { typed: [TYPED_ENTRY] })))
  expect(deep.endsWith(`"object of 1"${'}'.repeat(8)}`)).toBe(true)
  expect(JSON.stringify(shapeOf(nested(8, [1, 2, 3])))).toBe(`${'{"held":'.repeat(8)}"list of 3"${'}'.repeat(8)}`)
  const wide = shapeOf(Object.fromEntries(Array.from({ length: 5000 }, (_, i) => [`f${i}`, [HIS_WORDS, { words: HIS_WORDS }]]))) as Record<string, unknown>
  expect(Object.keys(wide).at(-1)).toMatch(/^\(and \d+ more fields\)$/)
  expect(Object.keys(wide).length).toBeLessThan(400)
  const long = shapeOf(Array.from({ length: 5000 }, () => HIS_WORDS)) as unknown[]
  expect(long.at(-1)).toMatch(/^and \d+ more$/)
  for (const [what, value] of HOLDING) expect(`${what}: ${JSON.stringify(shapeOf(value)).length < 20_000}`).toBe(`${what}: true`)
})

test('#5579: a stored value that did not read is kept in the errors file as its shape: which record, why, and no text of the value, in that line or any other the guard writes or shows', async () => {
  const w = engine({})
  const doing = "read what the store held as a pass for 12-faster-report in app, in its store as pass:k1, its shape kept here before a claim under Dan's pick is written over it"
  const answered: string[] = []
  for (const [, value] of HOLDING) answered.push(await errorKept(w.$ as never, doing, 'its kind is none a pass has', value))
  const lines = w.errors()
  expect(lines).toHaveLength(HOLDING.length)
  for (const [i, [what]] of HOLDING.entries()) {
    const line = JSON.stringify(lines[i])
    for (const piece of PIECES) expect(`${what}: ${line.includes(piece) ? `its line holds "${piece}"` : 'clean'}`).toBe(`${what}: clean`)
  }
  expect([...new Set(answered)]).toEqual(['its shape is kept in ~/.claude-bigger-is-better/errors.jsonl, and none of its text'])
  for (const [i, [, value]] of HOLDING.entries()) {
    expect(lines[i]).toMatchObject({ kind: 'error', doing, error: 'its kind is none a pass has' })
    expect(Object.keys(lines[i] ?? {}).sort()).toEqual(['at', 'doing', 'error', 'headless', 'kind', 'session', 'shape', 'v'])
    expect(lines[i]?.shape).toEqual(JSON.parse(JSON.stringify(shapeOf(value))))
  }
  expect(lines[0]?.shape).toMatchObject({ v: 4, kind: 'string of 7', parts: { typed: [{ words: `string of ${HIS_WORDS.length}` }] } })
  const written = JSON.stringify([w.files, w.logs])
  for (const piece of PIECES) expect(written).not.toContain(piece)
  expect(w.logs).toEqual([])
  w.ctl.appendFails = ['errors.jsonl']
  expect(await errorKept(w.$ as never, doing, 'its kind is none a pass has', UNREAD_OWED).catch((err: unknown) => String(err))).toContain('No space left on device')
  expect(w.errors()).toHaveLength(HOLDING.length)
})
