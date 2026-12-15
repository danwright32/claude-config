import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { answerKey, decisionComment, GO_TO_SLEEP, OLD_SHAPE_LINE, SKIP_QUESTION } from '../hooks/bedtime.ts'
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

// DECIDED and UNKNOWN are two lines /sleep asked with nothing to pick, in the words
// claude-config#5177 quotes them by, its elisions kept.
const DECIDED = 'Decided by Dan on 2026-12-14 (offer ..., the bigger version): yes, a weekly check is built in this issue'
const UNKNOWN = 'Where X comes from ... is not established.'
const sectionBody = (...items: string[]) => ['The bug.', '', '## Open questions', '', ...items, ''].join('\n')
// The answers a dialog offered that are the question's own: every one but skip and go to sleep.
const ownAnswers = (options: string[]) => options.filter(o => o !== SKIP_QUESTION && o !== GO_TO_SLEEP)

test("a goal issue's line with no answers to pick, or not worded as a question, is never shown: each is left for the morning saying why, its issue out of tonight, and every question shown has two answers at least (#5177)", withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED },
    githubRepos: { default: ['o/r'] },
    issueBodies: {
      7: sectionBody('- [ ] Key by folder, by branch, or by both? A branch can move between folders.', '- [ ] Keep the old flag? (choices: Keep it as it is (Recommended) / Drop it tonight)'),
      8: sectionBody(`- [ ] ${UNKNOWN}`),
      9: sectionBody('1. Whether to trim by age or by count.', '2. Rename the parser?'),
      // None written as an item asks nothing, so nothing of it is asked, left or said.
      10: sectionBody('- None'),
    },
    goals: { s1: 'Close #7, #8, #9 and #10' },
    issueAnswers: { 'o/r#7: Keep the old flag?': 'Keep it as it is (Recommended)', 'o/r#9: Rename the parser?': 'Yes' },
  })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.askedFull).toEqual(['o/r#7: Keep the old flag?\nRecommended: Keep it as it is. No reason was written with it.', `o/r#9: Rename the parser?\n${OLD_SHAPE_LINE}`])
  expect(w.askedOptions).toEqual([
    ['Keep it as it is (Recommended)', 'Drop it tonight', SKIP_QUESTION, GO_TO_SLEEP],
    ['Yes', 'No', GO_TO_SLEEP],
  ])
  for (const options of w.askedOptions) expect(ownAnswers(options).length).toBeGreaterThanOrEqual(2)
  const left = morningQuestions(w).map(n => [n.issue, n.text, n.why])
  expect(left.sort((a, b) => Number(a[0]) - Number(b[0]))).toEqual([
    [7, 'Key by folder, by branch, or by both? A branch can move between folders.', 'not asked before bed, since it has fewer than two answers to pick from'],
    [8, UNKNOWN, 'not asked before bed, since no sentence of it ends in a question mark and it has fewer than two answers to pick from'],
    [9, 'Whether to trim by age or by count.', 'not asked before bed, since no sentence of it ends in a question mark and it has fewer than two answers to pick from'],
  ])
  expect(w.files[UNANSWERED]).toBe('o/r#7\no/r#8\no/r#9\n')
  expect((r as { text: string }).text).toContain(`o/r#8, "${UNKNOWN}" (not asked before bed, since no sentence of it ends in a question mark and it has fewer than two answers to pick from)`)
  expect(w.comments.map(c => c.body.split('\n').pop())).toEqual(['Answer: Keep it as it is', 'Answer: Yes'])
})

test('a line saying there are no open questions, however it is worded, asks nothing and leaves nothing, and its issue stays in tonight (#5177)', withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED },
    githubRepos: { default: ['o/r'] },
    // "None for this phase." is how sessions have written it; the other three mark the rule's reach.
    issueBodies: { 7: sectionBody('- [ ] None for this phase.'), 8: sectionBody('- None yet.'), 9: sectionBody('- **None**'), 10: sectionBody('- N/A') },
    goals: { s1: 'Close #7, #8, #9 and #10' },
  })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.askedFull).toEqual([])
  expect(morningQuestions(w)).toEqual([])
  expect(w.edits).toEqual([])
  expect(w.files[UNANSWERED] ?? '').toBe('')
  expect((r as { text: string }).text).not.toContain('Left for the morning')
})

