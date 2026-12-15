import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import {
  goalIssues,
  answerChoices,
  answerKey,
  askOptions,
  askText,
  decisionComment,
  decisionIn,
  decisionsIn,
  GO_TO_SLEEP,
  goalAnswer,
  goalOptions,
  goalQuestion,
  goalUnreadQuestion,
  NO_GOAL,
  groupQuestions,
  heldGuardsSaid,
  lineKind,
  markedOf,
  OLD_SHAPE_LINE,
  orderQuestions,
  answerPicked,
  PREFERENCE_LINE,
  priorityRank,
  questionFaults,
  questionsIn,
  refusedWhy,
  sectionQuestion,
  settledSaid,
  SKIP_QUESTION,
  unansweredText,
  type OpenQuestion,
} from '../hooks/bedtime.ts'
import { questionWords } from '../hooks/mod-kit/openquestions.ts'
import { etDate } from '../hooks/sleep.ts'
import { BEDTIME_QUESTION_FIXTURES, OPEN_LINE_FIXTURES } from './night-question-fixtures.ts'

// Sleep mode phase 6 (#836): the before bed questions about the queue's issues.

const line = (n: Record<string, unknown>) => JSON.stringify({ v: 1, generation: 'g1', at: 100, by: 's1', ...n })

describe('questionsIn: the questions earlier nights noted about an issue', () => {
  test('a question note naming a repository, an issue and its text is one question', () => {
    const r = questionsIn([line({ kind: 'question', repo: 'o/r', issue: 12, text: 'Which copy?' })].join('\n'))
    expect(r).toEqual({ questions: [{ repo: 'o/r', issue: 12, text: 'Which copy?', options: [], at: 100 }], bad: 0 })
  })

  test('a note from before options were asked for, holding a yes or no question, is offered Yes and No (#1771)', () => {
    const r = questionsIn([line({ kind: 'question', repo: 'o/r', issue: 12, text: 'Keep the old flag?' }), line({ kind: 'question', repo: 'o/r', issue: 13, text: 'Drop it?', options: ['Only one'] })].join('\n'))
    expect(r.questions.map(q => q.options)).toEqual([
      ['Yes', 'No'],
      ['Yes', 'No'],
    ])
  })

  test('an issue written as digits counts, and suggested choices are kept', () => {
    const r = questionsIn(line({ kind: 'question', repo: 'o/r', issue: '7', text: 'Which copy?', options: ['Short', 'Long', 3] }))
    expect(r.questions).toEqual([{ repo: 'o/r', issue: 7, text: 'Which copy?', options: ['Short', 'Long'], at: 100 }])
  })

  test('a question with no issue is not one an answer can be posted on: the refused question (#841) and the closed repository (#843) are left to the report', () => {
    const r = questionsIn(
      [
        line({ kind: 'question', cwd: '/repo', questions: ['Merge PR #31?'] }),
        line({ kind: 'question', repo: 'o/r', questions: ['Overnight in o/r, what may Claude do?'] }),
        line({ kind: 'finding', repo: 'o/r', issue: 3, text: 'not a question' }),
        line({ kind: 'question', repo: 'not a repo', issue: 3, text: 'x' }),
        line({ kind: 'question', repo: 'o/r', issue: 0, text: 'x' }),
        line({ kind: 'question', repo: 'o/r', issue: 4, text: '   ' }),
      ].join('\n'),
    )
    expect(r).toEqual({ questions: [], bad: 0 })
  })

  test('a line that is not JSON is counted, never dropped silently, and the rest still read (L215)', () => {
    const r = questionsIn(['{"kind":"question"', line({ kind: 'question', repo: 'o/r', issue: 2, text: 'a?' }), ''].join('\n'))
    expect(r.bad).toBe(1)
    expect(r.questions.map(q => q.issue)).toEqual([2])
  })
})

describe('groupQuestions: one question asked once, however many nights or issues noted it', () => {
  test('the same words on two nights are one question; on two issues, one question for both', () => {
    const g = groupQuestions([
      { repo: 'o/r', issue: 12, text: 'Keep the old flag?', options: [], at: 300 },
      { repo: 'O/R', issue: 12, text: 'Keep  the old\nflag?', options: [], at: 100 },
      { repo: 'o/r', issue: 14, text: 'Keep the old flag?', options: ['Yes'], at: 200 },
      { repo: 'o/other', issue: 12, text: 'Keep the old flag?', options: [], at: 50 },
    ])
    // The spelling first noted is kept; GitHub reads a repository's name in any case.
    expect(g).toEqual([
      { repo: 'o/other', text: 'Keep the old flag?', issues: [12], options: [], at: 50 },
      { repo: 'O/R', text: 'Keep the old flag?', issues: [12, 14], options: ['Yes'], at: 100 },
    ])
  })
})

describe('priorityRank', () => {
  test('p0 first, an issue with no priority last', () => {
    expect(priorityRank([{ name: 'priority-p0' }])).toBe(0)
    expect(priorityRank([{ name: 'bug' }, { name: 'priority-p3' }])).toBe(3)
    expect(priorityRank([{ name: 'bug' }])).toBe(5)
    expect(priorityRank(undefined)).toBe(5)
  })
})

