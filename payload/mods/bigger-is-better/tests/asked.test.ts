import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { ASKED_ROWS, CUT_MARK, NOT_SHOWN, RECOMMENDED_MARK, asked, askedPicker, dialogText, labelShown, recordText, rowsFact, rowsOf, sessionCuts, type Asked, type Parts } from '../hooks/asked.ts'
import { QUESTION_COLUMNS, askFault, columnsIn, rowsAt } from '../hooks/mod-kit/shown.ts'
import { ROWS_ABOVE_QUESTION, WINDOW_ROWS, pickerRows } from '../hooks/offer.ts'
import settled from './bigger-is-better-results.fixture.ts'

// A question the guard asks Dan is built from parts by one constructor, and two functions make
// text from them: what the dialog shows and what a record keeps. Invented throughout: a nightly
// export job in a made up shop repository, and the settled design's own report page.

const AT = '2026-12-03T15:00:00.000Z'
const prose = (n: number, of = 'the nightly export retries each failed file once and says which ones it gave up on ') => of.repeat(Math.ceil(n / of.length)).slice(0, n).trim()
// The longest text that keeps `prefix + text + suffix` on one row.
const oneRow = (prefix: string, suffix: string, of: string): string => {
  let n = 1
  while (columnsIn(`${prefix}${prose(n + 1, of)}${suffix}`) <= QUESTION_COLUMNS && n < 400) n++
  return prose(n, of)
}

const MET = { chose: 'met', label: 'Yes, it met it, let it ship', does: 'recorded as met, and its merge is not held', tells: 'it is recorded as met.' }
const NOT_MET = { chose: 'not-met', label: 'Partly or no, ask me what next', does: 'recorded as not met, then you are asked', tells: 'he judged it partly or not met.' }
const DECIDE_ANSWERS = [
  { chose: 'keep-going', label: 'Keep building until it meets it', does: 'the session keeps building, merge held', tells: 'keep building.' },
  { chose: 'ship', label: 'Ship it as it is', does: 'it ships short of its promise', tells: 'it ships as it is.' },
  { chose: 'fall-back', label: 'Ship what I asked for instead', does: 'the bigger version is taken out', tells: 'take it out.' },
]
const DAY_LINE = 'You picked its bigger version on 2026-12-03.'
const BECAUSE = 'two of the three promised checks passed and the third was never run '
const ASKS = 'what does partly mean here and how is it different from the other answer '
const REPLIES = 'partly means it met one of the two things it promised and not both '
const NAME = `The bigger version of ${prose(200)}`

/** The longest judge step: every part past its rows or filling them, asked again after he typed. */
const JUDGE: Parts = {
  header: 'Result',
  about: { kind: 'happened', what: `${NAME} is not live yet`, day: '2026-12-03' },
  facts: [DAY_LINE, `Promised: ${prose(400)}`, `Measured: ${prose(400)}`],
  question: 'Did it meet what it promised?',
  answers: [MET, NOT_MET],
  step: 'judge',
  recommend: { chose: 'not-met', why: oneRow(`Recommended: ${NOT_MET.label}. `, '', BECAUSE), at: AT, session: 's1' },
  typed: [{ at: AT, day: '2026-12-04', words: prose(300, ASKS), reply: { at: AT, text: oneRow('Reply: ', '', REPLIES) } }],
}
/** The longest decide step: three answers, and the one fact saying what he judged. */
const DECIDE: Parts = {
  ...JUDGE,
  about: { kind: 'happened', what: `${NAME} is not live yet and short of its promise`, day: '2026-12-04' },
  facts: ['You judged it partly or not met on 2026-12-04.'],
  question: 'What now?',
  answers: DECIDE_ANSWERS,
  step: 'decide',
  recommend: { chose: 'keep-going', why: oneRow(`Recommended: ${DECIDE_ANSWERS[0]?.label}. `, '', BECAUSE), at: AT, session: 's1' },
}
const SHORT: Parts = {
  header: 'Result',
  about: { kind: 'happened', what: 'The bigger version of export retries is live', day: '2026-12-03' },
  facts: [DAY_LINE, 'Promised: 100 files.', 'Measured: 40 files.'],
  question: 'Did it meet what it promised?',
  answers: [MET, NOT_MET],
}

const made = (p: Parts): Asked => {
  const r = asked(p)
  if ('fault' in r) throw new Error(`not worded: ${r.fault}`)
  return r.asked
}
const faultOf = (p: unknown): string => {
  const r = asked(p as Parts)
  return 'fault' in r ? r.fault : ''
}
// One part of the text is one line, which the surface wraps for itself.
const blankLines = (text: string) => text.split('\n').filter(l => l === '').length