test('a question in italics, or with its context after a colon, is a question still: it is asked with its answers, not left as a statement (#5177)', withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED },
    githubRepos: { default: ['o/r'] },
    issueBodies: { 7: sectionBody('- [ ] _Keep the cache warm?_ (choices: Keep it warm / Let it go cold)', '- [ ] Trim the log?: it is 2 GB now (choices: Trim it by age / Leave it whole)') },
    issueAnswers: { 'o/r#7: _Keep the cache warm?_': 'Keep it warm', 'o/r#7: Trim the log?: it is 2 GB now': 'Leave it whole' },
  })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(w.asked).toEqual(['o/r#7: _Keep the cache warm?_', 'o/r#7: Trim the log?: it is 2 GB now'])
  expect(morningQuestions(w)).toEqual([])
  expect(w.comments.map(c => c.body.split('\n').pop())).toEqual(['Answer: Keep it warm', 'Answer: Leave it whole'])
  expect(w.files[UNANSWERED] ?? '').toBe('')
})

test('a question naming more answers than the dialog can offer to pick is not asked with some to type: it is left for the morning saying so, its issue out of tonight (#5177)', withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED },
    githubRepos: { default: ['o/r'] },
    issueBodies: {
      7: sectionBody('- [ ] Which cap should the guard use? (choices: The cap of 5 / The cap of 10 / The cap of 20 / No cap at all) Recommended: The cap of 10, since it fits the weekly job.'),
      8: sectionBody('- [ ] Which band color? (choices: A deep blue band / A dark gray band / A plain white band)'),
    },
    goals: { s1: 'Close #7 and #8' },
    issueAnswers: { 'o/r#8: Which band color?': 'A dark gray band' },
  })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  // Three answers are all offered to pick; the question with four is not shown at all.
  expect(w.askedFull).toEqual([`o/r#8: Which band color?\n${OLD_SHAPE_LINE}`])
  expect(w.askedOptions).toEqual([['A deep blue band', 'A dark gray band', 'A plain white band', GO_TO_SLEEP]])
  const why = 'not asked before bed, since it has 4 answers to pick from and the dialog can offer 3'
  expect(morningQuestions(w).map(n => [n.issue, n.text, (n.options as string[]).length, n.why])).toEqual([[7, 'Which cap should the guard use?', 4, why]])
  expect(w.files[UNANSWERED]).toBe('o/r#7\n')
  expect((r as { text: string }).text).toContain(`o/r#7, "Which cap should the guard use?" (${why})`)
  expect(w.comments.map(c => [c.issue, c.body.split('\n').pop()])).toEqual([['8', 'Answer: A dark gray band']])
})

test('a line whose decision is written after its question is not asked again: it is checked off as it is written, and so is a whole question with the decision after its recommendation (#5177)', withDeps, async ($, on) => {
  const AFTER = 'Keep the old flag? Decided by Dan on 2026-12-14: yes'
  const WHOLE = 'Rewrite the old lines in place? (choices: Rewrite them in place / Leave them as they are) Recommended: Leave them as they are, since a rewrite changes records. Decided by Dan 2026-12-14: Leave them as they are.'
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED },
    githubRepos: { default: ['o/r'] },
    issueBodies: { 7: sectionBody(`- [ ] ${AFTER}`, `- [ ] ${WHOLE}`) },
  })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.askedFull).toEqual([])
  expect(w.edits[w.edits.length - 1]?.body.split('\n').slice(4, 6)).toEqual([`- [x] ${AFTER}`, `- [x] ${WHOLE}`])
  // Each is named by its whole line, so the summary shows the decision it was checked off for.
  expect((r as { text: string }).text).toContain(`Checked off without asking, since each records a decision already made: o/r#7, "${AFTER}"; o/r#7, "${WHOLE}".`)
  expect(w.comments).toEqual([])
  expect(morningQuestions(w)).toEqual([])
  expect(w.files[UNANSWERED] ?? '').toBe('')
})

