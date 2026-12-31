import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import type { On } from 'claude-code'
import { answerKey, decisionComment, GO_TO_SLEEP } from '../hooks/bedtime.ts'
import { asleepRecord, closingChecks, command, CURRENT, MIN, type Opts, type Session, SLEEP, start, T0, type $T, withDeps, wokeElsewhere, world } from './engine-harness.tsx'
import { answeredAt, asked3018, ctxOf, EARLIER, IN_LEDGER, LISTS_PATH, listsFile, morningOf, offeredLedger } from './register-shared.ts'

const GENERATION = `${T0 - 5 * MIN}-s9`
const NOTES = `${SLEEP}/notes/${GENERATION}.jsonl`
const NEEDS = `${SLEEP}/notes/${GENERATION}.needs.json`
const NIGHT_REPORT = `${SLEEP}/notes/${GENERATION}.report.md`
const OFFERED = `${SLEEP}/offered/${GENERATION}/`
const TOOL = 'mcp__scope-modes__morning_picker'
const noted = (n: Record<string, unknown>) => JSON.stringify({ v: 1, generation: GENERATION, at: T0 - MIN, kind: 'question', by: 's1', ...n })
const LIMIT = 'Keep the limit at 5?'
const COLOR = 'Keep the color blue?'
const about = (text: string, n: Record<string, unknown> = {}) => noted({ repo: 'o/r', issue: 7, text, options: ['Keep it', 'Drop it'], ...n })
const night = (notes: readonly string[], files: Record<string, string> = {}) => ({ [CURRENT]: asleepRecord({ generation: GENERATION, workers: ['s1'] }), [NOTES]: `${notes.join('\n')}\n`, ...files })
const earlierNight = (w: { prompts: string[] }) => w.prompts.filter(p => p.includes('from an earlier night'))
const saved = (r: Record<string, unknown> = {}) => JSON.stringify({ repo: 'o/r', issue: 7, text: LIMIT, answer: 'Keep it', at: T0 - MIN, by: 's2', ...r })
const decided = (question: string, by: Record<string, unknown> = { authorAssociation: 'OWNER' }) => ({ body: decisionComment(question, 'Keep it', '1969-12-30', 'morning'), ...by })
const wakeUp = async ($: unknown, on: On, o: Opts) => {
  const { w, clock } = world(on, o)
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  return { w, clock, m: morningOf(w)[0] as string }
}
const rowsOf = (m: string, group: number) => m.split('\n').filter(l => new RegExp(`^${group}\\.\\d+ `).test(l))
const issueReads = (w: { runs: string[][] }, n: number) => w.runs.filter(r => r[0] === 'gh' && r[1] === 'issue' && r[2] === 'view' && r[3] === String(n) && r.some(x => x.includes('comments'))).length
type Picker = { questions: { question: string; options: { label: string }[] }[]; metadata: { source: string } }
const callTool = async ($: unknown, input: Record<string, unknown>, id: string) => (await ($ as $T).tool.call({ tool: TOOL, tool_use_id: id, ...input } as never)) as { deny?: string; result?: string }
const pickerIn = (text = ''): Picker => {
  const line = text.split('\n').find(l => l.includes('exactly this input:')) ?? ''
  return JSON.parse(line.slice(line.indexOf('exactly this input:') + 'exactly this input:'.length))
}
const askWith = async ($: unknown, input: unknown, id: string) => (await ($ as $T).tool.call({ tool: 'AskUserQuestion', tool_use_id: id, ...(input as object) } as never)) as { deny?: string; context?: string[] }
const alone = (n: string, text: string) => ({ questions: [{ question: `${n} ${text}`, header: 'Pick', multiSelect: false, options: ['Keep it', 'Drop it'].map(label => ({ label, description: 'x' })) }] })
const tick = (n: string, says: string) => ({ n, kind: 'look', says, recommend: true, needs: 'design', yes: 'Keep it', no: 'Drop it' })

test("a question any session has Dan's answer to is named at wake and not asked, while the other question on that issue still is, and GitHub is read once for it (#5399)", withDeps, async ($, on) => {
  const { w, m } = await wakeUp($, on, { files: night([about('keep the limit at `5`'), about(COLOR)], { [`${SLEEP}/answered/elsewhere.json`]: saved() }) })
  expect(rowsOf(m, 3)).toEqual([expect.stringContaining(COLOR)])
  expect(rowsOf(m, 11)).toEqual(['11.1 keep the limit at `5`: not asked, since Dan already answered it on 1969-12-31 (ET): "Keep it" (about o/r#7)'])
  expect(issueReads(w, 7)).toBe(1)
})

for (const { name, on: where, by } of [
  { name: "a decision comment by the repository's owner", on: 'posted on', by: { authorAssociation: 'OWNER' } },
  { name: 'a decision comment by another account signed in on this Mac', on: 'posted on', by: { authorAssociation: 'COLLABORATOR', author: { login: 'dan-two' } } },
])
  test(`${name} settles its question at wake, and no other (#5399)`, withDeps, async ($, on) => {
    const { m } = await wakeUp($, on, { githubRepos: { default: ['o/r'], 'dan-two': ['o/r'] }, issueComments: { 7: [decided(LIMIT, by)] }, files: night([about(LIMIT), about(COLOR)]) })
    expect(rowsOf(m, 3)).toEqual([expect.stringContaining(COLOR)])
    expect(rowsOf(m, 11)).toEqual([`11.1 ${LIMIT}: not asked, since Dan already answered it on 1969-12-30 (ET): "Keep it" (${where} o/r#7)`])
  })

test('a question ticked with his answer in the Open questions of its issue is not asked at wake (#5399)', withDeps, async ($, on) => {
  const { m } = await wakeUp($, on, { issueBodies: { 7: `The issue.\n\n## Open questions\n\n- [x] ${LIMIT} (answered 1969-12-30 ET: Keep it)\n- [ ] ${COLOR}\n` }, files: night([about(LIMIT), about(COLOR)]) })
  expect(rowsOf(m, 3)).toEqual([expect.stringContaining(COLOR)])
  expect(rowsOf(m, 11).join()).toContain('(ticked on o/r#7)')
})