test('R8: the longest judge step, asked again after he typed, with a reply and a recommendation, is whole in a window 24 rows tall, and Promised and Measured share ten rows, cut with a mark, with no row left for a blank line', () => {
  const a = made(JUDGE)
  const text = dialogText(a)
  const picker = askedPicker(a)
  expect(askFault({ questions: [picker] })).toBeUndefined()
  const rows = rowsOf(a)
  expect([rows.lead, rows.sentence, rows.recommendation]).toEqual([ASKED_ROWS.typed + ASKED_ROWS.reply, ASKED_ROWS.sentence, ASKED_ROWS.recommendation])
  // The day line, then Promised and Measured with every row the window leaves between them.
  expect(rows.facts).toBe(1 + 10)
  expect(rows.total).toBe(rowsAt(text))
  expect(rows.total).toBe(16)
  expect(pickerRows(picker).hidden).toBe(ROWS_ABOVE_QUESTION)
  expect(rows.hidden).toBe(ROWS_ABOVE_QUESTION)
  // A blank line would take a row from a fact here, so none is drawn.
  expect(blankLines(text)).toBe(0)
  const lines = text.split('\n')
  expect(lines.length).toBe(7)
  expect(lines[0]?.startsWith('You typed on 2026-12-04: "')).toBe(true)
  expect(lines[0]?.endsWith(`${CUT_MARK}"`)).toBe(true)
  expect(lines[1]?.startsWith('Reply: ')).toBe(true)
  expect(lines[2]?.startsWith('The bigger version of the nightly export')).toBe(true)
  expect(lines[2]?.endsWith(`${CUT_MARK} is not live yet: did it meet what it promised?`)).toBe(true)
  expect(lines[3]).toBe(DAY_LINE)
  // Each of the two is one line of five rows, ending in the mark.
  expect([lines[4]?.startsWith('Promised: '), lines[5]?.startsWith('Measured: ')]).toEqual([true, true])
  expect([rowsAt(lines[4] ?? ''), rowsAt(lines[5] ?? '')]).toEqual([5, 5])
  expect(lines.filter(l => l.endsWith(CUT_MARK)).length).toBe(2)
  expect(lines.at(-1)?.startsWith(`Recommended: ${NOT_MET.label}. `)).toBe(true)
})

test('R8: the longest decide step, asked again after he typed, is whole in a window 24 rows tall with its three answers and a blank line between each two parts', () => {
  const a = made(DECIDE)
  const text = dialogText(a)
  const picker = askedPicker(a)
  expect(askFault({ questions: [picker] })).toBeUndefined()
  expect(picker.options.length).toBe(3)
  expect(rowsOf(a).total).toBe(9)
  expect(blankLines(text)).toBe(3)
  expect(pickerRows(picker).hidden).toBe(0)
  expect(text.split('\n')).toContain('You judged it partly or not met on 2026-12-04.')
})

test('R8: a first asking leaves Promised and Measured whole on the longest judge step, and eight facts each keep a row under the tallest parts and four answers, so none is left out', () => {
  const first = made({ ...JUDGE, typed: [] })
  const rows = rowsOf(first)
  expect(rows.facts).toBe(rows.factsWhole)
  expect(rows.facts).toBe(1 + 12)
  expect(
    dialogText(first)
      .split('\n')
      .filter(l => /^(Promised|Measured): /.test(l))
      .map(l => l.endsWith(CUT_MARK)),
  ).toEqual([false, false])
  expect(pickerRows(askedPicker(first)).hidden).toBe(ROWS_ABOVE_QUESTION)
  const many = made({ ...JUDGE, answers: [MET, NOT_MET, ...DECIDE_ANSWERS.slice(0, 2)], facts: [DAY_LINE, ...Array.from({ length: 7 }, (_, k) => `Fact ${k + 1}: ${prose(40)}.`)] })
  const lines = dialogText(many).split('\n')
  expect(askedPicker(many).options.length).toBe(4)
  expect(lines.filter(l => /^Fact \d: /.test(l)).length).toBe(7)
  expect(lines.filter(l => /more facts cut/.test(l))).toEqual([])
  expect(pickerRows(askedPicker(many)).hidden).toBeLessThanOrEqual(ROWS_ABOVE_QUESTION)
  expect(askFault({ questions: [askedPicker(many)] })).toBeUndefined()
})

