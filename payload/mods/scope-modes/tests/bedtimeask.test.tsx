import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { GO_TO_SLEEP, NO_CHOICES_LINE, NOT_A_QUESTION_LINE, OLD_SHAPE_LINE, SKIP_QUESTION } from '../hooks/bedtime.ts'
// The engine test harness (#3446). This file ends with closingChecks(), its last line.
import { closingChecks, command, MIN, SLEEP, start, T0, withDeps, world } from './engine-harness.tsx'

// /sleep's before bed questions carry a recommended answer, and a noted one that is no question is
// not asked (#4734), driven as Dan meets them: the notes of an earlier night and a goal issue's
// Open questions on disk, and the dialog the mod raises.
const LISTS_PATH = `${'/Users'}/x/.claude/mods/sleep-repos.local.json`
const LISTED = JSON.stringify({ v: 1, mergeOnly: [{ repo: 'o/r', mergeDeploys: false }], mayDeploy: [] }, null, 2) + '\n'
const NOTES_OLD = `${SLEEP}/notes/g-old.jsonl`
const UNANSWERED = `${SLEEP}/unanswered/${T0}-s1`
const noted = (...ns: Record<string, unknown>[]) => ns.map(n => JSON.stringify({ v: 1, generation: 'g-old', at: T0 - 2 * 24 * 60 * MIN, by: 's7', ...n })).join('\n')
const morningQuestions = (w: { appended: { line: string }[] }) =>
  w.appended.map(a => JSON.parse(a.line) as Record<string, unknown>).filter(n => n.kind === 'question' && n.issue !== undefined)
const ADVISED = { kind: 'question', repo: 'o/r', issue: 12, text: 'Which copy goes on the card?', options: ['Use the long copy', 'Keep the short copy'], recommended: 'Keep the short copy', reason: 'It fits on one line.' }

test('a question carrying a recommendation is asked with that answer first, labeled, its reason under the question, and the answer is posted without the label', withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED, [NOTES_OLD]: noted(ADVISED) },
    githubRepos: { default: ['o/r'] },
    issueAnswers: { 'o/r#12: Which copy goes on the card?': 'Keep the short copy (Recommended)' },
  })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(w.askedFull).toEqual(['o/r#12: Which copy goes on the card?\nRecommended: Keep the short copy. Why: It fits on one line.'])
  expect(w.askedOptions).toEqual([['Keep the short copy (Recommended)', 'Use the long copy', GO_TO_SLEEP]])
  expect(w.comments.map(c => c.body.split('\n').pop())).toEqual(['Answer: Keep the short copy'])
})

test('a question with no answers, or worded as a statement, is not asked: it is left for the morning saying what is missing, and its issue stays out of tonight', withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: {
      [LISTS_PATH]: LISTED,
      [NOTES_OLD]: noted(
        { kind: 'question', repo: 'o/r', issue: 7, text: 'Which mechanism measures egress?' },
        { kind: 'question', repo: 'o/r', issue: 9, text: 'Pull request 9 is ready for your sign off: reviewed twice, green.', options: ['Sign off as built and merge it', 'Leave it open for now'], recommended: 'Sign off as built and merge it', reason: 'Both reviews were clean.' },
        // Noted before recommendations: still asked, saying it carries none.
        { kind: 'question', repo: 'o/r', issue: 20, text: 'Rename the parser?' },
      ),
    },
    githubRepos: { default: ['o/r'] },
    issueAnswers: { 'o/r#20: Rename the parser?': 'Yes' },
  })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.askedFull).toEqual([`o/r#20: Rename the parser?\n${OLD_SHAPE_LINE}`])
  expect(w.askedOptions).toEqual([['Yes', 'No', GO_TO_SLEEP]])
  expect(morningQuestions(w).map(n => [n.issue, n.why])).toEqual([
    [7, 'not asked before bed, since it has fewer than two answers to pick from'],
    [9, 'not asked before bed, since no sentence of it ends in a question mark'],
  ])
  expect(w.files[UNANSWERED]).toBe('o/r#7\no/r#9\n')
  expect((r as { text: string }).text).toContain('Left for the morning, so tonight the queue skips them: o/r#7, "Which mechanism measures egress?" (not asked before bed, since it has fewer than two answers to pick from)')
})

