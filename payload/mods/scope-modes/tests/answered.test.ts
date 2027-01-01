import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { answersIt, answersReader, asksNumbered, sameQuestion, tickedAnswers, type Accounts, type Asked } from '../hooks/answered.ts'
import { decisionComment, settledComment } from '../hooks/bedtime.ts'
import { asSettled } from '../hooks/mod-kit/openquestions.ts'

const DAY = Date.UTC(2026, 11, 18, 14, 0)
const asked = (over: Partial<Asked> = {}): Asked => ({ key: 'k', repo: 'o/r', issue: 3, text: 'Keep the limit at 5?', at: DAY, named: [{ repo: 'o/r', number: 3 }], ...over })

type Comment = { body: string; login?: string; association?: string; mine?: boolean }
const world = (o: { saved?: Record<string, string | { fails: string }>; unlisted?: string; unstatted?: string; issues?: Record<string, { state?: string; body?: string; author?: string; comments?: Comment[] } | { fails: string }>; accounts?: Accounts } = {}) => {
  const viewed: string[] = []
  const readNames: string[] = []
  let accountReads = 0
  const reader = answersReader({
    names: async () => {
      if (o.unlisted) throw new Error(o.unlisted)
      return Object.keys(o.saved ?? {})
    },
    has: async name => {
      if (o.unstatted) throw new Error(o.unstatted)
      return o.saved?.[name] !== undefined
    },
    read: async name => {
      readNames.push(name)
      const r = o.saved?.[name]
      if (typeof r !== 'string') throw new Error(r?.fails ?? 'ENOENT')
      return r
    },
    view: async item => {
      const on = `${item.repo}#${item.number}`
      viewed.push(on)
      const i = o.issues?.[on] ?? {}
      if ('fails' in i) return { unread: i.fails }
      return {
        stdout: JSON.stringify({
          state: i.state ?? 'OPEN',
          labels: [],
          body: i.body ?? '',
          url: `https://github.com/${item.repo}/issues/${item.number}`,
          author: { login: i.author ?? 'o' },
          comments: (i.comments ?? []).map(c => ({ body: c.body, author: { login: c.login ?? 'o' }, authorAssociation: c.association ?? 'NONE', viewerDidAuthor: c.mine ?? false })),
        }),
      }
    },
    accounts: async () => {
      accountReads++
      return o.accounts ?? { logins: ['dan', 'dan-at-work'] }
    },
  })
  return { ...reader, readNames, viewed, accountReads: () => accountReads }
}
const OPEN = { open: true, unchecked: [], unread: [] }
const record = (over: object = {}) => JSON.stringify({ repo: 'o/r', issue: 3, text: 'Keep the limit at 5?', answer: 'Yes', at: DAY, ...over })
const decided = (question: string, answer: string, date = '2026-12-18') => decisionComment(question, answer, date, 'morning')

describe('two wordings are one question only when their words are the same (#5399)', () => {
  test('case, spacing, markup, quote marks, closing punctuation, the issue in front and the choices after make no difference', () => {
    for (const other of ['keep the limit at 5', ' Keep  the\nlimit at `5`?', '**Keep the limit at 5?**', '"Keep the limit at 5?"', 'o/r#3: Keep the limit at 5?', 'Keep the limit at 5? (choices: Yes / No)'])
      expect([other, sameQuestion('Keep the limit at 5?', other)]).toEqual([other, true])
  })
  test('one other word, number, sign or name makes it another question', () => {
    for (const other of ['Keep the limit at 6?', 'Keep the limit at 5%?', 'Keep the limit at -5?', 'Keep no limit at 5?', 'Keep the limit?', 'Keep the limit at 5 and the cap?', 'Keep the limits at 5?', ''])
      expect([other, sameQuestion('Keep the limit at 5?', other)]).toEqual([other, false])
    expect(sameQuestion('', '')).toBe(false)
    expect(sameQuestion('Drop a.b?', 'Drop a.c?')).toBe(false)
  })
})

