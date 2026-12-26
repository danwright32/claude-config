import { expect } from 'claude-code/testing'
import { test } from './hang-ceiling.ts'
import { asSettled,
  bareIssuesIn,
  etDateOf,
  GO_TO_SLEEP,
  issueRefsIn,
  itemChoices,
  leavesUnanswered,
  NO_RECOMMENDATION_LEAD,
  openQuestionsIn,
  questionWords,
  RECOMMENDED_LEAD,
  SKIP_QUESTION,
  withItemChecked,
  withQuestion,
} from '../hooks/openquestions.ts'
import { FENCE_FIXTURES } from './openquestions-fixtures.ts'
import { ITEM_FIXTURES } from './openquestions-item-fixtures.ts'

// #1279, Dan 2026-10-17: every issue's body holds an "Open questions" section (the filing gate
// refuses one without it), listing what only Dan can decide, or None. /sleep asks every open item in
// its goal issues' sections before the night begins, and a question Dan is asked about an issue is
// added there. One reader and one writer of the section, kept here, copied byte for byte into the
// mods that use it (scope-modes asks and checks off, picker-manners adds), so the two cannot drift.
const SESSION = 'Claude-Session: https://claude.ai/code/session_01AbCdEf'

test('the open items of a section: unchecked boxes and plain bullets, never a checked one, never None', () => {
  const body = ['The bug.', '', '## Open questions', '', '- [ ] Keep the old flag?', '- [x] Rename it? (answered 2026-10-16 ET: Yes)', '* Which copy?', '', '## Notes', '- not a question', '', SESSION].join('\n')
  expect(openQuestionsIn(body)).toEqual({ found: true, open: ['Keep the old flag?', 'Which copy?'] })
  expect(openQuestionsIn('B\n\n### Open questions\nNone\n')).toEqual({ found: true, open: [] })
  expect(openQuestionsIn('B\n\n## Open Questions\n\n- [ ] Lower case is the same heading?')).toEqual({ found: true, open: ['Lower case is the same heading?'] })
})

test('a body with no section, or the words only in a sentence, has none found', () => {
  expect(openQuestionsIn('Just the bug, no open questions here.')).toEqual({ found: false, open: [] })
  expect(openQuestionsIn('')).toEqual({ found: false, open: [] })
  // A heading that only starts with the words is another heading (lessons review).
  expect(openQuestionsIn('B\n\n## Open questions about the API\n\n- [ ] Keep it?')).toEqual({ found: false, open: [] })
  expect(openQuestionsIn('B\n\n## Open questions  \n\n- [ ] Keep it?')).toEqual({ found: true, open: ['Keep it?'] })
})

test('a question is added as an open item, in place of None, before what follows the section', () => {
  const body = ['The bug.', '', '## Open questions', '', 'None', '', SESSION].join('\n')
  expect(withQuestion(body, 'Keep the old flag?')).toBe(['The bug.', '', '## Open questions', '', '- [ ] Keep the old flag?', '', SESSION].join('\n'))
  const listed = ['B', '', '## Open questions', '- [ ] First?', '', '## Notes', 'n'].join('\n')
  expect(withQuestion(listed, 'Second?')).toBe(['B', '', '## Open questions', '- [ ] First?', '- [ ] Second?', '', '## Notes', 'n'].join('\n'))
})

test('a body with no section gets one, before its session line', () => {
  expect(withQuestion(['The bug.', '', SESSION].join('\n'), 'Keep it?')).toBe(['The bug.', '', '## Open questions', '', '- [ ] Keep it?', '', SESSION].join('\n'))
  expect(withQuestion('The bug.', 'Keep it?')).toBe(['The bug.', '', '## Open questions', '', '- [ ] Keep it?'].join('\n'))
})

test('his answer takes the place of what a session settled, and what a session settles never replaces his (#5715)', () => {
  const of = (said: string) => ['B', '', '## Open questions', '', `- [x] Keep the old flag? (answered 2026-12-24 ET: ${said})`, '- [ ] Other?'].join('\n')
  const settled = of(asSettled('Drop it'))
  expect(settled).toContain('Drop it, settled without asking Dan)')
  expect(withQuestion(settled, 'Keep the old flag?', { answer: 'Keep it', date: '2026-12-24' })).toBe(of('Keep it'))
  expect(withQuestion(settled.replace(/\n/g, '\r\n'), 'Keep the old flag?', { answer: 'Keep it', date: '2026-12-24' })).toBe(of('Keep it').replace(/\n/g, '\r\n'))
  expect(withQuestion(settled, 'Keep the old flag?', { answer: asSettled('Keep it'), date: '2026-12-25' })).toBe(settled)
  expect(withQuestion(settled, 'Keep the old flag?')).toBe(settled)
  expect(withQuestion(of('Keep it'), 'Keep the old flag?', { answer: asSettled('Drop it'), date: '2026-12-25' })).toBe(of('Keep it'))
})