test('a question ticked with an answer in an issue somebody else wrote is still asked at wake (#5399)', withDeps, async ($, on) => {
  const issueBodies = { 7: `The issue.\n\n## Open questions\n\n- [x] ${LIMIT} (answered 1969-12-30 ET: Keep it)\n` }
  const { m } = await wakeUp($, on, { githubRepos: { default: ['o/r'], 'dan-two': ['o/r'] }, issueBodies, issueAuthors: { 7: 'someone-else' }, files: night([about(LIMIT)]) })
  expect(rowsOf(m, 3)).toEqual([expect.stringContaining(LIMIT)])
  expect(rowsOf(m, 11)).toEqual([])
})

test('a decision comment by anyone else settles nothing: another collaborator, a member or a stranger (#5399)',withDeps, async ($, on) => {
  const others = ['COLLABORATOR', 'MEMBER', 'NONE'].map(authorAssociation => decided(LIMIT, { authorAssociation, author: { login: 'someone-else' } }))
  const { m } = await wakeUp($, on, { githubRepos: { default: ['o/r'], 'dan-two': ['o/r'] }, issueComments: { 7: others }, files: night([about(LIMIT)]) })
  expect(rowsOf(m, 3)).toEqual([expect.stringContaining(LIMIT)])
  expect(rowsOf(m, 11)).toEqual([])
})

test('a question whose issue GitHub would not answer for is asked at wake, saying the check could not be made (#5399)', withDeps, async ($, on) => {
  const { m } = await wakeUp($, on, { issueViewFails: 'HTTP 502', files: night([about(LIMIT)]) })
  expect(rowsOf(m, 3)).toEqual([expect.stringMatching(/Keep the limit at 5\?.*\(whether o\/r#7 is still open or answered already could not be checked with GitHub: HTTP 502\)/)])
})

test("a picker about to open on a question answered since is stopped, says so on Dan's screen, and closes the row (#5399)", withDeps, async ($, on) => {
  const { w, m } = await wakeUp($, on, { files: night([about(LIMIT)]) })
  expect(rowsOf(m, 3)).toHaveLength(1)
  w.files[`${SLEEP}/answered/elsewhere.json`] = saved({ at: T0 + MIN })
  const r = await askWith($, alone('3.1', LIMIT), 'q1')
  expect(r.deny).toContain(`3.1 ("${LIMIT}") is not asked, since Dan already answered it on`)
  expect(r.deny).toContain('"Keep it"')
  expect(w.asked).toEqual([])
  expect(w.drawn.filter(l => l.startsWith('3.1 ('))).toHaveLength(1)
  expect((await callTool($, { rows: [], alone: ['3.1'] }, 'm1')).deny).toContain('which is no question noted overnight still to ask')
})

test('a built picker about to open drops the row answered since and hands over a picker of the rest (#5399)', withDeps, async ($, on) => {
  const { w } = await wakeUp($, on, { pickerAnswers: {}, files: night([about(LIMIT), about(COLOR)]) })
  const built = pickerIn((await callTool($, { rows: [tick('3.1', 'Whether to keep the limit'), tick('3.2', 'Whether to keep the color')] }, 'm1')).result)
  w.o.issueComments = { 7: [decided(LIMIT)] }
  const r = await askWith($, built, 'q1')
  expect(r.deny).toContain('posted on o/r#7')
  expect(w.asked).toEqual([])
  const next = pickerIn(r.deny)
  expect(JSON.stringify(next.questions)).toContain('3.2 Whether to keep the color')
  expect(JSON.stringify(next.questions)).not.toContain('3.1')
  expect((await askWith($, next, 'q2')).deny).toBeUndefined()
  expect(w.asked).toHaveLength(1)
})

test('a picker about to open on a question GitHub cannot be asked about is asked, and says so on screen (#5399)', withDeps, async ($, on) => {
  const { w } = await wakeUp($, on, { files: night([about(LIMIT)]) })
  w.o.issueViewFails = 'HTTP 502'
  expect((await askWith($, alone('3.1', LIMIT), 'q1')).deny).toBeUndefined()
  expect(w.asked).toHaveLength(1)
  expect(w.drawn.join('\n')).toContain("3.1 is asked, though you may have answered it already: whether o/r#7 holds Dan's answer already could not be checked with GitHub: HTTP 502.")
})

test('/sleep names a question he answered under another session and does not ask it, and asks the other on that issue, with one read of the issue (#5399)', withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: listsFile([{ repo: 'o/r', mergeDeploys: false }]), [`${SLEEP}/answered/elsewhere.json`]: saved({ text: 'keep the limit at **5**' }) },
    githubRepos: { default: ['o/r'] },
    issueBodies: { 7: `The issue.\n\n## Open questions\n\n- [ ] ${LIMIT} (choices: Keep it / Drop it)\n- [ ] ${COLOR} (choices: Keep it / Drop it)\n` },
    issueAnswers: { [`o/r#7: ${COLOR}`]: 'Drop it' },
  })
  await start($ as never, clock)
  const r = (await command($ as never, 'sleep')) as { text: string }
  expect(w.asked).toEqual([`o/r#7: ${COLOR}`])
  expect(r.text).toContain(`Not asked again, since you already answered it: o/r#7, "${LIMIT}" (answered 1969-12-31: Keep it), now checked off in its Open questions.`)
  expect(w.edits[0]?.body).toContain(`- [x] ${LIMIT} (answered 1969-12-31 ET: Keep it)`)
  expect(JSON.parse(w.files[`${SLEEP}/answered/${answerKey('o/r', 7, LIMIT)}.json`] as string)).toMatchObject({ answer: 'Keep it', at: T0 - MIN, date: '1969-12-31' })
  expect(issueReads(w, 7)).toBe(1)
})

const TWO_OPEN = `The issue.\n\n## Open questions\n\n- [ ] ${LIMIT} (choices: Keep it / Drop it)\n- [ ] ${COLOR} (choices: Keep it / Drop it)\n`
const answeredWhileAsking = async ($: unknown, on: On, o: Opts = {}) => {
  let answerFirst: (a: string) => void = () => undefined
  const first = new Promise<string>(resolve => (answerFirst = resolve))
  const { w, clock } = world(on, { ...GOAL_REPO, issueBodies: { 7: TWO_OPEN }, issueAnswers: { [`o/r#7: ${LIMIT}`]: first,[`o/r#7: ${COLOR}`]: 'Drop it' }, ...o })
  await start($ as never, clock)
  const asking = command($ as never, 'sleep')
  await clock.advance(MIN)
  w.files[`${SLEEP}/answered/elsewhere.json`] = saved({ text: COLOR })
  answerFirst('Drop it')
  const r = (await asking) as { text: string }
  expect(w.asked).toEqual([`o/r#7: ${LIMIT}`])
  const said = w.appended.map(a => JSON.parse(a.line) as { kind: string; text?: string }).filter(n => n.kind === 'finding').map(n => n.text)
  return { w, r, said }
}