describe('a picker is a night question only where the words after its number are that question\'s (#5399)', () => {
  const night = (over: object = {}, repo: string | null = 'o/r') => ({ q: { text: 'Keep the limit at 5?', repo: 'o/r', issue: 7, cwd: null, ...over }, repo })
  test('the forms the morning block shows, and what a session adds after the words, are that question', () => {
    for (const words of [' Keep the limit at 5?', ': Keep the limit at 5?', '. keep the limit at `5`', ' o/r: Keep the limit at 5?', ' O/R #7: Keep the limit at 5?', ' o/r#7: Keep the limit at 5?', ' Keep the limit at 5? (noted with no choices)', ' Keep the limit at 5? (choices: Yes / No)', ' Keep the limit at 5?\n\nNo choices were noted with it.', ' Keep the limit at 5?\n\nRecommended: Keep it. It holds.'])
      expect([words, asksNumbered(words, night())]).toEqual([words, true])
    expect(asksNumbered(' /w/one: Keep the limit at 5?', night({ repo: null, issue: null, cwd: '/w/one' }))).toBe(true)
    expect(asksNumbered(' o/r: Keep the limit at 5?', night({ repo: null, issue: null, cwd: '/w/one' }))).toBe(true)
    expect(asksNumbered(' o/r #7: Keep the limit at 5? (HTTP 502 (twice)) (choices: Yes / No)', night({ unchecked: 'HTTP 502 (twice)' }))).toBe(true)
    expect(asksNumbered(' Drop the table?', night({ text: 'o/r#9: Drop the table?' }))).toBe(true)
  })
  test('other words, more words on the same line, another place or no words are not', () => {
    for (const words of ['', ' ', ' Move the import?', ' Keep the limit at 6?', ' Keep the limit at 5 and the cap?', ' Keep the limit at 5? And drop the cap?', ' a/b: Keep the limit at 5?', ' o/r #8: Keep the limit at 5?', ' o/r#8: Keep the limit at 5?', ' /w/two: Keep the limit at 5?', '.2 Keep the limit at 5?'])
      expect([words, asksNumbered(words, night())]).toEqual([words, false])
  })
})

describe('a saved answer is his to a question only where it was about the same place (#5399)', () => {
  const his = { repo: 'o/r', issue: 3, text: 'Keep the limit at 5?', answer: 'Yes', at: DAY, date: '2026-12-18' }
  test('the same issue settles it, and another issue or repository never does', () => {
    expect(answersIt(his, asked())).toBe(true)
    expect(answersIt({ ...his, repo: 'O/R' }, asked())).toBe(true)
    expect(answersIt({ ...his, issue: 4 }, asked())).toBe(false)
    expect(answersIt({ ...his, repo: 'o/s' }, asked())).toBe(false)
  })
  test('where only one of the two names an issue, only an answer given since the question was noted settles it', () => {
    const noIssue = asked({ issue: null, named: [] })
    expect(answersIt(his, noIssue)).toBe(true)
    expect(answersIt({ ...his, at: DAY - 1 }, noIssue)).toBe(false)
    expect(answersIt({ ...his, issue: null }, asked())).toBe(true)
    expect(answersIt({ ...his, issue: null, at: DAY - 1 }, asked())).toBe(false)
    expect(answersIt({ ...his, issue: null }, asked({ at: null }))).toBe(false)
    expect(answersIt({ ...his, repo: null, issue: null }, asked())).toBe(false)
  })
})

