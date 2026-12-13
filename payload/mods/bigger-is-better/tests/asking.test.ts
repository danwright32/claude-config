import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { askInput, offer as offerFeature, pickedAt, pickerOf, readOffer } from '../hooks/offer.ts'
import { NOT_SHOWN_LINES } from '../hooks/page-state.ts'
import { OWED_SOURCE, callFor, owed as owedFeature, readOwed } from '../hooks/owed.ts'
import { NONE, TWO, TWO_QUESTION } from './fixtures.ts'
import { FORMAT_4_JUDGE } from './stored-format-4.ts'
import { PROCESS_SCRIPT } from '../hooks/asking.ts'
import { RECORD, batchOf } from '../hooks/batch.ts'
import { APP, KIT, KIT_SCOPE_LIVE, OWN_PROCESS, T0, ask, atRest, batched, end, engine, handed, night, offer, onBranch, said, start, treeWorld, world, type R, type T$, type TW, type W } from './world.ts'

// One dialog on a question or an offer at a time (#4582). The rules are numbered as the issue
// numbers them. Two sessions are two processes: a test's own session runs in OWN_PROCESS, and
// another session is the same world asked from another session id, folder and process. Invented
// throughout: a slow report page and a broken sign in, in a made up app checked out at /w/app.

const MINUTE = 60_000
const HOUR = 60 * MINUTE
const iso = (ms: number) => new Date(ms).toISOString()
const FAILED = 'The bigger is better guard could not '
/** The process another session runs in. */
const OTHER = { pid: 5200, started: 'Mon Dec 7 09:30:00 2026' }
type Hooks = Parameters<typeof world>[1]
type Kept = Record<string, unknown> & { asking?: Record<string, unknown> }

/** Calls made from another session, in a process of its own, while the first session's process runs on. It works in `cwd`. */
const elsewhere = async <T>(w: W, tctl: { session?: string } | undefined, calls: () => Promise<T>, cwd = '/w/other'): Promise<T> => {
  const was = { session: w.ctl.session, cwd: w.ctl.cwd, process: w.ctl.process }
  const tree = tctl?.session
  w.ctl.running[OWN_PROCESS.pid] = OWN_PROCESS.started
  Object.assign(w.ctl, { session: 's2', cwd, process: OTHER })
  if (tctl !== undefined) tctl.session = 's2'
  try {
    return await calls()
  } finally {
    Object.assign(w.ctl, was)
    if (tctl !== undefined) tctl.session = tree
    delete w.ctl.running[OWN_PROCESS.pid]
  }
}
/** A dialog another session's process recorded as open at `at`, with that process running or not. */
const openElsewhere = (w: W, key: string, at: number, runs: boolean | string = true) => {
  const asking = { session: 's2', pid: OTHER.pid, started: OTHER.started, cwd: '/w/other', at: iso(at) }
  const kept = w.store[key] as Kept
  // An offer holds the record beside its own fields; a question lies under the format that holds one, naming the format it rests in.
  w.land(key, key.startsWith('offer:') ? { ...kept, asking } : { ...kept, v: 7, under: kept.under ?? kept.v, asking })
  if (runs !== false) w.ctl.running[OTHER.pid] = runs === true ? OTHER.started : runs
  return asking
}
const refusals = (w: W, kind: string) => w.events().filter(l => l.kind === kind && l.why === 'asked-elsewhere')
const lapsed = (w: W) => w.events().filter(l => l.kind === 'asking-lapsed')

// ---- An offer's own picker ----

const offered = async ($: T$, on: Hooks, input: object = TWO) => {
  const w = world($, on)
  await start($, w)
  return { w, call: handed(await offer($, input)) }
}

test("rule 1: while one session's dialog on an offer is open, another session's dialog on it is refused before Dan is asked, and that session is told which session has it, its folder and when it opened", KIT, async ($, on) => {
  const { w, call } = await offered($, on)
  let second: R | undefined
  let during: Kept | undefined
  w.ctl.whileOpenAsync = async () => {
    w.ctl.whileOpenAsync = undefined
    during = JSON.parse(JSON.stringify(w.store['offer:o1'])) as Kept
    second = await elsewhere(w, undefined, () => ask($, call))
  }
  w.ctl.answer = 'Bigger (Recommended)'
  const first = await ask($, call)
  // The record names the asking session, its process and its folder.
  expect(during?.asking).toEqual({ session: 's1', pid: OWN_PROCESS.pid, started: OWN_PROCESS.started, cwd: '/w/app', at: iso(T0) })
  expect(second?.deny).toContain('Dan is already being asked to choose on offer o1 in another session: the one working in /w/app (session s1), where the dialog opened less than a minute ago.')
  expect(second?.deny).toContain('One dialog on it is open at a time, so nothing was asked here and nothing is recorded.')
  expect(second?.deny).toContain('Send the same call again only once that dialog is closed: an offer still waiting is asked then, and one already answered is refused naming his answer.')
  // Dan was shown one dialog, and it is the first session's.
  expect(w.asked).toHaveLength(1)
  expect(refusals(w, 'picker-refused')).toMatchObject([{ offer: 'o1', session: 's2', asking: { session: 's1', pid: OWN_PROCESS.pid } }])
  expect(first.deny).toBeUndefined()
  expect(said(first)).toContain('Recorded on offer o1.')
  expect(w.store['offer:o1']).toMatchObject({ state: 'picked', picked: { picked: 'bigger', session: 's1' } })
  expect(w.logs).toEqual([])
})

test('rule 1: a dialog another running session opened minutes ago refuses this one, and the refusal says how many minutes', KIT, async ($, on) => {
  const { w, call } = await offered($, on)
  const asking = openElsewhere(w, 'offer:o1', T0 - 7 * MINUTE)
  const r = await ask($, call)
  expect(r.deny).toContain('in another session: the one working in /w/other (session s2), where the dialog opened 7 minutes ago.')
  expect(w.asked).toEqual([])
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending', asking })
  expect(w.looked).toEqual([OWN_PROCESS.pid, OTHER.pid])
})

test('rule 2: a dialog whose session process has ended never refuses another: Dan is asked, and the record becomes this session\'s', KIT, async ($, on) => {
  const { w, call } = await offered($, on)
  openElsewhere(w, 'offer:o1', T0 - MINUTE, false)
  let during: Kept | undefined
  w.ctl.whileOpen = () => void (during = JSON.parse(JSON.stringify(w.store['offer:o1'])) as Kept)
  w.ctl.answer = 'As asked'
  const r = await ask($, call)
  expect(r.deny).toBeUndefined()
  expect(w.asked).toHaveLength(1)
  expect(during?.asking).toMatchObject({ session: 's1', pid: OWN_PROCESS.pid })
  expect(lapsed(w)).toMatchObject([{ offer: 'o1', why: 'process-ended', asking: { session: 's2', pid: OTHER.pid } }])
  expect(w.store['offer:o1']).toMatchObject({ state: 'picked', picked: { picked: 'asked' } })
})

test('rule 2: a process number that runs again as a later process is not the session that asked, so its dialog refuses nobody', KIT, async ($, on) => {
  const { w, call } = await offered($, on)
  openElsewhere(w, 'offer:o1', T0 - MINUTE, 'Mon Dec 7 14:45:10 2026')
  w.ctl.answer = 'As asked'
  expect((await ask($, call)).deny).toBeUndefined()
  expect(w.asked).toHaveLength(1)
  expect(lapsed(w)).toMatchObject([{ offer: 'o1', why: 'process-ended' }])
})

test('rule 2: a dialog opened 2 hours ago refuses nobody though its process still runs, and one a minute short of that still does', KIT, async ($, on) => {
  const { w, call } = await offered($, on)
  openElsewhere(w, 'offer:o1', T0 - 2 * HOUR + MINUTE)
  expect((await ask($, call)).deny).toContain('where the dialog opened 119 minutes ago.')
  expect(w.asked).toEqual([])
  openElsewhere(w, 'offer:o1', T0 - 2 * HOUR)
  w.ctl.answer = 'As asked'
  expect((await ask($, call)).deny).toBeUndefined()
  expect(w.asked).toHaveLength(1)
  expect(lapsed(w)).toMatchObject([{ offer: 'o1', why: 'too-old' }])
  // The process was not asked about once the record was too old to count.
  expect(w.looked.filter(pid => pid === OTHER.pid)).toHaveLength(1)
})

for (const [how, answer, denied] of [
  ['closes by itself while he is away', 'afk', undefined],
  ['is closed with no answer', undefined, undefined],
  ['is answered in his own words', 'What does the cache cost?', undefined],
  ['is answered Explain in a page', 'Explain in a page', undefined],
  ['is refused beneath the guard', 'As asked', 'Dan declined to answer'],
] as const)
  test(`rule 3: an offer whose dialog ${how} holds no record of an open dialog afterwards, still waits, and is asked in another session`, KIT, async ($, on) => {
    const { w, call } = await offered($, on)
    let during: Kept | undefined
    w.ctl.whileOpen = () => void (during = JSON.parse(JSON.stringify(w.store['offer:o1'])) as Kept)
    w.ctl.answer = answer
    w.ctl.askDenied = denied
    await ask($, call)
    if (denied === undefined) expect(during?.asking).toMatchObject({ session: 's1' })
    expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
    expect((w.store['offer:o1'] as Kept).asking).toBeUndefined()
    w.ctl.whileOpen = undefined
    w.ctl.askDenied = undefined
    w.ctl.answer = 'As asked'
    const before = w.asked.length
    // A page asked for with no publish of it since is said in the picker the guard then takes.
    const q = call.questions[0] as { question: string; options: { label: string }[] }
    const then = answer === 'Explain in a page' ? { ...call, questions: [{ ...q, question: `${q.question}\n${NOT_SHOWN_LINES['no-publish']}`, options: q.options.filter(o => o.label !== 'Explain in a page') }] } : call
    const second = await elsewhere(w, undefined, () => ask($, then))
    expect(second.deny).toBeUndefined()
    expect(w.asked).toHaveLength(before + 1)
    expect(w.store['offer:o1']).toMatchObject({ state: 'picked', picked: { picked: 'asked', session: 's2' } })
  })

test('rule 3: an answered offer holds his answer and no record of an open dialog, written in the one write', KIT, async ($, on) => {
  const { w, call } = await offered($, on, NONE)
  w.ctl.answer = 'Look for a bigger version'
  await ask($, call)
  expect(w.store['offer:o1']).toMatchObject({ state: 'declined' })
  expect((w.store['offer:o1'] as Kept).asking).toBeUndefined()
  // One write opened the dialog and one answered it: nothing was written to clear the record.
  expect(w.versions['offer:o1']).toBe(3)
})