test('a line answered elsewhere while the bedtime round asks another is checked off with that answer, and the summary and the report say so (#5399)', withDeps, async ($, on) => {
  const { w, r, said } = await answeredWhileAsking($, on)
  expect(w.edits.at(-1)?.body).toContain(`- [x] ${COLOR} (answered 1969-12-31 ET: Keep it)`)
  const line = `Not asked again, since you already answered it: o/r#7, "${COLOR}" (answered 1969-12-31: Keep it), now checked off in its Open questions.`
  expect(r.text).toContain(line)
  expect(said).toEqual([line])
})

test('a line answered elsewhere while the bedtime round asks another, whose check off fails, is said to be still open on its issue (#5399)', withDeps, async ($, on) => {
  const { r, said } = await answeredWhileAsking($, on, { editFails: 'HTTP 502' })
  const line = `Not asked, since you already answered it, but it could not be checked off in its Open questions (HTTP 502), so the issue still shows it open: o/r#7, "${COLOR}" (answered 1969-12-31: Keep it).`
  expect(r.text).toContain(line)
  expect(said).toEqual([expect.stringContaining(line)])
})

test('the summary counts as asked though they may have been answered only the questions put to him, never one on a closed issue, one left unasked or one refused (#5399)', withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    ...GOAL_REPO,
    files: {
      ...GOAL_REPO.files,
      [`${SLEEP}/answered/broken.json`]: 'not json',
      [NOTES]: `${[about(LIMIT), about(COLOR, { issue: 8 }), about('Which copy?', { issue: 9, options: [] }), about('Rename the parser?', { issue: 10 })].join('\n')}\n`,
    },
    gh: { pr: null, issues: { 8: 'CLOSED' } },
    issueAnswers: { [`o/r#7: ${LIMIT}`]: GO_TO_SLEEP, [`o/r#10: Rename the parser?`]: GO_TO_SLEEP },
  })
  await start($ as never, clock)
  const r = (await command($ as never, 'sleep')) as { text: string }
  expect(w.asked).toHaveLength(1)
  expect(r.text).toContain('One question is asked though it may have been answered: whether Dan answered it already could not be checked in 1 saved answer that could not be read.')
  expect(r.text).not.toContain('questions are asked though')
})

const LIMIT_RECORD = `${SLEEP}/answered/${answerKey('o/r', 7, LIMIT)}.json`
const OPEN_LIMIT = `The issue.\n\n## Open questions\n\n- [ ] ${LIMIT} (choices: Keep it / Drop it)\n`
const GOAL_REPO = { githubRepos: { default: ['o/r'] }, files: { [LISTS_PATH]: listsFile([{ repo: 'o/r', mergeDeploys: false }]) } }

test('the record kept of a decision comment holds the day of the comment, never the time of the copy (#5399)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...GOAL_REPO, issueBodies: { 7: OPEN_LIMIT }, issueComments: { 7: [decided(LIMIT)] } })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(JSON.parse(w.files[LIMIT_RECORD] as string)).toMatchObject({ answer: 'Keep it', at: null, date: '1969-12-30' })
})

test('a line that records its own decision is kept with no day, since none is known (#5399)', withDeps, async ($, on) => {
  const line = 'Decided: keep the limit at 5.'
  const { w, clock } = world(on, { ...GOAL_REPO, issueBodies: { 7: `The issue.\n\n## Open questions\n\n- [ ] ${line}\n` } })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  const kept = Object.entries(w.files).filter(([f]) => f.startsWith(`${SLEEP}/answered/`)).map(([, text]) => JSON.parse(text as string))
  expect(kept).toEqual([expect.objectContaining({ settled: 'decided in its line', at: null, date: null })])
})

test('a decision the line itself records is checked off as it stands, never marked as settled by a session, and a failed check off names it as a decision (#5399)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...GOAL_REPO, files: { ...GOAL_REPO.files, [LIMIT_RECORD]: saved({ settled: 'decided in its line', at: null, date: null }) }, issueBodies: { 7: OPEN_LIMIT }, editFails: 'HTTP 403' })
  await start($ as never, clock)
  const r = (await command($ as never, 'sleep')) as { text: string }
  expect(w.asked).toEqual([])
  expect(r.text).toContain(`The decision recorded in the line on o/r#7, "${LIMIT}", stands but its Open questions still shows it open, and checking it off failed again (HTTP 403); it is not asked again.`)
  await command($ as never, 'wake')
  w.o.editFails = undefined
  await command($ as never, 'sleep')
  expect(w.edits.map(x => x.body)).toEqual([OPEN_LIMIT.replace('- [ ]', '- [x]')])
})

test('an answer kept with the time of its copy is checked off with no day, never with today (#5399)',withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...GOAL_REPO, files: { ...GOAL_REPO.files, [LIMIT_RECORD]: saved({ settled: 'answered in a comment' }) }, issueBodies: { 7: OPEN_LIMIT } })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(w.asked).toEqual([])
  expect(w.o.issueBodies?.[7]).toContain(`- [x] ${LIMIT}`)
  expect(w.o.issueBodies?.[7]).not.toContain('(answered')
})

test("an earlier night's question answered since under other words' marks is named, not offered (#5399)", withDeps, async ($, on) => {
  const notes = [asked3018({ repo: 'exampleco/ledger', issue: 41, text: 'Round totals up?' }), asked3018({ repo: 'exampleco/ledger', issue: 41, text: 'Round taxes up?' })]
  const { w, clock } = world(on, { ...IN_LEDGER, files: { [EARLIER]: `${notes.join('\n')}\n`, [answeredAt('exampleco/ledger', 41, 'round totals up')]: saved({ repo: 'exampleco/ledger', issue: 41, text: 'round totals up' }) } })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  const m = offeredLedger(w)[0] as string
  expect(rowsOf(m, 3)).toEqual([expect.stringContaining('Round taxes up?')])
  expect(rowsOf(m, 11)).toEqual([expect.stringContaining('Round totals up?: not asked, since Dan already answered it')])
})

