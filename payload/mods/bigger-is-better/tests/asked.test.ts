import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { ASKED_ROWS, CUT_MARK, RECOMMENDED_MARK, asked, askedPicker, dialogText, labelShown, recordText, rowsOf, type Asked, type Parts } from '../hooks/asked.ts'
import { MAX_QUESTION_ROWS, QUESTION_COLUMNS, askFault, rowsAt } from '../hooks/mod-kit/shown.ts'
import { WINDOW_ROWS, pickerRows } from '../hooks/offer.ts'

// A question the guard asks Dan is built from parts by one constructor, and two functions make
// text from them: what the dialog shows and what a record keeps. Invented throughout: a nightly
// export job in a made up shop repository.

const AT = '2026-12-03T15:00:00.000Z'
const prose = (n: number, of = 'the nightly export retries each failed file once and says which ones it gave up on ') => of.repeat(Math.ceil(n / of.length)).slice(0, n).trim()
// An answer whose line fills its one row to the last column.
const filling = (chose: string, label: string) => ({ chose, label, does: prose(QUESTION_COLUMNS - label.length - 2, 'recorded and nothing more is asked about this job after it '), tells: 'it is recorded.' })

const SENTENCE = 'Retry each failed file of the nightly export once.'
const PICKED = { kind: 'picked', sentence: SENTENCE, label: 'Bigger (Recommended)', day: '2026-12-02' } as const
const LONG_FACTS = [`Promised: ${prose(300)} (target 100 files, higher is better).`, `Measured: ${prose(300)} (40 files).`, `Basis, after-ship: ${prose(300)}.`]
// The longest text that still fits `rows` rows after `prefix`, so a part is at the most its rows allow.
const fitting = (prefix: string, rows: number, of: string): string => {
  let n = 1
  while (rowsAt(`${prefix}${prose(n + 1, of)}`) <= rows && n < 2000) n++
  return prose(n, of)
}
const BECAUSE = 'two of the three promised checks passed and the third was never run '
const TYPED = { at: AT, day: '2026-12-03', words: prose(300, 'what does keep going do and how is it different from keeping it '), reply: { at: AT, text: fitting('Reply: ', 2, 'keep going opens a new job and keeping it closes this one ') } }
const MET = { chose: 'met', label: 'Yes, it met it', does: 'it is recorded as met, and nothing more is asked', tells: 'it is recorded as met.' }
const NOT_MET = { chose: 'not-met', label: 'Partly or no', does: 'it is recorded as not met, and you are asked what happens next', tells: 'he judged it partly or not met.' }

/** The longest judge step: every part at the most its rows allow, the facts far past theirs. */
const JUDGE: Parts = {
  header: 'Result',
  about: { ...PICKED, sentence: prose(300) },
  facts: LONG_FACTS,
  question: 'Did it meet what was promised?',
  answers: [filling('met', MET.label), filling('not-met', NOT_MET.label)],
  step: 'judge',
  recommend: { chose: 'not-met', why: fitting('Recommended: Partly or no. ', 3, BECAUSE), at: AT, session: 's1' },
  typed: [TYPED],
}
/** The longest decide step: three answers, each filling its row, and the one line saying what he judged. */
const DECIDE: Parts = {
  header: 'Result',
  about: { ...PICKED, sentence: prose(300) },
  facts: ['You judged it partly or not met on 2026-12-03.'],
  question: 'What happens to it now?',
  answers: [filling('keep', 'Keep it'), filling('keep-going', 'Keep going'), filling('roll-back', 'Roll it back')],
  step: 'decide',
  recommend: { chose: 'keep-going', why: fitting('Recommended: Keep going. ', 3, BECAUSE), at: AT, session: 's1' },
  typed: [TYPED],
}
const FOUR: Parts = { ...DECIDE, facts: LONG_FACTS, answers: [...DECIDE.answers, filling('ship', 'Ship as is')], step: undefined }
const SHORT: Parts = { header: 'Result', about: PICKED, facts: ['Promised: 100 files.', 'Measured: 40 files.'], question: 'Did it meet what was promised?', answers: [MET, NOT_MET] }