test('rule 3: a session asks again on an offer whose record of an open dialog is its own, left by a dialog of its own that never closed it', KIT, async ($, on) => {
  const { w, call } = await offered($, on)
  const kept = w.store['offer:o1'] as Kept
  w.land('offer:o1', { ...kept, asking: { session: 's0', pid: OWN_PROCESS.pid, started: OWN_PROCESS.started, cwd: '/w/app', at: iso(T0 - MINUTE) } })
  w.ctl.answer = 'As asked'
  expect((await ask($, call)).deny).toBeUndefined()
  expect(w.asked).toHaveLength(1)
  expect(lapsed(w)).toEqual([])
})

test("ps failing at every look, the session's own first, is said as the guard's own failure, and the dialog goes ahead with the other record left as it is", KIT, async ($, on) => {
  const { w, call } = await offered($, on)
  const asking = openElsewhere(w, 'offer:o1', T0 - MINUTE)
  w.ctl.psFails = 'ps: operation not permitted'
  w.ctl.answer = 'afk'
  const r = await ask($, call)
  expect(r.deny).toBeUndefined()
  expect(w.asked).toHaveLength(1)
  expect(w.logs[0]).toContain(`${FAILED}record that the dialog on offer o1 is open (ps could not say whether process ${OWN_PROCESS.pid} is running (exit 2: ps: operation not permitted)), so the dialog went ahead with no record of it`)
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending', asking })
})

// Whether the other session still runs is not known, so the guard neither refuses on a reading it
// did not get (rule 2) nor writes over a record that may still count (rule 1): the dialog goes
// ahead with the other record left as it is, and the failure is said.
test("ps failing only at the look at the other session's process is said naming that process, refuses no dialog, and never writes over the other session's record", KIT, async ($, on) => {
  const { w, call } = await offered($, on)
  const asking = openElsewhere(w, 'offer:o1', T0 - MINUTE)
  w.ctl.psFails = { pid: OTHER.pid, says: 'ps: operation not permitted' }
  w.ctl.answer = 'afk'
  const r = await ask($, call)
  expect(r.deny).toBeUndefined()
  expect(w.asked).toHaveLength(1)
  // The look at this session's own process was answered, and only the other one failed.
  expect(w.looked).toEqual([OWN_PROCESS.pid, OTHER.pid])
  expect(w.logs).toEqual([expect.stringContaining(`${FAILED}record that the dialog on offer o1 is open (ps could not say whether process ${OTHER.pid} is running (exit 2: ps: operation not permitted)), so the dialog went ahead with no record of it`)])
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending', asking })
  expect(lapsed(w)).toEqual([])
})

test('rule 4: an offer stored under an earlier format holds no record of an open dialog, is asked as before, and keeps its format once answered', KIT, async ($, on) => {
  const { w, call } = await offered($, on)
  const { asking: _none, ...kept } = w.store['offer:o1'] as Kept
  w.land('offer:o1', { ...kept, v: 3 })
  let during: Kept | undefined
  w.ctl.whileOpen = () => void (during = JSON.parse(JSON.stringify(w.store['offer:o1'])) as Kept)
  w.ctl.answer = 'As asked'
  expect((await ask($, call)).deny).toBeUndefined()
  expect(during).toEqual({ ...kept, v: 3 })
  expect(w.store['offer:o1']).toMatchObject({ v: 3, state: 'picked', picked: { picked: 'asked' } })
  expect(w.looked).toEqual([])
})

test('an offer sent again under its id while a dialog on it is open keeps the record of that dialog', KIT, async ($, on) => {
  const { w } = await offered($, on)
  const asking = openElsewhere(w, 'offer:o1', T0 - MINUTE)
  expect((await offer($, TWO)).deny).toBeUndefined()
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending', asking })
})

// A world where another writer gets to offer o1 between this hook's read of it and its write of
// the record that its dialog is open, once. `lands` is handed that world and writes what the other
// writer leaves there.
const openingRaced = ($: unknown, on: Hooks, lands: (w: W) => void) => {
  const seen = { landed: 0 }
  const held: { w?: W } = {}
  const w = world($, on, {}, {
    storeSet: e => {
      const opens = (e.value as Kept | undefined)?.asking !== undefined
      if (e.key !== 'offer:o1' || !opens || held.w === undefined || seen.landed > 0) return undefined
      seen.landed += 1
      lands(held.w)
      return undefined
    },
  })
  held.w = w
  return { w, seen }
}

test("rule 1: of two sessions opening a dialog on one offer at the same moment only one records it: the write that lost reads the other's record and its dialog is refused", KIT, async ($, on) => {
  const { w, seen } = openingRaced($, on, other => void openElsewhere(other, 'offer:o1', T0))
  await start($, w)
  const call = handed(await offer($, TWO))
  w.ctl.answer = 'As asked'
  const r = await ask($, call)
  expect(seen.landed).toBe(1)
  expect(r.deny).toContain('Dan is already being asked to choose on offer o1 in another session: the one working in /w/other (session s2), where the dialog opened less than a minute ago.')
  expect(w.asked).toEqual([])
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending', asking: { session: 's2', pid: OTHER.pid } })
  expect(refusals(w, 'picker-refused')).toMatchObject([{ offer: 'o1', session: 's1', asking: { session: 's2' } }])
  expect(w.logs).toEqual([])
})

test("rule 1: another session's record that lands while this session's process is looked up, after the read and before the write, is never written over: the write is made over the version that was read, so it loses and the dialog is refused", KIT, async ($, on) => {
  // Armed once the offer is made, so the first look of the dialog's hook is the one it lands in.
  const seen = { armed: false, landed: 0 }
  const held: { w?: W } = {}
  const w = world($, on, {}, {
    run: argv => {
      if (argv[2] !== PROCESS_SCRIPT || held.w === undefined || !seen.armed || seen.landed > 0) return undefined
      seen.landed += 1
      openElsewhere(held.w, 'offer:o1', T0)
      return undefined
    },
  })
  held.w = w
  await start($, w)
  const call = handed(await offer($, TWO))
  seen.armed = true
  w.ctl.answer = 'As asked'
  const r = await ask($, call)
  expect(seen.landed).toBe(1)
  expect(r.deny).toContain('Dan is already being asked to choose on offer o1 in another session: the one working in /w/other (session s2), where the dialog opened less than a minute ago.')
  expect(w.asked).toEqual([])
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending', asking: { session: 's2', pid: OTHER.pid } })
  expect(w.looked).toEqual([OWN_PROCESS.pid, OTHER.pid])
})

test('an offer answered between the check of its picker and the opening of its dialog is not asked: the session is told to send the call again, which then names his answer', KIT, async ($, on) => {
  const { w, seen } = openingRaced($, on, other => other.land('offer:o1', pickedElsewhere(other.store['offer:o1'], 'asked')))
  await start($, w)
  const call = handed(await offer($, TWO))
  const r = await ask($, call)
  expect(seen.landed).toBe(1)
  expect(r.deny).toBe(
    'Offer o1 no longer waits as it did when this picker was checked: it was answered, changed or removed since. Nothing was asked and nothing is recorded. ' +
      'Send the same call again: an offer still waiting is asked then, and one already answered is refused naming his answer.',
  )
  expect(w.asked).toEqual([])
  expect(w.events().filter(l => l.kind === 'picker-refused')).toMatchObject([{ offer: 'o1', why: 'changed' }])
  expect((await ask($, call)).deny).toContain('Offer o1 was already answered: Dan chose As asked.')
})

test("a record of an open dialog the store would not let this session take off is said as the guard's own failure, refuses another session while this one's process runs, and never refuses this session", KIT, async ($, on) => {
  const { w, call } = await offered($, on)
  w.ctl.whileOpen = () => void (w.ctl.setFails = true)
  w.ctl.answer = 'afk'
  await ask($, call)
  expect(w.logs).toEqual([
    `${FAILED}clear the record that the dialog on offer o1 is open (the store could not be written), so where this session's record of it is still there, other sessions are refused a dialog on it until this session asks again, its process ends or 2 hours pass; the error is kept in ~/.claude-bigger-is-better/errors.jsonl.`,
  ])
  w.ctl.whileOpen = undefined
  w.ctl.setFails = false
  expect((w.store['offer:o1'] as Kept).asking).toMatchObject({ session: 's1' })
  const second = await elsewhere(w, undefined, () => ask($, call))
  expect(second.deny).toContain('Dan is already being asked to choose on offer o1 in another session: the one working in /w/app (session s1)')
  expect(w.asked).toHaveLength(1)
  w.ctl.answer = 'As asked'
  expect((await ask($, call)).deny).toBeUndefined()
  expect(w.asked).toHaveLength(2)
  expect(w.store['offer:o1']).toMatchObject({ state: 'picked', picked: { picked: 'asked', session: 's1' } })
  expect((w.store['offer:o1'] as Kept).asking).toBeUndefined()
})

// The picker's catch, asked as Claude Code asks it at a cut (tests/offer.test.ts says why).
type Catch = ($: unknown, e: unknown, next: unknown) => unknown
const catchOf = (feature: (on: never, tool: never) => void): Catch => {
  let caught: Catch | undefined
  const record = (name: string, matcher: unknown) => ({
    catch: (c: Catch) => void (name === 'tool.call' && (matcher as { tool?: string } | undefined)?.tool === 'AskUserQuestion' && (caught = c)),
  })
  feature(record as never, (() => {}) as never)
  if (caught === undefined) throw new Error("the feature registered no catch on its dialog's hook")
  return caught
}
const cutNext = (called: boolean, settled?: unknown, kind = 'error') => {
  const next = Object.assign(async () => ((next.times += 1), settled), { called, times: 0, error: { kind, message: 'the hook was cut here' } })
  return next
}
const two = () => readOffer(TWO)
const AT = iso(T0)
const OWN_ASKING = { session: 's1', pid: OWN_PROCESS.pid, started: OWN_PROCESS.started, cwd: '/w/app', at: AT }
const OTHER_ASKING = { session: 's2', pid: OTHER.pid, started: OTHER.started, cwd: '/w/other', at: AT }
const PENDING = { v: 4, id: 'o1', state: 'pending', at: AT, session: 's1', headless: false, agent: null, offer: two() }
const OWN_CALL = { tool: 'AskUserQuestion', tool_use_id: 'q1', ...askInput('o1', pickerOf(two())) }
const dialogSaid = (label: string) => ({ result: { questions: [{ question: TWO_QUESTION }], answers: { [TWO_QUESTION]: label } } })

for (const called of [false, true])
  test(`rule 3: a hook cut ${called ? 'after Dan answered' : 'before the dialog opened'} leaves no record of an open dialog on the offer, so it is asked again`, async () => {
    const w = engine({ 'offer:o1': { ...PENDING, asking: OWN_ASKING } })
    const r = (await catchOf(offerFeature as never)(w.$, OWN_CALL, cutNext(called, dialogSaid('As asked')))) as R
    if (!called) expect(r.deny).toContain('the bigger is better guard could not check this call')
    expect(w.store['offer:o1']).toEqual(PENDING)
  })

test("a cut hook's catch never clears a record another session's process wrote", async () => {
  const w = engine({ 'offer:o1': { ...PENDING, asking: OTHER_ASKING } })
  w.ctl.running[OTHER.pid] = OTHER.started
  await catchOf(offerFeature as never)(w.$, OWN_CALL, cutNext(false))
  expect(w.store['offer:o1']).toEqual({ ...PENDING, asking: OTHER_ASKING })
})

