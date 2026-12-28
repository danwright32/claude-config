import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { asked, askedPicker, dialogText, recordText, type Parts } from '../hooks/asked.ts'
import { callFor, questionAt, readOwed, withdrawn } from '../hooks/owed.ts'
import { readResultAsked } from '../hooks/results.ts'
import { FORMAT_1_RESULT_ASKED, FORMAT_4_JUDGE } from './stored-format-4.ts'
import { APP, KIT, RELEASE, ask, daysMeasured, engine, onBranch, said, start, treeWorld, type T$ } from './world.ts'

daysMeasured()

// A question built from parts (format 4) and the record beside a result, as a later version of the
// guard writes them, read by this one: listed, asked, answered and taken back, with what Dan typed
// kept out of every record file.

const TYPED_WORDS = FORMAT_4_JUDGE.parts.typed[0]?.words ?? ''
const REPLY = FORMAT_4_JUDGE.parts.typed[0]?.reply?.text ?? ''
const WHY = FORMAT_4_JUDGE.parts.recommend.why
// The dialog gives a why one row beside the answer's label, so this one is drawn cut with the mark.
const SHOWN_WHY = WHY.slice(0, 30)
const read = (kept: unknown) => {
  const r = readOwed('r4', kept)
  if ('unread' in r) throw new Error(`format 4 did not read: ${r.unread}`)
  return r.owed
}
const parts = () => {
  const made = asked(FORMAT_4_JUDGE.parts as Parts)
  if ('fault' in made) throw new Error(made.fault)
  return made.asked
}
const withParts = (change: object) => ({ ...FORMAT_4_JUDGE, parts: { ...FORMAT_4_JUDGE.parts, ...change } })

/** A session in app on the branch the question is about, with the question kept before it started. */
const seeded = async ($: T$, on: Parameters<typeof treeWorld>[1], kept: object = FORMAT_4_JUDGE) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('12-faster-report')
  w.store['owed:r4'] = kept
  await start($, w)
  return w
}

test('a question format 4 holds is read whole, and asked in the text its parts make: the recommended answer first and marked, his typed words and the reply above the question', () => {
  const o = read(FORMAT_4_JUDGE)
  expect(o).toMatchObject({ v: 4, id: 'r4', kind: 'worded', called: 'the result for 12-faster-report in app', due: { by: 'asked' } })
  expect(o.parts).toEqual(parts())
  const picker = JSON.parse(callFor(o)).questions[0]
  expect(picker).toEqual(askedPicker(parts()))
  expect(picker.options.map((p: { label: string }) => p.label)).toEqual(['Partly or no (Recommended)', 'Yes, it met it'])
  expect(picker.question.split('\n').slice(0, 2)).toEqual([`You typed on 2026-12-03: "${TYPED_WORDS}"`, `Reply: ${REPLY}`])
  expect(picker.question).toContain('You picked "Bigger (Recommended)" on 2026-12-01 for: Precompute the report')
  expect(picker.question).toContain(SHOWN_WHY)
  expect(JSON.parse(callFor(o)).metadata).toEqual({ source: 'bigger-is-better-owed:r4' })
})