test('an answer checks the item off, saying the answer and its date; asked again it changes nothing', () => {
  const body = ['B', '', '## Open questions', '', '- [ ] Keep the old flag?', '- [ ] Other?'].join('\n')
  const answered = withQuestion(body, 'Keep the old flag?', { answer: 'Drop it', date: '2026-10-17' })
  expect(answered).toBe(['B', '', '## Open questions', '', '- [x] Keep the old flag? (answered 2026-10-17 ET: Drop it)', '- [ ] Other?'].join('\n'))
  expect(openQuestionsIn(answered).open).toEqual(['Other?'])
  // Asked again, open or answered: already there, so nothing is added twice (assume it runs twice).
  expect(withQuestion(answered, 'Keep the old flag?')).toBe(answered)
  expect(withQuestion(answered, 'Keep the old flag?', { answer: 'Keep it', date: '2026-10-18' })).toBe(answered)
  expect(withQuestion(body, 'Other?')).toBe(body)
})

test('an item written with other spacing is the same question, so it is checked off, never added twice (lessons review)', () => {
  const body = 'B\n\n## Open questions\n\n- [ ] Keep  the old   flag?'
  expect(withQuestion(body, 'Keep the old flag?', { answer: 'Drop it', date: '2026-10-17' })).toBe('B\n\n## Open questions\n\n- [x] Keep the old flag? (answered 2026-10-17 ET: Drop it)')
  expect(withQuestion(body, 'Keep the old flag?')).toBe(body)
})

test('an answer holding brackets of its own still leaves the item the same question (lessons review)', () => {
  const body = 'B\n\n## Open questions\n\n- [ ] Keep the old flag?'
  const answered = withQuestion(body, 'Keep the old flag?', { answer: 'Keep it (recommended)', date: '2026-10-17' })
  expect(answered).toBe('B\n\n## Open questions\n\n- [x] Keep the old flag? (answered 2026-10-17 ET: Keep it (recommended))')
  expect(withQuestion(answered, 'Keep the old flag?')).toBe(answered)
})

// #1771: an item may end with the answers Dan can pick, "(choices: A / B)", so /sleep's dialog offers
// them rather than only skip and go to sleep. The choices are not part of the question's words.
test("an item's choices are read off its end, and its words are the question alone (#1771)", () => {
  expect(itemChoices('Keep the old flag? (choices: Keep it / Drop it)')).toEqual({ words: 'Keep the old flag?', choices: ['Keep it', 'Drop it'] })
  expect(itemChoices('Slot shape? (Choices:  Every Nth / One in each picker /  Weekly )')).toEqual({ words: 'Slot shape?', choices: ['Every Nth', 'One in each picker', 'Weekly'] })
  // A choice may hold brackets of its own; one with no slash between choices is one choice.
  expect(itemChoices('Run it? (choices: Run it (recommended) / Hold it)')).toEqual({ words: 'Run it?', choices: ['Run it (recommended)', 'Hold it'] })
  expect(itemChoices('Keep the old flag?')).toEqual({ words: 'Keep the old flag?', choices: [] })
  // Brackets that do not open with "choices:" are words of the question.
  expect(itemChoices('Keep it (the old one)?')).toEqual({ words: 'Keep it (the old one)?', choices: [] })
})

test('an item carrying choices is the same question as its words alone: checked off by them, never added twice (#1771)', () => {
  const body = 'B\n\n## Open questions\n\n- [ ] Keep the old flag? (choices: Keep it / Drop it)'
  expect(withQuestion(body, 'Keep the old flag?', { answer: 'Drop it', date: '2026-10-26' })).toBe('B\n\n## Open questions\n\n- [x] Keep the old flag? (answered 2026-10-26 ET: Drop it)')
  expect(withQuestion(body, 'Keep the old flag?')).toBe(body)
})