// ---- Rule 5: the error line names the answer that was refused ----

const pickedElsewhere = (stored: unknown, picked: 'asked' | 'bigger'): unknown => ({ ...atRest(stored as object), state: 'picked', picked: { picked, recommended: 'bigger', at: AT, session: 's2' } })

test("rule 5: an offer's answer refused because another is already stored is written to the errors file with the answer that was refused", KIT, async ($, on) => {
  const { w, call } = await offered($, on)
  w.ctl.whileOpen = () => {
    w.store['offer:o1'] = pickedElsewhere(w.store['offer:o1'], 'asked')
    w.ctl.whileOpen = undefined
  }
  w.ctl.answer = 'Bigger (Recommended)'
  await ask($, call)
  expect(w.errors()).toHaveLength(1)
  expect(w.errors()[0]).toMatchObject({
    doing: "record Dan's choice on offer o1",
    error: 'the offer was answered while this dialog was open (Offer o1 was already answered: Dan chose As asked. The answer refused here is Bigger (Recommended).)',
  })
  expect(w.store['offer:o1']).toMatchObject({ state: 'picked', picked: { picked: 'asked' } })
})

test('rule 5: a pick given at another question and refused because the offer already holds another names the pick that was refused', async () => {
  const w = engine({ 'offer:o1': pickedElsewhere(PENDING, 'asked') })
  const at = { owed: 't1', label: 'Build the bigger version', question: 'Which?' }
  await expect(pickedAt(w.$ as never, 'o1', 'bigger', two(), at)).rejects.toThrow(
    'the offer was answered while his answer was being recorded (Offer o1 was already answered: Dan chose As asked. The answer refused here is Bigger (Recommended).)',
  )
})

test('rule 5: a cut hook that finds another answer stored than its dialog gave writes the refused answer to the errors file', async () => {
  const w = engine({ 'offer:o1': pickedElsewhere(PENDING, 'asked') })
  await catchOf(offerFeature as never)(w.$, OWN_CALL, cutNext(true, dialogSaid('Bigger (Recommended)')))
  expect(w.errors()).toMatchObject([{ doing: "record Dan's answer on offer o1", error: 'it failed, and the store already held As asked. The answer refused here is Bigger (Recommended).' }])
})

// An answer that is none of the picker's labels is words Dan typed, which no record file may hold.
const TYPED = 'Could you fold the export in too, before either one?'
const TYPED_REFUSED = "The answer refused here is words Dan typed, which no file of the guard's keeps."
const inAnyFile = (files: Record<string, string>, words: string) => Object.keys(files).filter(name => files[name]?.includes(words))

test("rule 5: a cut hook whose dialog on an offer gave words Dan typed writes only that he typed to the errors file, his words to no record file, and still tells the session what he said", async () => {
  const w = engine({ 'offer:o1': pickedElsewhere(PENDING, 'asked') })
  const r = (await catchOf(offerFeature as never)(w.$, OWN_CALL, cutNext(true, dialogSaid(TYPED)))) as R
  expect(inAnyFile(w.files, 'fold the export')).toEqual([])
  expect(w.errors()).toMatchObject([{ doing: "record Dan's answer on offer o1", error: `it failed, and the store already held As asked. ${TYPED_REFUSED}` }])
  expect(said(r)).toContain(`For the store holds As asked for offer o1, and this dialog answered ${TYPED}.`)
})

// ---- A question the guard owes ----

const URGENT = 'mcp__bigger-is-better__urgent'
const RECOMMEND = 'mcp__bigger-is-better__recommend'
const PATCH = { broken: 'Sign in fails for every agent since the 2 PM deploy.', path: `${APP}/src/signin.ts` }
const KEEP_PATCH = 'Keep the patch (Recommended)'
const DEEPER = 'Start the deeper fix'
type Call = { questions: Record<string, unknown>[]; metadata: { source: string } }
const tool = async ($: T$, name: string, input: object) => (await $.tool.call({ tool: name, tool_use_id: 't1', ...input } as never)) as R
const callIn = (text: string): Call => {
  const line = text
    .replace('exactly this input: ', 'exactly this input:\n')
    .split('\n')
    .find(l => l.startsWith('{') && l.includes(`"${OWED_SOURCE}:`))
  if (line === undefined) throw new Error(`no call for a question in: ${text}`)
  return JSON.parse(line)
}
/** The deeper fix question of an urgent patch, due and recommended on, and the call that asks it. */
const due = async ($: T$, on: Parameters<typeof treeWorld>[1]) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('hotfix-signin')
  await start($, w)
  await tool($, URGENT, PATCH)
  w.tctl.prs['31'] = { number: 31, state: 'MERGED', headRefName: 'hotfix-signin', closingIssuesReferences: [] }
  await w.call($, 'Bash', { command: 'gh pr merge 31 --squash' })
  await end($, w)
  const r = (await $.tool.call({ tool: RECOMMEND, tool_use_id: 'rec-t1', question: 't1', why: 'The patch covers it.', recommend: 'patch' } as never)) as R
  expect(r.deny).toBeUndefined()
  return { w, call: callIn(said(r)) }
}
const question = (w: TW) => w.store['owed:t1'] as Kept

test("rule 1: while one session's dialog on a question is open, another session's dialog on it is refused before Dan is asked, and that session is told which session has it", KIT, async ($, on) => {
  const { w, call } = await due($, on)
  const rest = question(w).v
  let second: R | undefined
  let during: Kept | undefined
  w.ctl.whileOpenAsync = async () => {
    w.ctl.whileOpenAsync = undefined
    during = JSON.parse(JSON.stringify(question(w))) as Kept
    second = await elsewhere(w, w.tctl, () => ask($, call))
  }
  w.ctl.answer = KEEP_PATCH
  const first = await ask($, call)
  // While its dialog is open the question lies under the format that holds the record, and names the format it rests in.
  expect(during).toMatchObject({ v: 7, under: rest, asking: { session: 's1', pid: OWN_PROCESS.pid, started: OWN_PROCESS.started, cwd: '/w/app', at: iso(T0) } })
  expect(second?.deny).toContain('Dan is already being asked the question on t1 in another session: the one working in /w/app (session s1), where the dialog opened less than a minute ago.')
  expect(second?.deny).toContain('One dialog on it is open at a time, so nothing was asked here and nothing is recorded.')
  expect(second?.deny).toContain('Send the same call again only once that dialog is closed: a question still owed is asked then, and one already answered is refused naming his answer.')
  expect(w.asked).toHaveLength(1)
  expect(refusals(w, 'owed-ask-refused')).toMatchObject([{ owed: 't1', session: 's2', asking: { session: 's1', pid: OWN_PROCESS.pid } }])
  expect(said(first)).toContain('Dan chose Keep the patch: nothing more is built for it. Recorded on t1.')
  // Answered, it rests in the format it had, with no record of the dialog.
  expect(question(w)).toMatchObject({ v: rest, answer: { chose: 'patch', session: 's1' } })
  expect(question(w).asking).toBeUndefined()
  expect(question(w).under).toBeUndefined()
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
})

test('rule 2: a question whose dialog was opened by a process that has ended, or 2 hours ago, is asked, and one opened minutes ago by a running process is not', KIT, async ($, on) => {
  const { w, call } = await due($, on)
  openElsewhere(w, 'owed:t1', T0 - 30 * MINUTE)
  expect((await ask($, call)).deny).toContain('(session s2), where the dialog opened 30 minutes ago.')
  expect(w.asked).toEqual([])
  w.ctl.answer = 'afk'
  openElsewhere(w, 'owed:t1', T0 - 2 * HOUR)
  expect((await ask($, call)).deny).toBeUndefined()
  delete w.ctl.running[OTHER.pid]
  openElsewhere(w, 'owed:t1', T0 - MINUTE, false)
  expect((await ask($, call)).deny).toBeUndefined()
  expect(w.asked).toHaveLength(2)
  expect(lapsed(w)).toMatchObject([
    { owed: 't1', why: 'too-old' },
    { owed: 't1', why: 'process-ended' },
  ])
})

test("ps failing only at the look at the other session's process is said naming that process, refuses no dialog on the question, and never writes over the other session's record", KIT, async ($, on) => {
  const { w, call } = await due($, on)
  const asking = openElsewhere(w, 'owed:t1', T0 - MINUTE)
  w.ctl.psFails = { pid: OTHER.pid, says: 'ps: operation not permitted' }
  w.ctl.answer = 'afk'
  const r = await ask($, call)
  expect(r.deny).toBeUndefined()
  expect(w.asked).toHaveLength(1)
  const failed = w.logs.filter(l => l.startsWith(FAILED))
  expect(failed).toEqual([expect.stringContaining(`${FAILED}record that the dialog on t1 is open (ps could not say whether process ${OTHER.pid} is running (exit 2: ps: operation not permitted)), so the dialog went ahead with no record of it`)])
  expect(question(w)).toMatchObject({ v: 7, asking })
  expect(question(w).answer).toBeUndefined()
  expect(lapsed(w)).toEqual([])
})

/** Every write the store kept of the question, counted by the version the store holds it at. */
const writesOf = (w: W | TW, key: string, from: number) => (w.versions[key] ?? 0) - from

test('rule 3: an answered question built from parts holds his answer and no record of an open dialog, written in the one write', KIT, async ($, on) => {
  const { w, call } = await due($, on)
  const from = w.versions['owed:t1'] ?? 0
  w.ctl.answer = KEEP_PATCH
  await ask($, call)
  expect(question(w)).toMatchObject({ answer: { chose: 'patch' } })
  expect(question(w).asking).toBeUndefined()
  expect(question(w).parts).toMatchObject({ lastAsked: { at: iso(T0), session: 's1' } })
  // One write opened the dialog, one marked the wording it was asked at, and one answered it:
  // nothing was written to clear the record.
  expect(writesOf(w, 'owed:t1', from)).toBe(3)
})

test('rule 3: an answered question kept in the words an earlier format wrote holds his answer and no record of an open dialog, written in the one write', KIT, async ($, on) => {
  const { w } = await offered($, on)
  const older = {
    v: 2,
    id: 'q2',
    kind: 'worded',
    subject: `${APP}@12-faster-report`,
    main: APP,
    branch: '12-faster-report',
    lasting: true,
    shown: '12-faster-report in app',
    at: AT,
    session: 's1',
    headless: false,
    due: { at: AT, by: 'asked' },
    worded: {
      about: 'the short result for 12-faster-report in app',
      lines: ['The page loads in 0.9 seconds.', 'Ship it, or keep going?'],
      header: 'Result',
      options: [
        { chose: 'ship', label: 'Ship as is', description: 'It ships.', tells: 'the result ships as it is.' },
        { chose: 'keep-going', label: 'Keep going', description: 'More is built.', tells: 'keep building.' },
      ],
    },
  }
  w.land('owed:q2', older)
  const from = w.versions['owed:q2'] ?? 0
  const read = readOwed('q2', older)
  if (!('owed' in read)) throw new Error('the older question did not read')
  w.ctl.answer = 'Ship as is'
  expect((await ask($, JSON.parse(callFor(read.owed)))).deny).toBeUndefined()
  expect(w.asked).toHaveLength(1)
  expect(w.store['owed:q2']).toEqual({ ...older, answer: { at: AT, session: 's1', chose: 'ship' } })
  // One write opened the dialog and one answered it: nothing was written to clear the record.
  expect(writesOf(w, 'owed:q2', from)).toBe(2)
})