describe('orderQuestions: the ones that unblock the most work first', () => {
  const q = (text: string, issues: number[], at = 100, repo = 'o/r'): OpenQuestion => ({ repo, text, issues, options: [], at })

  test('a question shared by more issues comes first', () => {
    const out = orderQuestions([q('one', [1]), q('two', [2, 3])], () => 2)
    expect(out.map(x => x.text)).toEqual(['two', 'one'])
  })

  test('then the one whose issue has fewest questions left, so an answer frees a whole issue soonest', () => {
    // Issue 1 waits on three questions, issue 2 on one: answering about issue 2 makes it workable.
    const out = orderQuestions([q('a', [1]), q('b', [1]), q('c', [1]), q('d', [2])], () => 2)
    expect(out[0]?.text).toBe('d')
  })

  test('then the higher priority issue, then the older question', () => {
    const ranks: Record<number, number> = { 1: 3, 2: 0, 3: 3 }
    const out = orderQuestions([q('low', [1], 50), q('high', [2], 900), q('low later', [3], 60)], (_r, n) => ranks[n] ?? 5)
    expect(out.map(x => x.text)).toEqual(['high', 'low', 'low later'])
  })
})

describe('answerChoices: the choices a question is offered with (#1771)', () => {
  test('two or more choices it was given are its choices, each once, never skip or go to sleep', () => {
    expect(answerChoices('Which copy?', ['Short', 'Long', 'Short', ' '])).toEqual(['Short', 'Long'])
    expect(answerChoices('Keep it?', ['Keep', GO_TO_SLEEP, SKIP_QUESTION, 'Drop'])).toEqual(['Keep', 'Drop'])
  })

  test('a yes or no question given fewer than two is offered Yes and No', () => {
    expect(answerChoices('Keep the old flag?', [])).toEqual(['Yes', 'No'])
    expect(answerChoices("May the settled test's wording change so such a job is named as finished?", [])).toEqual(['Yes', 'No'])
    expect(answerChoices('Is this design settled?', ['Settled'])).toEqual(['Yes', 'No'])
    // The question is the sentence the question mark ends, read after what leads up to it.
    expect(answerChoices("9.6: a builder's read was refused overnight. Its first half merged, and the rest waits. Run it now?", [])).toEqual(['Yes', 'No'])
  })

  test('a question between alternatives, or one asking which, what, how or when, is not yes or no, so it is given none', () => {
    for (const t of [
      'Should the last before bed question drop "Skip this one", or keep both options?',
      'Slot shape: every Nth recommendation, one fixed option in each picker, or a weekly structural pick?',
      'For a wait ending on a weekend or evening: keep the exact time, or move the reminder to the next working morning?',
      'Which mechanism measures egress on macOS without a password prompt per run?',
      'For the Mac apps: which Playwright should the design side use, a shared install or one per app?',
      'How often should it run per repo?',
      'Should the proof be the path, or the record? The record is stronger.',
      'Not a question at all.',
    ])
      expect(answerChoices(t, [])).toEqual([])
  })
})