describe('a saved answer carries the day he gave it, never the time it was copied (#5399)', () => {
  const noIssue = asked({ issue: null, named: [] })
  const settles = async (over: object, q = noIssue) => 'his' in (await world({ saved: { 'a.json': record(over) } }).saved(q))
  test('one that holds only its day counts as given after a question noted on an earlier day, never one noted that same day', async () => {
    const dayOnly = { at: null, date: '2026-12-18', settled: 'answered in a comment' }
    expect(await settles(dayOnly, asked({ issue: null, named: [], at: DAY - 24 * 60 * 60_000 }))).toBe(true)
    expect(await settles(dayOnly)).toBe(false)
    expect(await world({ saved: { 'k.json': record(dayOnly) } }).saved(asked())).toMatchObject({ his: { date: '2026-12-18', at: null } })
  })
  test('one copied before its day was kept holds the time of the copy, so its day is unknown and it is never taken as given since', async () => {
    const copied = { at: DAY + 60_000, settled: 'answered in a comment' }
    expect(await settles(copied)).toBe(false)
    expect(await world({ saved: { 'k.json': record(copied) } }).saved(asked())).toMatchObject({ his: { answer: 'Yes', date: null, at: null } })
  })
})

describe('the record of a question itself is read before the folder of every answer (#5399)', () => {
  test('one of his is enough, and no other file is read', async () => {
    const w = world({ saved: { 'k.json': record(), 'a.json': record({ text: 'Rename it?' }), 'b.json': record({ text: 'Drop it?' }) } })
    expect(await w.saved(asked())).toMatchObject({ his: { answer: 'Yes', exact: true } })
    expect(w.readNames).toEqual(['k.json'])
  })
  test('the folder is listed once until it is asked to look again, and then only what is new is read', async () => {
    const saved: Record<string, string> = { 'a.json': record({ text: 'Rename it?' }) }
    const w = world({ saved })
    expect(await w.saved(asked())).toEqual(OPEN)
    saved['b.json'] = record({ text: 'keep the limit at 5' })
    expect(await w.saved(asked())).toEqual(OPEN)
    w.lookAgain()
    expect(await w.saved(asked())).toMatchObject({ his: { answer: 'Yes' } })
    expect(w.readNames).toEqual(['a.json', 'b.json'])
  })
  test('a record of a session, or one that could not be read, is read again when it looks again', async () => {
    const saved: Record<string, string | { fails: string }> = { 'k.json': record({ how: 'settled' }), 'a.json': { fails: 'EIO' } }
    const w = world({ saved })
    expect(await w.saved(asked())).toEqual({ bySession: 'settled', answer: 'Yes' })
    saved['k.json'] = record({ answer: 'No' })
    w.lookAgain()
    expect(await w.saved(asked())).toMatchObject({ his: { answer: 'No', exact: true } })
  })
  test('where whether it is there cannot be told, the folder is read', async () => {
    const w = world({ unstatted: 'EACCES', saved: { 'k.json': record() } })
    expect(await w.saved(asked())).toMatchObject({ his: { answer: 'Yes' } })
  })
})