const inFolder = (sessionId: string, repoRoot: string): Session => ({ sessionId, repoRoot, extra: { 'scope-modes': { isInteractive: true } } })
const THREE = JSON.stringify({
  v: 1,
  generation: GENERATION,
  final: true,
  rows: [
    { section: 'parked', text: 'Parked o/r#30: two hours with no fix', by: null, repo: 'o/r' },
    { section: 'parked', text: 'Failed exampleco/ledger#5: the scheduled run went red', by: null, repo: 'exampleco/ledger' },
    { section: 'look', text: 'Merged overnight in acme/third', by: null, repo: 'acme/third' },
    { section: 'look', text: 'The disk filled up overnight', by: null, repo: null },
  ],
})
const QUESTIONS = [noted({ by: 's9', repo: 'exampleco/ledger', text: 'Round totals up?' }), noted({ by: 's9', repo: 'acme/third', text: 'Rename the parser?' }), noted({ by: 's9', repo: 'o/r', text: 'Which copy?' })]
const LEDGER = 'git@github.com:exampleco/ledger.git'

test('at wake the session that ended the night asks its own repository and the ones no session is open in, never the rows of a repository another session is in, a worktree of it included (#4931)', withDeps, async ($, on) => {
  const { w, m } = await wakeUp($, on, { open: [inFolder('s2', '/w/ledger/.claude/worktrees/fix-5')], origins: { '/w/ledger': LEDGER }, files: night(QUESTIONS, { [NEEDS]: THREE }) })
  expect(rowsOf(m, 3).map(l => l.slice(4))).toEqual([expect.stringContaining('Rename the parser?'), expect.stringContaining('Which copy?')])
  expect(rowsOf(m, 7)).toEqual(['7.1 Merged overnight in acme/third', '7.2 The disk filled up overnight'])
  expect(rowsOf(m, 8)).toEqual(['8.1 Parked o/r#30: two hours with no fix'])
  expect(m).toContain("2 of the night's rows are put to Dan by a session open in the repository each is about, or by the one that noted it, not by this one (exampleco/ledger: 2)")
  expect(rowsOf(m, 13)).toEqual(['13.1 exampleco/ledger: Failed exampleco/ledger#5: the scheduled run went red', '13.2 exampleco/ledger: Round totals up?'])
  expect(m).toContain('Put to Dan anything else in it that needs him, except the rows another session asks, whether numbered 13.n or only counted, such as')
  expect(m).toContain(NIGHT_REPORT)
  expect(Object.keys(w.files).filter(f => f.startsWith(OFFERED) && /ledger/.test(f))).toEqual([])
})

test('a session nobody sits at is no session of its repository: its rows go to the session that ended the night (#4931)', withDeps, async ($, on) => {
  const { m } = await wakeUp($, on, { open: [{ ...inFolder('s2', '/w/ledger'), extra: { 'scope-modes': { isInteractive: false } } }], origins: { '/w/ledger': LEDGER }, files: night(QUESTIONS, { [NEEDS]: THREE }) })
  expect(rowsOf(m, 3)).toHaveLength(3)
  expect(rowsOf(m, 8)).toEqual(['8.1 Parked o/r#30: two hours with no fix', '8.2 Failed exampleco/ledger#5: the scheduled run went red'])
  expect(m).not.toContain("of the night's rows")
})

const NOBODY = (sessionId: string): Session => ({ ...inFolder(sessionId, '/w/ledger'), extra: { 'scope-modes': { isInteractive: false } } })

test('a question about no repository that a session nobody sits at noted is asked by the session that ended the night (#4931)', withDeps, async ($, on) => {
  const { m } = await wakeUp($, on, { open: [NOBODY('s9')], origins: { '/w/ledger': LEDGER }, files: night([noted({ by: 's9', text: 'Which copy?' })]) })
  expect(rowsOf(m, 3)).toEqual([expect.stringContaining('Which copy?')])
  expect(m).not.toContain("of the night's rows")
})

test('a day on, a question about no repository that a session nobody sits at noted is offered to the next session opened (#4931)', withDeps, async ($, on) => {
  const generation = `${T0}-s8`
  const { w, clock } = world(on, { remote: LEDGER, open: [NOBODY('s9')], files: { [`${SLEEP}/notes/${generation}.jsonl`]: `${noted({ by: 's9', text: 'Which copy?' })}\n`, [`${SLEEP}/offered/${generation}/_rows`]: 's3' } })
  await clock.advance(25 * 60 * MIN)
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  const m = w.prompts.find(p => p.includes('from an earlier night')) as string
  expect(rowsOf(m, 3)).toEqual([expect.stringContaining('Which copy?')])
})

test('a session nobody sits at takes no row of its own at wake, since it can ask nobody (#4931)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: night([noted({ text: 'Which copy?' })]) })
  await ($ as unknown as $T).session.start({ cwd: '/repo', surface: 'terminal', isInteractive: false } as never)
  await clock.settle()
  await clock.advance(MIN)
  wokeElsewhere(w)
  await clock.advance(MIN)
  await clock.settle()
  expect(morningOf(w)).toHaveLength(1)
  expect(w.prompts.join('\n')).not.toContain('Which copy?')
  expect(Object.keys(w.files).filter(f => f.startsWith(`${OFFERED}asks_`))).toEqual([])
})

test("an earlier night's report rows that cannot be read are said with what is offered (#5873)", withDeps, async ($, on) => {
  const generation = `${T0 - 2 * MIN}-s9`
  const files = { [`${SLEEP}/notes/${generation}.jsonl`]: `${QUESTIONS.join('\n')}\n`, [`${SLEEP}/offered/${generation}/_rows`]: 's3' }
  const { w, clock } = world(on, { remote: LEDGER, files })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  const m = w.prompts.find(p => p.includes('from an earlier night')) as string
  expect(rowsOf(m, 3)).toHaveLength(1)
  expect(m).toContain("Rows of 1 earlier night's report could not be read (the night's report has not written it)")
})