describe('the dialog', () => {
  test('the question names its issues before its words, then its answers, skip and go to sleep', () => {
    const one: OpenQuestion = { repo: 'o/r', text: 'Keep the old flag?', issues: [12, 14], options: ['Yes', 'No'], at: 1 }
    expect(askText(one)).toBe(`o/r#12 and #14: Keep the old flag?\n${OLD_SHAPE_LINE}`)
    expect(askOptions(one)).toEqual(['Yes', 'No', SKIP_QUESTION, GO_TO_SLEEP])
  })

  test('skip and go to sleep say what each does: this one question, or every question left (#1771)', () => {
    expect(SKIP_QUESTION).toBe('Skip this one')
    expect(GO_TO_SLEEP).toBe('Go to sleep, no more questions')
  })

  test('the last question drops skip, which there does what going to sleep does (#1771)', () => {
    const one: OpenQuestion = { repo: 'o/r', text: 'Which?', issues: [3], options: ['A', 'B', 'C'], at: 1 }
    expect(askOptions(one, true)).toEqual(['A', 'B', 'C', GO_TO_SLEEP])
    expect(askOptions({ ...one, options: ['Yes', 'No'] }, true)).toEqual(['Yes', 'No', GO_TO_SLEEP])
  })

  // #1792: until then a question asked before the last kept two answers beside skip, so a third
  // choice (#1505's) was hidden unless it happened to be asked last, and nothing said so.
  test('a three choice question asked first shows all three, giving up skip rather than a choice (#1792)', () => {
    const one: OpenQuestion = { repo: 'o/r', text: 'Which?', issues: [3], options: ['A', 'B', 'C', GO_TO_SLEEP], at: 1 }
    expect(askOptions(one)).toEqual(['A', 'B', 'C', GO_TO_SLEEP])
    expect(askOptions(one, true)).toEqual(['A', 'B', 'C', GO_TO_SLEEP])
    expect(askText(one)).toBe(`o/r#3: Which?\n${OLD_SHAPE_LINE}`)
  })

  test('a two choice question keeps skip, except asked last (#1792)', () => {
    const one: OpenQuestion = { repo: 'o/r', text: 'Which?', issues: [3], options: ['A', 'B'], at: 1 }
    expect(askOptions(one)).toEqual(['A', 'B', SKIP_QUESTION, GO_TO_SLEEP])
    expect(askOptions(one, true)).toEqual(['A', 'B', GO_TO_SLEEP])
    expect(askText(one)).toBe(`o/r#3: Which?\n${OLD_SHAPE_LINE}`)
  })

  test('a question whose only choices are skip and go to sleep has no answer of its own, so it is never asked (#5177)', () => {
    const one: OpenQuestion = { repo: 'o/r', text: 'Keep the old flag?', issues: [3], options: [SKIP_QUESTION, GO_TO_SLEEP], at: 1 }
    expect(refusedWhy(one)).toBe('not asked before bed, since it has fewer than two answers to pick from')
    expect(refusedWhy({ ...one, options: ['Keep it on', SKIP_QUESTION] })).toBe('not asked before bed, since it has fewer than two answers to pick from')
  })

  // #1792 named the answers past the third in the question's text, to be typed. No answer is typed
  // (#5177), and the dialog has no fourth place for one, so such a question waits for the morning.
  test('a question with more answers than the dialog can offer to pick is never asked with some to type: it is left for the morning saying so (#5177)', () => {
    const one: OpenQuestion = { repo: 'o/r', text: 'Which?', issues: [3], options: ['A', 'B', 'C', 'D', 'E'], at: 1 }
    expect(refusedWhy(one)).toBe('not asked before bed, since it has 5 answers to pick from and the dialog can offer 3')
    expect(refusedWhy({ ...one, options: ['A', 'B', 'C', 'D'] })).toBe('not asked before bed, since it has 4 answers to pick from and the dialog can offer 3')
    // Skip and go to sleep are not answers of its own, so three beside them is three.
    expect(refusedWhy({ ...one, options: ['A', 'B', 'C', SKIP_QUESTION, GO_TO_SLEEP] })).toBeNull()
    expect(refusedWhy({ ...one, text: 'Which.', inSection: [3] })).toBe('not asked before bed, since no sentence of it ends in a question mark and it has 5 answers to pick from and the dialog can offer 3')
    expect(askText(one)).toBe(`o/r#3: Which?\n${OLD_SHAPE_LINE}`)
  })

  test('every answer of a question that is asked is offered to pick, and its text names none to type (#5177)', () => {
    for (const options of [['A', 'B'], ['A', 'B', 'C']]) {
      const one: OpenQuestion = { repo: 'o/r', text: 'Which?', issues: [3], options, at: 1 }
      expect(refusedWhy(one)).toBeNull()
      for (const last of [false, true]) expect(askOptions(one, last).filter(o => o !== SKIP_QUESTION && o !== GO_TO_SLEEP)).toEqual(options)
      expect(askText(one)).not.toContain('type')
    }
  })
})