test('format 4 is judged by its own reader: each field it needs, its parts by the constructor, and an answer at a wording it has held', () => {
  const answer = { at: '2026-12-03T16:00:00.000Z', session: 's2', chose: 'not-met', wording: 2, recommended: 'not-met' }
  expect(read({ ...FORMAT_4_JUDGE, answer }).answer).toEqual(answer)
  for (const [kept, why] of [
    [{ ...FORMAT_4_JUDGE, id: 'r9' }, 'it is kept under another id than its own'],
    [{ ...FORMAT_4_JUDGE, kind: 'result' }, 'its kind is none a question has'],
    [{ ...FORMAT_4_JUDGE, main: 'app' }, 'it does not say what it is about'],
    [{ ...FORMAT_4_JUDGE, called: ' ' }, 'it does not say what a list calls it'],
    [{ ...FORMAT_4_JUDGE, offer: 'no such id!' }, 'it names an offer by no id an offer has'],
    [{ ...FORMAT_4_JUDGE, due: undefined }, 'it does not say when it came due'],
    [{ ...FORMAT_4_JUDGE, due: { at: '2026-12-02T15:00:00.000Z', by: 'merged' } }, 'it is marked due and its record of that does not read'],
    [{ ...FORMAT_4_JUDGE, remoteless: { at: '2026-12-02T15:00:00.000Z', why: 'no-remote' } }, 'it says GitHub could not be asked about it, which only an urgent patch says'],
    [{ ...FORMAT_4_JUDGE, kind: 'urgent' }, 'it is an urgent patch and does not say what was broken'],
    [{ ...FORMAT_4_JUDGE, kind: 'released', due: { at: '2026-12-02T15:00:00.000Z', by: 'released' } }, 'it is a release and does not say what was released, or why nobody could answer'],
    [{ ...FORMAT_4_JUDGE, answer: { ...answer, wording: 3 } }, 'it holds an answer and its record of that does not read'],
    [{ ...FORMAT_4_JUDGE, answer: { ...answer, wording: undefined } }, 'it holds an answer and its record of that does not read'],
    [{ ...FORMAT_4_JUDGE, answer: { ...answer, chose: 'keep' } }, 'it holds an answer its question does not offer'],
    [{ ...FORMAT_4_JUDGE, answer: { ...answer, recommended: 'keep' } }, 'it holds an answer its question does not offer'],
  ] as const)
    expect(readOwed('r4', kept)).toEqual({ unread: why })
  for (const kept of [{ ...FORMAT_4_JUDGE, parts: undefined }, withParts({ question: 'Met? Or not?' }), withParts({ answers: [] }), withParts({ recommend: { ...FORMAT_4_JUDGE.parts.recommend, chose: 'keep' } })]) {
    const r = readOwed('r4', kept)
    expect('unread' in r && r.unread.startsWith('its parts do not read as a question (The question cannot be worded: ')).toBe(true)
  }
  // The urgent kind keeps what its kind is read by, so a question converted to format 4 stays that kind.
  const urgent = read({ ...FORMAT_4_JUDGE, kind: 'urgent', broken: 'Sign in fails for every agent.', due: { at: '2026-12-02T15:00:00.000Z', by: 'merged', pr: 31 } })
  expect(urgent).toMatchObject({ kind: 'urgent', broken: 'Sign in fails for every agent.', due: { by: 'merged', pr: 31 } })
})

test('a format 4 question kept before the session started is listed by what a list calls it', KIT, async ($, on) => {
  const w = await seeded($, on)
  expect(w.logs.join('\n')).toContain('the result for 12-faster-report in app (made ')
  expect(w.logs.join('\n')).not.toContain(TYPED_WORDS)
})

test('R7: an answer to a format 4 question is recorded at the wording Dan was shown with the answer recommended, told in its own words, and its decisions line holds the record text, never his typed words, the reply or the why', KIT, async ($, on) => {
  const w = await seeded($, on)
  w.ctl.answer = 'Partly or no (Recommended)'
  const r = await ask($, JSON.parse(callFor(read(FORMAT_4_JUDGE))))
  expect(r.deny).toBeUndefined()
  expect(said(r)).toContain('Dan chose Partly or no: he judged it partly or not met. Recorded on r4.')
  const kept = w.store['owed:r4'] as { answer?: unknown }
  expect(kept.answer).toEqual({ at: expect.any(String), session: 's1', chose: 'not-met', wording: 2, recommended: 'not-met' })
  expect(read(kept).answer?.chose).toBe('not-met')
  const line = w.decisions().find(l => l.kind === 'owed-answered')
  expect(line).toMatchObject({ owed: 'r4', owedKind: 'worded', chose: 'not-met', label: 'Partly or no (Recommended)', question: recordText(parts()) })
  const files = JSON.stringify([w.decisions(), w.events(), w.errors()])
  for (const word of [TYPED_WORDS, REPLY, WHY, SHOWN_WHY]) expect(files).not.toContain(word)
  // The control: the dialog Dan answered holds all three.
  for (const word of [TYPED_WORDS, REPLY, SHOWN_WHY]) expect(dialogText(parts())).toContain(word)
})

