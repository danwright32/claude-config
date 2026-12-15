import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { answerKey, GO_TO_SLEEP, NO_CHOICES_LINE, NOT_A_QUESTION_LINE, OLD_SHAPE_LINE, SKIP_QUESTION } from '../hooks/bedtime.ts'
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

// #5176: one /sleep showed the same before bed questions twice, a second round asking them while
// the first still waited on Dan. The round's only guard is the preparing marker, and a marker whose
// owner the session registry does not read as open was taken over while its round still asked.
const SECOND_Q = { kind: 'question', repo: 'o/r', issue: 13, text: 'Which band color?', options: ['A deep blue band', 'A dark gray band'], recommended: 'A deep blue band', reason: 'It matches the header.' }
const PREPARING = `${SLEEP}/preparing`
// The registry reading this session as not open (its record closed, or its beat late), so every
// owner check on a marker it holds says the owner has gone.
const SELF_NOT_OPEN = JSON.stringify({ open: [], closed: [{ sessionId: 's1', closedAt: T0 }], unreadable: [], selfId: 's1' })

test('two /sleep started at once in one session ask each before bed question once, even when the session registry reads the session as not open (#5176)', withDeps, async ($, on) => {
  let answerFirst: (a: string) => void = () => undefined
  const first = new Promise<string>(resolve => (answerFirst = resolve))
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED, [NOTES_OLD]: noted(ADVISED, SECOND_Q) },
    githubRepos: { default: ['o/r'] },
    registryAnswer: SELF_NOT_OPEN,
    issueAnswers: { 'o/r#12: Which copy goes on the card?': first, 'o/r#13: Which band color?': 'A deep blue band (Recommended)' },
  })
  await start($ as never, clock)
  const a = command($ as never, 'sleep')
  await clock.advance(MIN)
  const b = command($ as never, 'sleep')
  await clock.advance(MIN)
  answerFirst('Keep the short copy (Recommended)')
  const [ra, rb] = await Promise.all([a, b])
  // This session's goal is read from the registry's record of it, which is not there, so it is asked too: once.
  expect(w.asked.filter(q => q.startsWith('The /goal of this session could not be read')).length).toBe(1)
  expect(w.asked.filter(q => q.startsWith('o/r#'))).toEqual(['o/r#12: Which copy goes on the card?', 'o/r#13: Which band color?'])
  expect(w.comments.length).toBe(2)
  expect([ra.text, rb.text].filter(t => /^Sleep mode is on until/.test(t ?? '')).length).toBe(1)
  expect(rb.text).toBe("This session's own /sleep is still asking its before bed questions, begun at 7:16 PM ET on Wed Dec 31. Nothing changed.")
})

test("a round still asking in this session keeps its marker past the marker's own time: a second /sleep here never takes it over (#5176)", withDeps, async ($, on) => {
  let answerFirst: (a: string) => void = () => undefined
  const first = new Promise<string>(resolve => (answerFirst = resolve))
  // The first /sleep is held at its marker's link for 16 minutes, so its round asks past the marker's 15.
  let linkDone: () => void = () => undefined
  const linked = new Promise<void>(resolve => (linkDone = resolve))
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED, [NOTES_OLD]: noted(ADVISED) },
    githubRepos: { default: ['o/r'] },
    registryAnswer: SELF_NOT_OPEN,
    onPreparingLinked: () => linked,
    issueAnswers: { 'o/r#12: Which copy goes on the card?': first },
  })
  await start($ as never, clock)
  const a = command($ as never, 'sleep')
  await clock.advance(16 * MIN)
  linkDone()
  await clock.advance(MIN)
  expect(w.asked.filter(q => q.startsWith('o/r#'))).toEqual(['o/r#12: Which copy goes on the card?'])
  const second = command($ as never, 'sleep')
  await clock.advance(MIN)
  answerFirst('Keep the short copy (Recommended)')
  const [ra, rb] = await Promise.all([a, second])
  expect(w.asked.filter(q => q.startsWith('o/r#'))).toEqual(['o/r#12: Which copy goes on the card?'])
  expect(ra.text).toMatch(/^Sleep mode is on until/)
  expect(rb.text).toBe("This session's own /sleep is still asking its before bed questions, begun at 7:16 PM ET on Wed Dec 31. Nothing changed.")
})