// ---- Rule 6: the turn end is not held for a question Dan is being asked in another session ----

const HELD = 'The bigger is better guard owes Dan 1 question before this turn ends.'
const notHeld = (w: TW) => w.events().filter(l => l.kind === 'owed-not-held')

test("rule 6: a turn end is not held for a due question while another session's dialog on it counts as open, and is held for it once that session's process has ended or the dialog is 2 hours old", KIT, async ($, on) => {
  const { w } = await due($, on)
  // The control: with nobody asking, this session's turn end is held for the question.
  expect((await end($, w)).block).toContain(HELD)
  expect(notHeld(w)).toEqual([])
  openElsewhere(w, 'owed:t1', T0 - 30 * MINUTE)
  expect((await end($, w)).block).toBeUndefined()
  expect(notHeld(w)).toMatchObject([{ owed: ['t1'], why: 'asked-elsewhere', session: 's1' }])
  // A minute short of 2 hours it still counts, and at 2 hours it does not, though the process runs.
  openElsewhere(w, 'owed:t1', T0 - 2 * HOUR + MINUTE)
  expect((await end($, w)).block).toBeUndefined()
  openElsewhere(w, 'owed:t1', T0 - 2 * HOUR)
  expect((await end($, w)).block).toContain(HELD)
  // The session that asked has ended, or its process number runs again as a later process.
  delete w.ctl.running[OTHER.pid]
  openElsewhere(w, 'owed:t1', T0 - MINUTE, false)
  expect((await end($, w)).block).toContain(HELD)
  openElsewhere(w, 'owed:t1', T0 - MINUTE, 'Mon Dec 7 14:45:10 2026')
  expect((await end($, w)).block).toContain(HELD)
  expect(notHeld(w)).toHaveLength(2)
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
})

test("rule 6: a turn end is held for a question whose record of an open dialog is this session's own, and for one where ps cannot say whether the other session still runs, which is said", KIT, async ($, on) => {
  const { w } = await due($, on)
  const q = question(w)
  w.land('owed:t1', { ...q, v: 7, under: q.v, asking: { session: 's0', pid: OWN_PROCESS.pid, started: OWN_PROCESS.started, cwd: '/w/app', at: iso(T0 - MINUTE) } })
  expect((await end($, w)).block).toContain(HELD)
  openElsewhere(w, 'owed:t1', T0 - MINUTE)
  // Only the look at the other session's process fails, the one that says whether its dialog counts.
  w.ctl.psFails = { pid: OTHER.pid, says: 'ps: operation not permitted' }
  expect((await end($, w)).block).toContain(HELD)
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([
    expect.stringContaining(`${FAILED}read whether the question on t1 is being asked in another session (ps could not say whether process ${OTHER.pid} is running (exit 2: ps: operation not permitted)), so this turn end is held for it like one nobody is asking`),
  ])
  // Every look fails, the session's own first.
  w.ctl.psFails = 'ps: operation not permitted'
  expect((await end($, w)).block).toContain(HELD)
  expect(w.logs.filter(l => l.startsWith(FAILED))).toHaveLength(2)
  expect(w.logs.filter(l => l.startsWith(FAILED))[1]).toContain(`${FAILED}read whether the question on t1 is being asked in another session (ps could not say whether process ${OWN_PROCESS.pid} is running (exit 2: ps: operation not permitted)), so this turn end is held for it like one nobody is asking`)
  expect(notHeld(w)).toEqual([])
})

test('rule 6: a turn end held for one question and not for another Dan is being asked elsewhere names only the first, and a later turn end of that chain is held for the second once its dialog there stops counting', KIT, async ($, on) => {
  const { w } = await due($, on)
  // A second question of the same kind, due beside the first.
  const second = { ...atRest(question(w)), id: 't2' }
  w.land('owed:t2', second)
  openElsewhere(w, 'owed:t2', T0 - MINUTE)
  const first = (await end($, w)).block
  expect(first).toContain(HELD)
  expect(first).toContain(`"${OWED_SOURCE}:t1"`)
  expect(first).not.toContain(`"${OWED_SOURCE}:t2"`)
  delete w.ctl.running[OTHER.pid]
  const chained = (await ($ as unknown as { classic: { Stop: (e: never) => Promise<unknown> } }).classic.Stop({ hook_event_name: 'Stop', stop_hook_active: true } as never)) as { block?: string }
  expect(chained.block).toContain(HELD)
  expect(chained.block).toContain(`"${OWED_SOURCE}:t2"`)
  expect(chained.block).not.toContain(`"${OWED_SOURCE}:t1"`)
})

for (const [how, answer, denied] of [
  ['closes by itself while he is away', 'afk', undefined],
  ['is closed with no answer', undefined, undefined],
  ['is answered in his own words', 'Is the patch holding?', undefined],
  ['is refused beneath the guard', DEEPER, 'Dan declined to answer'],
] as const)
  test(`rule 3: a question whose dialog ${how} holds no record of an open dialog afterwards, rests in the format it had, and is still owed`, KIT, async ($, on) => {
    const { w, call } = await due($, on)
    const rest = question(w).v
    let during: Kept | undefined
    w.ctl.whileOpen = () => void (during = JSON.parse(JSON.stringify(question(w))) as Kept)
    w.ctl.answer = answer
    w.ctl.askDenied = denied
    await ask($, call)
    if (denied === undefined) expect(during).toMatchObject({ v: 7, under: rest, asking: { session: 's1' } })
    expect(question(w)).toMatchObject({ v: rest })
    expect(question(w).asking).toBeUndefined()
    expect(question(w).under).toBeUndefined()
    expect(question(w).answer).toBeUndefined()
  })

test('rule 3: a question left unanswered by one dialog is asked in another session, and answered there', KIT, async ($, on) => {
  const { w, call } = await due($, on)
  w.ctl.answer = 'afk'
  await ask($, call)
  w.ctl.answer = KEEP_PATCH
  const second = await elsewhere(w, w.tctl, () => ask($, call))
  expect(second.deny).toBeUndefined()
  expect(w.asked).toHaveLength(2)
  expect(question(w)).toMatchObject({ answer: { chose: 'patch', session: 's2' } })
})

for (const called of [false, true])
  test(`rule 3: a hook cut ${called ? 'after Dan answered' : 'before the dialog opened'} leaves no record of an open dialog on the question, so it is asked again`, KIT, async ($, on) => {
    const { w, call } = await due($, on)
    const rest = JSON.parse(JSON.stringify(question(w))) as Kept
    const c = engine({ 'owed:t1': { ...rest, v: 7, under: rest.v, asking: OWN_ASKING } })
    await catchOf(owedFeature as never)(c.$, { tool: 'AskUserQuestion', tool_use_id: 'q1', ...call }, cutNext(called, { result: { questions: call.questions, answers: {} } }))
    expect(c.store['owed:t1']).toEqual(rest)
  })

test('words Dan typed at a question are written to it while its record of the dialog stands, and it rests in the format it had afterwards', KIT, async ($, on) => {
  const { w, call } = await due($, on)
  const rest = JSON.parse(JSON.stringify(question(w))) as Kept
  w.ctl.answer = 'Is the patch holding?'
  await ask($, call)
  expect(question(w)).toMatchObject({ v: rest.v, parts: { typed: [{ words: 'Is the patch holding?' }] } })
  expect(question(w).asking).toBeUndefined()
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
})

test('rule 4: a question an earlier format wrote is read as it was, and the same question under the format that holds an open dialog is read by that earlier format with the record beside it', () => {
  const before = readOwed('r4', FORMAT_4_JUDGE)
  expect(before).toMatchObject({ owed: { v: 4, id: 'r4', kind: 'worded' } })
  expect('owed' in before && before.owed.asking).toBeUndefined()
  const open = readOwed('r4', { ...FORMAT_4_JUDGE, v: 7, under: 4, asking: OTHER_ASKING })
  expect(open).toEqual({ owed: { ...('owed' in before ? before.owed : {}), asking: OTHER_ASKING } })
  // A record that does not read, and a format named that reads no question, are each said and the question is not read.
  expect(readOwed('r4', { ...FORMAT_4_JUDGE, v: 7, under: 4, asking: { ...OTHER_ASKING, pid: 'none' } })).toEqual({ unread: 'it says a dialog on it is open and its record of that does not read' })
  expect(readOwed('r4', { ...FORMAT_4_JUDGE, v: 7, under: 4 })).toEqual({ unread: 'it says a dialog on it is open and its record of that does not read' })
  for (const under of [7, 9, undefined, '4']) expect(readOwed('r4', { ...FORMAT_4_JUDGE, v: 7, under, asking: OTHER_ASKING })).toEqual({ unread: 'it does not name the format its question was written under' })
  // The earlier format's own rules still decide what its question may hold.
  expect(readOwed('r4', { ...FORMAT_4_JUDGE, v: 7, under: 1, asking: OTHER_ASKING })).toHaveProperty('unread')
})

test('rule 5: an answer to a question refused because another is already stored is written to the errors file with the answer that was refused', KIT, async ($, on) => {
  const { w, call } = await due($, on)
  w.ctl.whileOpen = () => {
    const q = atRest(question(w)) as Kept & { parts: { wording: number } }
    w.store['owed:t1'] = { ...q, answer: { at: AT, session: 's2', chose: 'patch', wording: q.parts.wording, recommended: 'patch' } }
    w.ctl.whileOpen = undefined
  }
  w.ctl.answer = DEEPER
  const r = await ask($, call)
  expect(w.errors().filter(l => l.doing === "record Dan's answer on t1")).toMatchObject([
    { error: 'the question was answered while this dialog was open (Dan chose Keep the patch (Recommended). The answer refused here is Start the deeper fix.)' },
  ])
  expect(said(r)).toContain('Dan chose Start the deeper fix, and it is not recorded.')
  expect(question(w)).toMatchObject({ answer: { chose: 'patch', session: 's2' } })
})