test('a fact two hundred thousand characters long is drawn cut with a mark after no more measurings of the picker than the window has rows to give back, and stays whole in the record', () => {
  const long = `Promised: ${prose(200_000)}`
  const a = made({ ...SHORT, facts: [DAY_LINE, long, 'Measured: 40 files.'] })
  const first = a.answers[0]
  if (first === undefined) throw new Error('the question has no answer')
  // One read of an answer's label is one measuring of the whole picker, and a count past the
  // ceiling ends the test at once, so a drawing that grows with the fact fails here and never hangs.
  const CEILING = 1_000
  let measured = 0
  const watched: Asked = {
    ...a,
    answers: [
      {
        ...first,
        get label() {
          measured += 1
          if (measured > CEILING) throw new Error(`the picker was measured more than ${CEILING} times to draw one question`)
          return first.label
        },
      },
      ...a.answers.slice(1),
    ],
  }
  const rows = rowsOf(watched)
  expect(measured).toBeLessThanOrEqual(WINDOW_ROWS + ROWS_ABOVE_QUESTION + 2)
  expect(rows.factsWhole).toBeGreaterThan(2_000)
  expect(rows.hidden).toBeLessThanOrEqual(ROWS_ABOVE_QUESTION)
  const drawn = dialogText(a).split('\n')
  expect(drawn.filter(l => l.startsWith('Promised')).length).toBe(1)
  expect(drawn.filter(l => l.endsWith(CUT_MARK)).length).toBe(1)
  expect(drawn).toContain('Measured: 40 files.')
  // Compared as a yes or no, so a failure does not print the whole fact.
  expect(recordText(a).split('\n')[2] === long).toBe(true)
})

test('the seven questions of the settled design are drawn from parts to the character', () => {
  for (const [name, q] of Object.entries(settled.questions)) {
    const [, what = '', ask = ''] = /^(.*): ([^:]+\?)$/.exec(q.sentence) ?? []
    const day = /\d{4}-\d\d-\d\d/.exec(q.facts[0]?.[0] ?? '')?.[0] ?? ''
    const answers = q.answers.map((label, i) => ({ chose: `a-${'abc'[i]}`, label, does: 'it is recorded', tells: 'it is recorded.' }))
    const parts: Parts = {
      header: q.header,
      about: { kind: 'happened', what, day },
      facts: q.facts.map(f => f[0] ?? ''),
      question: `${ask.slice(0, 1).toUpperCase()}${ask.slice(1)}`,
      answers,
      recommend: { chose: answers.find(x => x.label === q.recommended)?.chose ?? '', why: q.reason, at: AT, session: 's1' },
      ...(q.typed !== null ? { typed: [{ at: AT, day: q.typed.day, words: q.typed.words, reply: { at: AT, text: q.typed.reply } }] } : {}),
    }
    const a = made(parts)
    expect(`${name}\n${dialogText(a)}`).toBe(`${name}\n${q.question}`)
    expect(askedPicker(a).options.map(o => o.label)).toEqual([`${q.recommended}${RECOMMENDED_MARK}`, ...q.answers.filter(l => l !== q.recommended)])
    expect(askedPicker(a).header).toBe('Result')
  }
})

test('R1: a question opens with what it is about and whether, then the day as its first fact, and one whose first fact names no day is not worded', () => {
  const lines = dialogText(made(SHORT)).split('\n')
  expect(lines.slice(0, 3)).toEqual(['The bigger version of export retries is live: did it meet what it promised?', '', DAY_LINE])
  expect(faultOf({ ...SHORT, facts: ['Promised: 100 files.', 'Measured: 40 files.'] })).toContain('day')
  expect(faultOf({ ...SHORT, facts: [] })).toContain('day')
  expect(faultOf({ ...SHORT, about: { kind: 'happened', what: 'It is live', day: 'yesterday' } })).toContain('day')
  expect(faultOf({ ...SHORT, about: { kind: 'happened', what: ' ', day: '2026-12-03' } })).toContain('about')
  expect(faultOf({ ...SHORT, about: undefined })).toContain('about')
})

test('R1: other stored words are the ones read back in the opening', () => {
  const other = dialogText(made({ ...SHORT, about: { kind: 'happened', what: 'The bigger report cache is not live yet', day: '2026-12-03' } }))
  expect(other.split('\n')[0]).toBe('The bigger report cache is not live yet: did it meet what it promised?')
  expect(other).not.toContain('export retries')
})

test('R1: a question about a pick, or about a job whose sentence is no longer kept, asks its question first and says what it is about and the day in its first fact', () => {
  const picked = dialogText(made({ ...SHORT, facts: ['Promised: 100 files.'], about: { kind: 'picked', sentence: 'Retry each failed file of the nightly export once.', label: 'Bigger (Recommended)', day: '2026-12-02' } })).split('\n')
  expect(picked.slice(0, 3)).toEqual(['Did it meet what it promised?', '', 'You picked "Bigger (Recommended)" on 2026-12-02 for: Retry each failed file of the nightly export once.'])
  const unkept = dialogText(made({ ...SHORT, facts: [], about: { kind: 'unkept', subject: 'export-retry in shop', day: '2026-12-03' } }))
  expect(unkept).toContain("In the guard's words, since the sentence you picked under is no longer kept")
  expect(unkept).toContain('(2026-12-03): the bigger version for export-retry in shop')
})

