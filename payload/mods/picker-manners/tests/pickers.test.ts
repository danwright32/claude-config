import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { NEEDS, asksQuiet, heldToReadable, issuesNamedIn, needsFault, owedLeftOff, ownRepoIssues, refusal, unreadRefusal, withoutNeeds, writtenOnIssue } from '../hooks/pickers.ts'

const RETENTION = {
  question: "How long should the registry keep a closed session's record?",
  header: 'Retention',
  multiSelect: false,
  options: [{ label: '7 days' }, { label: '30 days' }],
}

describe('refusal', () => {
  const ok = { quiet: false, source: undefined }
  test('one question per call (CLAUDE.md): two or more are refused, and so is none', () => {
    expect(refusal([RETENTION, RETENTION], ok)).toBe('Ask one question per call: Dan answers pickers one at a time.')
    expect(refusal([], ok)).toBe('Ask one question per call: Dan answers pickers one at a time.')
    expect(refusal([RETENTION], ok)).toBeUndefined()
  })
  test('the morning picker scope modes built is the one call that may hold up to four questions, and any other call of more than one is refused as before (#4561)', () => {
    const morning = { ...ok, morning: true }
    for (const n of [1, 2, 3, 4]) expect(refusal(Array.from({ length: n }, () => RETENTION), morning)).toBeUndefined()
    expect(refusal(Array.from({ length: 5 }, () => RETENTION), morning)).toBe('Ask one question per call: Dan answers pickers one at a time.')
    expect(refusal([], morning)).toBe('Ask one question per call: Dan answers pickers one at a time.')
    expect(refusal([RETENTION, RETENTION], { ...ok, morning: false })).toBe('Ask one question per call: Dan answers pickers one at a time.')
  })
  test('a next issue offer while Dan has turned them off is refused, naming how they come back', () => {
    expect(refusal([RETENTION], { quiet: true, source: 'next-issue' })).toBe(
      'Dan turned off next issue pickers for this session (/pickers on brings them back). Give the suggestions as a plain list instead.',
    )
    expect(refusal([RETENTION], { quiet: true, source: 'issue-review' })).toBeUndefined()
    expect(refusal([RETENTION], { quiet: false, source: 'next-issue' })).toBeUndefined()
  })
})

describe('needsFault', () => {
  const asks = (line: string) => [{ ...RETENTION, question: `${RETENTION.question}\n\n${line}` }]
  const STATED = asks('Needs you: only you know how long the team looks back.')
  test('a question that says why it needs Dan, in one of the ways it can, is asked', () => {
    for (const needs of Object.keys(NEEDS)) expect(needsFault(STATED, { needs })).toBeUndefined()
  })
  test('a question with no reason is refused, told to decide what can be undone and how to ask what cannot', () => {
    const why = needsFault([RETENTION], undefined)
    expect(why).toContain('take the one you recommend')
    expect(why).toContain('"Decided for you"')
    expect(why).toContain('"Needs you: "')
    for (const needs of Object.keys(NEEDS)) expect(why).toContain(`"${needs}"`)
  })
  test('a reason of no known kind is refused, one named after a member every object has included', () => {
    for (const needs of ['because', '', 3, undefined, 'toString', 'constructor']) expect(needsFault(STATED, { needs })).toContain('"needs"')
  })
  test('a reason Dan would not read, or that says next to nothing, is refused', () => {
    expect(needsFault([RETENTION], { needs: 'only-dan-knows' })).toContain('"Needs you: "')
    for (const line of ['Needs you:', 'Needs you: yes', 'Needs you: your call here', 'This needs you: only you know how long the team looks back.'])
      expect(needsFault(asks(line), { needs: 'only-dan-knows' })).toContain('"Needs you: "')
  })
  test("a picker a guard or a standing rule words is asked under that guard's or rule's own source", () => {
    for (const source of ['bigger-is-better:o1', 'bigger-is-better-owed:r1', 'design-round-guard:7', 'area-check:h1', 'durable-lesson', 'ask-before-saving:s1', 'lesson-merge', 'check-edit-merge', 'db-apply', 'next-issue', 'issue-review', 'merge-quiz'])
      expect(needsFault([RETENTION], { source })).toBeUndefined()
  })
  test('a source of no guard or rule exempts nothing, one that only starts like one included', () => {
    for (const source of ['my-question', 'session-reflection', 'next-issues', 'db-applying:1', 'next-issue:zzz', 'issue-review:x', 'area-check', 'bigger-is-better:']) expect(needsFault([RETENTION], { source })).toContain('Nothing was asked')
  })
  test('the reason is left out of what is written onto an issue', () => {
    expect(withoutNeeds(STATED[0]?.question ?? '')).toBe(RETENTION.question)
    expect(withoutNeeds(RETENTION.question)).toBe(RETENTION.question)
  })
})