// #1775: a new open item is written with the answers its dialog offered, in the form itemChoices
// reads, so /sleep offers the same answers when it asks it again.
test('a new open item is written with its choices, which itemChoices reads back (#1775)', () => {
  const body = 'B\n\n## Open questions\n\nNone'
  const added = withQuestion(body, 'Keep the old flag?', undefined, ['Keep it', 'Drop it'])
  expect(added).toBe('B\n\n## Open questions\n\n- [ ] Keep the old flag? (choices: Keep it / Drop it)')
  expect(openQuestionsIn(added).open.map(itemChoices)).toEqual([{ words: 'Keep the old flag?', choices: ['Keep it', 'Drop it'] }])
  // Asked again, with choices or without, it is the same item and is left as it is.
  expect(withQuestion(added, 'Keep the old flag?', undefined, ['Other', 'Answers'])).toBe(added)
  // Answered, it is checked off by its words, the choices going with what it was asked.
  expect(withQuestion(added, 'Keep the old flag?', { answer: 'Drop it', date: '2026-10-26' }, ['Keep it', 'Drop it'])).toBe('B\n\n## Open questions\n\n- [x] Keep the old flag? (answered 2026-10-26 ET: Drop it)')
})

test("the choices written leave out the before bed dialog's own ways of not answering, and any itemChoices could not read back (#1775)", () => {
  const body = 'B\n\n## Open questions\n\nNone'
  const item = (choices: string[]) => withQuestion(body, 'Which copy?', undefined, choices).split('\n').pop()
  expect(item(['Short', SKIP_QUESTION, 'Long', GO_TO_SLEEP])).toBe('- [ ] Which copy? (choices: Short / Long)')
  // Each once, each on one line; a choice holding " / " would read back as two, so it is left out.
  expect(item(['Short', ' Short ', 'Long\n form', 'Either / or'])).toBe('- [ ] Which copy? (choices: Short / Long form)')
  // Fewer than two left is no choice at all: the item is its words alone.
  expect(item(['Short', SKIP_QUESTION, GO_TO_SLEEP])).toBe('- [ ] Which copy?')
  expect(item([])).toBe('- [ ] Which copy?')
})

// #1774: the before bed dialog's skip and go to sleep leave a question unanswered, said once here,
// where every mod that reads an answer takes them from.
test('the two ways of leaving a before bed question unanswered are named once, and nothing else is one (#1774)', () => {
  expect(SKIP_QUESTION).toBe('Skip this one')
  expect(GO_TO_SLEEP).toBe('Go to sleep, no more questions')
  expect(leavesUnanswered(SKIP_QUESTION)).toBe(true)
  expect(leavesUnanswered(GO_TO_SLEEP)).toBe(true)
  for (const a of ['Yes', 'Skip it', 'skip this one ', 'Go to sleep now', '']) expect(leavesUnanswered(a)).toBe(false)
})

test('a body GitHub saved with CRLF line endings is read, and written back with its own endings (lessons review)', () => {
  // A body edited on GitHub's web page comes back with CRLF endings.
  const body = 'B\r\n\r\n## Open questions\r\n\r\n- [ ] Keep the old flag?\r\n- [ ] Other?'
  expect(openQuestionsIn(body)).toEqual({ found: true, open: ['Keep the old flag?', 'Other?'] })
  // Written back with its own endings, so the rest of the body is untouched.
  expect(withQuestion(body, 'Keep the old flag?', { answer: 'Drop it', date: '2026-10-17' })).toBe('B\r\n\r\n## Open questions\r\n\r\n- [x] Keep the old flag? (answered 2026-10-17 ET: Drop it)\r\n- [ ] Other?')
  expect(withQuestion(body, 'Other?')).toBe(body)
  expect(withQuestion(body, 'New one?')).toBe(`${body}\r\n- [ ] New one?`)
})

test('a question asked and answered at once is added already checked off', () => {
  expect(withQuestion('B\n\n## Open questions\n\nNone', 'Ship it?', { answer: 'Yes', date: '2026-10-17' })).toBe('B\n\n## Open questions\n\n- [x] Ship it? (answered 2026-10-17 ET: Yes)')
})