describe('a bedtime question carries its recommended answer, and one that is no question is not asked (#4734)', () => {
  const advised: OpenQuestion = {
    repo: 'o/r',
    text: 'Keep the old export flag?',
    issues: [12],
    options: ['Drop it and convert old reports', 'Keep it, so old reports still open'],
    at: 1,
    advice: { recommended: 'Keep it, so old reports still open', reason: 'Nothing reads the new format yet.', preference: false },
  }

  test('the picker finds in every shared case the faults the writer finds', () => {
    for (const f of BEDTIME_QUESTION_FIXTURES) expect({ name: f.name, faults: questionFaults(f.note as Record<string, unknown>) }).toEqual({ name: f.name, faults: f.faults })
  })

  test('the recommended answer is listed first, labeled (Recommended), with its reason under the question', () => {
    expect(askOptions(advised)).toEqual(['Keep it, so old reports still open (Recommended)', 'Drop it and convert old reports', SKIP_QUESTION, GO_TO_SLEEP])
    expect(askText(advised)).toBe('o/r#12: Keep the old export flag?\nRecommended: Keep it, so old reports still open. Why: Nothing reads the new format yet.')
    // Among three it is first as well, and a fourth answer leaves the question for the morning (#5177).
    const three = { ...advised, options: ['Answer number one', 'Answer number two', 'Keep it, so old reports still open'] }
    expect(askOptions(three)).toEqual(['Keep it, so old reports still open (Recommended)', 'Answer number one', 'Answer number two', GO_TO_SLEEP])
    expect(refusedWhy({ ...three, options: [...three.options, 'Answer number three'] })).toBe('not asked before bed, since it has 4 answers to pick from and the dialog can offer 3')
  })

  test('the answer picked under its label is the answer itself, as posted on the issue', () => {
    expect(answerPicked(advised, 'Keep it, so old reports still open (Recommended)')).toBe('Keep it, so old reports still open')
    expect(answerPicked(advised, 'Drop it and convert old reports')).toBe('Drop it and convert old reports')
    expect(answerPicked(advised, 'Something Dan typed')).toBe('Something Dan typed')
    expect(answerPicked(advised, SKIP_QUESTION)).toBe(SKIP_QUESTION)
  })

  test('a choice that is only his preference says so in place of a recommendation, its answers in their own order', () => {
    const pref = { ...advised, advice: { recommended: null, reason: null, preference: true } }
    expect(refusedWhy(pref)).toBeNull()
    expect(askOptions(pref)).toEqual(['Drop it and convert old reports', 'Keep it, so old reports still open', SKIP_QUESTION, GO_TO_SLEEP])
    expect(askText(pref)).toBe(`o/r#12: Keep the old export flag?\n${PREFERENCE_LINE}`)
    expect(PREFERENCE_LINE).toBe('No recommendation: the choice is your preference.')
  })

  test('a question noted before recommendations is still asked, with a line saying it carries none', () => {
    const old: OpenQuestion = { repo: 'o/r', text: 'How many builds may run at the same time?', issues: [3], options: ['5', '4'], at: 1 }
    expect(refusedWhy(old)).toBeNull()
    expect(askOptions(old)).toEqual(['5', '4', SKIP_QUESTION, GO_TO_SLEEP])
    expect(askText(old)).toBe(`o/r#3: How many builds may run at the same time?\n${OLD_SHAPE_LINE}`)
    expect(OLD_SHAPE_LINE).toBe('No recommendation: it was written before bedtime questions carried one.')
  })

  test('an answer an older note or an Open questions line already marks (Recommended) stays recommended, saying no reason was given', () => {
    const marked: OpenQuestion = { repo: 'o/r', text: 'How many builds may run at the same time?', issues: [3], options: ['Four at once', 'Five at once'], at: 1, marked: 'Five at once' }
    expect(refusedWhy(marked)).toBeNull()
    expect(askOptions(marked)).toEqual(['Five at once (Recommended)', 'Four at once', SKIP_QUESTION, GO_TO_SLEEP])
    expect(askText(marked)).toBe('o/r#3: How many builds may run at the same time?\nRecommended: Five at once. No reason was written with it.')
    expect(answerPicked(marked, 'Five at once (Recommended)')).toBe('Five at once')
    expect(markedOf(['Four at once', 'Five at once (Recommended)'])).toBe('Five at once')
    expect(markedOf(['Four at once', 'Five at once (recommended: it is faster)'])).toBeNull()
  })

  test('a noted question with no answers is not asked, saying what it lacks', () => {
    const none: OpenQuestion = { repo: 'o/r', text: 'Which mechanism measures it?', issues: [7], options: [], at: 1 }
    expect(refusedWhy(none)).toBe('not asked before bed, since it has fewer than two answers to pick from')
  })

  test("an issue's Open questions line with fewer than two answers to pick is never asked as a free answer: it is left for the morning saying so (#5177)", () => {
    const line: OpenQuestion = { repo: 'o/r', text: 'Should the proof be the path, or the record? The record is stronger.', issues: [7], options: [], at: 0, inSection: [7] }
    expect(refusedWhy(line)).toBe('not asked before bed, since it has fewer than two answers to pick from')
    // One answer is no choice.
    expect(refusedWhy({ ...line, options: ['The record'] })).toBe('not asked before bed, since it has fewer than two answers to pick from')
    // With two it is asked whatever else it lacks (#4757): its issue is not kept out of the night
    // for want of a recommendation, and the line under it says it carries none.
    const chosen = { ...line, options: ['The path', 'The record'] }
    expect(refusedWhy(chosen)).toBeNull()
    expect(askText(chosen)).toBe(`o/r#7: Should the proof be the path, or the record? The record is stronger.\n${OLD_SHAPE_LINE}`)
    expect(askOptions(chosen)).toEqual(['The path', 'The record', SKIP_QUESTION, GO_TO_SLEEP])
  })

  test('a line not worded as a question is never asked as one, with choices or without (#5177)', () => {
    const line: OpenQuestion = { repo: 'o/r', text: 'Whether to trim by age or by count.', issues: [7], options: [], at: 0, inSection: [7] }
    expect(refusedWhy(line)).toBe('not asked before bed, since no sentence of it ends in a question mark and it has fewer than two answers to pick from')
    expect(refusedWhy({ ...line, options: ['Trim by age', 'Trim by count'] })).toBe('not asked before bed, since no sentence of it ends in a question mark')
    // The line asked on 2026-12-14, in the words claude-config#5177 quotes it by.
    expect(refusedWhy({ ...line, text: 'Where X comes from ... is not established.' })).toBe('not asked before bed, since no sentence of it ends in a question mark and it has fewer than two answers to pick from')
  })

  test('a yes or no line that names no answers gets Yes and No before the round, so it is asked with two to pick (#5177)', () => {
    const [q] = groupQuestions([sectionQuestion('o/r', 7, 'Keep the old flag?')])
    expect(refusedWhy(q as OpenQuestion)).toBeNull()
    expect(askOptions(q as OpenQuestion)).toEqual(['Yes', 'No', SKIP_QUESTION, GO_TO_SLEEP])
    // The open question of claude-config#5177 as filed asks what, so no Yes or No fits it: it is
    // asked with the two answers its line names.
    const [own] = groupQuestions([sectionQuestion('o/r', 5177, 'What happens to an open question whose line names no answers? (choices: Leave it for the morning with that reason / Have Claude write answers for it before the round) Recommended: Have Claude write answers for it before the round, since leaving it means it is never answered before the night that needs it.')])
    expect(refusedWhy(own as OpenQuestion)).toBeNull()
    expect(askOptions(own as OpenQuestion)).toEqual(['Have Claude write answers for it before the round (Recommended)', 'Leave it for the morning with that reason', SKIP_QUESTION, GO_TO_SLEEP])
    // The same words with no answers named are left for the morning.
    const [bare] = groupQuestions([sectionQuestion('o/r', 5177, 'What happens to an open question whose line names no answers?')])
    expect(refusedWhy(bare as OpenQuestion)).toBe('not asked before bed, since it has fewer than two answers to pick from')
  })

  test("an Open questions item naming its choices and the recommended one is asked with them, the recommended first, labeled, its reason under the question (#4757)", () => {
    const q = sectionQuestion('o/r', 7, 'Rewrite the old lines in place? (choices: Rewrite them in place / Ask them as free answers) Recommended: Ask them as free answers, since a rewrite changes records other sessions read.')
    expect(q).toEqual({
      repo: 'o/r',
      issue: 7,
      text: 'Rewrite the old lines in place?',
      options: ['Rewrite them in place', 'Ask them as free answers'],
      at: 0,
      inSection: [7],
      advice: { recommended: 'Ask them as free answers', reason: 'a rewrite changes records other sessions read.', preference: false },
    })
    const [asked] = groupQuestions([q])
    expect(askText(asked as OpenQuestion)).toBe('o/r#7: Rewrite the old lines in place?\nRecommended: Ask them as free answers. Why: a rewrite changes records other sessions read.')
    expect(askOptions(asked as OpenQuestion)).toEqual(['Ask them as free answers (Recommended)', 'Rewrite them in place', SKIP_QUESTION, GO_TO_SLEEP])
    expect(answerPicked(asked as OpenQuestion, 'Ask them as free answers (Recommended)')).toBe('Ask them as free answers')
    expect(refusedWhy(asked as OpenQuestion)).toBeNull()
  })

  test('an Open questions item read as it was before #4757: its words, its choices or Yes and No, and any choice it labeled (Recommended)', () => {
    expect(sectionQuestion('o/r', 7, 'Keep the old flag?')).toEqual({ repo: 'o/r', issue: 7, text: 'Keep the old flag?', options: ['Yes', 'No'], at: 0, inSection: [7] })
    expect(sectionQuestion('o/r', 7, 'Which copy? (choices: The short copy / The long copy (Recommended))')).toEqual({ repo: 'o/r', issue: 7, text: 'Which copy?', options: ['The short copy', 'The long copy'], at: 0, inSection: [7], marked: 'The long copy' })
    expect(sectionQuestion('o/r', 7, 'Which  ceiling  should the guard use?')).toEqual({ repo: 'o/r', issue: 7, text: 'Which ceiling should the guard use?', options: [], at: 0, inSection: [7] })
  })

  test('an item recommending an answer with no reason says so and is still asked (#4757); one with no choices to pick it from is left for the morning (#5177)', () => {
    const [bare] = groupQuestions([sectionQuestion('o/r', 7, 'Which copy? (choices: The short copy / The long copy) Recommended: The short copy.')])
    expect(askText(bare as OpenQuestion)).toBe('o/r#7: Which copy?\nRecommended: The short copy. No reason was written with it.')
    expect(askOptions(bare as OpenQuestion)).toEqual(['The short copy (Recommended)', 'The long copy', SKIP_QUESTION, GO_TO_SLEEP])
    const [free] = groupQuestions([sectionQuestion('o/r', 7, 'Should this land before the move, or as part of it? Recommended: before, since the hole is live.')])
    expect(refusedWhy(free as OpenQuestion)).toBe('not asked before bed, since it has fewer than two answers to pick from')
    // A recommended answer that is none of the choices is said, and no choice is labeled.
    const [other] = groupQuestions([sectionQuestion('o/r', 7, 'Which copy? (choices: The short copy / The long copy) Recommended: The medium copy, since it reads best.')])
    expect(askText(other as OpenQuestion)).toBe('o/r#7: Which copy?\nRecommended: The medium copy. Why: it reads best.')
    expect(askOptions(other as OpenQuestion)).toEqual(['The short copy', 'The long copy', SKIP_QUESTION, GO_TO_SLEEP])
  })

  test('a status line noted as a question is not asked, however old; a question with context after it is', () => {
    const status: OpenQuestion = { repo: 'o/r', text: 'Pull request 101 is ready for your sign off: reviewed twice, green.', issues: [101], options: ['Sign off as built and merge it', 'Leave it open for now'], at: 1 }
    expect(refusedWhy(status)).toBe('not asked before bed, since no sentence of it ends in a question mark')
    expect(refusedWhy({ ...status, advice: advised.advice })).toBe('not asked before bed, since no sentence of it ends in a question mark and it recommends an answer that is not one of its answers')
    expect(refusedWhy({ ...status, text: 'Merge pull request 101 tonight? It was reviewed twice.' })).toBeNull()
  })

  test('a question carrying a recommendation that is missing or broken is not asked, naming each fault', () => {
    expect(refusedWhy(advised)).toBeNull()
    expect(refusedWhy({ ...advised, advice: { recommended: null, reason: null, preference: false } })).toBe('not asked before bed, since it names no recommended answer')
    expect(refusedWhy({ ...advised, advice: { recommended: 'Keep it, so old reports still open', reason: null, preference: false } })).toBe('not asked before bed, since it gives no reason for its recommended answer')
    expect(refusedWhy({ ...advised, options: ['Yes', 'No'], advice: { recommended: 'Yes', reason: 'It is green.', preference: false } })).toBe('not asked before bed, since it has an answer that does not say what picking it does')
  })

  test('questionsIn reads a note recommendation as it was written, and an older note as having none', () => {
    const r = questionsIn(
      [
        line({ kind: 'question', repo: 'o/r', issue: 12, text: 'Keep the old export flag?', options: ['Keep it as built', 'Drop the flag tonight'], recommended: 'Keep it as built', reason: 'Nothing reads it yet.' }),
        line({ kind: 'question', repo: 'o/r', issue: 13, text: 'Which band color?', options: ['A deep blue band', 'A dark gray band'], preference: true }),
        line({ kind: 'question', repo: 'o/r', issue: 14, text: 'Which copy?', options: ['The short copy', 'The long copy'] }),
        // The before bed round's own record of one it left keeps the fields as they were, broken or not.
        line({ kind: 'question', repo: 'o/r', issue: 15, text: 'Which copy?', options: ['The short copy', 'The long copy'], recommended: 7, why: 'you skipped it' }),
        // An older note whose writer labeled the answer it recommended keeps that answer marked.
        line({ kind: 'question', repo: 'o/r', issue: 16, text: 'Which copy?', options: ['The short copy (Recommended)', 'The long copy'] }),
      ].join('\n'),
    )
    expect(r.questions.map(q => q.advice)).toEqual([
      { recommended: 'Keep it as built', reason: 'Nothing reads it yet.', preference: false },
      { recommended: null, reason: null, preference: true },
      undefined,
      { recommended: null, reason: null, preference: false },
      undefined,
    ])
    expect(r.questions.map(q => q.marked)).toEqual([undefined, undefined, undefined, undefined, 'The short copy'])
    expect(r.questions[4]?.options).toEqual(['The short copy', 'The long copy'])
  })

  test('one question noted twice keeps the recommendation and the answers it came with', () => {
    const g = groupQuestions([
      { repo: 'o/r', issue: 12, text: 'Keep the old export flag?', options: ['Yes', 'No'], at: 0, inSection: [12] },
      { repo: 'o/r', issue: 12, text: 'Keep the old export flag?', options: advised.options, at: 50, advice: advised.advice },
    ])
    expect(g).toEqual([{ repo: 'o/r', text: 'Keep the old export flag?', issues: [12], options: advised.options, at: 0, inSection: [12], advice: advised.advice }])
  })

  test("picker manners reads the question's own words, without the line saying what is recommended", () => {
    expect(questionWords(askText(advised))).toBe('Keep the old export flag?')
    expect(questionWords(askText({ ...advised, advice: undefined }))).toBe('Keep the old export flag?')
  })
})