const made = (p: Parts): Asked => {
  const r = asked(p)
  if ('fault' in r) throw new Error(`not worded: ${r.fault}`)
  return r.asked
}
const faultOf = (p: unknown): string => {
  const r = asked(p as Parts)
  return 'fault' in r ? r.fault : ''
}
// The rows of the text from the question down, which a window must never hide.
const tailRows = (text: string, question: string) => rowsAt(text.slice(text.indexOf(question)))

for (const [name, parts, answers, factRows] of [['judge', JUDGE, 2, 8], ['decide', DECIDE, 3, 1]] as const)
  test(`R8: the longest ${name} step, with a typed entry, a reply and a recommendation, passes the dialog's limit, its facts taking the rows left and cut with a mark`, () => {
    const a = made(parts)
    const text = dialogText(a)
    expect(askFault({ questions: [askedPicker(a)] })).toBeUndefined()
    const rows = rowsOf(a)
    // Each fixed part at the most its rows allow, so this is the least the facts are ever left.
    expect([rows.about, rows.typed, rows.reply, rows.question, rows.answers, rows.recommendation]).toEqual([ASKED_ROWS.about, ASKED_ROWS.typed, ASKED_ROWS.reply, ASKED_ROWS.question, answers, ASKED_ROWS.recommendation])
    expect(rows.factsLeft).toBe(MAX_QUESTION_ROWS - ASKED_ROWS.about - ASKED_ROWS.typed - ASKED_ROWS.reply - ASKED_ROWS.question - answers - ASKED_ROWS.recommendation)
    expect(rows.facts).toBe(factRows)
    expect(rows.total).toBe(rowsAt(text))
    expect(rows.total).toBeLessThanOrEqual(MAX_QUESTION_ROWS)
    const facts = text.split('\n').slice(1, 1 + parts.facts.length)
    if (name === 'judge') for (const f of facts) expect(f.endsWith(CUT_MARK)).toBe(true)
    else expect(facts).toEqual(['You judged it partly or not met on 2026-12-03.'])
  })

test('R8: in a window 24 rows tall the question, every answer line and the recommendation are never among the hidden rows, and what is hidden is the about line and the facts', () => {
  for (const parts of [JUDGE, DECIDE, FOUR]) {
    const a = made(parts)
    const text = dialogText(a)
    const { hidden, total } = pickerRows(askedPicker(a))
    expect(total).toBeGreaterThan(WINDOW_ROWS)
    expect(hidden).toBeGreaterThan(0)
    expect(rowsAt(text) - hidden).toBeGreaterThanOrEqual(tailRows(text, parts.question))
    expect(rowsOf(a).hidden).toBe(hidden)
  }
  // A short question hides nothing.
  expect(pickerRows(askedPicker(made(SHORT))).hidden).toBe(0)
})

test('R8: with four answers and every other part at its longest the facts still have six rows, and a question with more fact lines than rows says how many it left out', () => {
  expect(rowsOf(made(FOUR)).factsLeft).toBe(6)
  const many = made({ ...FOUR, facts: Array.from({ length: 8 }, (_, k) => `Fact ${k + 1}: ${prose(40)}.`) })
  const lines = dialogText(many).split('\n').slice(1, 7)
  expect(lines.slice(0, 5).map(l => l.slice(0, 7))).toEqual(['Fact 1:', 'Fact 2:', 'Fact 3:', 'Fact 4:', 'Fact 5:'])
  expect(lines[5]).toBe('(3 more lines cut)')
  expect(askFault({ questions: [askedPicker(many)] })).toBeUndefined()
})

test('R1: a question about a job opens with the sentence Dan read when he picked, the label he picked and the day', () => {
  expect(dialogText(made(SHORT)).split('\n')[0]).toBe(`You picked "Bigger (Recommended)" on 2026-12-02 for: ${SENTENCE}`)
  expect(recordText(made(SHORT)).split('\n')[0]).toBe(`You picked "Bigger (Recommended)" on 2026-12-02 for: ${SENTENCE}`)
})

test('R1: another stored sentence, label and day are the ones read back in the about line', () => {
  const other = made({ ...SHORT, about: { kind: 'picked', sentence: 'Cache the report query for ten minutes.', label: 'As asked', day: '2026-11-30' } })
  expect(dialogText(other).split('\n')[0]).toBe('You picked "As asked" on 2026-11-30 for: Cache the report query for ten minutes.')
  expect(dialogText(other)).not.toContain(SENTENCE)
})