test('R2: a question is one sentence ending in the only question mark of the whole text, and two questions in one, or none, are not worded', () => {
  expect(faultOf({ ...SHORT, question: 'Did it meet the promise? If not: keep it, keep going, or roll it back?' })).toContain('one question')
  expect(faultOf({ ...SHORT, question: 'Say whether it met the promise.' })).toContain('one question')
  expect(faultOf({ ...SHORT, question: `Did it ${prose(90)}?` })).toContain('row')
  expect(faultOf({ ...SHORT, answers: [MET, { ...NOT_MET, does: 'recorded as not met, and then what?' }] })).toContain('question mark')
  expect(faultOf({ ...SHORT, answers: [{ ...MET, label: 'Did it?' }, NOT_MET] })).toContain('question mark')
  expect(faultOf({ ...SHORT, recommend: { chose: 'met', why: 'did it pass, who knows?', at: AT, session: 's1' } })).toContain('question mark')
  expect(dialogText(made(SHORT)).split('?').length - 1).toBe(1)
})

test('R3: no line of the question is an answer line, each answer says what it does in its label, and one with no label, no does or no tells is not worded', () => {
  const lines = dialogText(made({ ...SHORT, recommend: { chose: 'not-met', why: 'One check was never run.', at: AT, session: 's1' } })).split('\n')
  for (const x of [MET, NOT_MET]) expect(lines.filter(l => l.startsWith(`${x.label}:`))).toEqual([])
  expect(faultOf({ ...SHORT, answers: [MET, { ...NOT_MET, does: ' ' }] })).toContain('does')
  expect(faultOf({ ...SHORT, answers: [MET, { ...NOT_MET, does: prose(80) }] })).toContain('one row')
  expect(faultOf({ ...SHORT, answers: [MET] })).toContain('two to four')
  expect(faultOf({ ...SHORT, answers: [MET, { ...NOT_MET, chose: 'met' }] })).toContain('alike')
  expect(faultOf({ ...SHORT, answers: [MET, { ...NOT_MET, label: MET.label }] })).toContain('alike')
  expect(faultOf({ ...SHORT, answers: [MET, { ...NOT_MET, tells: '' }] })).toContain('tells')
  expect(faultOf({ ...SHORT, answers: [MET, { ...NOT_MET, chose: 'Not Met' }] })).toContain('chose')
  const four = made({ ...SHORT, answers: [MET, NOT_MET, ...DECIDE_ANSWERS.slice(0, 2)] })
  expect(askedPicker(four).options.length).toBe(4)
})