// #3321: the one rule of which pickers this mod writes onto an issue, read by the count of past
// pickers (tools/picker-check-count.ts), so the number is the code's own (L107). The hook refuses
// by heldToReadable, which adds an owed question that names an issue.
describe('writtenOnIssue', () => {
  test('a question naming an issue is written onto it, by either spelling', () => {
    expect(writtenOnIssue('Keep the old flag for issue #12?', undefined)).toBe(true)
    expect(writtenOnIssue('o/r#7: Keep the old flag?', 'issue-review')).toBe(true)
    expect(issuesNamedIn('o/r#7 and issue #12')).toEqual(['o/r#7', 'issue #12'])
  })
  test('one naming no issue, or none at all, is not', () => {
    expect(writtenOnIssue('Keep the old flag?', undefined)).toBe(false)
    expect(writtenOnIssue('', undefined)).toBe(false)
  })
  test("the design round guard's own picker is the guard's to record, never written here", () => {
    expect(writtenOnIssue('Settled for issue #12?', 'design-round-guard:abc')).toBe(false)
    expect(writtenOnIssue('Settled for issue #12?', 'design-settled')).toBe(false)
  })
  test("a question in the guard's words asked without its source is written nowhere (#2253)", () => {
    expect(writtenOnIssue('Skip design rounds for issue #12?', undefined)).toBe(false)
    expect(writtenOnIssue('Skip design rounds for issue #12?', 'issue-review')).toBe(false)
  })
})

describe('unreadRefusal', () => {
  test('it leads with what is at fault, names the issue, and says what to change', () => {
    const said = unreadRefusal({ what: 'The question', fault: 'it holds a link' }, 'Keep the flag for issue #12 and o/r#7?')
    expect(said.startsWith('The question would not reach Dan as written: it holds a link.')).toBe(true)
    expect(said).toContain("o/r#7's, issue #12's Open questions")
    expect(said).toContain('Ask it again in plain words without what is at fault.')
  })
  test('one too long or too tall is told to be asked shorter, never to drop what is at fault', () => {
    for (const fault of ['it is 1800 UTF-16 code units, and the dialog shows text whole only up to 1500', 'it takes 30 rows in a window 76 columns wide, and text is asked only up to 20 rows']) {
      const said = unreadRefusal({ what: 'The question', fault }, 'Keep the flag for issue #12?')
      expect(said).toContain('Ask it again shorter')
      expect(said).not.toContain('without what is at fault')
    }
  })
})