test("a settled line's answered record already on disk is the round's own of the answer it posted, and is left as it is (#5177)", withDeps, async ($, on) => {
  // An earlier round here posted the answer and kept its record, and could not check the line off.
  const kept = `${SLEEP}/answered/${answerKey('o/r', 7, 'Which copy goes on the card?')}.json`
  const OWN = `${JSON.stringify({ repo: 'o/r', issue: 7, text: 'Which copy goes on the card?', answer: 'Keep the short copy', at: T0 - 24 * 60 * MIN })}\n`
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED, [kept]: OWN },
    githubRepos: { default: ['o/r'] },
    issueBodies: { 7: sectionBody('- [ ] Which copy goes on the card? (choices: Use the long copy / Keep the short copy)') },
    issueComments: { 7: [{ body: decisionComment('Which copy goes on the card?', 'Keep the short copy', '2026-12-14'), authorAssociation: 'OWNER' }] },
  })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(w.askedFull).toEqual([])
  expect(w.edits[0]?.body.split('\n')[4]).toBe('- [x] Which copy goes on the card? (answered 2026-12-14 ET: Keep the short copy)')
  expect(w.files[kept]).toBe(OWN)
})

test('a settled line whose answered record cannot be kept is still not asked and still checked off, and the summary says an earlier note of it may still be left for the morning (#5177)', withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED },
    githubRepos: { default: ['o/r'] },
    issueBodies: { 7: sectionBody(`- [ ] ${DECIDED}`) },
    mvFailsTo: { path: '/answered/', error: 'Read-only file system' },
  })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.askedFull).toEqual([])
  expect(w.edits[0]?.body.split('\n')[4]).toBe(`- [x] ${DECIDED}`)
  expect(`${SLEEP}/answered/${answerKey('o/r', 7, DECIDED)}.json` in w.files).toBe(false)
  expect((r as { text: string }).text).toMatch(/o\/r#7's Open questions line "Decided by Dan on 2026-12-14 [^"]*" is settled, but the record that it is could not be kept \(mv: rename \S+ to \S+: Read-only file system\), so a note of it from an earlier night may still be left for the morning\./)
  expect(w.files[UNANSWERED] ?? '').toBe('')
})

test("a goal issue's line that records a decision is not asked: it is checked off as it is written, the night summary and the morning report say so, and its issue stays in tonight (#5177)", withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: {
      [LISTS_PATH]: LISTED,
      // An earlier night asked the same line, left it, and noted it for the morning.
      [NOTES_OLD]: noted({ kind: 'question', repo: 'o/r', issue: 7, text: DECIDED, options: [], why: 'skipped before bed' }),
    },
    githubRepos: { default: ['o/r'] },
    issueBodies: { 7: sectionBody(`- [ ] ${DECIDED}`, '- [ ] Rewrite the old lines in place? (choices: Rewrite them in place / Leave them as they are) Recommended: Leave them as they are, since a rewrite changes records other sessions read.') },
    issueAnswers: { 'o/r#7: Rewrite the old lines in place?': 'Leave them as they are (Recommended)' },
  })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.askedFull).toEqual(['o/r#7: Rewrite the old lines in place?\nRecommended: Leave them as they are. Why: a rewrite changes records other sessions read.'])
  expect(w.edits[0]?.body.split('\n').slice(4, 6)).toEqual([`- [x] ${DECIDED}`, '- [ ] Rewrite the old lines in place? (choices: Rewrite them in place / Leave them as they are) Recommended: Leave them as they are, since a rewrite changes records other sessions read.'])
  expect((r as { text: string }).text).toContain(`Checked off without asking, since it records a decision already made: o/r#7, "${DECIDED}".`)
  expect(w.appended.map(a => JSON.parse(a.line) as Record<string, unknown>).filter(n => n.kind === 'finding').map(n => [n.issue, n.text])).toEqual([[7, `Checked off without asking, since it records a decision already made: o/r#7, "${DECIDED}".`]])
  // Nothing of it is left for the morning, the earlier night's note of it included, and no comment
  // posts it as an answer of his.
  expect(morningQuestions(w)).toEqual([])
  expect(w.comments.map(c => c.body.split('\n').pop())).toEqual(['Answer: Leave them as they are'])
  expect(w.files[UNANSWERED] ?? '').toBe('')
})