test('R4: the recommended answer is first and marked, its one row is the last of the question under a blank line, a reason past its row is drawn cut with the mark, and one past what is kept is not worded', () => {
  const a = made({ ...SHORT, recommend: { chose: 'not-met', why: 'One check was never run.', at: AT, session: 's1' } })
  const picker = askedPicker(a)
  expect(picker.options).toEqual([{ label: `${NOT_MET.label}${RECOMMENDED_MARK}`, description: '' }, { label: MET.label, description: '' }])
  expect(picker.multiSelect).toBe(false)
  expect(picker.question).toBe(dialogText(a))
  expect(labelShown(a, 'not-met')).toBe(`${NOT_MET.label} (Recommended)`)
  expect(labelShown(a, 'met')).toBe(MET.label)
  expect(labelShown(a, 'keep')).toBeUndefined()
  expect(dialogText(a).split('\n').slice(-3)).toEqual(['Measured: 40 files.', '', `Recommended: ${NOT_MET.label}. One check was never run.`])
  // With none yet the answers stand as written, no line recommends, and its rows are kept free.
  const bare = made(SHORT)
  expect(askedPicker(bare).options.map(o => o.label)).toEqual([MET.label, NOT_MET.label])
  expect(dialogText(bare).split('\n').filter(l => l.startsWith('Recommended:'))).toEqual([])
  expect(dialogText(bare).split('\n').at(-1)).toBe('Measured: 40 files.')
  expect(rowsOf(a).total - rowsOf(bare).total).toBe(2)
  expect(rowsOf(made({ ...JUDGE, recommend: undefined })).facts).toBe(1 + 10)
  expect(faultOf({ ...SHORT, recommend: { chose: 'keep', why: 'It is fine.', at: AT, session: 's1' } })).toContain('none of its answers')
  // A reason past its row is drawn cut with the mark, named for the tool that takes it to refuse, and one past what is kept is not worded.
  const long = made({ ...SHORT, recommend: { chose: 'met', why: prose(120), at: AT, session: 's1' } })
  const last = dialogText(long).split('\n').at(-1) ?? ''
  expect(last.startsWith(`Recommended: ${MET.label}. the nightly export`)).toBe(true)
  expect(last.endsWith(CUT_MARK)).toBe(true)
  expect(columnsIn(last)).toBeLessThanOrEqual(QUESTION_COLUMNS)
  // The room named is what the row leaves beside "Recommended: <label>. ", and a why of that length is drawn whole.
  const room = QUESTION_COLUMNS - columnsIn(`Recommended: ${MET.label}. `)
  expect(sessionCuts(long)).toEqual([{ part: 'why', room }])
  const fits = made({ ...SHORT, recommend: { chose: 'met', why: 'x'.repeat(room), at: AT, session: 's1' } })
  expect(sessionCuts(fits)).toEqual([])
  expect(dialogText(fits).split('\n').at(-1)?.endsWith('x'.repeat(room))).toBe(true)
  expect(sessionCuts(made({ ...SHORT, recommend: { chose: 'met', why: 'x'.repeat(room + 1), at: AT, session: 's1' } }))).toEqual([{ part: 'why', room }])
  expect(sessionCuts(a)).toEqual([])
  expect(faultOf({ ...SHORT, recommend: { chose: 'met', why: prose(400), at: AT, session: 's1' } })).toContain('rows')
  expect(faultOf({ ...SHORT, recommend: { chose: 'met', why: 'first line\nsecond line', at: AT, session: 's1' } })).toContain('one line')
  expect(faultOf({ ...SHORT, answers: [{ ...MET, label: `Yes${RECOMMENDED_MARK}` }, NOT_MET] })).toContain('Recommended')
})

test('R6: the newest typed entry and its reply open the question, each on one row, and words that cannot be shown are said as that', () => {
  const older = { at: AT, day: '2026-12-02', words: 'huh' }
  const a = made({ ...SHORT, typed: [older, { at: AT, day: '2026-12-03', words: 'what does keep going do', reply: { at: AT, text: 'It opens a new job.' } }] })
  expect(dialogText(a).split('\n').slice(0, 4)).toEqual(['You typed on 2026-12-03: "what does keep going do"', 'Reply: It opens a new job.', '', 'The bigger version of export retries is live: did it meet what it promised?'])
  expect(dialogText(a)).not.toContain('huh')
  const hidden = dialogText(made({ ...SHORT, typed: [{ at: AT, day: '2026-12-03', words: 'see ​ this' }] }))
  expect(hidden.split('\n')[0]).toBe(`You typed on 2026-12-03: ${NOT_SHOWN}.`)
  expect(dialogText(made({ ...SHORT, typed: [{ at: AT, day: '2026-12-03' }] })).split('\n')[0]).toBe(`You typed on 2026-12-03: ${NOT_SHOWN}.`)
  expect(faultOf({ ...SHORT, typed: [older, older, older, older] })).toContain('typed')
  const long = made({ ...SHORT, typed: [{ at: AT, day: '2026-12-03', words: 'huh', reply: { at: AT, text: prose(120) } }] })
  const reply = dialogText(long).split('\n')[1] ?? ''
  expect(reply.startsWith('Reply: the nightly export')).toBe(true)
  expect(reply.endsWith(CUT_MARK)).toBe(true)
  expect(sessionCuts(long)).toEqual([{ part: 'reply', room: QUESTION_COLUMNS - columnsIn('Reply: ') }])
  expect(faultOf({ ...SHORT, typed: [{ at: AT, day: '2026-12-03', words: 'huh', reply: { at: AT, text: prose(300) } }] })).toContain('rows')
})

