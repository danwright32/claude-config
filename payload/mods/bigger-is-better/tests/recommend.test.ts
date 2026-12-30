import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { CUT_MARK, asked, askedPicker, dialogText, type Parts } from '../hooks/asked.ts'
import { RECOMMEND_TOOL, callFor, readOwed } from '../hooks/owed.ts'
import { FORMAT_4_JUDGE } from './stored-format-4.ts'
import { APP, KIT, ask, daysMeasured, onBranch, said, start, treeWorld, type R, type T$ } from './world.ts'

daysMeasured()

// The recommend tool and the two refusals that send a session to it: a question built from parts is
// asked only with the session's recommendation on it, and after Dan typed only with a reply to his
// words. What he types is kept with the question in the store and reaches no record file.

const { recommend: _r, typed: _t, wording: _w, lastAsked: _l, ...BARE_PARTS } = FORMAT_4_JUDGE.parts
/** The judge step as it is first owed: nothing recommended, nothing typed, never asked. */
const BARE = { ...FORMAT_4_JUDGE, parts: BARE_PARTS }
// A why shares one row with "Recommended: <label>. ", so it is short.
const WHY = '1.4 seconds is over the 1 second promised.'
const TYPED = 'which staging copy did it run on'
const REPLY = 'The one refreshed on Monday, a tenth the size of the real one.'

const read = (kept: unknown) => {
  const r = readOwed('r4', kept)
  if ('unread' in r) throw new Error(`the question did not read: ${r.unread}`)
  return r.owed
}
const partsOf = (kept: unknown) => {
  const p = read(kept).parts
  if (p === undefined) throw new Error('the question holds no parts')
  return p
}
const seeded = async ($: T$, on: Parameters<typeof treeWorld>[1], kept: object = BARE) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('12-faster-report')
  w.store['owed:r4'] = kept
  await start($, w)
  return w
}
const recommend = async ($: T$, input: object, extra: object = {}) => (await $.tool.call({ tool: RECOMMEND_TOOL, tool_use_id: 'c1', ...input, ...extra } as never)) as R
const GIVEN = { question: 'r4', why: WHY, recommend: 'not-met' }
/** The input the tool handed back to ask with. */
const handedBy = (r: R) => JSON.parse(said(r).slice(said(r).indexOf('{"questions"')).split('\n')[0] ?? '')
const files = (w: Awaited<ReturnType<typeof seeded>>) => JSON.stringify([w.decisions(), w.events(), w.errors()])

test('R4: a question built from parts is not asked without a recommendation, and the refusal names the tool, the answers to recommend from and the facts Dan will read', KIT, async ($, on) => {
  const w = await seeded($, on)
  const r = await ask($, { questions: [askedPicker(partsOf(BARE))], metadata: { source: 'bigger-is-better-owed:r4' } })
  expect(r.deny).toContain('Nothing was asked and nothing is recorded. It is not asked yet: it needs your recommendation first.')
  expect(r.deny).toContain(`Call ${RECOMMEND_TOOL} (load it with ToolSearch first: query "select:${RECOMMEND_TOOL}") with "question": "r4"`)
  expect(r.deny).toContain('"met" for Yes, it met it, "not-met" for Partly or no')
  expect(r.deny).toContain('1.4 seconds on the staging copy.')
  expect(w.store['owed:r4']).toEqual(BARE)
  expect(w.events().filter(e => e.kind === 'owed-ask-refused').map(e => e.why)).toEqual(['no-recommendation'])
  expect(w.asked).toEqual([])
})