test('R1: where Dan decided nothing yet the opening says what happened and the day, never as his decision, and a job whose sentence is gone is marked as not his sentence', () => {
  const happened = dialogText(made({ ...SHORT, about: { kind: 'happened', what: 'an urgent patch for export-retry in shop went ahead before you chose a version.', day: '2026-12-03' } }))
  expect(happened.split('\n')[0]).toBe('On 2026-12-03: an urgent patch for export-retry in shop went ahead before you chose a version.')
  expect(happened).not.toContain('You picked')
  const unkept = dialogText(made({ ...SHORT, about: { kind: 'unkept', subject: 'export-retry in shop', day: '2026-12-03' } }))
  expect(unkept.split('\n')[0]).toBe("In the guard's words, since the sentence you picked under is no longer kept (2026-12-03): the bigger version for export-retry in shop")
  expect(faultOf({ ...SHORT, about: { kind: 'picked', sentence: SENTENCE, label: 'Bigger', day: 'yesterday' } })).toContain('day')
  expect(faultOf({ ...SHORT, about: { kind: 'picked', sentence: '', label: 'Bigger', day: '2026-12-02' } })).toContain('about')
  expect(faultOf({ ...SHORT, about: undefined })).toContain('about')
})

test('R2: a question is one sentence ending in the only question mark, and two questions in one, or none, are not worded', () => {
  expect(faultOf({ ...SHORT, question: 'Did it meet the promise? If not: keep it, keep going, or roll it back?' })).toContain('one question')
  expect(faultOf({ ...SHORT, question: 'Say whether it met the promise.' })).toContain('one question')
  expect(faultOf({ ...SHORT, question: 'Did it meet the promise? Say.' })).toContain('one question')
  expect(faultOf({ ...SHORT, question: `Did it ${prose(90)}?` })).toContain('row')
  expect(faultOf({ ...SHORT, answers: [MET, { ...NOT_MET, does: 'recorded as not met, and then what?' }] })).toContain('question mark')
  expect(faultOf({ ...SHORT, answers: [{ ...MET, label: 'Did it?' }, NOT_MET] })).toContain('question mark')
  expect(faultOf({ ...SHORT, recommend: { chose: 'met', why: 'did it pass, who knows?', at: AT, session: 's1' } })).toContain('question mark')
  const text = dialogText(made(SHORT))
  expect(text.split('?').length - 1).toBe(1)
})

test('R3: what each answer does is in the question, one row an answer, and an answer that does not say or runs past its row is not worded', () => {
  const text = dialogText(made(SHORT))
  expect(text).toContain(`\n${MET.label}: ${MET.does}`)
  expect(text).toContain(`\n${NOT_MET.label}: ${NOT_MET.does}`)
  expect(faultOf({ ...SHORT, answers: [MET, { ...NOT_MET, does: ' ' }] })).toContain('does')
  expect(faultOf({ ...SHORT, answers: [MET, { ...NOT_MET, does: prose(80) }] })).toContain('one row')
  expect(faultOf({ ...SHORT, answers: [MET] })).toContain('two to four')
  expect(faultOf({ ...SHORT, answers: [MET, NOT_MET, filling('keep', 'Keep it'), filling('ship', 'Ship as is'), filling('fall-back', 'Fall back')] })).toContain('two to four')
  expect(faultOf({ ...SHORT, answers: [MET, { ...NOT_MET, chose: 'met' }] })).toContain('alike')
  expect(faultOf({ ...SHORT, answers: [MET, { ...NOT_MET, label: MET.label }] })).toContain('alike')
  expect(faultOf({ ...SHORT, answers: [MET, { ...NOT_MET, tells: '' }] })).toContain('tells')
  expect(faultOf({ ...SHORT, answers: [MET, { ...NOT_MET, chose: 'Not Met' }] })).toContain('chose')
  // Four answers are still asked, each with its line.
  const four = made({ ...SHORT, answers: [MET, NOT_MET, filling('keep', 'Keep it'), filling('ship', 'Ship as is')] })
  expect(askedPicker(four).options.length).toBe(4)
  expect(dialogText(four).split('\n').slice(-4).map(l => l.split(':')[0])).toEqual(['Yes, it met it', 'Partly or no', 'Keep it', 'Ship as is'])
})