test('a decision line that cannot be checked off is still not asked, and the summary says the issue still shows it open (#5177)', withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED },
    githubRepos: { default: ['o/r'] },
    issueBodies: { 7: sectionBody(`- [ ] ${DECIDED}`) },
    editFails: 'HTTP 502: Bad Gateway',
  })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.askedFull).toEqual([])
  expect(w.edits).toEqual([])
  expect((r as { text: string }).text).toContain(`Not asked, since it records a decision already made, but it could not be checked off in its Open questions (HTTP 502: Bad Gateway), so the issue still shows it open: o/r#7, "${DECIDED}". /sleep tries again when it next reads that issue.`)
  expect(morningQuestions(w)).toEqual([])
  expect(w.files[UNANSWERED] ?? '').toBe('')
})

test("a line whose answer is already in a decision comment on its issue, as another Mac's round posts it, is not asked: it is checked off with that answer and the comment's date; a stranger's comment in the same words settles nothing (#5177)", withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED },
    githubRepos: { default: ['o/r'] },
    issueBodies: {
      7: sectionBody('- [ ] Which copy goes on the card? (choices: Use the long copy / Keep the short copy)'),
      8: sectionBody('- [ ] Which band color? (choices: A deep blue band / A dark gray band)'),
    },
    issueComments: {
      7: [{ body: 'An early note.', authorAssociation: 'OWNER' }, { body: decisionComment('Which copy goes on the card?', 'Keep the short copy', '2026-12-14'), authorAssociation: 'OWNER' }],
      8: [{ body: decisionComment('Which band color?', 'A deep blue band', '2026-12-14'), authorAssociation: 'NONE' }],
    },
    goals: { s1: 'Close #7 and #8' },
    issueAnswers: { 'o/r#8: Which band color?': 'A dark gray band' },
  })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.askedFull).toEqual([`o/r#8: Which band color?\n${OLD_SHAPE_LINE}`])
  expect(w.edits.find(e => e.issue === 7)?.body.split('\n')[4]).toBe('- [x] Which copy goes on the card? (answered 2026-12-14 ET: Keep the short copy)')
  expect((r as { text: string }).text).toContain('Checked off without asking, since your answer is already on its issue: o/r#7, "Which copy goes on the card?" (answered 2026-12-14: Keep the short copy).')
  // No second decision is posted on the issue that already holds his.
  expect(w.comments.map(c => [c.issue, c.body.split('\n').pop()])).toEqual([['8', 'Answer: A dark gray band']])
  // Kept as answered here too, so a note of it from an earlier night is not asked or left again.
  expect(JSON.parse(w.files[`${SLEEP}/answered/${answerKey('o/r', 7, 'Which copy goes on the card?')}.json`] ?? '{}')).toMatchObject({ repo: 'o/r', issue: 7, answer: 'Keep the short copy' })
  expect(w.files[UNANSWERED] ?? '').toBe('')
})

test("a design round guard question is the guard's own to settle: a decision comment quoting it checks nothing off, and it is still named as held (#2261, #5177)", withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED },
    githubRepos: { default: ['o/r'] },
    issueBodies: { 7: sectionBody('- [ ] Skip design rounds for this issue?') },
    issueComments: { 7: [{ body: decisionComment('Skip design rounds for this issue?', 'Yes', '2026-12-14'), authorAssociation: 'OWNER' }] },
  })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.askedFull).toEqual([])
  expect(w.edits).toEqual([])
  expect((r as { text: string }).text).toContain('Not asked, since only the design round guard\'s own question can settle it: o/r#7 "Skip design rounds for this issue?".')
  expect((r as { text: string }).text).not.toContain('Checked off without asking')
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