test('#5579: every fault is said a second way that quotes nothing of the parts, for a reader of a stored question, and still names what is wrong', () => {
  const both = (p: unknown): { fault: string; unquoted: string } => {
    const r = asked(p as Parts)
    return 'fault' in r ? r : { fault: '', unquoted: '' }
  }
  const quoting: readonly (readonly [object, string])[] = [
    [{ ...SHORT, header: 'quokka ledger tuesday' }, "The question cannot be worded: its header, of 21 characters, is longer than the 12 characters the dialog's chip holds."],
    [{ ...SHORT, question: 'Does the quokka ledger still run each tuesday' }, 'The question cannot be worded: its question is not one question ending in its only question mark.'],
    [{ ...SHORT, answers: [MET, { ...NOT_MET, does: prose(80, 'the quokka ledger ') }] }, "The question cannot be worded: its answer 2's line takes 2 rows, and an answer's line is one row."],
    [{ ...SHORT, question: 'Did the quokka\u200b ledger run?' }, 'The question cannot be worded: its question would not reach Dan as written.'],
    [{ ...SHORT, answers: [{ ...MET, label: 'quokka\u200b ledger' }, NOT_MET] }, "The question cannot be worded: its answer 1's label would not reach Dan as written."],
    [{ ...SHORT, typed: [{ at: AT, day: '2026-12-03', words: 'huh', reply: { at: AT, text: 'the quokka\u200b ledger' } }] }, 'The question cannot be worded: its reply to what Dan typed would not reach Dan as written.'],
  ]
  for (const [parts, unquoted] of quoting) {
    const r = both(parts)
    expect(r.fault).toContain('quokka')
    expect(r.unquoted).toBe(unquoted)
  }
  const plain = both({ ...SHORT, answers: [MET] })
  expect(plain.fault).toContain('two to four')
  expect(plain.unquoted).toBe(plain.fault)
  expect(both({ ...SHORT, typed: [{ at: AT, day: '2026-12-03', words: 7 }] }).unquoted).toBe('The question cannot be worded: one of its typed entries holds words that are not text.')
})

test('R7: the record text holds the opening, the facts whole, and a line an answer, and never typed words, a reply or the why', () => {
  const plain = recordText(made(SHORT))
  expect(plain).toBe(['The bigger version of export retries is live: did it meet what it promised?', DAY_LINE, 'Promised: 100 files.', 'Measured: 40 files.', `${MET.label}: ${MET.does}`, `${NOT_MET.label}: ${NOT_MET.does}`].join('\n'))
  const full = made({ ...SHORT, recommend: { chose: 'not-met', why: 'Not run, see o/r#9.', at: AT, session: 's1' }, typed: [{ at: AT, day: '2026-12-03', words: 'is this the same as o/r#12', reply: { at: AT, text: 'No, that one is about the retry.' } }] })
  expect(dialogText(full)).toContain('o/r#12')
  expect(dialogText(full)).toContain('o/r#9')
  expect(dialogText(full)).toContain('that one is about the retry')
  expect(recordText(full)).toBe(plain)
  // The longest judge step is recorded whole, with no cut.
  expect(recordText(made(JUDGE))).not.toContain(CUT_MARK)
})

test('a fact that is empty reads as words that could not be shown in the dialog and in the record alike, and each fact stands in the same place of both', () => {
  const a = made({ ...SHORT, facts: [DAY_LINE, '', '   ', 'Measured: 40 files.'] })
  const shown = dialogText(a).split('\n').filter(l => l !== '')
  expect(shown.slice(1)).toEqual([DAY_LINE, NOT_SHOWN, NOT_SHOWN, 'Measured: 40 files.'])
  expect(recordText(a).split('\n').slice(1, 5)).toEqual([DAY_LINE, NOT_SHOWN, NOT_SHOWN, 'Measured: 40 files.'])
})