test('the recommended answer is first and marked, its line is the last of the question, and no answer has a description', () => {
  const a = made({ ...SHORT, recommend: { chose: 'not-met', why: 'One of the two checks was never run.', at: AT, session: 's1' } })
  const picker = askedPicker(a)
  expect(picker.options).toEqual([{ label: `Partly or no${RECOMMENDED_MARK}`, description: '' }, { label: 'Yes, it met it', description: '' }])
  expect(picker.header).toBe('Result')
  expect(picker.multiSelect).toBe(false)
  expect(picker.question).toBe(dialogText(a))
  expect(labelShown(a, 'not-met')).toBe('Partly or no (Recommended)')
  expect(labelShown(a, 'met')).toBe('Yes, it met it')
  expect(labelShown(a, 'keep')).toBeUndefined()
  const lines = dialogText(a).split('\n')
  expect(lines.slice(-4)).toEqual([`Partly or no: ${NOT_MET.does}`, `Yes, it met it: ${MET.does}`, '', 'Recommended: Partly or no. One of the two checks was never run.'])
  // With none yet the answers stand as written and no line recommends.
  const bare = made(SHORT)
  expect(askedPicker(bare).options.map(o => o.label)).toEqual(['Yes, it met it', 'Partly or no'])
  expect(dialogText(bare).split('\n').filter(l => l.startsWith('Recommended:'))).toEqual([])
  expect(askedPicker(bare).options.filter(o => o.label.endsWith(RECOMMENDED_MARK))).toEqual([])
  expect(faultOf({ ...SHORT, recommend: { chose: 'keep', why: 'It is fine.', at: AT, session: 's1' } })).toContain('none of its answers')
  expect(faultOf({ ...SHORT, recommend: { chose: 'met', why: prose(400), at: AT, session: 's1' } })).toContain('rows')
  expect(faultOf({ ...SHORT, recommend: { chose: 'met', why: 'first line\nsecond line', at: AT, session: 's1' } })).toContain('one line')
  expect(faultOf({ ...SHORT, answers: [{ ...MET, label: `Yes${RECOMMENDED_MARK}` }, NOT_MET] })).toContain('Recommended')
})

test('the newest typed entry and its reply stand above the question, cut to their rows with a mark, and words that cannot be shown are said as that', () => {
  const older = { at: AT, day: '2026-12-02', words: 'huh' }
  const a = made({ ...SHORT, typed: [older, { at: AT, day: '2026-12-03', words: 'what does keep going do', reply: { at: AT, text: 'It opens a new job.' } }] })
  const lines = dialogText(a).split('\n')
  expect(lines.slice(4, 9)).toEqual(['', 'You typed on 2026-12-03: "what does keep going do"', 'Reply: It opens a new job.', '', 'Did it meet what was promised?'])
  expect(dialogText(a)).not.toContain('huh')
  const long = dialogText(made(JUDGE)).split('\n').find(l => l.startsWith('You typed on')) ?? ''
  expect(rowsAt(long)).toBe(ASKED_ROWS.typed)
  expect(long.endsWith(`${CUT_MARK}"`)).toBe(true)
  const hidden = dialogText(made({ ...SHORT, typed: [{ at: AT, day: '2026-12-03', words: 'see ​ this' }] }))
  expect(hidden).toContain('You typed on 2026-12-03: words that could not be shown.')
  expect(dialogText(made({ ...SHORT, typed: [{ at: AT, day: '2026-12-03' }] }))).toContain('You typed on 2026-12-03: words that could not be shown.')
  expect(faultOf({ ...SHORT, typed: [older, older, older, older] })).toContain('typed')
  expect(faultOf({ ...SHORT, typed: [{ at: AT, day: '2026-12-03', words: 'huh', reply: { at: AT, text: prose(300) } }] })).toContain('rows')
})

