import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { ASKED_NAME, BIGGER_NAME } from '../hooks/feature.ts'
import { NARROW_RULE, RECOMMENDED_MARK, answerLabels, comparedFact, labeledFact, partsText, questionText, recommendLine, recommendedFirst, type Fact } from '../hooks/mod-kit/questionlayout.ts'
import { MAX_QUESTION_ROWS, rowsAt, shownFault } from '../hooks/mod-kit/shown.ts'
import offerSample from './bigger-is-better-offer.fixture.ts'
import questionSamples from './bigger-is-better-questions.fixture.ts'
import resultSamples from './bigger-is-better-results.fixture.ts'

// The guard's questions, drawn by mod-kit's shared layout from the sample each design of them was
// drawn from: the two version picker, the seven other questions and the seven result questions.
// The fixtures are committed beside this file. The layout's own rules are proved in mod-kit's
// tests/questionlayout.test.ts; here they are held on the words this guard asks with.

const versions = (label: string, asked: string, bigger: string) => comparedFact(label, { name: ASKED_NAME, value: asked }, { name: BIGGER_NAME, value: bigger })

/** The facts of the sample offer both designs of the two version picker draw. */
const sampleFacts = () => [
  versions('Risk', offerSample.asked.risk, offerSample.bigger.risk),
  versions('Recurring cost', offerSample.asked.recurringCost, offerSample.bigger.recurringCost),
  versions(
    `You get (now ${offerSample.now.seconds} s)`,
    `Loads in ${offerSample.asked.gets.seconds} s (${offerSample.asked.gets.change})`,
    `Loads in ${offerSample.bigger.gets.seconds} s (${offerSample.bigger.gets.change})`,
  ),
]

const SAMPLE_FACTS = [
  ['Risk', 'As asked: a stale figure for up to a minute', 'Bigger: the new query may get a figure wrong (checked against the old page)'],
  ['Recurring cost', 'Both: none'],
  ['You get (now 4.1 s)', 'As asked: Loads in 3.7 s (10% faster)', 'Bigger: Loads in 0.6 s (85% faster)'],
]

test('the two version picker is the sample offer as labeled lines, to the character', () => {
  const text = questionText({ facts: sampleFacts(), recommend: { label: 'Bigger', why: offerSample.reason } })
  expect(text).toBe([...SAMPLE_FACTS.map(fact => fact.join('\n')), 'Recommended: Bigger. It makes the page as fast as it can go, at no new cost.'].join('\n\n'))
  expect(rowsAt(text)).toBe(12)
  expect(shownFault(text)).toBeUndefined()
})

// A fact as a fixture holds it is its lines as drawn. It is read back into what a caller hands the
// layout (a label and what each version says, a label and its value, or lines that stand as they
// are), so the layout draws it again and the two are compared.
const VERSION_LINE = /^(As asked|Bigger|Both): (.*)$/
const redrawn = (lines: readonly string[]): Fact => {
  const [first = '', ...rest] = lines
  const said = rest.map(line => VERSION_LINE.exec(line))
  if (rest.length > 0 && said.every(m => m !== null)) {
    const value = (name: string) => said.find(m => m?.[1] === name || m?.[1] === 'Both')?.[2] ?? ''
    return versions(first, value(ASKED_NAME), value(BIGGER_NAME))
  }
  const colon = first.indexOf(': ')
  return rest.length === 0 && colon > 0 ? labeledFact(first.slice(0, colon), first.slice(colon + 2)) : lines
}

type Sample = { header: string; sentence: string; facts: string[][]; recommended: string; reason: string; answers: string[]; question: string; typed?: { day: string; words: string; reply: string } | null; closed?: boolean }

// A sample marked closed is drawn with no blank line anywhere: every line of it is handed to the
// layout as one part, each compared fact with its versions apart.
const closedUp = (q: Sample): string =>
  partsText([[q.sentence, ...q.facts.map(redrawn).flatMap(fact => ('apart' in fact ? fact.apart : fact)), recommendLine(q.recommended, q.reason)]])

const drawn = (q: Sample): string =>
  q.closed
    ? closedUp(q)
    : questionText({
        ...(q.typed ? { lead: [`You typed on ${q.typed.day}: "${q.typed.words}"`, `Reply: ${q.typed.reply}`] } : {}),
        sentence: q.sentence,
        facts: q.facts.map(redrawn),
        recommend: { label: q.recommended, why: q.reason },
      })

const OTHER: Record<string, Sample> = questionSamples.questions
const RESULT: Record<string, Sample> = resultSamples.questions
const ALL: Sample[] = [...Object.values(OTHER), ...Object.values(RESULT)]