describe('whether Dan has answered a question is read in one place (#5399)', () => {
  test('an answer any session saved is found by its issue and words, and GitHub is not asked', async () => {
    const w = world({ saved: { 'elsewhere.json': record({ text: 'keep the limit at `5`', by: 'another session' }) } })
    expect(await w.answered(asked())).toEqual({ his: { answer: 'Yes', date: '2026-12-18', at: DAY, how: 'saved', on: 'o/r#3' } })
    expect(w.viewed).toEqual([])
  })
  test('a decision posted on the issue is found, the latest where he changed his mind', async () => {
    const w = world({ issues: { 'o/r#3': { comments: [{ body: decided('Keep the limit at 5?', 'Yes', '2026-12-16') }, { body: decided('Keep the limit at 5?', 'No', '2026-12-18') }] } } })
    expect(await w.answered(asked())).toEqual({ his: { answer: 'No', date: '2026-12-18', how: 'posted', on: 'o/r#3' } })
  })
  test('where one answer is posted and another ticked, the newer is his, on whichever of the issues it names', async () => {
    const ticked = (answer: string, date: string) => `## Open questions\n\n- [x] Keep the limit at 5? (answered ${date} ET: ${answer})\n`
    const both = (tick: string, post: string) => world({ issues: { 'o/r#3': { body: ticked('No', tick), comments: [{ body: decided('Keep the limit at 5?', 'Yes', post) }] } } }).answered(asked())
    expect(await both('2026-12-18', '2026-12-16')).toEqual({ his: { answer: 'No', date: '2026-12-18', how: 'ticked', on: 'o/r#3' } })
    expect(await both('2026-12-16', '2026-12-18')).toMatchObject({ his: { answer: 'Yes', how: 'posted' } })
    expect(await both('2026-12-18', '2026-12-18')).toMatchObject({ his: { answer: 'Yes', how: 'posted' } })
    const w = world({ issues: { 'o/r#3': { comments: [{ body: decided('Keep the limit at 5?', 'Yes', '2026-12-16') }] }, 'o/r#4': { body: ticked('No', '2026-12-18') } } })
    expect(await w.answered(asked({ named: [{ repo: 'o/r', number: 3 }, { repo: 'o/r', number: 4 }] }))).toMatchObject({ his: { answer: 'No', on: 'o/r#4' } })
  })
  test('a question ticked with his answer in the Open questions is found', async () => {
    const w = world({ issues: { 'o/r#3': { body: '## Open questions\n\n- [x] Keep the limit at 5? (answered 2026-12-17 ET: Yes, for now (see #9))\n- [ ] Rename it?\n' } } })
    expect(await w.answered(asked())).toEqual({ his: { answer: 'Yes, for now (see #9)', date: '2026-12-17', how: 'ticked', on: 'o/r#3' } })
    expect(await w.answered(asked({ text: 'Rename it?' }))).toEqual(OPEN)
  })
  test('a near miss: of two questions on one issue only the one answered is settled, and the issue is read once', async () => {
    const w = world({
      saved: { 'a.json': record({ text: 'Keep the limit at 5 for guests?' }) },
      issues: { 'o/r#3': { body: '## Open questions\n\n- [x] Keep the limit at 50? (answered 2026-12-17 ET: Yes)\n', comments: [{ body: decided('Keep the limit at 5 for members?', 'Yes') }] } },
    })
    expect(await w.answered(asked())).toEqual(OPEN)
    expect(await w.answered(asked({ text: 'Keep the limit at 5 for members?' }))).toMatchObject({ his: { answer: 'Yes', how: 'posted' } })
    expect(await w.answered(asked({ text: 'Keep the limit at 50?' }))).toMatchObject({ his: { how: 'ticked' } })
    expect(w.viewed).toEqual(['o/r#3'])
  })
  test('only an account of his own counts: the repository owner, one signed in on this Mac, never another collaborator or a stranger', async () => {
    const by = (c: Omit<Comment, 'body'>) => world({ issues: { 'o/r#3': { comments: [{ body: decided('Keep the limit at 5?', 'Yes'), ...c }] } } }).answered(asked())
    for (const c of [{ login: 'o' }, { login: 'boss', association: 'OWNER' }, { login: 'Dan-at-work', association: 'COLLABORATOR' }, { login: 'someone', mine: true }]) expect([c, 'his' in (await by(c))]).toEqual([c, true])
    for (const c of [{ login: 'stranger' }, { login: 'teammate', association: 'MEMBER' }, { login: 'helper', association: 'COLLABORATOR' }, { login: '' }]) expect([c, await by(c)]).toEqual([c, OPEN])
  })
  test('a ticked question on an issue somebody else wrote does not count', async () => {
    const body = '## Open questions\n\n- [x] Keep the limit at 5? (answered 2026-12-17 ET: Yes)\n'
    expect(await world({ issues: { 'o/r#3': { body, author: 'stranger' } } }).answered(asked())).toEqual(OPEN)
    expect(await world({ issues: { 'o/r#3': { body, author: 'dan' } } }).answered(asked())).toMatchObject({ his: { how: 'ticked' } })
  })
  test('what a session settled for itself is never taken for his answer to the same words elsewhere', async () => {
    const saved = { 'a.json': record({ how: 'settled' }) }
    const issues = { 'o/r#3': { body: `## Open questions\n\n- [x] Keep the limit at 5? (answered 2026-12-17 ET: ${asSettled('Yes')})\n`, comments: [{ body: settledComment('Keep the limit at 5?', 'Yes', '2026-12-18') }] } }
    expect(await world({ saved, issues }).answered(asked())).toEqual(OPEN)
    expect(await world({ saved: { 'k.json': record({ how: 'settled' }) }, issues }).answered(asked())).toEqual({ bySession: 'settled', answer: 'Yes' })
  })
  test('a comment that only mentions a decision, or holds one after other words, is none', async () => {
    const comments = [{ body: `As he said:\n${decided('Keep the limit at 5?', 'Yes')}` }, { body: 'Dan answered "Keep the limit at 5?" with yes.' }]
    expect(await world({ issues: { 'o/r#3': { comments } } }).answered(asked())).toEqual(OPEN)
  })
})