test('a fact holding a line break is one line, words set apart by spaces are drawn a space apart, one that cannot be shown is said as that, and a question is never refused for what a fact holds', () => {
  const a = made({ ...SHORT, facts: [DAY_LINE, 'Promised:        100 files\nevery night.', 'Measured: 40 ​ files.', 'Basis, measured: is that enough'] })
  expect(dialogText(a).split('\n').slice(3)).toEqual(['', 'Promised: 100 files every night.', '', NOT_SHOWN, '', 'Basis, measured: is that enough'])
  // The record keeps the fact as it is stored.
  expect(recordText(a).split('\n')[2]).toBe('Promised:        100 files every night.')
  expect(askFault({ questions: [askedPicker(a)] })).toBeUndefined()
  expect(faultOf({ ...SHORT, facts: 'Promised: 100 files.' })).toContain('facts')
  expect(faultOf({ ...SHORT, facts: Array.from({ length: 9 }, () => DAY_LINE) })).toContain('facts')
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
// The day line, which a question's first fact is, and one row facts after it, `n` facts in all.
const facts = (n: number) => [DAY_LINE, ...Array.from({ length: n - 1 }, (_, k) => `Fact ${k + 2}: a line of one row.`)]
const KEEP = { chose: 'keep', label: 'Keep it', does: 'it stays as it is', tells: 'he kept it.' }
const DROP = { chose: 'drop', label: 'Drop it', does: 'it is taken out', tells: 'he dropped it.' }

test('#4501: a question whose first row stays in a window 24 rows tall has one blank line between its parts: what was typed with its reply, the sentence, each fact, the recommendation', () => {
  const a = made({ ...SHORT, recommend: WHY, typed: [ASKED_WHY] })
  expect(dialogText(a)).toBe(
    [
      'You typed on 2026-12-03: "why"',
      'Reply: because 40 is under 100',
      '',
      'The bigger version of export retries is live: did it meet what it promised?',
      '',
      DAY_LINE,
      '',
      'Promised: 100 files.',
      '',
      'Measured: 40 files.',
      '',
      `Recommended: ${NOT_MET.label}. It is 60 files short.`,
    ].join('\n'),
  )
  expect(askedPicker(a).question).toBe(dialogText(a))
  expect(rowsOf(a).total).toBe(rowsAt(dialogText(a)))
  expect(pickerRows(askedPicker(a)).hidden).toBeLessThanOrEqual(ROWS_ABOVE_QUESTION)
  // A part with nothing to show takes no blank line.
  expect(dialogText(made(SHORT)).split('\n\n').length).toBe(4)
  expect(dialogText(a)).not.toContain('\n\n\n')
})

test('#4501: the blank lines are drawn only while the first row stays in view, the row a recommendation takes counted: between every two parts, then with the facts closed up, then none', () => {
  const two = (n: number) => made({ ...SHORT, facts: facts(n) })
  const four = (n: number) => made({ ...SHORT, facts: facts(n), answers: [MET, NOT_MET, KEEP, DROP], recommend: WHY, typed: [ASKED_WHY] })
  const blocks = (a: Asked) => dialogText(a).split('\n\n').map(block => block.split('\n').length)
  // Two answers leave the question 16 rows: the sentence, 6 facts, 6 blank lines, and the 2 rows a recommendation and the blank line over it will take.
  expect(blocks(two(6))).toEqual([1, 1, 1, 1, 1, 1, 1])
  expect(rowsAt(dialogText(two(6)))).toBe(13)
  expect(rowsOf(two(6)).hidden).toBe(ROWS_ABOVE_QUESTION - 1)
  // A seventh fact would make that 17, so the facts close up.
  expect(blocks(two(7))).toEqual([1, 7])
  expect(rowsAt(dialogText(two(7)))).toBe(9)
  expect(dialogText(two(7)).split('\n').slice(2)).toEqual(facts(7))
  // Four answers leave it 14: what he typed and the reply, the sentence, 7 facts closed up, the recommendation, and 3 blank lines.
  expect(blocks(four(7))).toEqual([2, 1, 7, 1])
  expect(rowsAt(dialogText(four(7)))).toBe(14)
  expect(pickerRows(askedPicker(four(7))).hidden).toBe(ROWS_ABOVE_QUESTION)
  // An eighth fact would lose the first row with any blank line, so there is none, and no fact gives up its row for one.
  expect(dialogText(four(8))).not.toContain('\n\n')
  expect(rowsAt(dialogText(four(8)))).toBe(12)
  expect(dialogText(four(8)).split('\n').slice(3, 11)).toEqual(facts(8))
  for (const a of [two(6), two(7), four(7), four(8)]) {
    expect(askedPicker(a).question).toBe(dialogText(a))
    expect(rowsOf(a).total).toBe(rowsAt(dialogText(a)))
    expect(askFault({ questions: [askedPicker(a)] })).toBeUndefined()
  }
})

test('#4501: the blank lines never cost a fact a row or a question its wording: the longest judge step is closed up with every row the window leaves its facts, and facts drawn with blank lines are whole', () => {
  const judge = made(JUDGE)
  const rows = rowsOf(judge)
  expect(dialogText(judge)).not.toContain('\n\n')
  // The rows the window gives a question over two answers, less the rows of every other part.
  const forQuestion = WINDOW_ROWS + ROWS_ABOVE_QUESTION - pickerRows(askedPicker(judge)).dialog - 2
  expect(forQuestion).toBe(16)
  expect(rows.facts).toBe(forQuestion - rows.lead - rows.sentence - rows.recommendation)
  // Where blank lines are drawn, no fact is cut for them.
  for (const parts of [DECIDE, SHORT, { ...SHORT, recommend: WHY, typed: [ASKED_WHY] }]) {
    const a = made(parts)
    expect(dialogText(a)).toContain('\n\n')
    expect(rowsOf(a).facts).toBe(rowsOf(a).factsWhole)
  }
})

test('#4501: what a record keeps of a question has no blank line, whichever way the dialog draws it', () => {
  expect(recordText(made({ ...SHORT, recommend: WHY }))).not.toContain('\n\n')
})

// A deleted file question lists its files as one fact, a row a file.
const REMOVAL: Parts = {
  header: 'Removal',
  about: { kind: 'happened', what: 'The bigger version of the faster report page', day: '2026-12-04' },
  facts: ['You picked its bigger version on 2026-12-04.', rowsFact(['src/report/query-loader.ts', 'src/report/query-loader.test.ts'])],
  question: 'Let it delete 2 files it never said it would remove?',
  answers: [
    { chose: 'delete', label: 'Delete them', does: 'the merge is no longer held for them', tells: 'the guard no longer holds the merge for these files.' },
    { chose: 'keep-files', label: 'Put them back', does: 'the session restores them before the merge', tells: 'restore them on the branch before merging.' },
  ],
}

test('a fact of several rows is drawn a row each with no blank line between them, stands a row each in the record, and reads as one line to code that knows no such fact', () => {
  const a = made({ ...REMOVAL, recommend: { chose: 'delete', why: 'Nothing uses either file after this change.', at: AT, session: 's1' } })
  expect(dialogText(a).split('\n')).toEqual([
    'The bigger version of the faster report page: let it delete 2 files it never said it would remove?',
    '',
    'You picked its bigger version on 2026-12-04.',
    '',
    'src/report/query-loader.ts',
    'src/report/query-loader.test.ts',
    '',
    'Recommended: Delete them. Nothing uses either file after this change.',
  ])
  expect(recordText(a).split('\n').slice(1, 4)).toEqual(['You picked its bigger version on 2026-12-04.', 'src/report/query-loader.ts', 'src/report/query-loader.test.ts'])
  expect(askFault({ questions: [askedPicker(a)] })).toBeUndefined()
  // A fact holding a line break is one line to the code before this, in the dialog and a record alike.
  expect(rowsFact(['a.ts', 'b.ts']).replace(/\s*\n\s*/g, ' ')).toBe('a.ts b.ts')
  // A row is one line whatever it holds, and an empty one is said as words that could not be shown.
  const odd = made({ ...REMOVAL, facts: [DAY_LINE.replace('03', '04'), rowsFact(['src/a\nb.ts', '', 'src/c.ts'])] })
  expect(dialogText(odd).split('\n').slice(4)).toEqual(['src/a b.ts', NOT_SHOWN, 'src/c.ts'])
})

test('R8: a deleted file question listing fifty files, asked again after he typed, keeps every row in a window 24 rows tall: the first files a row each, a long path cut with the mark, and the last row saying how many were cut', () => {
  const path = (k: number) => `src/report/${prose(k === 0 ? 120 : 30).replaceAll(' ', '-')}/query-loader-${k}.ts`
  const files = Array.from({ length: 50 }, (_, k) => path(k))
  const a = made({
    ...REMOVAL,
    about: { kind: 'happened', what: NAME, day: '2026-12-04' },
    facts: ['You picked its bigger version on 2026-12-04.', rowsFact(files)],
    question: 'Let it delete 50 files it never said it would remove?',
    recommend: { chose: 'keep-files', why: oneRow('Recommended: Put them back. ', '', BECAUSE), at: AT, session: 's1' },
    typed: [{ at: AT, day: '2026-12-05', words: prose(300, ASKS), reply: { at: AT, text: oneRow('Reply: ', '', REPLIES) } }],
  })
  const picker = askedPicker(a)
  expect(askFault({ questions: [picker] })).toBeUndefined()
  expect(pickerRows(picker).hidden).toBeLessThanOrEqual(ROWS_ABOVE_QUESTION)
  const lines = dialogText(a).split('\n')
  const from = lines.indexOf('You picked its bigger version on 2026-12-04.') + 1
  const list = lines.slice(from, -1).filter(l => l !== '')
  const kept = list.slice(0, -1)
  expect(kept.length).toBeGreaterThan(3)
  expect(kept.every(l => rowsAt(l) === 1)).toBe(true)
  expect(kept[0]?.endsWith(CUT_MARK)).toBe(true)
  expect(kept.slice(1)).toEqual(files.slice(1, kept.length))
  expect(list.at(-1)).toBe(`(${50 - kept.length} more cut)`)
  // No blank line stands between two files.
  expect(lines.slice(from, from + list.length + 1).filter(l => l === '').length).toBeLessThanOrEqual(1)
  expect(lines[2]?.endsWith(`${CUT_MARK}: let it delete 50 files it never said it would remove?`)).toBe(true)
  expect(lines.at(-1)?.startsWith('Recommended: Put them back. ')).toBe(true)
  // The record keeps every file.
  expect(recordText(a).split('\n').filter(l => l.startsWith('src/report/')).length).toBe(50)
  // On a first asking, with rows to spare, a path longer than a row is whole.
  const first = made({ ...REMOVAL, facts: ['You picked its bigger version on 2026-12-04.', rowsFact(files.slice(0, 3))] })
  expect(dialogText(first).split('\n')).toContain(files[0])
})