test("an earlier night's report rows that cannot be read are said on screen once where nothing else is offered, and by no later session there (#5873)", withDeps, async ($, on) => {
  const generation = `${T0 - 2 * MIN}-s9`
  const files = { [`${SLEEP}/notes/${generation}.jsonl`]: '\n', [`${SLEEP}/offered/${generation}/_rows`]: 's3' }
  const { w, clock } = world(on, { remote: LEDGER, files })
  await start($ as never, clock)
  for (let i = 0; i < 3; i++) await clock.advance(MIN)
  await clock.settle()
  expect(w.prompts).toEqual([])
  const said = `Rows of 1 earlier night's report could not be read (the night's report has not written it), so any about exampleco/ledger were not put to you: they are still in ${SLEEP}/notes/${generation}.report.md.`
  expect(w.drawn.filter(l => l.includes('could not be read'))).toEqual([said])
})

test("an earlier night's unread report rows another session said already are not said again (#5873)", withDeps, async ($, on) => {
  const generation = `${T0 - 2 * MIN}-s9`
  const files = { [`${SLEEP}/notes/${generation}.jsonl`]: '\n', [`${SLEEP}/offered/${generation}/_rows`]: 's3', [`${SLEEP}/offered/${generation}/_unread_exampleco_ledger`]: 's3' }
  const { w, clock } = world(on, { remote: LEDGER, files })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  expect(w.prompts).toEqual([])
  expect(w.drawn.filter(l => l.includes('could not be read'))).toEqual([])
})

test("a picker of another kind that opens with an answered question's number is asked, since its words are not that question's (#5399)", withDeps, async ($, on) => {
  const { w } = await wakeUp($, on, { files: night([about(LIMIT)]) })
  w.files[`${SLEEP}/answered/elsewhere.json`] = saved({ at: T0 + MIN })
  expect((await askWith($, alone('3.1', 'Move the import step before the export?'), 'q1')).deny).toBeUndefined()
  expect(w.asked).toHaveLength(1)
  expect((await askWith($, alone('3.1', 'keep the limit at `5`'), 'q2')).deny).toContain('Not asked: 3.1')
})

const keptAnswers = (w: { files: Record<string, string> }) => Object.keys(w.files).filter(f => f.startsWith(`${SLEEP}/answered/`)).map(f => JSON.parse(w.files[f] as string) as { text: string; answer: string })

for (const [what, note] of [
  ['that names an issue', about(LIMIT)],
  ['that names none', noted({ repo: 'o/r', text: LIMIT, options: ['Keep it', 'Drop it'] })],
] as const)
  test(`an unrelated picker that opens with the number of a night question ${what} is never kept or posted as Dan's answer to it, says so, and leaves that question to be asked (#5399)`, withDeps, async ($, on) => {
    const { w } = await wakeUp($, on, { ask: 'Drop it', files: night([note]) })
    const r = await askWith($, alone('3.1', 'Move the import step before the export?'), 'q1')
    expect(w.asked).toHaveLength(1)
    expect(w.comments).toEqual([])
    expect(keptAnswers(w)).toEqual([])
    expect(ctxOf(r)).toContain(`3.1 is recorded for no question: its words are not those of the question this session numbered 3.1 ("${LIMIT}"). His answer is "Drop it": go by it now`)
    expect(w.drawn.join('\n')).toContain('Your answer to 3.1, "Drop it", could not be matched to its question')
    expect((await callTool($, { rows: [] }, 'm1')).deny).toContain('3.1 is missing')
    await askWith($, alone('3.1', LIMIT), 'q2')
    expect(keptAnswers(w)).toEqual([expect.objectContaining({ text: LIMIT, answer: 'Drop it' })])
  })

for (const [form, note, words] of [
  ['3.1: <words>', about(LIMIT), `3.1: ${LIMIT}`],
  ['3.1 o/r: <words>', noted({ repo: 'o/r', text: LIMIT, options: ['Keep it', 'Drop it'] }), `3.1 o/r: ${LIMIT}`],
  ['3.1 o/r #7: <words>', about(LIMIT), `3.1 o/r #7: ${LIMIT}`],
  ['3.1 <folder>: <words>', noted({ cwd: '/repo', text: LIMIT, options: ['Keep it', 'Drop it'] }), `3.1 /repo: ${LIMIT}`],
] as const)
  test(`a picker in the form "${form}" is that question: his answer is recorded for it, and once answered elsewhere it is not asked (#5399)`, withDeps, async ($, on) => {
    const { w } = await wakeUp($, on, { ask: 'Drop it', files: night([note]) })
    const picker = { questions: [{ ...alone('3.1', '').questions[0], question: words }] }
    const r = await askWith($, picker, 'q1')
    expect(ctxOf(r)).not.toContain('recorded for no question')
    expect(keptAnswers(w)).toEqual([expect.objectContaining({ text: LIMIT, answer: 'Drop it' })])
    expect((await askWith($, picker, 'q2')).deny).toContain('Not asked: 3.1')
    expect(w.asked).toHaveLength(1)
  })

test("the block's own line for a night question, copied whole into a picker, is that question (#5399)", withDeps, async ($, on) => {
  const { w, m } = await wakeUp($, on, { ask: 'Drop it', issueViewFails: 'HTTP 502', files: night([about(LIMIT), about(COLOR, { options: undefined })]) })
  const lines = rowsOf(m, 3)
  expect(lines[0]).toMatch(/^3\.1 o\/r #7: Keep the limit at 5\? \(whether .*HTTP 502\) \(choices: Keep it \/ Drop it\)$/)
  expect(lines[1]).toMatch(/\(noted with no choices\)$/)
  for (const [k, line] of lines.entries()) await askWith($, { questions: [{ ...alone('3.1', '').questions[0], question: line }] }, `q${k}`)
  expect(keptAnswers(w).map(a => a.text).sort()).toEqual([COLOR, LIMIT].sort())
})

test("a goal issue's body and comments are read with the full limit, since they can be long (#5399)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...GOAL_REPO, issueBodies: { 7: OPEN_LIMIT }, issueAnswers: { [`o/r#7: ${LIMIT}`]: 'Drop it' } })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(w.asked).toEqual([`o/r#7: ${LIMIT}`])
  expect(w.issueReadTimeouts).toEqual([20_000])
  expect(w.issueViewTimeouts).toEqual([])
})