describe('what an Open questions line is, before any of it is asked (#5177)', () => {
  test('every shared case is the kind the filing gate reads it as: a decision, a statement, a question or None', () => {
    expect(OPEN_LINE_FIXTURES.length).toBeGreaterThan(0)
    for (const f of OPEN_LINE_FIXTURES) expect({ name: f.name, kind: lineKind(f.words, f.item ?? f.words) }).toEqual({ name: f.name, kind: f.kind })
  })

  test('the night summary names each line checked off without asking, and why', () => {
    const decided = { repo: 'o/r', issue: 7, text: 'Decided by Dan on 2026-12-14 (offer ..., the bigger version): yes, a weekly check is built in this issue', how: 'decided' as const }
    expect(settledSaid([])).toEqual([])
    expect(settledSaid([decided])).toEqual([`Checked off without asking, since it records a decision already made: o/r#7, "${decided.text}".`])
    expect(settledSaid([decided, { ...decided, issue: 9, text: 'Decided: keep it.' }])).toEqual([`Checked off without asking, since each records a decision already made: o/r#7, "${decided.text}"; o/r#9, "Decided: keep it.".`])
    const answered = { repo: 'o/r', issue: 8, text: 'Which copy goes on the card?', how: 'answered' as const, answer: 'Keep the short copy', date: '2026-12-14' }
    expect(settledSaid([answered, decided])).toEqual([
      `Checked off without asking, since it records a decision already made: o/r#7, "${decided.text}".`,
      'Checked off without asking, since your answer is already on its issue: o/r#8, "Which copy goes on the card?" (answered 2026-12-14: Keep the short copy).',
    ])
  })

  test('a line that could not be checked off is still not asked, and the summary says the issue shows it open and when it is tried again', () => {
    expect(settledSaid([{ repo: 'o/r', issue: 7, text: 'Decided: keep it.', how: 'decided', failed: 'HTTP 502' }])).toEqual([
      'Not asked, since it records a decision already made, but it could not be checked off in its Open questions (HTTP 502), so the issue still shows it open: o/r#7, "Decided: keep it.". /sleep tries again when it next reads that issue.',
    ])
    expect(settledSaid([{ repo: 'o/r', issue: 8, text: 'Which copy?', how: 'answered', answer: 'The short copy', date: '2026-12-14', failed: 'HTTP 502' }])).toEqual([
      'Not asked, since your answer is already on its issue, but it could not be checked off in its Open questions (HTTP 502), so the issue still shows it open: o/r#8, "Which copy?" (answered 2026-12-14: The short copy). /sleep tries again when it next reads that issue.',
    ])
  })
})