test("another session's preparing marker is held until its round's time is up, whatever the registry reads; after that a gone owner's marker is taken over, so a crash costs at most that long (#5176)", withDeps, async ($, on) => {
  const placedAt = T0 - MIN
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED, [PREPARING]: JSON.stringify({ owner: 's9', at: placedAt, nonce: 'n9', until: placedAt + 15 * MIN }) },
    githubRepos: { default: ['o/r'] },
  })
  await start($ as never, clock)
  expect((await command($ as never, 'sleep')).text).toBe('Sleep mode is already being prepared in session s9 since 7:15 PM ET on Wed Dec 31. Nothing changed; if that session has gone, /wake clears it.')
  expect(w.asked).toEqual([])
  await clock.advance(15 * MIN)
  const r = await command($ as never, 'sleep')
  expect(r.text).toMatch(/^Sleep mode is on until/)
  expect(r.text).toMatch(/A sleep left half prepared by session s9 since 7:15 PM ET on Wed Dec 31 was taken over\./)
})

test('a question answered while the round waits on an earlier one is not asked: the answered records are read again before each question (#5176)', withDeps, async ($, on) => {
  let answerFirst: (a: string) => void = () => undefined
  const first = new Promise<string>(resolve => (answerFirst = resolve))
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED, [NOTES_OLD]: noted(ADVISED, SECOND_Q) },
    githubRepos: { default: ['o/r'] },
    issueAnswers: { 'o/r#12: Which copy goes on the card?': first, 'o/r#13: Which band color?': 'A dark gray band' },
  })
  await start($ as never, clock)
  const a = command($ as never, 'sleep')
  await clock.advance(MIN)
  // Answered meanwhile by another route (a morning picker, another round), recorded where every route records it.
  w.files[`${SLEEP}/answered/${answerKey('o/r', 13, 'Which band color?')}.json`] = `${JSON.stringify({ repo: 'o/r', issue: 13, text: 'Which band color?', answer: 'A deep blue band', at: T0 })}\n`
  answerFirst('Keep the short copy (Recommended)')
  const r = await a
  expect(w.asked).toEqual(['o/r#12: Which copy goes on the card?'])
  expect(w.comments.map(c => c.body.split('\n').pop())).toEqual(['Answer: Keep the short copy'])
  expect(r.text).toMatch(/^Sleep mode is on until/)
  expect(w.files[UNANSWERED] ?? '').toBe('')
})

test('when the question that was to be asked last is answered meanwhile, the one asked last instead offers no skip (#5176, #1771)', withDeps, async ($, on) => {
  let answerFirst: (a: string) => void = () => undefined
  const first = new Promise<string>(resolve => (answerFirst = resolve))
  const third = { kind: 'question', repo: 'o/r', issue: 14, text: 'Which footer?', options: ['A short footer', 'A long footer'], recommended: 'A short footer', reason: 'It fits.' }
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED, [NOTES_OLD]: noted(ADVISED, SECOND_Q, third) },
    githubRepos: { default: ['o/r'] },
    issueAnswers: { 'o/r#12: Which copy goes on the card?': first, 'o/r#13: Which band color?': 'A dark gray band' },
  })
  await start($ as never, clock)
  const a = command($ as never, 'sleep')
  await clock.advance(MIN)
  w.files[`${SLEEP}/answered/${answerKey('o/r', 14, 'Which footer?')}.json`] = `${JSON.stringify({ repo: 'o/r', issue: 14, text: 'Which footer?', answer: 'A short footer', at: T0 })}\n`
  answerFirst('Keep the short copy (Recommended)')
  await a
  expect(w.asked).toEqual(['o/r#12: Which copy goes on the card?', 'o/r#13: Which band color?'])
  expect(w.askedOptions[1]).toEqual(['A deep blue band (Recommended)', 'A dark gray band', GO_TO_SLEEP])
})

// The last line of the file (#2132, #3321, #3446): its two closing checks read every world above.
closingChecks({ holds: ['bedtime'], ownAsksOver: 0 })