test('R6: words typed at a format 4 question record no answer, are kept with it in the store, and reach no record file', KIT, async ($, on) => {
  const w = await seeded($, on)
  const typed = 'which staging copy did it run on'
  w.ctl.answer = typed
  await ask($, JSON.parse(callFor(read(FORMAT_4_JUDGE))))
  const kept = read(w.store['owed:r4'])
  expect(kept.answer).toBeUndefined()
  expect(kept.parts?.typed.map(t => t.words)).toEqual([TYPED_WORDS, typed])
  expect(kept.parts?.typed.at(-1)).toEqual({ at: expect.any(String), day: '2026-12-02', words: typed, wording: 2 })
  expect({ ...w.store['owed:r4'] as object, parts: undefined }).toEqual({ ...FORMAT_4_JUDGE, parts: undefined })
  expect(JSON.stringify([w.decisions(), w.events(), w.errors()])).not.toContain(typed)
  expect(w.events().filter(e => e.kind === 'owed-unanswered').map(e => e.why)).toEqual(['typed'])
})

test('#5579: a question that no longer reads leaves none of the words Dan typed at it, wherever in it they stand, in a record file, in a line he is shown or in why it is said not to read', KIT, async ($, on) => {
  const words = 'does the quokka ledger still run each tuesday'
  const pieces = ['quokka', 'ledger', 'tuesday', 'run each']
  const typed = [{ ...FORMAT_4_JUDGE.parts.typed[0], words }]
  const [met, notMet] = FORMAT_4_JUDGE.parts.answers
  const NOT_WORDED = 'its parts do not read as a question (The question cannot be worded: '
  const unreadable: readonly (readonly [string, object, string])[] = [
    ['his words where the header stands', { typed, header: 'quokka ledger tuesday' }, `${NOT_WORDED}its header, of 21 characters, is longer than the 12 characters the dialog's chip holds.)`],
    ['his words where the question stands', { typed, question: words }, `${NOT_WORDED}its question is not one question ending in its only question mark.)`],
    ['his words in an answer', { typed, answers: [met, { ...notMet, does: `${words} and ${words} and ${words}` }] }, `${NOT_WORDED}its answer 2's line takes `],
    ['his words beside a character the dialog does not show', { typed, question: 'Does the quokka\u200b ledger run?' }, `${NOT_WORDED}its question would not reach Dan as written.)`],
    ['his words where the list of typed entries stands', { typed: words }, `${NOT_WORDED}its typed entries are no list of at most 3.)`],
    ['his words as a record where one entry holds text', { typed: [{ ...typed[0], words: { said: words } }] }, `${NOT_WORDED}one of its typed entries holds words that are not text.)`],
    ['a typed entry with no day, his words whole in it', { typed: [{ at: typed[0]?.at, words }] }, `${NOT_WORDED}one of its typed entries does not say when it was typed.)`],
  ]
  const w = await seeded($, on)
  const stop = async () => {
    await ($ as unknown as { classic: { Stop: (e: never) => Promise<unknown> } }).classic.Stop({ hook_event_name: 'Stop', stop_hook_active: false } as never)
    await w.clock.settle()
  }
  for (const [i, [what, change, why]] of unreadable.entries()) {
    const kept = withParts(change)
    w.store['owed:r4'] = kept
    const read = readOwed('r4', kept)
    const thrown = await questionAt(versioned({ 'owed:r4': kept }).$, 'r4').then(() => 'read', (err: unknown) => String(err))
    w.logs.length = 0
    w.tctl.session = `u${i}`
    await start($, w)
    await stop()
    const everywhere = JSON.stringify(['unread' in read ? read.unread : '', thrown, w.decisions(), w.events(), w.errors(), w.logs, w.debug])
    for (const piece of pieces) expect(`${what}: ${everywhere.includes(piece) ? `"${piece}" reached a file or a line` : 'clean'}`).toBe(`${what}: clean`)
    expect(JSON.stringify(w.store['owed:r4'])).toContain(words)
    expect(`${what}: ${'unread' in read && read.unread.startsWith(why)}`).toBe(`${what}: true`)
    expect(`${what}: ${thrown.startsWith(`Error: what the store holds as question r4 no longer reads as one: ${why}`)}`).toBe(`${what}: true`)
    expect(`${what}: ${w.logs.some(l => l.startsWith('The bigger is better guard could not read 1 of the questions it owes Dan (') && l.includes(why))}`).toBe(`${what}: true`)
  }
  expect(w.errors().filter(l => String(l.error).includes(NOT_WORDED))).toHaveLength(unreadable.length)
  expect(w.events().filter(e => e.kind === 'owed-unread')).toHaveLength(unreadable.length)
})