test('the session in another repository asks only the rows of that one, and what the session that ended the night has claimed is asked nowhere else (#4931)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { remote: LEDGER, origins: { '/w/one': 'git@github.com:o/r.git' }, open: [inFolder('s2', '/w/one')], files: night(QUESTIONS, { [NEEDS]: THREE }) })
  await start($ as never, clock)
  await clock.advance(MIN)
  delete w.files[CURRENT]
  await clock.advance(MIN)
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(rowsOf(m, 3).map(l => l.slice(4))).toEqual([expect.stringContaining('Round totals up?')])
  expect(rowsOf(m, 7)).toEqual([])
  expect(rowsOf(m, 8)).toEqual(['8.1 Failed exampleco/ledger#5: the scheduled run went red'])
  expect(w.prompts.join('\n')).not.toMatch(/Rename the parser|acme\/third|The disk filled up|Which copy/)
})

const UNFINISHED = THREE.replace('"final":true', '"final":false')
const LATE_ROW = 'Failed exampleco/ledger#6: only the end of the night shows it'
const FINISHED = JSON.stringify({ ...JSON.parse(THREE), rows: [...JSON.parse(THREE).rows, { section: 'look', text: LATE_ROW, by: null, repo: 'exampleco/ledger' }] })
const HANDED_UNFINISHED = `${OFFERED}_unfinished`
const inLedger = async ($: unknown, on: On, o: Opts = {}) => {
  const { w, clock } = world(on, { remote: LEDGER, origins: { '/w/one': 'git@github.com:o/r.git' }, open: [inFolder('s2', '/w/one')], files: night(QUESTIONS, { [NEEDS]: UNFINISHED }), ...o })
  await start($ as never, clock)
  await clock.advance(MIN)
  delete w.files[CURRENT]
  const minutes = async (n: number) => {
    for (let i = 0; i < n; i++) await clock.advance(MIN)
    await clock.settle()
  }
  return { w, minutes }
}

test("a session that did not end the night waits for its finished report, so a row only the end of the night shows is asked (#4931)", withDeps, async ($, on) => {
  const { w, minutes } = await inLedger($, on)
  await minutes(3)
  expect(w.prompts).toEqual([])
  w.files[NEEDS] = FINISHED
  await minutes(1)
  expect(morningOf(w)).toHaveLength(1)
  const m = morningOf(w)[0] as string
  expect(rowsOf(m, 3).map(l => l.slice(4))).toEqual([expect.stringContaining('Round totals up?')])
  expect(rowsOf(m, 7)).toEqual([`7.1 ${LATE_ROW}`])
  expect(rowsOf(m, 8)).toEqual(['8.1 Failed exampleco/ledger#5: the scheduled run went red'])
  expect(m).not.toContain('was not finished')
  expect(Object.keys(w.files)).not.toContain(HANDED_UNFINISHED)
  await minutes(3)
  expect(w.prompts).toEqual([m])
})

test("the night a waiting session's own morning still owes is left to that morning: an earlier night is offered only after it, and nothing is asked twice (#4931)", withDeps, async ($, on) => {
  const older = `${T0 - 10 * MIN}-s8`
  const { w, minutes } = await inLedger($, on, { files: night(QUESTIONS, { [NEEDS]: UNFINISHED, [`${SLEEP}/notes/${older}.jsonl`]: `${noted({ generation: older, by: 's8', repo: 'exampleco/ledger', text: 'Drop the old column?' })}\n` }) })
  await minutes(3)
  expect(w.prompts).toEqual([])
  w.files[NEEDS] = FINISHED
  await minutes(3)
  expect(morningOf(w)).toHaveLength(1)
  expect(w.prompts.indexOf(morningOf(w)[0] as string)).toBe(0)
  expect(earlierNight(w)).toHaveLength(1)
  expect(rowsOf(earlierNight(w)[0] as string, 3).map(l => l.slice(4))).toEqual([expect.stringContaining('Drop the old column?')])
  for (const text of ['Round totals up?', LATE_ROW, 'exampleco/ledger#5', 'Drop the old column?']) expect(w.prompts.filter(p => p.includes(text))).toHaveLength(1)
})

test('the session that ended the night, its report not finished, says so and lets the others go on with the rows there are (#4931)', withDeps, async ($, on) => {
  const { w, m } = await wakeUp($, on, { reportFails: { render: 'the disk is full' }, open: [inFolder('s2', '/w/ledger')], origins: { '/w/ledger': LEDGER }, files: night(QUESTIONS, { [NEEDS]: UNFINISHED }) })
  expect(m).toContain("The night's report was not finished at wake")
  expect(m).toContain('(exampleco/ledger: 2)')
  expect(w.files[HANDED_UNFINISHED]).toBe('s1')
})

test('a night that ended by itself with a report that could not be finished is handed over at the next minute, with no wait (#4931)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { reportFails: { render: 'the disk is full' }, files: { ...night(QUESTIONS, { [NEEDS]: UNFINISHED }), [CURRENT]: asleepRecord({ generation: GENERATION, workers: ['s1'], until: T0 + MIN / 2 }) } })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.advance(MIN)
  await clock.settle()
  expect(w.files[CURRENT]).toBeUndefined()
  expect(w.files[HANDED_UNFINISHED]).toBe('s1')
  expect(morningOf(w)).toHaveLength(1)
  expect(morningOf(w)[0]).toContain("The night's report was not finished at wake")
})

test('a session told the report will not be finished asks its own rows at once, and does not act as the one that ended the night (#4931)', withDeps, async ($, on) => {
  const { w, minutes } = await inLedger($, on, { files: night(QUESTIONS, { [NEEDS]: UNFINISHED, [HANDED_UNFINISHED]: 's2' }) })
  await minutes(1)
  const m = morningOf(w)[0] as string
  expect(rowsOf(m, 8)).toEqual(['8.1 Failed exampleco/ledger#5: the scheduled run went red'])
  expect(rowsOf(m, 7)).toEqual([])
  expect(m).not.toContain(NIGHT_REPORT)
})

test('a report nobody finishes is waited for fifteen minutes, and then one session hands over what the one that ended the night would have, saying it is unfinished (#4931)', withDeps, async ($, on) => {
  const { w, minutes } = await inLedger($, on)
  await minutes(14)
  expect(w.prompts).toEqual([])
  await minutes(2)
  expect(morningOf(w)).toHaveLength(1)
  expect(earlierNight(w)).toEqual([])
  const m = morningOf(w)[0] as string
  expect(rowsOf(m, 7)).toEqual(['7.1 Merged overnight in acme/third', '7.2 The disk filled up overnight'])
  expect(rowsOf(m, 8)).toEqual(['8.1 Failed exampleco/ledger#5: the scheduled run went red'])
  expect(m).toContain("The night's report was not finished at wake")
  expect(m).toContain(NIGHT_REPORT)
  expect(w.files[HANDED_UNFINISHED]).toBe('s1')
})