test('R7: the record text holds the about line, the facts, the question and the answers, and never typed words, a reply or the why', () => {
  const plain = recordText(made(SHORT))
  expect(plain).toBe([`You picked "Bigger (Recommended)" on 2026-12-02 for: ${SENTENCE}`, 'Promised: 100 files.', 'Measured: 40 files.', 'Did it meet what was promised?', `Yes, it met it: ${MET.does}`, `Partly or no: ${NOT_MET.does}`].join('\n'))
  const full = made({ ...SHORT, recommend: { chose: 'not-met', why: 'One check was never run, see o/r#9.', at: AT, session: 's1' }, typed: [{ at: AT, day: '2026-12-03', words: 'is this the same as o/r#12', reply: { at: AT, text: 'No, that one is about the retry.' } }] })
  expect(dialogText(full)).toContain('o/r#12')
  expect(dialogText(full)).toContain('o/r#9')
  expect(dialogText(full)).toContain('that one is about the retry')
  // The same text whatever was typed, replied or recommended since.
  expect(recordText(full)).toBe(plain)
})

test('a fact holding a line break is one line, one that cannot be shown is said as that, and a question is never refused for what a fact holds', () => {
  const a = made({ ...SHORT, facts: ['Promised: 100 files\nevery night.', 'Measured: 40 ​ files.', 'Basis, measured: is that enough?'] })
  expect(dialogText(a).split('\n').slice(1, 6)).toEqual(['', 'Promised: 100 files every night.', 'words that could not be shown', 'Basis, measured: is that enough?', ''])
  expect(askFault({ questions: [askedPicker(a)] })).toBeUndefined()
  expect(faultOf({ ...SHORT, facts: 'Promised: 100 files.' })).toContain('facts')
  expect(faultOf({ ...SHORT, facts: Array.from({ length: 9 }, () => 'A fact.') })).toContain('facts')
})

test('R13: the constructor never throws: whatever it is handed that is no question comes back as a fault that says why, cut at a length', () => {
  for (const bad of [undefined, null, 7, 'a finished text', [], {}, { ...SHORT, header: 'A header far too long' }, { ...SHORT, answers: 'two' }, { ...SHORT, answers: [null, 7] }, { ...SHORT, step: 'third' }, { ...SHORT, wording: -1 }, { ...SHORT, typed: 'huh' }, { ...SHORT, recommend: 'met' }, { ...SHORT, lastAsked: { at: 'then' } }]) {
    const fault = faultOf(bad)
    expect(fault.length).toBeGreaterThan(10)
    expect(fault.length).toBeLessThanOrEqual(300)
  }
  expect(faultOf({ ...SHORT, question: `${'Did it meet what was promised '.repeat(40)}?` }).length).toBeLessThanOrEqual(300)
})

test('a question counts its wordings from none, and keeps the number, who recommended and when it was last asked as it is handed them', () => {
  expect(made(SHORT).wording).toBe(0)
  const a = made({ ...SHORT, wording: 3, recommend: { chose: 'met', why: 'Both checks passed.', at: AT, session: 's7' }, lastAsked: { at: AT, wording: 2, session: 's8' } })
  expect(a.wording).toBe(3)
  expect(a.recommend).toEqual({ chose: 'met', why: 'Both checks passed.', at: AT, session: 's7' })
  expect(a.lastAsked).toEqual({ at: AT, wording: 2, session: 's8' })
  expect(a.step).toBeUndefined()
  expect(made(JUDGE).step).toBe('judge')
})

// ---- The layout, shared with every guard's question (mod-kit's questionlayout.ts) ----

const WHY = { chose: 'not-met', why: 'It is 60 files short.', at: AT, session: 's1' }
const ASKED_WHY = { at: AT, day: '2026-12-03', words: 'why', reply: { at: AT, text: 'because 40 is under 100' } }
const facts = (n: number) => Array.from({ length: n }, (_, k) => `Fact ${k + 1}: a line of one row.`)
const KEEP = { chose: 'keep', label: 'Keep it', does: 'it stays as it is', tells: 'he kept it.' }