test('R4: the recommend tool keeps the answer recommended with its one line of why at a new wording number, and hands back the input that asks Dan, the recommended answer first and marked', KIT, async ($, on) => {
  const w = await seeded($, on)
  const r = await recommend($, GIVEN)
  expect(r.deny).toBeUndefined()
  const kept = partsOf(w.store['owed:r4'])
  expect(kept.recommend).toEqual({ chose: 'not-met', why: WHY, at: expect.any(String), session: 's1' })
  expect(kept.wording).toBe(1)
  const input = handedBy(r)
  expect(input).toEqual(JSON.parse(callFor(read(w.store['owed:r4']))))
  expect(input.questions[0].options.map((p: { label: string }) => p.label)).toEqual(['Partly or no (Recommended)', 'Yes, it met it'])
  expect(input.questions[0].question).toContain(WHY)
  expect(w.events().find(e => e.kind === 'owed-recommended')).toMatchObject({ owed: 'r4', chose: 'not-met', wording: 1, reply: false })
  expect(files(w)).not.toContain(WHY)
  w.ctl.answer = 'Partly or no (Recommended)'
  const answered = await ask($, input)
  expect(said(answered)).toContain('Dan chose Partly or no: he judged it partly or not met. Recorded on r4.')
  expect(read(w.store['owed:r4']).answer).toMatchObject({ chose: 'not-met', wording: 1, recommended: 'not-met' })
  expect(w.decisions().find(l => l.kind === 'owed-answered')).toMatchObject({ owed: 'r4', step: 'judge', wording: 1, recommended: 'not-met', typed: 0 })
})

test('the recommend tool refuses what is no recommendation, each said in its own words, and keeps nothing', KIT, async ($, on) => {
  const w = await seeded($, on)
  const long = 'It loads in 1.4 seconds on the staging copy, which is over the 1 second that was promised, so it did not meet it.'
  for (const [input, extra, words, why] of [
    [GIVEN, { agentId: 'a1' }, 'Only the main session recommends an answer to Dan.', 'subagent'],
    [{ ...GIVEN, question: 'r9' }, {}, 'No question is kept under r9.', 'unknown'],
    [{ ...GIVEN, recommend: 'keep' }, {}, '"recommend" must be one of its answers: "met" for Yes, it met it, "not-met" for Partly or no', 'input'],
    [{ ...GIVEN, why: ' ' }, {}, '"why" must be one line that says why', 'input'],
    [{ ...GIVEN, why: 'It is over.\nBy a lot.' }, {}, '"why" must be one line that says why', 'input'],
    [{ ...GIVEN, also: 1 }, {}, 'the recommend tool has no place for "also"', 'input'],
    [{ ...GIVEN, reply: REPLY }, {}, 'Dan typed nothing at it that waits for a reply, so leave "reply" out', 'no-typed'],
    // "Recommended: Partly or no. " takes 27 of the row's 76 columns.
    [{ ...GIVEN, why: long }, {}, `"why" is cut to its one row beside the answer's label, so Dan would not read it whole. Shorten it to 49 characters or fewer`, 'cut'],
  ] as const) {
    const r = await recommend($, input, extra)
    expect(r.deny).toContain(words)
    expect(w.events().filter(e => e.kind === 'recommend-refused').at(-1)?.why).toBe(why)
  }
  expect(w.store['owed:r4']).toEqual(BARE)
  // The control for the cut: the same parts with that why are drawn with the mark.
  const cut = asked({ ...BARE_PARTS, recommend: { chose: 'not-met', why: long, at: BARE.at, session: 's1' } } as Parts)
  expect('asked' in cut && dialogText(cut.asked)).toContain(CUT_MARK)
})

test('a question Dan answered takes no recommendation', KIT, async ($, on) => {
  const answer = { at: '2026-12-03T16:00:00.000Z', session: 's2', chose: 'met', wording: 2 }
  const w = await seeded($, on, { ...FORMAT_4_JUDGE, answer })
  expect((await recommend($, GIVEN)).deny).toContain('The question on r4 was already answered: Dan chose Yes, it met it.')
  expect(w.events().filter(e => e.kind === 'recommend-refused').at(-1)?.why).toBe('answered')
  expect(w.store['owed:r4']).toEqual({ ...FORMAT_4_JUDGE, answer })
})