test('rule 5: a cut hook that finds another answer stored on a question than its dialog gave writes the refused answer to the errors file', KIT, async ($, on) => {
  const { w, call } = await due($, on)
  const q = JSON.parse(JSON.stringify(question(w))) as Kept & { parts: { wording: number } }
  const c = engine({ 'owed:t1': { ...q, answer: { at: AT, session: 's2', chose: 'patch', wording: q.parts.wording, recommended: 'patch' } } })
  const asked = String(call.questions[0]?.question)
  await catchOf(owedFeature as never)(c.$, { tool: 'AskUserQuestion', tool_use_id: 'q1', ...call }, cutNext(true, { result: { questions: [{ question: asked }], answers: { [asked]: DEEPER } } }))
  expect(c.errors().filter(l => l.doing === "record Dan's answer on t1")).toMatchObject([{ error: 'it failed, and the store already held Keep the patch (Recommended). The answer refused here is Start the deeper fix.' }])
})

test('rule 5: a cut hook whose dialog on a question gave words Dan typed writes only that he typed to the errors file, his words to no record file, and still tells the session what he said', KIT, async ($, on) => {
  const { w, call } = await due($, on)
  const q = JSON.parse(JSON.stringify(question(w))) as Kept & { parts: { wording: number } }
  const c = engine({ 'owed:t1': { ...q, answer: { at: AT, session: 's2', chose: 'patch', wording: q.parts.wording, recommended: 'patch' } } })
  const asked = String(call.questions[0]?.question)
  const r = (await catchOf(owedFeature as never)(c.$, { tool: 'AskUserQuestion', tool_use_id: 'q1', ...call }, cutNext(true, { result: { questions: [{ question: asked }], answers: { [asked]: TYPED } } }))) as R
  expect(inAnyFile(c.files, 'fold the export')).toEqual([])
  expect(c.errors().filter(l => l.doing === "record Dan's answer on t1")).toMatchObject([{ error: `it failed, and the store already held Keep the patch (Recommended). ${TYPED_REFUSED}` }])
  expect(said(r)).toContain(`For the store holds Keep the patch (Recommended) for t1, and this dialog answered ${TYPED}.`)
})

// ---- A night's keep or build bigger questions, asked as one dialog (#4561) ----
//
// The batch's dialog is a dialog on each of its rows, so the rules hold for each row as they hold
// for a question asked alone.

const BATCH = 'mcp__bigger-is-better__batch'
const WHY = 'Each was a small fix.'
const KEEP_EACH = 'None: keep each as built (Recommended)'
type Row = Kept & { answer?: { chose: string; session?: string } }
const rowAt = (w: TW, id: string) => w.store[`owed:${id}`] as Row
const labelsOf = (call: Call) => (call.questions[0]?.options as { label: string }[]).map(o => o.label)
const OWN_ROW = { session: 's1', pid: OWN_PROCESS.pid, started: OWN_PROCESS.started, cwd: '/w/app', at: iso(T0) }

test('rule 3: a question left under the format that holds an open dialog by a session whose process has ended is a row of the batch, and answered in the morning picker each row holds his answer and no record of an open dialog, in the format it rests in', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  const rest = rowAt(w, 't1').v
  openElsewhere(w, 'owed:t1', T0 - MINUTE, false)
  expect(rowAt(w, 't1')).toMatchObject({ v: 7, under: rest })
  const made = await batched($, { bigger: [], why: WHY })
  expect(made.deny).toBeUndefined()
  const mark = 'as "beside":'
  const line = said(made).split('\n').find(l => l.includes(mark)) ?? ''
  const beside = JSON.parse(line.slice(line.indexOf(mark) + mark.length).trim()) as { source: string; question: { question: string; options: { label: string }[] } }
  expect(beside.question.options.map(o => o.label)).toEqual([KEEP_EACH, 'Making the report page faster', 'Making report 2 faster'])
  const merges = { question: 'Tick the pull requests to merge.', header: 'Merge', multiSelect: true, options: [{ label: '3.1 Merge #41', description: 'Changes the Slack drafts gate.' }, { label: 'None: hold each one', description: 'Nothing is merged.' }] }
  const morning = { questions: [merges, beside.question], metadata: { source: 'scope-modes-morning:m1', parts: ['scope-modes-morning:m1', beside.source] } }
  await ($ as unknown as { command: { run: (e: never) => Promise<unknown> } }).command.run({ command: 'keep-morning', args: JSON.stringify({ id: 'm1', ...morning }) } as never)
  w.ctl.answers = { [merges.question]: 'None: hold each one', [beside.question.question]: 'Making report 2 faster' }
  const from = w.versions['owed:t2'] ?? 0
  const told = await ask($, morning)
  expect(told.deny).toBeUndefined()
  expect(said(told)).toContain('Recorded on t1 and t2.')
  expect(rowAt(w, 't1')).toMatchObject({ v: rest, answer: { chose: 'keep', session: 's1' } })
  expect(rowAt(w, 't2')).toMatchObject({ v: rest, answer: { chose: 'bigger', session: 's1' } })
  for (const id of ['t1', 't2']) {
    expect(rowAt(w, id).asking).toBeUndefined()
    expect(rowAt(w, id).under).toBeUndefined()
  }
  // One write opened the dialog on the row and one answered it: nothing was written to clear the record.
  expect(writesOf(w, 'owed:t2', from)).toBe(2)
  expect(lapsed(w)).toMatchObject([{ owed: 't1', why: 'process-ended' }])
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
})

test("rule 1: while one session's dialog on a batch is open each row holds the record, another session's dialog on a row is refused naming that session, its batch tool leaves the rows out saying where Dan is being asked, and its turn end is not held for them", KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  const rest = rowAt(w, 't1').v
  // The first row carries a recommendation, so a session can also ask it by itself.
  const recommended = (await $.tool.call({ tool: RECOMMEND, tool_use_id: 'rec-t1', question: 't1', why: 'It was a small fix.', recommend: 'keep' } as never)) as R
  expect(recommended.deny).toBeUndefined()
  const alone = callIn(said(recommended))
  const call = callIn(said(await batched($, { bigger: [], why: WHY }, 'b1')))
  const during: Row[] = []
  let single: R | undefined
  let second: R | undefined
  let turn: { block?: string } | undefined
  w.ctl.whileOpenAsync = async () => {
    w.ctl.whileOpenAsync = undefined
    during.push(...['t1', 't2'].map(id => JSON.parse(JSON.stringify(rowAt(w, id))) as Row))
    single = await elsewhere(w, w.tctl, () => ask($, alone), APP)
    second = await elsewhere(w, w.tctl, () => batched($, { bigger: [], why: WHY }, 'b2'), APP)
    turn = await elsewhere(w, w.tctl, () => end($, w), APP)
  }
  w.ctl.answer = KEEP_EACH
  const told = await ask($, call)
  for (const row of during) expect(row).toMatchObject({ v: 7, under: rest, asking: OWN_ROW })
  expect(single?.deny).toContain('Dan is already being asked the question on t1 in another session: the one working in /w/app (session s1), where the dialog opened less than a minute ago.')
  expect(second?.deny).toContain('t1 and t2 are left out: Dan is already being asked each in another session (t1 in the one working in /w/app, session s1; t2 in the one working in /w/app, session s1).')
  expect(second?.deny).toContain('so there is nothing to ask together here')
  expect(turn?.block).toBeUndefined()
  expect(notHeld(w)).toMatchObject([{ owed: ['t1', 't2'], why: 'asked-elsewhere', session: 's2' }])
  expect(w.asked).toHaveLength(1)
  expect(said(told)).toContain('Dan kept both as built: no bigger version is built. Recorded on t1 and t2.')
  for (const id of ['t1', 't2']) {
    expect(rowAt(w, id)).toMatchObject({ v: rest, answer: { chose: 'keep', session: 's1' } })
    expect(rowAt(w, id).asking).toBeUndefined()
  }
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
})

test("rule 3: a batch's dialog that closes by itself, is given no answer, is answered in words Dan typed or is refused beneath the guard leaves no record of an open dialog on any row, and each row is then asked in another session", KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  const rest = rowAt(w, 't1').v
  const call = callIn(said(await batched($, { bigger: [], why: WHY })))
  for (const [answer, denied] of [['afk', undefined], [undefined, undefined], ['You decide', undefined], [KEEP_EACH, 'Dan declined to answer']] as const) {
    let during: Row | undefined
    w.ctl.whileOpen = () => void (during = JSON.parse(JSON.stringify(rowAt(w, 't2'))) as Row)
    w.ctl.answer = answer
    w.ctl.askDenied = denied
    const r = await ask($, call)
    // A dialog refused beneath the guard never opens, so there is no record to see while it is open.
    if (denied === undefined) {
      expect(said(r)).toContain('nothing is recorded')
      expect(during).toMatchObject({ v: 7, under: rest, asking: OWN_ROW })
    } else expect(r.deny).toBe(denied)
    for (const id of ['t1', 't2']) {
      expect(rowAt(w, id)).toMatchObject({ v: rest })
      expect(rowAt(w, id).asking).toBeUndefined()
      expect(rowAt(w, id).answer).toBeUndefined()
    }
  }
  w.ctl.whileOpen = undefined
  w.ctl.askDenied = undefined
  w.ctl.answer = KEEP_EACH
  const there = await elsewhere(w, w.tctl, async () => ask($, callIn(said(await batched($, { bigger: [], why: WHY }, 'b2')))), APP)
  expect(there.deny).toBeUndefined()
  expect(rowAt(w, 't1')).toMatchObject({ v: rest, answer: { chose: 'keep', session: 's2' } })
  expect(rowAt(w, 't2')).toMatchObject({ v: rest, answer: { chose: 'keep', session: 's2' } })
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
})

test("rule 1: a row another session opened a dialog on after the batch was worded refuses the batch's dialog before Dan is asked, naming that session, and leaves this session's record on no row; the batch tool then leaves that row out, and takes it again once that session's process has ended", KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 3)
  const rest = rowAt(w, 't1').v
  const call = callIn(said(await batched($, { bigger: [], why: WHY })))
  const asking = openElsewhere(w, 'owed:t2', T0 - 5 * MINUTE)
  const r = await ask($, call)
  expect(r.deny).toContain('Dan is already being asked the question on t2, a row of batch b1, in another session: the one working in /w/other (session s2), where the dialog opened 5 minutes ago.')
  expect(r.deny).toContain('One dialog on it is open at a time, so nothing was asked here and nothing is recorded.')
  expect(r.deny).toContain(`To ask the other rows now, call ${BATCH} again`)
  expect(w.asked).toEqual([])
  expect(refusals(w, 'owed-ask-refused')).toMatchObject([{ batch: 'b1', owed: 't2', asking: { session: 's2', pid: OTHER.pid } }])
  expect(rowAt(w, 't2')).toMatchObject({ v: 7, under: rest, asking })
  for (const id of ['t1', 't3']) {
    expect(rowAt(w, id)).toMatchObject({ v: rest })
    expect(rowAt(w, id).asking).toBeUndefined()
  }
  const without = await batched($, { bigger: [], why: WHY }, 'b2')
  expect(said(without)).toContain('t2 is left out: Dan is already being asked it in another session (t2 in the one working in /w/other, session s2).')
  expect(labelsOf(callIn(said(without)))).toEqual([KEEP_EACH, 'Making the report page faster', 'Making report 3 faster'])
  expect((await batched($, { bigger: ['t2'], why: WHY }, 'b3')).deny).toContain('"bigger" names t2, which is no keep or build bigger question waiting here')
  delete w.ctl.running[OTHER.pid]
  const withIt = await batched($, { bigger: [], why: WHY }, 'b4')
  expect(said(withIt)).not.toContain('left out')
  expect(labelsOf(callIn(said(withIt)))).toEqual([KEEP_EACH, 'Making the report page faster', 'Making report 2 faster', 'Making report 3 faster'])
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
})