test('the issues a question to Dan is about: owner/name#N, or issue #N in the session\'s repository', () => {
  expect(issueRefsIn('Should o/r#7 keep the old flag?', null)).toEqual([{ repo: 'o/r', issue: 7 }])
  expect(issueRefsIn('Skip design rounds for issue #1279?', 'danwright32/claude-config')).toEqual([{ repo: 'danwright32/claude-config', issue: 1279 }])
  expect(issueRefsIn('For Issue #12 and o/other#3, which first?', 'o/r')).toEqual([{ repo: 'o/r', issue: 12 }, { repo: 'o/other', issue: 3 }])
  // A bare #N may be a pull request, so it names nothing; nor does issue #N with no repository known.
  expect(issueRefsIn('Merge PR #31?', 'o/r')).toEqual([])
  expect(issueRefsIn('Skip design rounds for issue #1279?', null)).toEqual([])
})

test('the issue #N a question names, whatever the repository, by the same rule as issueRefsIn (lessons review)', () => {
  expect(bareIssuesIn('For Issue #12 and o/other#3, which first?')).toEqual([12])
  expect(bareIssuesIn('Is issue #12abc the same as issue #12?')).toEqual([12])
  expect(bareIssuesIn('Merge PR #31?')).toEqual([])
})

test("a question's words, without the issues /sleep puts in front of them", () => {
  expect(questionWords('o/r#7: Keep the old flag?')).toBe('Keep the old flag?')
  expect(questionWords('o/r#12 and #14: Keep the old flag?')).toBe('Keep the old flag?')
  expect(questionWords('Should o/r#7 keep it?')).toBe('Should o/r#7 keep it?')
})

// #4734: /sleep says under its question which answer it recommends, or that there is none; that
// line is not the question, so the item it is checked off or added by keeps the question's words.
test("a question's words, without the line /sleep puts under them saying what it recommends", () => {
  expect(questionWords(`o/r#7: Keep the old flag?\n${RECOMMENDED_LEAD}Keep it. Why: nothing reads the new one.`)).toBe('Keep the old flag?')
  expect(questionWords(`o/r#7 and #9: Keep the old flag?\n${NO_RECOMMENDATION_LEAD}the choice is your preference.`)).toBe('Keep the old flag?')
  // Only a question /sleep asks, which names its issues first, carries the line.
  expect(questionWords(`Keep the old flag?\n${RECOMMENDED_LEAD}Keep it.`)).toBe(`Keep the old flag?\n${RECOMMENDED_LEAD}Keep it.`)
  expect(RECOMMENDED_LEAD).toBe('Recommended: ')
  expect(NO_RECOMMENDATION_LEAD).toBe('No recommendation: ')
})

// #4757: an Open questions item may name the answer it recommends and why after its choices, and a
// numbered item is an item. The cases are the one set the filing gate's reader is held to as well.
test("an item's choices, recommended answer and reason, on the cases the filing gate is held to too (#4757)", () => {
  expect(ITEM_FIXTURES.length).toBeGreaterThan(0)
  for (const f of ITEM_FIXTURES) expect({ name: f.name, items: openQuestionsIn(f.body).open.map(itemChoices) }).toEqual({ name: f.name, items: f.items })
})

test('a numbered item is checked off by its words, never added twice, and a new one goes after it (#4757)', () => {
  const body = 'B\n\n## Open questions\n\n1. Keep the old flag? (choices: Keep it on / Turn it off) Recommended: Keep it on, since nothing reads the new one.\n2. Other?'
  expect(withQuestion(body, 'Keep the old flag?')).toBe(body)
  expect(withQuestion(body, 'Keep the old flag?', { answer: 'Keep it on', date: '2026-12-11' })).toBe('B\n\n## Open questions\n\n- [x] Keep the old flag? (answered 2026-12-11 ET: Keep it on)\n2. Other?')
  expect(withQuestion(body, 'New one?')).toBe(`${body}\n- [ ] New one?`)
})

// #5177: /sleep never asks a question with no answers to pick, so no line under a question says
// none were given, and words that say so under a question are read as the question's own.
test("a line under a question saying no choices were given is no line of /sleep's, so it stays the question's own words (#5177)", () => {
  const asked = 'o/r#7: Which ceiling should the guard use?\nNo choices were given with this question, so type your answer.'
  expect(questionWords(asked)).toBe('Which ceiling should the guard use?\nNo choices were given with this question, so type your answer.')
})