describe('the decision posted on the issue (L249)', () => {
  test("a decision is read back from the comment that posted it, before bed or in the morning: the question, the answer and the comment's own date (#5177)", () => {
    expect(decisionIn(decisionComment('Which copy goes on the card?', 'Keep the short copy', '2026-12-14'))).toEqual({ question: 'Which copy goes on the card?', answer: 'Keep the short copy', date: '2026-12-14' })
    expect(decisionIn(decisionComment('Which copy goes on the card?', 'Use the long copy', '2026-12-15', 'morning'))).toEqual({ question: 'Which copy goes on the card?', answer: 'Use the long copy', date: '2026-12-15' })
    // A comment saved on GitHub's web page comes back with CRLF endings.
    expect(decisionIn(decisionComment('Which copy?', 'The short copy', '2026-12-14').replace(/\n/g, '\r\n'))).toEqual({ question: 'Which copy?', answer: 'The short copy', date: '2026-12-14' })
  })

  test('a comment that only mentions a decision, quotes no question, gives no answer or opens with other words is no decision (#5177)', () => {
    const posted = decisionComment('Which copy?', 'The short copy', '2026-12-14')
    expect(decisionIn('I think the decision from Dan was to keep the short copy.')).toBeNull()
    expect(decisionIn('**Decision from Dan, 2026-12-14 (ET)**, answered before bed as sleep mode started.\n\nAnswer: The short copy')).toBeNull()
    expect(decisionIn('**Decision from Dan, 2026-12-14 (ET)**, answered before bed as sleep mode started.\n\n> Which copy?\n')).toBeNull()
    expect(decisionIn(posted.replace('Answer: The short copy', 'Answer: '))).toBeNull()
    expect(decisionIn(`As posted earlier:\n\n${posted}`)).toBeNull()
  })

  test("only a decision comment by the repository's owner, a member or a collaborator counts, the latest for each question; anything else is passed over (#5177)", () => {
    const first = decisionComment('Which copy?', 'The short copy', '2026-12-13')
    const later = decisionComment('Which copy?', 'The long copy', '2026-12-14')
    const other = decisionComment('Keep the old flag?', 'Keep it on', '2026-12-14')
    expect(decisionsIn([{ body: first, authorAssociation: 'OWNER' }, { body: other, authorAssociation: 'MEMBER' }, { body: later, authorAssociation: 'COLLABORATOR' }, { body: 'A note.', authorAssociation: 'OWNER' }])).toEqual([
      { question: 'Which copy?', answer: 'The long copy', date: '2026-12-14' },
      { question: 'Keep the old flag?', answer: 'Keep it on', date: '2026-12-14' },
    ])
    // Anybody can comment on a public repository in these words: a stranger's is no decision of
    // Dan's, nor is one whose author GitHub does not say.
    expect(decisionsIn([{ body: first, authorAssociation: 'NONE' }, { body: first, authorAssociation: 'CONTRIBUTOR' }, { body: first }])).toEqual([])
    expect(decisionsIn(undefined)).toEqual([])
    expect(decisionsIn('comments')).toEqual([])
    expect(decisionsIn([null, 'text', { body: 7, authorAssociation: 'OWNER' }])).toEqual([])
  })

  test('dated in ET, the question quoted, and the answer as Dan gave it', () => {
    expect(decisionComment('Keep the old flag?\nOr drop it?', 'Drop it', '2026-10-07')).toBe(
      ['**Decision from Dan, 2026-10-07 (ET)**, answered before bed as sleep mode started.', '', '> Keep the old flag?', '> Or drop it?', '', 'Answer: Drop it'].join('\n'),
    )
  })

  test('the date is the ET calendar date, whatever the UTC date is', () => {
    // 11:30 PM ET on Oct 7 is already Oct 8 in UTC.
    expect(etDate(Date.UTC(2026, 9, 8, 3, 30))).toBe('2026-10-07')
    expect(etDate(Date.UTC(2026, 9, 8, 4, 30))).toBe('2026-10-08')
  })
})