test("ps failing at the look at the other session's process is said, the question stays a row of the batch, and the batch's dialog goes ahead with the other session's record never written over", KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  const asking = openElsewhere(w, 'owed:t1', T0 - MINUTE)
  w.ctl.psFails = { pid: OTHER.pid, says: 'ps: operation not permitted' }
  const made = await batched($, { bigger: [], why: WHY })
  expect(made.deny).toBeUndefined()
  expect(said(made)).not.toContain('left out')
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([expect.stringContaining(`${FAILED}read whether the question on t1 is being asked in another session (ps could not say whether process ${OTHER.pid} is running (exit 2: ps: operation not permitted)), so it is asked here like one nobody is asking`)])
  w.ctl.answer = 'afk'
  const r = await ask($, callIn(said(made)))
  expect(r.deny).toBeUndefined()
  expect(w.asked).toHaveLength(1)
  expect(w.logs.filter(l => l.startsWith(FAILED)).at(-1)).toContain(`${FAILED}record that the dialog on t1 is open (ps could not say whether process ${OTHER.pid} is running (exit 2: ps: operation not permitted)), so the dialog went ahead with no record of it`)
  expect(rowAt(w, 't1')).toMatchObject({ v: 7, asking })
  expect(rowAt(w, 't2').asking).toBeUndefined()
})

for (const [how, called, morning] of [
  ['before the dialog on a batch opened', false, false],
  ['after the dialog on a batch closed', true, false],
  ["before the morning picker that holds a batch's question opened", false, true],
  ["after the morning picker that holds a batch's question closed", true, true],
] as const)
  test(`rule 3: a hook cut ${how} leaves this session's record of an open dialog on no row, and never clears a record another session's process wrote`, KIT_SCOPE_LIVE, async ($, on) => {
    const w = await night($, on, 3)
    const rows = ['t1', 't2', 't3'].map(id => JSON.parse(JSON.stringify(rowAt(w, id))) as Kept & { parts: { wording: number; about: { what: string } } })
    const b = batchOf({ id: 'b1', at: AT, session: 's1', rows: rows.map(q => ({ id: String(q.id), wording: q.parts.wording, job: q.parts.about.what, gets: '' })), recommended: [], why: WHY })
    const open = (q: Kept, asking: object) => ({ ...q, v: 7, under: q.v, asking })
    const c = engine({ 'owed:t1': open(rows[0] as Kept, OWN_ASKING), 'owed:t2': open(rows[1] as Kept, OTHER_ASKING), 'owed:t3': open(rows[2] as Kept, OWN_ASKING) }, { owedBatch: b })
    c.ctl.running[OTHER.pid] = OTHER.started
    const source = `${OWED_SOURCE}:b1`
    const other = { question: 'Run it now?', header: 'Held', multiSelect: false, options: [{ label: '4.1 Run it now', description: 'Runs the held command.' }, { label: 'None: leave it', description: 'Nothing runs.' }] }
    const input = morning ? { questions: [other, b.question], metadata: { source: 'scope-modes-morning:m1', parts: ['scope-modes-morning:m1', source] } } : { questions: [b.question], metadata: { source } }
    const r = (await catchOf(owedFeature as never)(c.$, { tool: 'AskUserQuestion', tool_use_id: 'q1', ...input }, cutNext(called, { result: { questions: input.questions, answers: {} } }))) as R
    if (!called) expect(r.deny).toContain('the bigger is better guard could not check this call')
    expect(c.store['owed:t1']).toEqual(rows[0])
    expect(c.store['owed:t3']).toEqual(rows[2])
    expect(c.store['owed:t2']).toEqual(open(rows[1] as Kept, OTHER_ASKING))
  })

// ---- A hook cut after a batch's dialog closed: each row is read by its own question (#4644) ----

const TICK_2 = 'Making report 2 faster (Recommended)'
const IDS = ['t1', 't2', 't3'] as const
type Rows = Record<(typeof IDS)[number], Row>
const HANDED_INPUT = 'exactly this input:'
const BIGGER_TOO = 'Build the bigger version too'
const STOP = 'Stop at what was built'

/**
 * A night of three rows whose batch Dan answered by ticking the second, run through the tool and
 * the hook: the batch as the tool kept it and as the hook kept it once ended, the call, what the
 * dialog answered, and each row as the store held it before the dialog, while it was open and
 * after the hook wrote his answer.
 */
const batchAnswered = async ($: T$, on: Parameters<typeof treeWorld>[1], input: object = { bigger: ['t2'], why: WHY }, answer = TICK_2) => {
  const w = await night($, on, 3)
  const state: { kept?: unknown; ended?: unknown } = {}
  w.ctl.stateWritten = { key: 'owedBatch', change: v => (state.kept = v) }
  const call = callIn(said(await batched($, input)))
  const rows = () => Object.fromEntries(IDS.map(id => [id, JSON.parse(JSON.stringify(rowAt(w, id))) as Row])) as Rows
  const before = rows()
  let during = before
  w.ctl.whileOpen = () => {
    during = rows()
    w.ctl.whileOpen = undefined
  }
  w.ctl.stateWritten = { key: 'owedBatchEnded', change: v => (state.ended = v) }
  w.ctl.answer = answer
  await ask($, call)
  w.ctl.stateWritten = undefined
  const asked = String(call.questions[0]?.question)
  return { w, call, asked, before, during, after: rows(), kept: state.kept, ended: state.ended, dialog: { result: { questions: call.questions, answers: { [asked]: answer } as Record<string, unknown> } } }
}
// What the catch says where the rows left no longer carry the batch's whole recommendation.
const NEW_WHY = 'The "why" you gave covered t2, which this input no longer names, so write a new "why" (one line) for the rows left and call it with that beside exactly this input:'
const storeOf = (rows: Partial<Rows>) => Object.fromEntries(Object.entries(rows).map(([id, row]) => [`owed:${id}`, row]))
type Cut = ReturnType<typeof engine>
// `during` runs while the dialog's result is replayed: what the cut hook did after the catch began.
const cutAfter = async (c: Cut, input: object, settled: unknown, kind = 'timeout', during?: () => void) => {
  const replay = cutNext(true, settled, kind)
  const next = Object.assign(async () => (during?.(), replay()), { called: true, error: replay.error })
  const r = (await catchOf(owedFeature as never)(c.$, { tool: 'AskUserQuestion', tool_use_id: 'q1', ...input }, next)) as R
  return { r, told: (r.context ?? []).join(' ') }
}
/** The same batch's question as the second question of a morning picker, and what that dialog answered. */
const inMorning = (x: Awaited<ReturnType<typeof batchAnswered>>) => {
  const other = { question: 'Run it now?', header: 'Held', multiSelect: false, options: [{ label: '4.1 Run it now', description: 'Runs the held command.' }, { label: 'None: leave it', description: 'Nothing runs.' }] }
  const morning = { questions: [other, x.call.questions[0]], metadata: { source: 'scope-modes-morning:m1', parts: ['scope-modes-morning:m1', `${OWED_SOURCE}:b1`] } }
  return { morning, dialog: { result: { questions: morning.questions, answers: { [other.question]: 'None: leave it', [x.asked]: TICK_2 } } } }
}
const handedIn = (told: string): unknown => JSON.parse(told.slice(told.lastIndexOf(HANDED_INPUT) + HANDED_INPUT.length))
const failures = (c: Cut) => c.logs.filter(l => l.startsWith(FAILED))
const unanswered = (c: Cut) => c.events().filter(l => l.kind === 'owed-unanswered')
const answered = (c: Cut) => c.decisions().map(l => [l.kind, l.owed, l.chose])

test("a hook cut after a batch with some rows recorded names the rows that hold Dan's answer and those that do not, and hands back a call that asks again for the rest only (#4644)", KIT_SCOPE_LIVE, async ($, on) => {
  const x = await batchAnswered($, on)
  expect(x.during.t3.asking).toMatchObject({ session: 's1' })
  const c = engine(storeOf({ t1: x.after.t1, t2: x.after.t2, t3: x.during.t3 }), { owedBatch: x.kept })
  const { r, told } = await cutAfter(c, x.call, x.dialog)
  expect(r.result).toEqual(x.dialog.result)
  expect(failures(c)).toEqual([expect.stringContaining(`${FAILED}record Dan's answers to batch b1 (it ran out of time), so his answer is recorded for t1 and t2 but not for t3, and the decisions.jsonl lines for t1 and t2, which were missing, are now written;`)])
  expect(told).toContain(`Dan chose ${BIGGER_TOO} for Making report 2 faster`)
  expect(told).toContain('The other 1 is kept as built. Recorded on t1 and t2.')
  expect(told).toContain(`Start nothing on the strength of his answer for t3 (Making report 3 faster). Tell Dan so in one line, then ask him again for that row only: call ${BATCH} again`)
  expect(told).not.toContain('with the same call')
  // The reason was for building t2 bigger, which is recorded, so it is not handed back for a recommendation to keep.
  expect(told).toContain(NEW_WHY)
  expect(told).not.toContain(WHY)
  expect(handedIn(told)).toEqual({ bigger: [] })
  // Nothing is recorded from the dialog's result: the row without an answer is left without one.
  expect(c.store['owed:t3']).toEqual(x.before.t3)
  expect(c.store['owed:t1']).toEqual(x.after.t1)
  expect(c.store['owed:t2']).toEqual(x.after.t2)
  expect(unanswered(c)).toMatchObject([{ batch: 'b1', owed: ['t3'], why: 'hook-cut' }])
  expect(answered(c)).toEqual([['owed-answered', 't1', 'keep'], ['owed-answered', 't2', 'bigger']])

  const two = engine(storeOf({ t1: x.after.t1, t2: x.during.t2, t3: x.during.t3 }), { owedBatch: x.kept })
  const rest = await cutAfter(two, x.call, x.dialog)
  expect(rest.told).toContain('Dan kept it as built: no bigger version is built. Recorded on t1.')
  expect(rest.told).toContain(`Start nothing on the strength of his answer for t2 (Making report 2 faster) and t3 (Making report 3 faster). Tell Dan so in one line, then ask him again for those rows only: call ${BATCH} again`)
  // The rows left still carry the whole recommendation, so its reason is handed back with it.
  expect(rest.told).toContain(`Call it with exactly this input: {"bigger":["t2"],"why":"${WHY}"}`)
  expect(rest.told).not.toContain('write a new "why"')
  expect(handedIn(rest.told)).toEqual({ bigger: ['t2'], why: WHY })
  expect(answered(two)).toEqual([['owed-answered', 't1', 'keep']])

  // The call handed back, sent to the tool where one row is still owed, words that row alone.
  x.w.store['owed:t3'] = x.before.t3
  const again = await batched($, { ...(handedIn(told) as object), why: 'It is the last one.' }, 'b2')
  expect(again.deny).toBeUndefined()
  expect(labelsOf(callIn(said(again)))).toEqual(['None: keep it as built (Recommended)', 'Making report 3 faster'])
})