test('each of the seven other questions is drawn by the layout as its fixture holds it, to the character', () => {
  expect(Object.keys(OTHER).sort()).toEqual(['deeper', 'exempt', 'removal', 'returnBigger', 'returnNone', 'returnNothing', 'switchBack'])
  for (const [name, q] of Object.entries(OTHER)) expect(`${name}\n${drawn(q)}`).toBe(`${name}\n${q.question}`)
  // The question that compares two versions holds the day it was offered, then the sample offer's
  // facts, and the layout drew them.
  expect(OTHER.returnNothing?.facts).toEqual([['It was offered on 2026-12-03, while you slept.'], ...SAMPLE_FACTS])
  expect(redrawn(OTHER.returnNothing?.facts[1] ?? [])).toEqual(sampleFacts()[0])
  expect(redrawn(OTHER.returnBigger?.facts[1] ?? [])).toEqual(labeledFact('Risk', 'the new query may get a figure wrong (checked against the old page)'))
  // It alone is drawn with no blank line, which keeps the dialog's chip in a 24 row window.
  expect(Object.keys(OTHER).filter(name => OTHER[name]?.closed === true)).toEqual(['returnNothing'])
  expect(Object.values(RESULT).filter(q => q.closed !== undefined)).toEqual([])
  expect(OTHER.returnNothing?.question.split('\n')).toEqual([
    'No version of the faster report page was built: build which?',
    'It was offered on 2026-12-03, while you slept.',
    ...SAMPLE_FACTS.flat(),
    'Recommended: Build the bigger version. As fast as it can go, at no new cost.',
  ])
  // One written out here by hand, so the fixture is held to more than what the layout made of it.
  expect(OTHER.returnBigger?.question.split('\n')).toEqual([
    'The bigger version of the faster report page: build it as well?',
    '',
    'What you asked for is merged. It went ahead on 2026-12-03, while you slept.',
    '',
    'Risk: the new query may get a figure wrong (checked against the old page)',
    '',
    'Recurring cost: none',
    '',
    'You get: Loads in 0.6 s, down from 3.7 s now',
    '',
    'Recommended: Build the bigger version too. Far faster, at no new cost.',
  ])
  expect(OTHER.removal?.question.split('\n').slice(4, 6)).toEqual(['src/report/query-loader.ts', 'src/report/query-loader.test.ts'])
  const rows = (name: string) => rowsAt(OTHER[name]?.question ?? '')
  expect(['removal', 'exempt', 'switchBack', 'deeper', 'returnBigger', 'returnNone', 'returnNothing'].map(rows)).toEqual([9, 6, 5, 8, 11, 8, 11])
})

test('each of the seven result questions is drawn by the layout as its fixture holds it, the one asked again after he typed included', () => {
  expect(Object.keys(RESULT).sort()).toEqual(['heldDecide', 'heldJudge', 'heldShort', 'shippedDecide', 'shippedJudge', 'shippedShort', 'typedAgain'])
  for (const [name, q] of Object.entries(RESULT)) expect(`${name}\n${drawn(q)}`).toBe(`${name}\n${q.question}`)
  expect(RESULT.typedAgain?.question.split('\n')).toEqual([
    'You typed on 2026-12-04: "what does partly mean here?"',
    'Reply: Partly means it met one of the two things it promised, not both.',
    '',
    'The faster report page is live: did it meet what it promised?',
    '',
    'You picked its bigger version on 2026-12-03.',
    '',
    'Promised: Under 1 s to load, and every figure matches the old page',
    '',
    'Measured: Loads in 0.6 s; 2 of 40 figures differ from the old page',
    '',
    'Recommended: Partly or no, ask me what next. Speed met, figures not.',
  ])
  expect(redrawn(RESULT.shippedShort?.facts[1] ?? [])).toEqual(labeledFact('Promised', 'Loads in 0.6 s'))
})

test('no sample question of the three designs holds a column or a rule, and each fits the rows a question is asked in', () => {
  expect(ALL.length).toBe(14)
  // A character that is neither a letter, a digit nor white space, more than NARROW_RULE times running.
  const longRule = new RegExp(`([^\\p{L}\\p{N}\\s])\\1{${NARROW_RULE},}`, 'u')
  for (const q of ALL) {
    for (const line of q.question.split('\n')) {
      expect(line).not.toMatch(/ {2}/)
      expect(line).toBe(line.trim())
      expect(line).not.toMatch(longRule)
    }
    expect(q.facts.flat().join('\n')).not.toMatch(/ {2}|[─-╿]/)
    expect(q.question).not.toContain('\n\n\n')
    expect(rowsAt(q.question)).toBeLessThanOrEqual(MAX_QUESTION_ROWS)
    expect(shownFault(q.question)).toBeUndefined()
  }
})

test('every sample question of the three designs offers its recommended answer first and marked, and the others in the order given', () => {
  for (const q of ALL) {
    const answers = q.answers.map((label, i) => ({ chose: `answer-${i}`, label }))
    const recommended = answers.find(a => a.label === q.recommended)?.chose
    expect(recommended).toBeDefined()
    expect(answerLabels(answers, recommended)).toEqual([`${q.recommended}${RECOMMENDED_MARK}`, ...q.answers.filter(l => l !== q.recommended)])
  }
  // The two version picker's three answers, with the version asked for recommended and with none.
  const offer = [{ chose: 'asked', label: 'As asked' }, { chose: 'bigger', label: 'Bigger' }, { chose: 'explain', label: 'Explain in a page' }]
  expect(answerLabels(offer, 'bigger')).toEqual(['Bigger (Recommended)', 'As asked', 'Explain in a page'])
  expect(answerLabels(offer, 'asked')).toEqual(['As asked (Recommended)', 'Bigger', 'Explain in a page'])
  expect(answerLabels(offer)).toEqual(['As asked', 'Bigger', 'Explain in a page'])
  expect(recommendedFirst(offer, 'no-such-answer')).toEqual(offer)
})
