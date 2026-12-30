import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { askingIn, questionAtEnd, questionAtStop, questionEnd, questionHold, type Asking } from '../hooks/question.ts'
import { QUESTION_MARK } from '../hooks/turn.ts'

const REFUSED_PICKER_REPLY = [
  'The import still needs your yes before it goes further. It only reads file names, sizes and dates.',
  'I tried to put this in a picker and the picker guard refused it.',
  'Can I list the files in `reports-inbox` once, using the "Harbor uploads" connection?',
].join('\n\n')

const NO_PICKER_REPLY = [
  'Both fixes loosen a guard, so I have changed nothing yet.',
  'Do you want me to file and build both fixes in the tools repository: machine time no longer asking the two versions question, and piped SQL on a local test database passing without asking?',
].join('\n\n')

describe('questionAtEnd', () => {
  test('the reply of 2026-12-30 that asked in plain text after its picker was refused ends on a question (#6073)', () => {
    expect(questionAtEnd(REFUSED_PICKER_REPLY)).toBe('Can I list the files in `reports-inbox` once, using the "Harbor uploads" connection?')
  })

  test('the reply of 2026-12-30 that never tried a picker ends on a question (#6073)', () => {
    expect(questionAtEnd(NO_PICKER_REPLY)).toBe(
      'Do you want me to file and build both fixes in the tools repository: machine time no longer asking the two versions question, and piped SQL on a local test database passing without asking?',
    )
  })

  test('a question followed by a line on what each answer does is still the question the reply ends on', () => {
    expect(questionAtEnd('The gap is small.\n\nShould I add the fix to the open pull request and merge once every check is green? If you would rather merge now, reply "merge now".')).toBe(
      'Should I add the fix to the open pull request and merge once every check is green?',
    )
  })

  test('two questions that end the reply are both given, in order', () => {
    expect(questionAtEnd('Nothing is pushed.\n\nAre you at the desk and ready to switch the inbound line back on? And may I skip the test gate for the design pages branch?')).toBe(
      'Are you at the desk and ready to switch the inbound line back on? And may I skip the test gate for the design pages branch?',
    )
  })

  test('the marks a question is written in are left off what is given', () => {
    expect(questionAtEnd('Done.\n\n- **Shall I save the three rules now?**')).toBe('Shall I save the three rules now?')
  })

  test('a reply that ends on a statement asks nothing', () => {
    expect(questionAtEnd('The deploy is live.\n\nGit status: pushed and merged.')).toBeNull()
    expect(questionAtEnd('')).toBeNull()
  })

  test('an offer that needs no answer is no question', () => {
    expect(questionAtEnd('The review is unread.\n\nI can go through the findings next if you want.')).toBeNull()
    expect(questionAtEnd('All merged.\n\nSay so if you want the report as a page too.')).toBeNull()
  })

  test('a question in an earlier paragraph, with the reply ending on something else, is not counted', () => {
    expect(questionAtEnd('Do you want the panel to show a warning?\n\nFour builders are still running.')).toBeNull()
  })

  test('a question the same reply answers is not counted', () => {
    expect(questionAtEnd('The fix is in.\n\n**Can we catch more than three?** Not in any useful way, because the other partners send clean leads.')).toBeNull()
    expect(questionAtEnd('It failed twice.\n\nWhy did it fail? The token had expired, and the retry used the same one.')).toBeNull()
  })

  test('a question quoted from somebody else is not counted', () => {
    expect(questionAtEnd('Riley replied in the thread.\n\nRiley asked "can we ship this on Friday?"')).toBeNull()
    expect(questionAtEnd('Riley replied in the thread.\n\nRiley asked \u201ccan we ship this on Friday?\u201d')).toBeNull()
    expect(questionAtEnd('The guard twice got past a "should this file be split first?" prompt.')).toBeNull()
  })

  test('a question inside a draft message is not counted', () => {
    expect(questionAtEnd('The draft is saved and nothing was sent. It reads:\n\n> Hey team. Can you raise our limit on the list call?\n> If you can, how high can it go?')).toBeNull()
    expect(questionAtEnd('The draft is saved:\n\n> @Sam do you want the two leads unblocked, or should we leave them?')).toBeNull()
  })

  test('a question inside a code block or a code span is not counted', () => {
    expect(questionAtEnd('The prompt it prints:\n\n```\nOverwrite the file? [y/N]\nContinue?\n```')).toBeNull()
    expect(questionAtEnd('The prompt it prints:\n\n```\nContinue?')).toBeNull()
    expect(questionAtEnd('The flag is read by `isReady?`')).toBeNull()
  })

  test('a question mark inside a link is not counted', () => {
    expect(questionAtEnd('I added the row: [the list](https://example.com/lists/F1?record_id=Rec1)')).toBeNull()
    expect(questionAtEnd('The page is at https://example.com/search?q=reports')).toBeNull()
  })

  test('a question followed by more than a line or two is taken as answered or explained, not asked', () => {
    const long = 'x'.repeat(260)
    expect(questionAtEnd(`Should I merge it now? ${long}.`)).toBeNull()
  })

  test('a question followed by a sentence counts only where it is put to Dan', () => {
    expect(questionAtEnd('What does the count mean? It is the rows the job read.')).toBeNull()
    expect(questionAtEnd('May the builder send the save again, once and unchanged? This covers only its own files.')).toBe('May the builder send the save again, once and unchanged?')
    expect(questionAtEnd('What would you like me to do? If it is the paint order, tell me where it lives.')).toBe('What would you like me to do?')
  })
})