describe('a check that could not be made leaves the question open and says so (#5399)', () => {
  test('GitHub, the folder of saved answers, one saved answer and the accounts, each said as itself', async () => {
    expect(await world({ issues: { 'o/r#3': { fails: 'HTTP 502' } } }).answered(asked())).toEqual({ ...OPEN, unread: [{ on: 'o/r#3', why: 'HTTP 502' }] })
    expect(await world({ unlisted: 'EACCES' }).answered(asked())).toEqual({ ...OPEN, unchecked: ['whether Dan answered it already could not be checked in the saved answers (EACCES)'] })
    expect(await world({ saved: { 'a.json': { fails: 'EIO' }, 'b.json': 'not json' } }).answered(asked())).toEqual({ ...OPEN, unchecked: ['whether Dan answered it already could not be checked in 2 saved answers that could not be read'] })
    const w = world({ accounts: { unread: 'gh is not logged in' }, issues: { 'o/r#3': { comments: [{ body: decided('Keep the limit at 5?', 'Yes'), login: 'helper' }] } } })
    expect(await w.answered(asked())).toEqual({ ...OPEN, unchecked: ["o/r#3 holds an answer to it by helper, and whether that is one of Dan's accounts could not be checked (gh is not logged in)"] })
    expect(await w.answered(asked({ text: 'Rename it?' }))).toEqual(OPEN)
  })
  test('an answer found settles it whatever else could not be read', async () => {
    const w = world({ saved: { 'a.json': { fails: 'EIO' } }, issues: { 'o/r#2': { fails: 'HTTP 502' }, 'o/r#3': { comments: [{ body: decided('Keep the limit at 5?', 'Yes') }] } } })
    expect(await w.answered(asked({ named: [{ repo: 'o/r', number: 2 }, { repo: 'o/r', number: 3 }] }))).toMatchObject({ his: { answer: 'Yes' } })
  })
  test('the accounts are read once, and only where an answer by an unknown account is found', async () => {
    const w = world({ issues: { 'o/r#3': { comments: [{ body: decided('A?', 'Yes'), login: 'dan' }, { body: decided('B?', 'No'), login: 'dan' }] } } })
    expect(await w.answered(asked({ text: 'A?' }))).toMatchObject({ his: { answer: 'Yes' } })
    expect(await w.answered(asked({ text: 'B?' }))).toMatchObject({ his: { answer: 'No' } })
    expect(w.accountReads()).toBe(1)
    const own = world({ issues: { 'o/r#3': { comments: [{ body: decided('A?', 'Yes') }, { body: 'a remark', login: 'stranger' }] } } })
    await own.answered(asked({ text: 'A?' }))
    expect(own.accountReads()).toBe(0)
  })
  test('ticked answers are read past code and open items of the same words', () => {
    expect(tickedAnswers('## Open questions\n\n- [ ] A? (answered 2026-12-01 ET: No)\n- [x] A? (answered 2026-12-02 ET: Yes)\n```\n- [x] B? (answered 2026-12-02 ET: Yes)\n```\n- [x] C, decided without him\n')).toEqual([{ question: 'A?', date: '2026-12-02', answer: 'Yes' }])
  })
})