// The engine a module's function is handed, with a store that keeps a version for each write.
const versioned = (store: Record<string, unknown>) => {
  const e = engine(store)
  let version = 1
  const copy = (v: unknown) => (v === undefined ? undefined : JSON.parse(JSON.stringify(v)))
  const store$ = {
    get: async (key: string) => ({ value: copy(store[key]), version }),
    set: async (key: string, value: unknown) => ((store[key] = copy(value)), (version += 1), { isSet: true }),
    delete: async (key: string) => (delete store[key], (version += 1), { isDeleted: true }),
    keys: async () => Object.keys(store),
  }
  return { ...e, $: { ...e.$, session: { ...e.$.session, version: async () => ({ version: RELEASE }) }, store: store$ } as never }
}

test('a format 4 question another feature worded is taken back while unanswered, and one Dan answered is not', async () => {
  const open = versioned({ 'owed:r4': FORMAT_4_JUDGE })
  expect(await withdrawn(open.$, 'r4')).toBe(true)
  expect(open.store['owed:r4']).toBeUndefined()
  expect(open.events().at(-1)).toMatchObject({ kind: 'owed-withdrawn', owed: 'r4', about: 'the result for 12-faster-report in app' })
  const answer = { at: '2026-12-03T16:00:00.000Z', session: 's2', chose: 'met', wording: 2 }
  const closed = versioned({ 'owed:r4': { ...FORMAT_4_JUDGE, answer } })
  expect(await withdrawn(closed.$, 'r4')).toBe(false)
  expect((await questionAt(closed.$, 'r4'))?.answer).toEqual(answer)
  expect(closed.store['owed:r4']).toEqual({ ...FORMAT_4_JUDGE, answer })
})

test('the record beside a result is read whole by its own reader, and anything it needs missing is said', () => {
  expect(readResultAsked('o1', FORMAT_1_RESULT_ASKED)).toEqual({ asked: FORMAT_1_RESULT_ASKED })
  const { judge, ...bare } = FORMAT_1_RESULT_ASKED
  expect(readResultAsked('o1', { ...bare, typed: [] })).toEqual({ asked: { ...bare, typed: [] } })
  expect(judge.question).toBe(FORMAT_4_JUDGE.id)
  for (const [kept, why] of [
    [{ ...FORMAT_1_RESULT_ASKED, v: 2 }, 'it was written under format 2, and this version of the guard reads only format 1'],
    [{ ...FORMAT_1_RESULT_ASKED, v: undefined }, 'it names no format it was written under'],
    [{ ...FORMAT_1_RESULT_ASKED, offer: 'o2' }, 'it is kept beside the result of another offer'],
    [{ ...FORMAT_1_RESULT_ASKED, about: { kind: 'picked', sentence: 'x', label: 'Bigger', day: 'monday' } }, 'it does not say what the questions are about'],
    [{ ...FORMAT_1_RESULT_ASKED, judge: { question: 'no such id!' } }, 'it names its judge step by no id a question has'],
    [{ ...FORMAT_1_RESULT_ASKED, judge: { question: 'r4', answer: { ...judge.answer, chose: 'keep' } } }, "its record of Dan's answer at the judge step does not read"],
    [{ ...FORMAT_1_RESULT_ASKED, judge: { question: 'r4', answer: { ...judge.answer, wording: undefined } } }, "its record of Dan's answer at the judge step does not read"],
    [{ ...FORMAT_1_RESULT_ASKED, typed: undefined }, 'its typed entries are no list of at most 6'],
    [{ ...FORMAT_1_RESULT_ASKED, typed: Array.from({ length: 7 }, () => FORMAT_1_RESULT_ASKED.typed[0]) }, 'its typed entries are no list of at most 6'],
    [{ ...FORMAT_1_RESULT_ASKED, typed: [{ ...FORMAT_1_RESULT_ASKED.typed[0], step: 'third' }] }, 'one of its typed entries does not read'],
    [{ ...FORMAT_1_RESULT_ASKED, typed: [{ ...FORMAT_1_RESULT_ASKED.typed[0], at: 'today' }] }, 'one of its typed entries does not read'],
  ] as const)
    expect(readResultAsked('o1', kept)).toEqual({ unread: why })
})