// #4375: a question the bigger is better guard owes Dan is recorded by the guard alone, so it is
// written onto no issue, and is still held to words he could read whole where it names one.
describe('a question the bigger is better guard owes', () => {
  const OWED = 'bigger-is-better-owed:q1'
  test('is written onto no issue, whatever it names', () => {
    expect(writtenOnIssue('Switch it back for issue #12?', OWED)).toBe(false)
    expect(writtenOnIssue('Switch it back for o/r#7?', OWED)).toBe(false)
    // The same words under a source that only looks like it are any other picker.
    expect(writtenOnIssue('Switch it back for issue #12?', 'bigger-is-better-owed')).toBe(true)
    expect(writtenOnIssue('Switch it back for issue #12?', 'xbigger-is-better-owed:q1')).toBe(true)
  })
  test('is held to words Dan could read whole where it names an issue, as every picker written onto one is', () => {
    expect(heldToReadable('Switch it back for issue #12?', OWED)).toBe(true)
    expect(heldToReadable('Switch it back?', OWED)).toBe(false)
    expect(heldToReadable('', OWED)).toBe(false)
    expect(heldToReadable('Keep the old flag for issue #12?', undefined)).toBe(true)
    expect(heldToReadable('Keep the old flag?', undefined)).toBe(false)
    expect(heldToReadable('Settled for issue #12?', 'design-round-guard:abc')).toBe(false)
    expect(heldToReadable('Skip design rounds for issue #12?', undefined)).toBe(false)
  })
  test('is said to be left off each issue it names, in one line for Dan and the session', () => {
    expect(owedLeftOff(['o/r#7', 'issue #12'])).toBe(
      "Picker manners did not add this question to o/r#7's, issue #12's Open questions: a question the bigger is better guard asks is recorded by the guard alone, and nothing of it is written onto an issue.",
    )
  })
  test('is refused, where he could not read it whole, in words that claim no write onto an issue', () => {
    const tall = 'it takes 30 rows in a window 76 columns wide, and text is asked only up to 20 rows'
    const said = unreadRefusal({ what: 'The question', fault: tall }, 'Switch it back for issue #12?', OWED)
    expect(said.startsWith(`The question would not reach Dan as written: ${tall}.`)).toBe(true)
    expect(said).not.toContain('is written onto')
    expect(said).toContain('so nothing was asked and nothing is recorded')
    expect(said).toContain("only the guard's own wording is asked")
    // Any other picker is told what was told before.
    expect(unreadRefusal({ what: 'The question', fault: tall }, 'Keep the flag for issue #12?', 'next-issue')).toBe(unreadRefusal({ what: 'The question', fault: tall }, 'Keep the flag for issue #12?'))
    expect(unreadRefusal({ what: 'The question', fault: tall }, 'Keep the flag for issue #12?')).toContain("is written onto issue #12's Open questions as settled by him")
  })
})

describe('asksQuiet', () => {
  test('"no next issue" and "just give me the list" turn next issue pickers off', () => {
    expect(asksQuiet('No next issue please')).toBe(true)
    expect(asksQuiet('just give me the list')).toBe(true)
    expect(asksQuiet('Just give me the list.')).toBe(true)
  })
  test('ordinary messages do not', () => {
    expect(asksQuiet('give me the next issue')).toBe(false)
    expect(asksQuiet('list the files')).toBe(false)
  })
})

// #4178: the bigger is better guard's picker goes onto an issue only in the session's own repository.
describe('ownRepoIssues', () => {
  test("an issue named in the session's own repository is written, by owner/name#N in any case and by issue #N", () => {
    expect(ownRepoIssues('For o/r#7 and issue #8, which version?', 'o/r')).toEqual({ write: [{ repo: 'o/r', issue: 7 }, { repo: 'o/r', issue: 8 }], left: [] })
    expect(ownRepoIssues('For O/R#7, which version?', 'o/r')).toEqual({ write: [{ repo: 'O/R', issue: 7 }], left: [] })
  })
  test('an issue named in any other repository is left, and said as it was written', () => {
    expect(ownRepoIssues('For x/y#9 and o/r#7, which version?', 'o/r')).toEqual({ write: [{ repo: 'o/r', issue: 7 }], left: ['x/y#9'] })
    expect(ownRepoIssues('For o/rr#7 and oo/r#7, which version?', 'o/r')).toEqual({ write: [], left: ['o/rr#7', 'oo/r#7'] })
  })
  test("with the session's repository not known every issue named is left, the session's own way of naming one included", () => {
    expect(ownRepoIssues('For o/r#7 and issue #8, which version?', null)).toEqual({ write: [], left: ['o/r#7', 'issue #8'] })
  })
  test('a question naming no issue writes and leaves nothing', () => {
    expect(ownRepoIssues('Which version of this job?', 'o/r')).toEqual({ write: [], left: [] })
    expect(ownRepoIssues('Merge PR #31?', null)).toEqual({ write: [], left: [] })
  })
})