const prompt = (promptId = 'p1') => JSON.stringify({ type: 'user', promptId, isOurs: false })
const wrote = (text: string, extra: Record<string, unknown> = {}) => JSON.stringify({ type: 'assistant', isSidechain: false, message: { content: [{ type: 'text', text }] }, ...extra })
const picker = (id: string, extra: Record<string, unknown> = {}) => JSON.stringify({ type: 'assistant', isSidechain: false, isAsking: true, callIds: ['msg_1', id], ...extra })
const answer = (id: string, promptId = 'p1') => JSON.stringify({ type: 'user', promptId, isOurs: false, resultOf: id, isError: false })
const refusal = (id: string, denial = 'permission-rule', promptId = 'p1') => JSON.stringify({ type: 'user', promptId, isOurs: false, resultOf: id, isError: true, denial })
const held = (promptId = 'p1') => JSON.stringify({ type: 'user', promptId, isOurs: false, isHook: true, isAsked: true })
const otherHold = (promptId = 'p1') => JSON.stringify({ type: 'user', promptId, isOurs: true, isHook: true })
const NONE: Asking = { isAsked: false, askedOf: null, isAnsweredSince: false, isAnsweredAfterAsk: false, shown: 0, refused: 0, refusedAfterAsk: 0 }
const ASKS = 'Nothing is saved yet.\n\nShall I save the three rules now?'

describe('askingIn', () => {
  test('a turn with no picker and no hold reads as nothing asked', () => {
    expect(askingIn([prompt(), wrote(ASKS)].join('\n'))).toEqual(NONE)
    expect(askingIn('')).toEqual(NONE)
  })

  test('a picker Dan answered after the last thing Claude wrote is read as answered since', () => {
    expect(askingIn([prompt(), wrote(ASKS), picker('a1'), answer('a1')].join('\n')).isAnsweredSince).toBe(true)
  })

  test('a picker answered before the last thing Claude wrote does not answer what came after it', () => {
    expect(askingIn([prompt(), picker('a1'), answer('a1'), wrote(ASKS)].join('\n')).isAnsweredSince).toBe(false)
  })

  test('a picker a guard refused is counted as refused, and answers nothing', () => {
    expect(askingIn([prompt(), wrote(ASKS), picker('a1'), refusal('a1')].join('\n'))).toEqual({ ...NONE, refused: 1 })
  })

  test('a picker Dan closed himself was shown to him, so it is read as answered and never as refused', () => {
    expect(askingIn([prompt(), wrote(ASKS), picker('a1'), refusal('a1', 'user-rejected')].join('\n'))).toEqual({ ...NONE, shown: 1, isAnsweredSince: true })
  })

  test('the hold already given for a question in the turn is read, with what Claude had last written when it was given', () => {
    expect(askingIn([prompt(), wrote(ASKS), held(), wrote('Still asking.')].join('\n'))).toEqual({ ...NONE, isAsked: true, askedOf: ASKS })
  })

  test("another hold of this mod's, or of another hook, is not the hold for a question", () => {
    expect(askingIn([prompt(), wrote(ASKS), otherHold()].join('\n')).isAsked).toBe(false)
  })

  test('a picker refused or answered after the hold is told from one before it', () => {
    expect(askingIn([prompt(), picker('a1'), refusal('a1'), wrote(ASKS), held(), picker('a2'), refusal('a2')].join('\n'))).toEqual({ ...NONE, isAsked: true, askedOf: ASKS, refused: 2, refusedAfterAsk: 1 })
    expect(askingIn([prompt(), wrote(ASKS), held(), picker('a2'), answer('a2')].join('\n'))).toMatchObject({ isAsked: true, isAnsweredAfterAsk: true, isAnsweredSince: true })
  })

  test('a picker call kept whole in a record with words beside it is read as the reader marks one', () => {
    const whole = JSON.stringify({ type: 'assistant', isSidechain: false, message: { content: [{ type: 'text', text: ASKS }, { type: 'tool_use', id: 'a1', name: 'AskUserQuestion', input: {} }] } })
    expect(askingIn([prompt(), whole, answer('a1')].join('\n')).isAnsweredSince).toBe(true)
  })

  test("the turn before, a subagent's picker and a result of another tool are passed over", () => {
    const out = [prompt('p0'), wrote(ASKS), held('p0'), picker('a0'), refusal('a0', 'permission-rule', 'p0'), prompt('p1'), picker('s1', { isSidechain: true }), refusal('s1'), refusal('bash1'), wrote(ASKS)].join('\n')
    expect(askingIn(out)).toEqual(NONE)
  })
})