test('a report that cannot be read is waited for too, and said once the wait is over (#4931)', withDeps, async ($, on) => {
  const { w, minutes } = await inLedger($, on, { files: night(QUESTIONS, { [NEEDS]: 'not json' }) })
  await minutes(14)
  expect(w.prompts).toEqual([])
  await minutes(2)
  expect(morningOf(w)[0]).toContain('could not be read here (it is not JSON)')
  expect(earlierNight(w)).toEqual([])
})

test('a session that finishes the report after another stopped waiting for it hands over every row itself, and says some may have been asked (#4931)', withDeps, async ($, on) => {
  const { m } = await wakeUp($, on, { open: [inFolder('s2', '/w/ledger')], origins: { '/w/ledger': LEDGER }, files: night(QUESTIONS, { [NEEDS]: FINISHED, [HANDED_UNFINISHED]: 's2', [`${OFFERED}rows_exampleco_ledger___none`]: 's2' }) })
  expect(rowsOf(m, 7)).toEqual(['7.1 Merged overnight in acme/third', '7.2 The disk filled up overnight', `7.3 ${LATE_ROW}`])
  expect(rowsOf(m, 8)).toEqual(['8.1 Parked o/r#30: two hours with no fix', '8.2 Failed exampleco/ledger#5: the scheduled run went red'])
  expect(m).toContain("Another session stopped waiting for this night's report before it was finished, so it may have put some of these rows to Dan already")
})

test("rows left for a repository whose session closed before asking them are offered once by the next session opened there (#4931)",withDeps, async ($, on) => {
  const generation = `${T0 - 2 * MIN}-s9`
  const needs = THREE.replace(JSON.stringify(GENERATION), JSON.stringify(generation))
  const files = { [`${SLEEP}/notes/${generation}.jsonl`]: `${QUESTIONS.join('\n')}\n`, [`${SLEEP}/notes/${generation}.needs.json`]: needs, [`${SLEEP}/offered/${generation}/_rows`]: 's3' }
  const { w, clock } = world(on, { remote: LEDGER, files })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  const m = w.prompts.find(p => p.includes('from an earlier night')) as string
  expect(rowsOf(m, 3).map(l => l.slice(4))).toEqual([expect.stringContaining('Round totals up?')])
  expect(rowsOf(m, 8)).toEqual(['8.1 Failed exampleco/ledger#5: the scheduled run went red'])
  expect(m).not.toMatch(/acme\/third|The disk filled up|o\/r#30/)
  expect((await callTool($, { rows: [] }, 'm1')).deny).toContain('8.1')
  for (let i = 0; i < 25; i++) await clock.advance(MIN)
  await clock.settle()
  expect(earlierNight(w)).toEqual([m])
  expect(w.prompts.filter(p => p.includes('exampleco/ledger#5'))).toEqual([m])
})

const earlierFiles = (generation: string, notes: readonly string[]) => ({
  [`${SLEEP}/notes/${generation}.jsonl`]: `${notes.join('\n')}\n`,
  [`${SLEEP}/notes/${generation}.needs.json`]: THREE.replace(JSON.stringify(GENERATION), JSON.stringify(generation)),
  [`${SLEEP}/offered/${generation}/_rows`]: 's3',
})

test("what an earlier night left that could not be put to him is said on screen, each by its words, with the report that holds it (#4931)", withDeps, async ($, on) => {
  const generation = `${T0 - 2 * MIN}-s9`
  const proposed = noted({ kind: 'issue', by: 's9', repo: 'exampleco/ledger', title: 'Totals drop a cent', priority: 'priority-p2', labels: ['bug'], text: 'Seen in totals.ts.' })
  const { w, clock } = world(on, { remote: LEDGER, promptFails: 1, files: earlierFiles(generation, [...QUESTIONS, proposed]) })
  await start($ as never, clock)
  for (let i = 0; i < 3; i++) await clock.advance(MIN)
  await clock.settle()
  expect(w.prompts).toEqual([])
  expect(w.drawn.filter(l => l.includes('could not be put to you'))).toEqual([
    `What an earlier night left for exampleco/ledger could not be put to you (no implementation for prompt.submit), and no session offers it again: 1 proposed issue (Totals drop a cent); 1 question (Round totals up?); 1 row of its report (Failed exampleco/ledger#5: the scheduled run went red). It is all still in ${SLEEP}/notes/${generation}.report.md.`,
  ])
})

const settledNight = (generation: string, open: readonly string[]) => ({
  ...earlierFiles(generation, [asked3018({ repo: 'exampleco/ledger', issue: 41, text: 'Round totals up?' }), ...open]),
  [`${SLEEP}/notes/${generation}.needs.json`]: JSON.stringify({ v: 1, generation, final: true, rows: [{ section: 'parked', text: 'Failed exampleco/ledger#5: the scheduled run went red', by: null, repo: 'exampleco/ledger', settled: 'it ran again and passed' }] }),
  [answeredAt('exampleco/ledger', 41, 'round totals up')]: saved({ repo: 'exampleco/ledger', issue: 41, text: 'round totals up' }),
})
const SETTLED_SAID = [
  'From an earlier night, Failed exampleco/ledger#5: the scheduled run went red: not asked, since it ran again and passed.',
  expect.stringMatching(/^From an earlier night, Round totals up\?: not asked, since Dan already answered it on .*"Keep it".*\.$/),
]

test('what an earlier night left that is settled is said on screen when the prompt that carried it fails (#4931)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...IN_LEDGER, promptFails: 1, files: settledNight(`${T0 - 2 * MIN}-s9`, [asked3018({ repo: 'exampleco/ledger', issue: 41, text: 'Round taxes up?' })]) })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  expect(w.prompts).toEqual([])
  expect(w.drawn.filter(l => l.includes('could not be put to you'))).toEqual([expect.stringContaining('1 question (Round taxes up?)')])
  expect(w.drawn.filter(l => l.startsWith('From an earlier night'))).toEqual(SETTLED_SAID)
})