test('a hook cut after a batch with no row recorded says so of every row, and asks again with the same call while the batch is kept and through the tool once it is ended (#4644)', KIT_SCOPE_LIVE, async ($, on) => {
  const x = await batchAnswered($, on)
  const c = engine(storeOf(x.during), { owedBatch: x.kept })
  const { r, told } = await cutAfter(c, x.call, x.dialog)
  expect(r.result).toEqual(x.dialog.result)
  expect(failures(c)).toEqual([expect.stringContaining(`${FAILED}record Dan's answers to batch b1 (it ran out of time), so his answer is not recorded for any of its 3 rows`)])
  expect(told).toContain('Start nothing on the strength of this answer. Tell Dan so in one line, then ask him again with the same call.')
  expect(told).not.toContain('Recorded on')
  for (const id of IDS) expect(c.store[`owed:${id}`]).toEqual(x.before[id])
  expect(unanswered(c)).toMatchObject([{ batch: 'b1', owed: ['t1', 't2', 't3'], why: 'hook-cut' }])
  expect(answered(c)).toEqual([])

  // The hook keeps the batch it ended, so a cut after that still finds its rows.
  expect(x.ended).toMatchObject({ id: 'b1', session: 's1' })
  const ended = engine(storeOf(x.before), { owedBatchEnded: x.ended })
  const after = await cutAfter(ended, x.call, x.dialog)
  expect(failures(ended)).toEqual([expect.stringContaining(`${FAILED}record Dan's answers to batch b1 (it ran out of time), so his answer is not recorded for any of its 3 rows`)])
  expect(after.told).not.toContain('with the same call')
  expect(after.told).toContain(`Start nothing on the strength of his answer for t1 (Making the report page faster), t2 (Making report 2 faster) and t3 (Making report 3 faster). Tell Dan so in one line, then ask him again for those rows only: call ${BATCH} again`)
  expect(handedIn(after.told)).toEqual({ bigger: ['t2'], why: WHY })
})

test("a hook cut after a batch with every row recorded says each answer stands, writes the decisions lines the cut left out once, and asks nothing again (#4644)", KIT_SCOPE_LIVE, async ($, on) => {
  const x = await batchAnswered($, on)
  expect(x.ended).toMatchObject({ id: 'b1', session: 's1' })
  for (const state of [{ owedBatch: x.kept }, { owedBatchEnded: x.ended }]) {
    const c = engine(storeOf(x.after), state)
    const { r, told } = await cutAfter(c, x.call, x.dialog, 'error')
    expect(r.result).toEqual(x.dialog.result)
    expect(failures(c)).toEqual([
      expect.stringContaining(`${FAILED}finish answering after Dan's answers to batch b1 (it failed), so his answer for each of its 3 rows stands in the guard's store, and the decisions.jsonl lines for t1, t2 and t3, which were missing, are now written`),
    ])
    expect(told).toContain(`Dan chose ${BIGGER_TOO} for Making report 2 faster`)
    expect(told).toContain('The other 2 are kept as built. Recorded on t1, t2 and t3.')
    for (const never of ['Start nothing', 'ask him again', 'not recorded', HANDED_INPUT]) expect(told).not.toContain(never)
    expect(answered(c)).toEqual([['owed-answered', 't1', 'keep'], ['owed-answered', 't2', 'bigger'], ['owed-answered', 't3', 'keep']])
    expect(unanswered(c)).toEqual([])
    for (const id of IDS) expect(c.store[`owed:${id}`]).toEqual(x.after[id])
    const again = await cutAfter(c, x.call, x.dialog, 'error')
    expect(again.told).toContain('so his answer for each of its 3 rows was recorded before that')
    expect(c.decisions()).toHaveLength(3)
  }
})

test("a hook cut after the morning picker that holds a batch's question closed says which rows hold Dan's answer, and hands back the guard's question to ask by itself (#4644)", KIT_SCOPE_LIVE, async ($, on) => {
  const x = await batchAnswered($, on)
  const { morning, dialog } = inMorning(x)

  const some = engine(storeOf({ t1: x.after.t1, t2: x.after.t2, t3: x.during.t3 }), { owedBatch: x.kept })
  const part = await cutAfter(some, morning, dialog)
  expect(part.r.result).toEqual(dialog.result)
  expect(failures(some)).toEqual([expect.stringContaining(`${FAILED}record Dan's answers to batch b1 (it ran out of time), so his answer is recorded for t1 and t2 but not for t3, and the decisions.jsonl lines for t1 and t2, which were missing, are now written;`)])
  expect(part.told).toContain('Recorded on t1 and t2.')
  expect(part.told).toContain(`Start nothing on the strength of his answer for t3 (Making report 3 faster). Tell Dan so in one line, then ask him again for that row only: call ${BATCH} again`)
  expect(part.told).toContain(NEW_WHY)
  expect(handedIn(part.told)).toEqual({ bigger: [] })
  expect(some.store['owed:t3']).toEqual(x.before.t3)

  // The morning picker is asked once, so with no row recorded the guard's question is handed back alone.
  const none = engine(storeOf(x.during), { owedBatch: x.kept })
  const asks = await cutAfter(none, morning, dialog)
  expect(failures(none)).toEqual([expect.stringContaining('so his answer is not recorded for any of its 3 rows')])
  expect(asks.told).not.toContain('with the same call')
  expect(asks.told).toContain(`Start nothing on the strength of this answer. Tell Dan so in one line, then ask him the guard's question by itself: AskUserQuestion with ${HANDED_INPUT}`)
  expect(handedIn(asks.told)).toEqual(x.call)
  for (const id of IDS) expect(none.store[`owed:${id}`]).toEqual(x.before[id])

  const all = engine(storeOf(x.after), { owedBatchEnded: x.ended })
  const stands = await cutAfter(all, morning, dialog)
  expect(stands.told).toContain('Recorded on t1, t2 and t3.')
  expect(stands.told).not.toContain('Start nothing')
  expect(unanswered(all)).toEqual([])
})

test('a hook cut after a morning picker whose batch the guard no longer keeps, or after a call whose batch could not be read, says his answer is not known to be recorded and never hands back the same call (#4644)', KIT_SCOPE_LIVE, async ($, on) => {
  const x = await batchAnswered($, on)
  const { morning, dialog } = inMorning(x)
  const toTool = `Start nothing on the strength of this answer. Tell Dan so in one line, then call ${BATCH} again and ask with the input it hands back, which leaves out every question that holds an answer of his.`

  const gone = engine(storeOf(x.after), {})
  const lost = await cutAfter(gone, morning, dialog)
  expect(lost.r.result).toEqual(dialog.result)
  expect(failures(gone)).toEqual([expect.stringContaining(`${FAILED}record Dan's answer on b1 (it ran out of time), so whether his answer is recorded is not known: the guard holds no question under that id and keeps no batch under it now;`)])
  expect(lost.told).toContain(toTool)
  expect(lost.told).not.toContain('with the same call')

  const c = engine(storeOf(x.during), { owedBatch: x.kept })
  ;(c.$.state as { get: unknown }).get = async () => Promise.reject(new Error('the state could not be read'))
  const unread = await cutAfter(c, x.call, x.dialog)
  expect(failures(c)).toEqual([
    expect.stringContaining(`${FAILED}read the batch on b1 (the state could not be read), so whether it names a batch is not known`),
    expect.stringContaining(`${FAILED}record Dan's answer on b1 (it ran out of time), so whether his answer is recorded is not known: the guard holds no question under that id;`),
  ])
  expect(unread.told).toContain(toTool)
  expect(unread.told).not.toContain('with the same call')
  for (const id of IDS) expect((c.store[`owed:${id}`] as Row).answer).toBeUndefined()
})

test('a row whose stored answer is not the one this dialog gave is named with both answers, and one the store holds no question for is never counted as recorded (#4644)', KIT_SCOPE_LIVE, async ($, on) => {
  const x = await batchAnswered($, on)
  const elsewhere = { ...x.after.t1, answer: { ...x.after.t1.answer, chose: 'bigger', session: 's2' } }
  const c = engine(storeOf({ t1: elsewhere, t2: x.after.t2 }), { owedBatch: x.kept })
  const { told } = await cutAfter(c, x.call, x.dialog)
  expect(failures(c)).toEqual([
    expect.stringContaining(
      `${FAILED}record Dan's answers to batch b1 (it ran out of time, and the store already held ${BIGGER_TOO} for t1, where this dialog answered ${STOP}), so his answer is recorded for t2, t1 holds another answer than this dialog gave, the store holds no question the guard can read under t3, and the decisions.jsonl line for t2, which was missing, is now written;`,
    ),
  ])
  expect(told).toContain('Recorded on t2.')
  expect(told).not.toContain('Recorded on t1')
  expect(told).toContain(`The store holds ${BIGGER_TOO} for t1 (Making the report page faster), and this dialog answered ${STOP}. Start nothing on the strength of this dialog's answer for t1. Tell Dan both answers in one line, and do what he then says.`)
  expect(told).toContain(`Start nothing on the strength of his answer for t3 (Making report 3 faster). Tell Dan so in one line, then ask him again for that row only: call ${BATCH} again`)
  expect(told).toContain(NEW_WHY)
  expect(handedIn(told)).toEqual({ bigger: [] })
  expect(c.errors().filter(l => l.doing === "record Dan's answers to batch b1")).toMatchObject([{ error: `it ran out of time, and the store already held ${BIGGER_TOO} for t1, where this dialog answered ${STOP}` }])
  // A line is written only for the row whose stored answer this dialog gave.
  expect(answered(c)).toEqual([['owed-answered', 't2', 'bigger']])
  expect(c.store['owed:t1']).toEqual(elsewhere)
  expect(unanswered(c)).toMatchObject([{ batch: 'b1', owed: ['t3'], why: 'hook-cut' }])
})