describe('keys and the list the queue reads', () => {
  test('an answer is keyed by repository, issue and words, so a reworded or moved question is a new one', () => {
    const k = answerKey('o/r', 12, 'Keep the old flag?')
    expect(k).toMatch(/^[0-9a-f]{16}$/)
    expect(answerKey('O/R', 12, ' Keep  the old flag? ')).toBe(k)
    expect(answerKey('o/r', 13, 'Keep the old flag?')).not.toBe(k)
    expect(answerKey('o/r', 12, 'Keep the new flag?')).not.toBe(k)
  })

  test('the unanswered list is one owner/repo#N a line, each once, as sleep-queue.sh reads it', () => {
    expect(unansweredText([{ repo: 'o/r', issue: 14 }, { repo: 'o/r', issue: 12 }, { repo: 'O/R', issue: 14 }])).toBe('o/r#12\no/r#14\n')
    expect(unansweredText([])).toBe('')
  })
})

// Sleep mode works only a goal Dan set (#1242, Dan's decision of 2026-10-16: "it should just work with
// the built in /goal"). How a session's goal is read from its transcript is mod-kit's to test
// (mod-kit/tests/goal.test.ts, every case these tests held before #1252 moved the reader there);
// here, what a worker with none is asked and what its answer gives it.
describe('the goal a session has set (#1242)', () => {
  test('the question names the session, says no goal means no work, and offers no work and going to sleep', () => {
    const q = goalQuestion('The session in o/r ("Fix the parser")')
    expect(q).toMatch(/^The session in o\/r \("Fix the parser"\) has no \/goal set/)
    expect(q).toMatch(/does no work tonight/)
    expect(goalOptions()).toEqual([NO_GOAL, GO_TO_SLEEP])
  })
  // #1636: a goal that could not be read is never said as none.
  test('a goal that could not be read is asked with why, and never says the session has no /goal set', () => {
    const q = goalUnreadQuestion('this session', 'its transcript was not found')
    expect(q).toMatch(/^The \/goal of this session could not be read, because its transcript was not found\. It may have one set/)
    expect(q).toMatch(/does no work tonight unless you give it one here/)
    expect(q).not.toMatch(/has no \/goal set/)
  })
  // #5191: Dan will not remember a command at bedtime, so the question names the one that drafts it.
  // A goal is read once, before this question, so one set while it is open does nothing tonight:
  // the question points at the next /sleep, never at tonight.
  test('both questions about a session with no goal name /goal-draft, for the next /sleep', () => {
    for (const q of [goalQuestion('the session in o/r'), goalUnreadQuestion('the session in o/r', 'its transcript was not found')]) {
      expect(q).toMatch(/Next time, run \/goal-draft in it before \/sleep/)
      expect(q).not.toMatch(/to have it drafted/)
    }
  })
  test('an answer typed is the goal; no work, an empty answer and going to sleep are none', () => {
    expect(goalAnswer('  Close #12 and #14 ')).toEqual({ goal: 'Close #12 and #14' })
    expect(goalAnswer(NO_GOAL)).toEqual({ goal: null })
    expect(goalAnswer('   ')).toEqual({ goal: null })
    expect(goalAnswer(GO_TO_SLEEP)).toEqual({ goal: null, slept: true })
  })
})