test('what an earlier night left that is all settled is said on screen, with no prompt (#4931)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...IN_LEDGER, files: settledNight(`${T0 - 2 * MIN}-s9`, []) })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  expect(w.prompts).toEqual([])
  expect(w.drawn.filter(l => l.startsWith('From an earlier night'))).toEqual(SETTLED_SAID)
})

test('two minutes that overlap look back at earlier nights once between them, so what is left is offered in one prompt (#4931)', withDeps, async ($, on) => {
  let openGate: () => void = () => undefined
  const gate = new Promise<void>(resolve => (openGate = resolve))
  let reads = 0
  on('state.get', async ($, e, next) => {
    if ((e as { key: string }).key !== 'nightSeen') return next(e)
    reads++
    if (reads % 2 === 1 && reads < 5) return { deny: 'state store unavailable' } as never
    await gate
    return next(e)
  })
  const { w, clock } = world(on, { remote: LEDGER, files: earlierFiles(`${T0 - 2 * MIN}-s9`, [...QUESTIONS, 'not json']) })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.advance(MIN)
  openGate()
  await clock.settle()
  expect(earlierNight(w)).toHaveLength(1)
  expect(w.logs.filter(l => l.includes("line(s) of an earlier night's notes could not be read"))).toHaveLength(1)
})

test('which sessions are open is read once for all the earlier nights, so one that cannot be read is said once (#4931)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { remote: LEDGER, unreadable: ['*'], files: { ...earlierFiles(`${T0 - 2 * MIN}-s9`, QUESTIONS), ...earlierFiles(`${T0 - 9 * MIN}-s9`, QUESTIONS) } })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  expect(w.logs.filter(l => l.includes('which sessions are open could not be read'))).toHaveLength(1)
})

test('a session that ends a night with no row to ask still marks it shared out, so no session opened later waits for that (#4931)', withDeps, async ($, on) => {
  const { w } = await wakeUp($, on, { files: night([], { [NEEDS]: JSON.stringify({ v: 1, generation: GENERATION, final: true, rows: [] }) }) })
  expect(morningOf(w)).toHaveLength(1)
  expect(w.files[`${OFFERED}_rows`]).toBe('s1')
})

test('a session opened before the night was shared out looks again until it is, so the rows left to it are asked, each once (#4931)', withDeps, async ($, on) => {
  const generation = `${T0 - 2 * MIN}-s9`
  const needs = THREE.replace(JSON.stringify(GENERATION), JSON.stringify(generation))
  const { w, clock } = world(on, { remote: LEDGER, files: { [`${SLEEP}/notes/${generation}.jsonl`]: `${QUESTIONS.join('\n')}\n`, [`${SLEEP}/notes/${generation}.needs.json`]: needs } })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  expect(w.prompts.join('\n')).not.toContain('exampleco/ledger#5')
  w.files[`${SLEEP}/offered/${generation}/_rows`] = 's3'
  for (let i = 0; i < 3; i++) await clock.advance(MIN)
  await clock.settle()
  for (const text of ['Round totals up?', 'exampleco/ledger#5']) expect([text, w.prompts.filter(p => p.includes(text)).length]).toEqual([text, 1])
})

for (const isShared of [true, false])
  test(`the rows of an older night wait while the latest one is not shared out, so ${isShared ? 'both are asked once it is' : 'they are asked alone once this session stops looking'}, each once (#4931)`, withDeps, async ($, on) => {
    const older = `${T0 - 10 * MIN}-s7`
    const latest = `${T0 - 2 * MIN}-s9`
    const rowsOfNight = (generation: string, text: string) => JSON.stringify({ v: 1, generation, final: true, rows: [{ section: 'parked', text, by: null, repo: 'exampleco/ledger' }] })
    const { w, clock } = world(on, {
      remote: LEDGER,
      files: {
        [`${SLEEP}/notes/${older}.jsonl`]: '\n',
        [`${SLEEP}/notes/${older}.needs.json`]: rowsOfNight(older, 'Failed exampleco/ledger#4: an older red run'),
        [`${SLEEP}/offered/${older}/_rows`]: 's3',
        [`${SLEEP}/notes/${latest}.jsonl`]: '\n',
        [`${SLEEP}/notes/${latest}.needs.json`]: rowsOfNight(latest, 'Failed exampleco/ledger#5: the latest red run'),
      },
    })
    const asked = (text: string) => w.prompts.filter(p => p.includes(text)).length
    const minutes = async (n: number) => {
      for (let i = 0; i < n; i++) await clock.advance(MIN)
      await clock.settle()
    }
    await start($ as never, clock)
    await minutes(2)
    if (isShared) w.files[`${SLEEP}/offered/${latest}/_rows`] = 's3'
    await minutes(isShared ? 3 : 22)
    expect([asked('ledger#4'), asked('ledger#5')]).toEqual([1, isShared ? 1 : 0])
  })

test('a night nobody ever shares out is looked at for only so long by a session opened after it (#4931)', withDeps, async ($, on) => {
  const generation = `${T0 - 2 * MIN}-s9`
  const { w, clock } = world(on, { remote: LEDGER, files: { [`${SLEEP}/notes/${generation}.jsonl`]: 'not json\n' } })
  await start($ as never, clock)
  for (let i = 0; i < 25; i++) await clock.advance(MIN)
  await clock.settle()
  expect(w.logs.filter(l => l.includes("line(s) of an earlier night's notes could not be read"))).toHaveLength(20)
})

test('rows about no repository that a session takes up are said to be about none, and the lead says only that no session had taken them up (#4931)', withDeps, async ($, on) => {
  const generation = `${T0}-s8`
  const { w, clock } = world(on, { remote: LEDGER, files: { [`${SLEEP}/notes/${generation}.jsonl`]: `${noted({ by: 's9', text: 'Which copy?' })}\n`, [`${SLEEP}/offered/${generation}/_rows`]: 's3' } })
  await clock.advance(25 * 60 * MIN)
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  expect(earlierNight(w)[0]).toMatch(/^Proposals and questions for exampleco\/ledger, and about no one repository, from an earlier night: no session had taken them up when this one looked, so take them up now, as below\./)
})

closingChecks({ holds: ['bedtime', 'earlier night', 'morning'], ownAsksOver: 0 })