// #5177: a line that records a decision already says the answer and when it was given, so it is
// checked off as it is written. The first line is the one asked before bed on 2026-12-14, as the
// issue quotes it.
const DECIDED = 'Decided by Dan on 2026-12-14 (offer ..., the bigger version): yes, a weekly check is built in this issue'
test('an open item is checked off as it is written, its words kept and nothing added (#5177)', () => {
  const body = ['B', '', '## Open questions', '', `- [ ] ${DECIDED}`, '- [ ] Other?', '', SESSION].join('\n')
  const checked = withItemChecked(body, DECIDED)
  expect(checked).toBe(['B', '', '## Open questions', '', `- [x] ${DECIDED}`, '- [ ] Other?', '', SESSION].join('\n'))
  expect(openQuestionsIn(checked).open).toEqual(['Other?'])
  // Run twice, it changes nothing more (assume it runs twice).
  expect(withItemChecked(checked, DECIDED)).toBe(checked)
  // A numbered item or a plain bullet, and other spacing, are the same item.
  expect(withItemChecked(`## Open questions\n1.  ${DECIDED.replace('Decided by', 'Decided  by')}`, DECIDED)).toBe(`## Open questions\n- [x] ${DECIDED.replace('Decided by', 'Decided  by')}`)
  expect(withItemChecked(`## Open questions\r\n* ${DECIDED}\r\n- [ ] Other?`, DECIDED)).toBe(`## Open questions\r\n- [x] ${DECIDED}\r\n- [ ] Other?`)
})

test('checking an item off as written changes nothing when no open item has those words: no section, another item, or a fenced one (#5177)', () => {
  expect(withItemChecked('B\n\n- [ ] Decided: keep it.', 'Decided: keep it.')).toBe('B\n\n- [ ] Decided: keep it.')
  expect(withItemChecked('## Open questions\n\n- [ ] Other?', 'Decided: keep it.')).toBe('## Open questions\n\n- [ ] Other?')
  expect(withItemChecked('## Open questions\n\nNone', 'Decided: keep it.')).toBe('## Open questions\n\nNone')
  const fenced = '## Open questions\n\n```\n- [ ] Decided: keep it.\n```\n- [ ] Other?'
  expect(withItemChecked(fenced, 'Decided: keep it.')).toBe(fenced)
})

test('the date an answer is given, in ET', () => {
  // 03:30 UTC on Oct 18 is still Oct 17 in New York.
  expect(etDateOf(Date.UTC(2026, 9, 18, 3, 30))).toBe('2026-10-17')
  expect(etDateOf(Date.UTC(2026, 9, 18, 5, 0))).toBe('2026-10-18')
})

test('a question on several lines is kept on one, so it stays one item', () => {
  expect(openQuestionsIn(withQuestion('B', 'First line\nsecond line?')).open).toEqual(['First line second line?'])
})

// #1320: a line inside a fenced code block is code, never the heading, an item, or a heading that
// ends the section. The cases are the one set the filing gate is held to as well (L26).
test('fenced code blocks, on the cases the filing gate is held to too', () => {
  // The import is the array itself, so no case can be lost reading it; only an empty set could pass.
  expect(FENCE_FIXTURES.length).toBeGreaterThan(0)
  for (const f of FENCE_FIXTURES) expect({ name: f.name, ...openQuestionsIn(f.body) }).toEqual({ name: f.name, found: f.found, open: f.open })
})

test('a question is never written into, or matched against, a fenced block (#1320)', () => {
  // A fenced example of the heading is not the section: a real one is added after it.
  const example = ['B', '', '```md', '## Open questions', 'None', '```'].join('\n')
  expect(withQuestion(example, 'Keep it?')).toBe(`${example}\n\n## Open questions\n\n- [ ] Keep it?`)
  // None or an item of the same words inside a fence under the heading is code: left as it is.
  const fencedNone = ['B', '', '## Open questions', '', '```', 'None', '- [ ] Keep it?', '```'].join('\n')
  expect(withQuestion(fencedNone, 'Keep it?')).toBe(['B', '', '## Open questions', '', '- [ ] Keep it?', '', '```', 'None', '- [ ] Keep it?', '```'].join('\n'))
  // A body ending inside a block never closed has it closed first, so the item is read back, and
  // asking again adds nothing.
  const unclosed = 'B\n\n````\ncode'
  const added = withQuestion(unclosed, 'Keep it?')
  expect(added).toBe('B\n\n````\ncode\n````\n\n## Open questions\n\n- [ ] Keep it?')
  expect(openQuestionsIn(added)).toEqual({ found: true, open: ['Keep it?'] })
  expect(withQuestion(added, 'Keep it?')).toBe(added)
})