test('R6: words Dan types at a question built from parts are kept with it in the store and in no record file, nothing is recorded as his answer, and the session is sent to reply and recommend again', KIT, async ($, on) => {
  const w = await seeded($, on)
  const first = handedBy(await recommend($, GIVEN))
  w.ctl.answer = TYPED
  const r = await ask($, first)
  expect(r.deny).toBeUndefined()
  const kept = partsOf(w.store['owed:r4'])
  expect(kept.typed).toEqual([{ at: expect.any(String), day: '2026-12-02', words: TYPED, wording: 1 }])
  expect(read(w.store['owed:r4']).answer).toBeUndefined()
  expect(said(r)).toContain(`${RECOMMEND_TOOL}") with "question": "r4"`)
  expect(said(r)).toContain('His words are kept with the question, on this Mac only, and open it when it is asked again.')
  expect(said(r)).toContain('"reply" (one line that answers what Dan typed')
  // The line Dan is shown says his words are kept, never that they were not recorded.
  expect(w.typed).toEqual([{ guard: 'The bigger is better guard', typed: TYPED, still: 'the question on r4 is still owed', again: 'ask him again once you have replied', kept: true }])
  expect(files(w)).not.toContain(TYPED)
  expect(w.decisions().find(l => l.kind === 'owed-typed')).toMatchObject({ owed: 'r4', owedKind: 'worded', step: 'judge', subject: '/w/app@12-faster-report', offer: 'o1' })
  expect(w.events().filter(e => e.kind === 'owed-unanswered').map(e => e.why)).toEqual(['typed'])

  // Asked again as it was, it is refused until his words have a reply.
  const again = await ask($, first)
  expect(again.deny).toContain('Dan typed in place of choosing, so it needs your reply and your recommendation first.')
  expect(w.events().filter(e => e.kind === 'owed-ask-refused').at(-1)?.why).toBe('typed-unreplied')
  expect((await recommend($, GIVEN)).deny).toContain('Dan typed at it and his words have no reply yet, so "reply" must be one line that answers them')
  // "Reply: " takes 7 of the row's 76 columns.
  const wordy = await recommend($, { ...GIVEN, reply: `${REPLY} It was refreshed from the real one and then cut down to size.` })
  expect(wordy.deny).toContain('"reply" is cut to its one row, so Dan would not read it whole. Shorten it to 69 characters or fewer')
  expect(partsOf(w.store['owed:r4']).typed[0]?.reply).toBeUndefined()

  const next = await recommend($, { ...GIVEN, reply: REPLY, recommend: 'met', why: 'The Monday copy is the real size.' })
  expect(next.deny).toBeUndefined()
  const now = partsOf(w.store['owed:r4'])
  expect(now.wording).toBe(2)
  expect(now.typed[0]?.reply).toEqual({ at: expect.any(String), text: REPLY })
  expect(now.recommend?.chose).toBe('met')
  const shown = handedBy(next).questions[0].question as string
  // R7: asked again, the dialog opens with what he typed and the reply to it.
  expect(shown.split('\n')[0]).toContain(TYPED)
  expect(shown.split('\n')[1]).toContain(REPLY)
  expect(files(w)).not.toContain(TYPED)
  expect(files(w)).not.toContain(REPLY)
  w.ctl.answer = 'Yes, it met it (Recommended)'
  expect(said(await ask($, handedBy(next)))).toContain('Recorded on r4.')
  expect(w.decisions().find(l => l.kind === 'owed-answered')).toMatchObject({ wording: 2, recommended: 'met', typed: 1 })
  expect(files(w)).not.toContain(TYPED)
})

