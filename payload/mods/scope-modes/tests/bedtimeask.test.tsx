import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { GO_TO_SLEEP, OLD_SHAPE_LINE, SKIP_QUESTION } from '../hooks/bedtime.ts'
// The engine test harness (#3446). This file ends with closingChecks(), its last line.
import { closingChecks, command, MIN, SLEEP, start, T0, withDeps, world } from './engine-harness.tsx'

// #4734, Dan 2026-12-08: "when I enter sleep mode and it asks me questions it should recommend the
// answer you think is best", and "sometimes sleep mode questions don't provide potential answers or
// they're not even really a question". /sleep's before bed round, driven as Dan meets it: the notes
// of an earlier night on disk, and the dialog the mod raises.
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
    [7, 'not asked, since it has fewer than two answers to pick from; it needs noting again with sleep_note before it can be asked'],
    [9, 'not asked, since it is not worded as a question ending in a question mark; it needs noting again with sleep_note before it can be asked'],
  ])
  expect(w.files[UNANSWERED]).toBe('o/r#7\no/r#9\n')
  expect((r as { text: string }).text).toContain('Left for the morning, so tonight the queue skips them: o/r#7, "Which mechanism measures egress?" (not asked, since it has fewer than two answers to pick from;')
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