// #1279: the issues a goal names, whose Open questions /sleep asks before the night.
describe('the issues a goal names', () => {
  test('#N in the worker\'s repository, owner/name#N anywhere, each once', () => {
    expect(goalIssues('Close #7 and #9, then #7 again', 'o/r')).toEqual([{ repo: 'o/r', issue: 7 }, { repo: 'o/r', issue: 9 }])
    expect(goalIssues('Land o/other#12 and #3', 'o/r')).toEqual([{ repo: 'o/other', issue: 12 }, { repo: 'o/r', issue: 3 }])
  })
  test('a number named as a pull request is not read as an issue (lessons review)', () => {
    expect(goalIssues('Merge PR #31, then close #7; pull request #40 too', 'o/r')).toEqual([{ repo: 'o/r', issue: 7 }])
    expect(goalIssues('Merge PRs #31 and #32, pull requests #3, #4 and o/r#5, then close #9', 'o/r')).toEqual([{ repo: 'o/r', issue: 9 }])
  })
  test('a goal naming no issue, or a worker in no repository, names none it can read', () => {
    expect(goalIssues('Finish the Saved views milestone', 'o/r')).toEqual([])
    expect(goalIssues('Close #7', null)).toEqual([])
    expect(goalIssues('Close o/r#7', null)).toEqual([{ repo: 'o/r', issue: 7 }])
  })
})

// #2585: the held design round guard questions /sleep names but never asks, read against each
// issue's state where they are read, so a closed issue's question is left out and one whose issue
// could not be read is still named, saying so (L215).
describe('heldGuardsSaid: the guard questions /sleep names, without the closed issues', () => {
  const q = (issue: number, text = 'Is this design settled?') => ({ repo: 'o/r', issue, text })
  test('one open and one closed: only the open one is named', () => {
    expect(heldGuardsSaid([q(30), q(31)], (_, n) => (n === 31 ? { state: 'closed' } : { state: 'open' }))).toBe('Not asked, since only the design round guard\'s own question can settle it: o/r#30 "Is this design settled?".')
  })
  test('one whose state could not be read is named, saying why', () => {
    expect(heldGuardsSaid([q(30), q(32)], (_, n) => (n === 32 ? { state: 'unchecked', why: 'HTTP 502' } : { state: 'open' }))).toBe('Not asked, since only the design round guard\'s own question can settle them: o/r#30 "Is this design settled?" and o/r#32 "Is this design settled?" (whether its issue is still open could not be checked: HTTP 502).')
  })
  test('all closed, or none held: nothing is said', () => {
    expect(heldGuardsSaid([q(31)], () => ({ state: 'closed' }))).toBeNull()
    expect(heldGuardsSaid([], () => ({ state: 'open' }))).toBeNull()
  })
  test('the same question noted on two nights is named once', () => {
    expect(heldGuardsSaid([q(30), q(30)], () => ({ state: 'open' }))).toBe('Not asked, since only the design round guard\'s own question can settle it: o/r#30 "Is this design settled?".')
  })
})