test("a goal issue's Open questions lines are asked as they are, never refused: one with no answers too, and its issue is left out only when he skips it", withDeps, async ($, on) => {
  const body = [
    'The bug.',
    '',
    '## Open questions',
    '',
    '- [ ] Key by folder, by branch, or by both? A branch can move between folders.',
    '- [ ] Keep the old flag? (choices: Keep it as it is (Recommended) / Drop it tonight)',
    '',
  ].join('\n')
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED },
    githubRepos: { default: ['o/r'] },
    issueBodies: { 7: body },
    issueAnswers: { 'o/r#7: Key by folder, by branch, or by both? A branch can move between folders.': 'By both', 'o/r#7: Keep the old flag?': 'Keep it as it is (Recommended)' },
  })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(w.askedFull).toEqual([
    `o/r#7: Key by folder, by branch, or by both? A branch can move between folders.\n${NO_CHOICES_LINE}`,
    'o/r#7: Keep the old flag?\nRecommended: Keep it as it is. No reason was written with it.',
  ])
  expect(w.askedOptions).toEqual([
    [SKIP_QUESTION, GO_TO_SLEEP],
    ['Keep it as it is (Recommended)', 'Drop it tonight', GO_TO_SLEEP],
  ])
  expect(w.comments.map(c => c.body.split('\n').pop())).toEqual(['Answer: By both', 'Answer: Keep it as it is'])
  expect(w.files[UNANSWERED] ?? '').toBe('')
})

test("a goal issue's numbered Open questions line naming its choices and the recommended one is asked with them, and a line that is no question is asked plainly; each answer is posted and checked off (#4757)", withDeps, async ($, on) => {
  const body = [
    'The bug.',
    '',
    '## Open questions',
    '',
    '1. Rewrite the old lines in place? (choices: Rewrite them in place / Ask them as free answers) Recommended: Ask them as free answers, since a rewrite changes records other sessions read.',
    '2. Whether to trim by age or by count.',
    '',
  ].join('\n')
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED },
    githubRepos: { default: ['o/r'] },
    issueBodies: { 7: body },
    issueAnswers: { 'o/r#7: Rewrite the old lines in place?': 'Ask them as free answers (Recommended)', 'o/r#7: Whether to trim by age or by count.': 'Trim by age' },
  })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(w.askedFull).toEqual([
    'o/r#7: Rewrite the old lines in place?\nRecommended: Ask them as free answers. Why: a rewrite changes records other sessions read.',
    `o/r#7: Whether to trim by age or by count.\n${NOT_A_QUESTION_LINE}`,
  ])
  expect(w.askedOptions).toEqual([
    ['Ask them as free answers (Recommended)', 'Rewrite them in place', SKIP_QUESTION, GO_TO_SLEEP],
    [SKIP_QUESTION, GO_TO_SLEEP],
  ])
  expect(w.comments.map(c => c.body.split('\n').pop())).toEqual(['Answer: Ask them as free answers', 'Answer: Trim by age'])
  expect(w.edits[w.edits.length - 1]?.body.split('\n').slice(4, 6)).toEqual([
    '- [x] Rewrite the old lines in place? (answered 1969-12-31 ET: Ask them as free answers)',
    '- [x] Whether to trim by age or by count. (answered 1969-12-31 ET: Trim by age)',
  ])
  expect(w.files[UNANSWERED] ?? '').toBe('')
})

test('an older note that marked its recommended answer is noted back with the mark when left', withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED, [NOTES_OLD]: noted({ kind: 'question', repo: 'o/r', issue: 12, text: 'Which copy goes on the card?', options: ['Use the long copy', 'Keep the short copy (Recommended)'] }) },
    githubRepos: { default: ['o/r'] },
    issueAnswers: { 'o/r#12: Which copy goes on the card?': GO_TO_SLEEP },
  })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(w.askedOptions).toEqual([['Keep the short copy (Recommended)', 'Use the long copy', GO_TO_SLEEP]])
  expect(morningQuestions(w).map(n => [n.issue, n.options, n.recommended])).toEqual([[12, ['Use the long copy', 'Keep the short copy (Recommended)'], undefined]])
})

test('a question left before bed is noted with its recommendation, so the next night asks it the same way', withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED, [NOTES_OLD]: noted(ADVISED, { kind: 'question', repo: 'o/r', issue: 13, text: 'Which band color?', options: ['A deep blue band', 'A dark gray band'], preference: true }) },
    githubRepos: { default: ['o/r'] },
    issueAnswers: { 'o/r#12: Which copy goes on the card?': SKIP_QUESTION, 'o/r#13: Which band color?': GO_TO_SLEEP },
  })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(w.askedFull[1]).toBe('o/r#13: Which band color?\nNo recommendation: the choice is your preference.')
  expect(morningQuestions(w).map(n => [n.issue, n.options, n.recommended, n.reason, n.preference])).toEqual([
    [12, ['Use the long copy', 'Keep the short copy'], 'Keep the short copy', 'It fits on one line.', false],
    [13, ['A deep blue band', 'A dark gray band'], null, null, true],
  ])
})

// The last line of the file (#2132, #3321, #3446): its two closing checks read every world above.
closingChecks({ holds: ['bedtime'], ownAsksOver: 0 })