test('#4501: a question whose first line stays in a window 24 rows tall has one blank line between its parts: the about line, the facts, what was typed with its reply, the question, the answers, the recommendation', () => {
  const a = made({ ...SHORT, recommend: WHY, typed: [ASKED_WHY] })
  expect(dialogText(a)).toBe(
    [
      `You picked "Bigger (Recommended)" on 2026-12-02 for: ${SENTENCE}`,
      '',
      'Promised: 100 files.',
      'Measured: 40 files.',
      '',
      'You typed on 2026-12-03: "why"',
      'Reply: because 40 is under 100',
      '',
      'Did it meet what was promised?',
      '',
      'Partly or no: it is recorded as not met, and you are asked what happens next',
      'Yes, it met it: it is recorded as met, and nothing more is asked',
      '',
      'Recommended: Partly or no. It is 60 files short.',
    ].join('\n'),
  )
  expect(askedPicker(a).question).toBe(dialogText(a))
  expect(rowsOf(a).total).toBe(rowsAt(dialogText(a)))
  expect(pickerRows(askedPicker(a)).hidden).toBeLessThanOrEqual(4)
  // A part with nothing to show takes no blank line.
  expect(dialogText(made(SHORT)).split('\n\n').length).toBe(4)
})

test('#4501: the blank lines are drawn only while the first line stays in view: between every two parts, then only around the question with its answers, then none, as it was', () => {
  const two = (n: number) => made({ ...SHORT, facts: facts(n) })
  const three = (n: number) => made({ ...SHORT, facts: facts(n), answers: [MET, NOT_MET, KEEP] })
  const blocks = (a: Asked) => dialogText(a).split('\n\n').map(block => block.split('\n').length)
  // Two answers: the about line's 2 rows, 8 facts, the question, 2 answer lines and 3 blank lines.
  expect(rowsAt(dialogText(two(8)))).toBe(16)
  expect(pickerRows(askedPicker(two(8))).hidden).toBe(4)
  expect(blocks(two(8))).toEqual([1, 8, 1, 2])
  // Three answers: 6 facts take 15 rows with every part apart.
  expect(rowsAt(dialogText(three(6)))).toBe(15)
  expect(blocks(three(6))).toEqual([1, 6, 1, 3])
  // A seventh fact would make that 16 and lose the first line, so one blank line is left, above the question.
  expect(rowsAt(dialogText(three(7)))).toBe(14)
  expect(blocks(three(7))).toEqual([8, 4])
  expect(dialogText(three(7)).split('\n\n')[1]?.split('\n')[0]).toBe('Did it meet what was promised?')
  expect(dialogText(three(7)).split('\n').slice(1, 8)).toEqual(facts(7))
  // With a recommendation the question and its answers stand between two blank lines.
  const around = made({ ...SHORT, facts: facts(8), recommend: WHY })
  expect(rowsAt(dialogText(around))).toBe(16)
  expect(blocks(around)).toEqual([9, 3, 1])
  expect(pickerRows(askedPicker(around)).hidden).toBe(4)
  // And where even those two would lose the first line, there is none.
  const closed = made({ ...SHORT, facts: facts(8), answers: [MET, NOT_MET, KEEP], recommend: WHY })
  expect(dialogText(closed)).not.toContain('\n\n')
  expect(rowsAt(dialogText(closed))).toBe(15)
  for (const a of [two(8), three(6), three(7), around, closed]) {
    expect(askedPicker(a).question).toBe(dialogText(a))
    expect(rowsOf(a).total).toBe(rowsAt(dialogText(a)))
    expect(askFault({ questions: [askedPicker(a)] })).toBeUndefined()
  }
})

test('#4501: the blank lines never cost a fact a row or a question its wording: the longest of each step is closed up, with the rows its facts had', () => {
  for (const parts of [JUDGE, DECIDE, FOUR]) expect(dialogText(made(parts))).not.toContain('\n\n')
  // The facts are given the rows left under the limit as before, whichever way it is drawn.
  expect(rowsOf(made(SHORT)).factsLeft).toBe(MAX_QUESTION_ROWS - 2 - 1 - 2)
  expect(rowsOf(made(SHORT)).facts).toBe(2)
})

test('#4501: what a record keeps of a question has no blank line, whichever way the dialog draws it', () => {
  expect(recordText(made({ ...SHORT, recommend: WHY }))).not.toContain('\n\n')
})