describe('questionEnd', () => {
  test('a reply that ends on a question, with no hold given yet, is held', () => {
    expect(questionEnd(ASKS, NONE, true)).toEqual({ does: 'hold', question: 'Shall I save the three rules now?' })
  })

  test('a reply that ends on a statement is left alone', () => {
    expect(questionEnd('All saved.', NONE, true)).toEqual({ does: 'nothing' })
    expect(questionEnd(null, NONE, true)).toEqual({ does: 'nothing' })
  })

  test('a question whose picker Dan answered after it was written is left alone', () => {
    expect(questionEnd(ASKS, { ...NONE, isAnsweredSince: true }, true)).toEqual({ does: 'nothing' })
  })

  test('a last message the record does not hold yet came after every picker in it, so none of them answers it', () => {
    expect(questionEnd(ASKS, { ...NONE, isAnsweredSince: true }, false)).toEqual({ does: 'hold', question: 'Shall I save the three rules now?' })
  })

  test('a turn already held for a question is never held again', () => {
    expect(questionEnd(ASKS, { ...NONE, isAsked: true, askedOf: ASKS }, true)).toEqual({ does: 'nothing' })
  })

  test('held already, still asking, and a picker was refused in the turn: the question is pinned', () => {
    expect(questionEnd(ASKS, { ...NONE, isAsked: true, askedOf: ASKS, refused: 1 }, true)).toEqual({ does: 'pin', question: 'Shall I save the three rules now?' })
  })

  test('a picker refused after the hold pins the question the turn was held for, even when the last reply only points back at it', () => {
    expect(questionEnd('The picker was refused, so the question above still stands.', { ...NONE, isAsked: true, askedOf: ASKS, refused: 1, refusedAfterAsk: 1 }, true)).toEqual({
      does: 'pin',
      question: 'Shall I save the three rules now?',
    })
  })

  test('a picker refused before the hold, with the reply no longer asking, pins nothing: the session took its own recommendation', () => {
    expect(questionEnd('**Decided for you**\n\nI saved the three rules. Delete them in the routing page to undo it.', { ...NONE, isAsked: true, askedOf: ASKS, refused: 1 }, true)).toEqual({ does: 'nothing' })
  })

  test('a picker answered after the hold pins nothing', () => {
    expect(questionEnd(ASKS, { ...NONE, isAsked: true, askedOf: ASKS, refused: 1, isAnsweredAfterAsk: true, isAnsweredSince: true }, true)).toEqual({ does: 'nothing' })
  })
})

describe('questionHold', () => {
  const words = questionHold('Shall I save the three rules now?')

  test('begins with its own mark, so the turn holding it is not held for a question twice', () => {
    expect(words.startsWith(`${QUESTION_MARK} `)).toBe(true)
  })

  test('says both ways on, and what happens when the picker is refused too', () => {
    expect(words).toContain('"Decided for you"')
    expect(words).toMatch(/how to reverse it/)
    expect(words).toMatch(/picker/)
    expect(words).toMatch(/reason that is true/)
    expect(words).toMatch(/refused.*steps card/)
  })

  test('stays short, since Dan reads it too, and cuts a long question down', () => {
    expect(words.trim().split(/\s+/).length).toBeLessThanOrEqual(80)
    const long = questionHold(`Shall I ${'save the rules and '.repeat(40)}go on?`)
    expect(long.length).toBeLessThan(words.length + 140)
    expect(long).toContain('...')
  })
})

describe('questionAtStop', () => {
  test('reads the last reply from the turn where the turn end hands none over, and names the prompt', () => {
    expect(questionAtStop([prompt(), wrote(ASKS)].join('\n'), null)).toEqual({ does: 'hold', question: 'Shall I save the three rules now?', promptId: 'p1' })
  })

  test('a last message the record does not hold yet is judged as written after every picker in it', () => {
    const out = [prompt(), wrote('Working.'), picker('a1'), answer('a1')].join('\n')
    expect(questionAtStop(out, ASKS).does).toBe('hold')
    expect(questionAtStop([prompt(), wrote(ASKS), picker('a1'), answer('a1')].join('\n'), ASKS).does).toBe('nothing')
  })

  test('a turn the caller knows it already held is not held again, whatever its record shows', () => {
    const out = [prompt(), wrote(ASKS)].join('\n')
    expect(questionAtStop(out, null, id => id === 'p1').does).toBe('nothing')
    expect(questionAtStop(out, null, id => id === 'p0').does).toBe('hold')
    expect(questionAtStop([prompt(), picker('a1'), refusal('a1'), wrote(ASKS)].join('\n'), null, () => true)).toEqual({ does: 'pin', question: 'Shall I save the three rules now?', promptId: 'p1' })
  })
})