test('R6: of the words Dan typed the newest three entries are kept, each cut to what the store keeps of one', KIT, async ($, on) => {
  const w = await seeded($, on)
  let input = handedBy(await recommend($, GIVEN))
  const typed = ['first words', 'second words', 'third words', `fourth ${'long '.repeat(80)}words`]
  for (const words of typed) {
    w.ctl.answer = words
    await ask($, input)
    input = handedBy(await recommend($, { ...GIVEN, reply: 'A short reply.' }))
  }
  const kept = partsOf(w.store['owed:r4']).typed
  expect(kept.map(t => t.words?.slice(0, 12))).toEqual(['second words', 'third words', 'fourth long '])
  expect(kept[2]?.words?.endsWith(CUT_MARK)).toBe(true)
  expect(kept[2]?.words?.length).toBeLessThan(typed[3]?.length ?? 0)
  expect(kept.map(t => t.wording)).toEqual([2, 3, 4])
})

test('R6: words Dan typed are cut on a whole character, so one of two code units at the cut is kept whole and never as its first half', KIT, async ($, on) => {
  const w = await seeded($, on)
  const first = handedBy(await recommend($, GIVEN))
  // A character outside the basic plane, two UTF-16 code units, as the last one kept.
  const WIDE = '\u{1D400}'
  w.ctl.answer = `${'a'.repeat(299)}${WIDE} and more words after it`
  expect((await ask($, first)).deny).toBeUndefined()
  const words = partsOf(w.store['owed:r4']).typed[0]?.words ?? ''
  expect(/[\uD800-\uDBFF](?![\uDC00-\uDFFF])/.test(words)).toBe(false)
  expect(words === `${'a'.repeat(299)}${WIDE}${CUT_MARK}`).toBe(true)
})

test('a call whose source names no question is told how each waiting question is asked: by the input under it, or by a recommendation first where the line under it asks for one', KIT, async ($, on) => {
  const w = await seeded($, on)
  const unknown = { questions: [askedPicker(partsOf(BARE))], metadata: { source: 'bigger-is-better-owed:r9' } }
  const OR_FIRST = 'Where the line under one asks for your recommendation first, give that, then ask only where it hands an input back: where his standing answer took the question, it says so and hands back none.'
  const bare = await ask($, unknown)
  expect(bare.deny).toContain('This source names no question the bigger is better guard owes Dan. What waits here, each asked by calling AskUserQuestion with exactly the input on the line under it.')
  expect(bare.deny).toContain(`${OR_FIRST}\n1. `)
  expect(bare.deny).toContain('It is not asked yet: it needs your recommendation first.')
  // Once it holds a recommendation the line under it is the input itself, and nothing more is said.
  const input = handedBy(await recommend($, GIVEN))
  const ready = await ask($, unknown)
  expect(ready.deny).toContain('each asked by calling AskUserQuestion with exactly the input on the line under it:\n1. ')
  expect(ready.deny).not.toContain(OR_FIRST)
  expect(ready.deny).toContain(JSON.stringify(input))
  expect(w.asked).toEqual([])
})

test('R11: a recommendation is not replaced while the question is asked and unanswered at it, and is replaced before it was asked', KIT, async ($, on) => {
  const w = await seeded($, on)
  await recommend($, GIVEN)
  const second = await recommend($, { ...GIVEN, recommend: 'met', why: 'It was within the promise on a second run.' })
  expect(second.deny).toBeUndefined()
  expect(partsOf(w.store['owed:r4'])).toMatchObject({ wording: 2, recommend: { chose: 'met' } })
  // Asked, and the dialog closes by itself: it stands as asked.
  w.ctl.answer = 'afk'
  await ask($, handedBy(second))
  expect(partsOf(w.store['owed:r4']).lastAsked).toEqual({ at: expect.any(String), wording: 2, session: 's1' })
  const third = await recommend($, GIVEN)
  expect(third.deny).toContain('The question on r4 was asked with your recommendation of Yes, it met it, and Dan has not answered. It is not recommended again until he types at it. Ask him again with AskUserQuestion and exactly this input:')
  expect(w.events().filter(e => e.kind === 'recommend-refused').at(-1)?.why).toBe('asked')
  expect(partsOf(w.store['owed:r4'])).toMatchObject({ wording: 2, recommend: { chose: 'met' } })
})