test('a hook cut after a read back with some rows recorded hands back none of his ticks, so a question that came due since is asked and never read back as kept (#4644)', KIT_SCOPE_LIVE, async ($, on) => {
  const x = await batchAnswered($, on, { bigger: [], why: WHY, ticked: ['t3'] }, RECORD)
  expect(x.asked).toContain('As you chose')
  expect(x.after.t3.answer).toMatchObject({ chose: 'bigger' })
  const c = engine(storeOf({ t1: x.after.t1, t2: x.after.t2, t3: x.during.t3 }), { owedBatch: x.kept })
  const { told } = await cutAfter(c, x.call, x.dialog)
  expect(told).toContain('Dan kept both as built: no bigger version is built. Recorded on t1 and t2.')
  expect(told).toContain('His ticks in the read back are not handed back, so he chooses for the rows left himself.')
  expect(told).not.toContain('write a new "why"')
  expect(handedIn(told)).toEqual({ bigger: [], why: WHY })

  // The tool words every question waiting when it is called: one that came due since is beside the row left.
  x.w.store['owed:t3'] = x.before.t3
  const o3 = x.w.store['offer:o3'] as { offer: Record<string, unknown> }
  x.w.store['offer:o4'] = { ...o3, id: 'o4', offer: { ...o3.offer, subject: 'making report 4 faster' } }
  const t3 = x.before.t3 as Row & { parts: { about: Record<string, unknown> } }
  x.w.store['owed:t4'] = { ...t3, id: 't4', offer: 'o4', parts: { ...t3.parts, about: { ...t3.parts.about, what: 'The bigger version of making report 4 faster' } } }
  const again = await batched($, handedIn(told) as object, 'b2')
  expect(again.deny).toBeUndefined()
  const asks = callIn(said(again))
  expect(String(asks.questions[0]?.question)).not.toContain('As you chose')
  expect(labelsOf(asks)).toEqual(['None: keep each as built (Recommended)', 'Making report 3 faster', 'Making report 4 faster'])
})

test('an ended batch another session kept, or one kept under another id, is no batch of the cut call, and the catch reads no row from it (#4644)', KIT_SCOPE_LIVE, async ($, on) => {
  const x = await batchAnswered($, on)
  const { morning, dialog } = inMorning(x)
  const ended = x.ended as Record<string, unknown>
  for (const stranger of [
    { ...ended, session: 's2' },
    { ...ended, id: 'b9' },
  ]) {
    const c = engine(storeOf(x.after), { owedBatchEnded: stranger })
    const { told } = await cutAfter(c, x.call, x.dialog)
    expect(failures(c)).toEqual([expect.stringContaining(`${FAILED}record Dan's answer on b1 (it ran out of time), so his answer is not recorded;`)])
    expect(told).not.toContain('Recorded on')
    expect(answered(c)).toEqual([])
    for (const id of IDS) expect(c.store[`owed:${id}`]).toEqual(x.after[id])

    const m = engine(storeOf(x.after), { owedBatchEnded: stranger })
    const lost = await cutAfter(m, morning, dialog)
    expect(failures(m)).toEqual([expect.stringContaining('whether his answer is recorded is not known: the guard holds no question under that id and keeps no batch under it now;')])
    expect(lost.told).not.toContain('Recorded on')
    expect(answered(m)).toEqual([])
  }
  // The same ended batch, this session's and under the call's id, is the one the catch reads.
  const own = engine(storeOf(x.after), { owedBatchEnded: ended })
  expect((await cutAfter(own, x.call, x.dialog)).told).toContain('Recorded on t1, t2 and t3.')
})

test('a batch the hook ends with no row recorded while the catch replays the dialog is asked again through the tool, never with the same call, and so is one that cannot be read again (#4644)', KIT_SCOPE_LIVE, async ($, on) => {
  const x = await batchAnswered($, on)
  const toTool = `Start nothing on the strength of his answer for t1 (Making the report page faster), t2 (Making report 2 faster) and t3 (Making report 3 faster). Tell Dan so in one line, then ask him again for those rows only: call ${BATCH} again`
  const none = `${FAILED}record Dan's answers to batch b1 (it ran out of time), so his answer is not recorded for any of its 3 rows`

  // The hook takes its records off the rows it could not write, then ends the batch.
  const state: Record<string, unknown> = { owedBatch: x.kept }
  const c = engine(storeOf(x.during), state)
  const { r, told } = await cutAfter(c, x.call, x.dialog, 'timeout', () => {
    for (const id of IDS) c.store[`owed:${id}`] = x.before[id]
    state.owedBatchEnded = state.owedBatch
    state.owedBatch = null
  })
  expect(r.result).toEqual(x.dialog.result)
  expect(failures(c)).toEqual([expect.stringContaining(none)])
  expect(told).not.toContain('with the same call')
  expect(told).toContain(toTool)
  expect(handedIn(told)).toEqual({ bigger: ['t2'], why: WHY })
  for (const id of IDS) expect(c.store[`owed:${id}`]).toEqual(x.before[id])

  // A batch still kept after the replay is asked again with the same call, as before.
  const kept = engine(storeOf(x.during), { owedBatch: x.kept })
  expect((await cutAfter(kept, x.call, x.dialog, 'timeout', () => {})).told).toContain('then ask him again with the same call.')

  // Whether the guard still keeps a batch it cannot read again is not known, so the same call is not handed back.
  const blind = engine(storeOf(x.during), { owedBatch: x.kept })
  const lost = await cutAfter(blind, x.call, x.dialog, 'timeout', () => {
    ;(blind.$.state as { get: unknown }).get = async () => Promise.reject(new Error('the state could not be read'))
  })
  expect(failures(blind)).toEqual([
    expect.stringContaining(`${FAILED}read the batch on b1 again (the state could not be read), so whether the guard still keeps it is not known, and it is taken as ended;`),
    expect.stringContaining(none),
  ])
  expect(lost.told).not.toContain('with the same call')
  expect(lost.told).toContain(toTool)
  expect(handedIn(lost.told)).toEqual({ bigger: ['t2'], why: WHY })
  // The dialog is over either way, so this session's record that it is open is off each row.
  for (const id of IDS) expect(blind.store[`owed:${id}`]).toEqual(x.before[id])
})

test('a row the store could not be read for is said as not known, apart from one the store holds no question for, and its recommendation is handed back as it was (#4644)', KIT_SCOPE_LIVE, async ($, on) => {
  const x = await batchAnswered($, on)
  const failing = (rows: Partial<Rows>, id: string) => {
    const c = engine(storeOf(rows), { owedBatchEnded: x.ended })
    const get = c.$.store.get
    ;(c.$.store as { get: unknown }).get = async (key: string, asked?: { isVersioned?: true }) => {
      if (key === `owed:${id}`) throw new Error('the disk gave out')
      return get(key, asked)
    }
    return c
  }

  const c = failing(x.after, 't3')
  const { told } = await cutAfter(c, x.call, x.dialog)
  expect(failures(c)).toEqual([
    expect.stringContaining(
      `${FAILED}record Dan's answers to batch b1 (it ran out of time, and the read of t3 failed: the disk gave out), so his answer is recorded for t1 and t2, whether his answer is recorded for t3 is not known: the store could not be read, and the decisions.jsonl lines for t1 and t2, which were missing, are now written;`,
    ),
  ])
  expect(told).not.toContain('holds no question')
  expect(told).toContain('Recorded on t1 and t2.')
  expect(told).not.toContain('Recorded on t1, t2 and t3')
  expect(told).toContain(`Start nothing on the strength of his answer for t3 (Making report 3 faster). Tell Dan so in one line, then ask him again for that row only: call ${BATCH} again`)
  expect(handedIn(told)).toEqual({ bigger: [] })
  expect(answered(c)).toEqual([['owed-answered', 't1', 'keep'], ['owed-answered', 't2', 'bigger']])
  expect(unanswered(c)).toMatchObject([{ batch: 'b1', owed: ['t3'], why: 'hook-cut' }])
  expect(c.store['owed:t3']).toEqual(x.after.t3)

  // A row the store holds no question for keeps its own wording.
  const absent = engine(storeOf({ t1: x.after.t1, t2: x.after.t2 }), { owedBatchEnded: x.ended })
  await cutAfter(absent, x.call, x.dialog)
  expect(failures(absent)).toEqual([expect.stringContaining('the store holds no question the guard can read under t3')])
  expect(failures(absent)[0]).not.toContain('is not known')

  // Whether the recommended row is still owed is not known, so it is handed back as recommended, with its reason.
  const two = failing({ t1: x.after.t1, t2: x.before.t2, t3: x.before.t3 }, 't2')
  const rest = await cutAfter(two, x.call, x.dialog)
  expect(failures(two)).toEqual([
    expect.stringContaining('so his answer is recorded for t1 but not for t3, whether his answer is recorded for t2 is not known: the store could not be read, and the decisions.jsonl line for t1, which was missing, is now written;'),
  ])
  expect(rest.told).toContain('Start nothing on the strength of his answer for t2 (Making report 2 faster) and t3 (Making report 3 faster).')
  expect(rest.told).not.toContain('write a new "why"')
  expect(handedIn(rest.told)).toEqual({ bigger: ['t2'], why: WHY })
})

test("rule 5: a batch row's answer refused because another is already stored is written to the errors file with the answer that was refused, and the row holds no record of an open dialog afterwards", KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  const call = callIn(said(await batched($, { bigger: [], why: WHY })))
  // Another session's dialog answers one row while this batch's dialog is open.
  w.ctl.whileOpen = () => {
    w.store['owed:t1'] = { ...atRest(rowAt(w, 't1')), answer: { at: AT, session: 's2', chose: 'bigger', wording: 0 } }
    w.ctl.whileOpen = undefined
  }
  w.ctl.answer = KEEP_EACH
  const told = await ask($, call)
  expect(w.errors().filter(l => l.doing === "record Dan's answer on t1")).toMatchObject([
    { error: 'the question was answered while this dialog was open (Dan chose Build the bigger version too. The answer refused here is Stop at what was built.)' },
  ])
  expect(said(told)).toContain('t1 was not recorded')
  expect(rowAt(w, 't1')).toMatchObject({ answer: { chose: 'bigger', session: 's2' } })
  expect(rowAt(w, 't2')).toMatchObject({ answer: { chose: 'keep', session: 's1' } })
  for (const id of ['t1', 't2']) expect(rowAt(w, id).asking).toBeUndefined()
})

test("rule 3: a row worded again while the batch's dialog was open is not recorded, holds no record of an open dialog afterwards, and is still owed", KIT_SCOPE_LIVE, async ($, on) => {
  const w = await night($, on, 2)
  const rest = rowAt(w, 't1').v
  const call = callIn(said(await batched($, { bigger: [], why: WHY })))
  // The row keeps this dialog's record through the write that words it again.
  w.ctl.whileOpen = () => {
    const q = rowAt(w, 't1') as Row & { parts: { wording: number } }
    w.land('owed:t1', { ...q, parts: { ...q.parts, wording: q.parts.wording + 1 } })
    w.ctl.whileOpen = undefined
  }
  w.ctl.answer = KEEP_EACH
  const told = await ask($, call)
  expect(said(told)).toContain('t1 was not recorded')
  expect(said(told)).toContain('the question was worded again while this dialog was open')
  expect(rowAt(w, 't1')).toMatchObject({ v: rest, parts: { wording: 1 } })
  expect(rowAt(w, 't1').answer).toBeUndefined()
  expect(rowAt(w, 't1').asking).toBeUndefined()
  expect(rowAt(w, 't2')).toMatchObject({ v: rest, answer: { chose: 'keep' } })
  expect(rowAt(w, 't2').asking).toBeUndefined()
})
