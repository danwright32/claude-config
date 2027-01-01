import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { settledKey } from '../hooks/settled.ts'
import { asleepRecord, bash, call, closingChecks, command, CURRENT, MIN, say, SLEEP, start, T0, type $T, withDeps, world } from './engine-harness.tsx'

const NOTES = `${SLEEP}/notes/g0.jsonl`
const NEEDS_AT = `${SLEEP}/notes/g0.needs.json`
const needsFixture = (rows: Record<string, unknown>[], final = false) => JSON.stringify({ v: 1, generation: 'g0', final, rows })
const CLOSED_NIGHT = { mayDeploy: [], mergeOnly: [], closed: [{ repo: 'o/r', why: 'o/r waits overnight' }] }
const morningOf = (w: { prompts: string[] }) => w.prompts.filter(p => p.startsWith('Dan is up'))
type Turns = { turn: { start: (e: never) => Promise<unknown>; complete: (e: never) => Promise<unknown> } }
const turnStart = ($: unknown, turnId: string, text = 'go') => ($ as Turns).turn.start({ text, turnId } as never)
const turnEnd = ($: unknown, turnId: string, reason = 'answer') => ($ as Turns).turn.complete({ answer: 'Done.', durationMs: 1, isAborted: false, turnId, reason } as never)

const MORNING_PICKER = 'mcp__scope-modes__morning_picker'
const SIGN_OFF = ['Merge it once green', 'Hold it for me to read']
const noted4561 = (n: Record<string, unknown>) => JSON.stringify({ v: 1, generation: 'g0', at: T0 - MIN, kind: 'question', by: 's1', ...n })
const NIGHT_4561 = [
  ...[1, 2, 3, 4, 5, 6, 7, 8].map(k => noted4561({ cwd: '/repo', text: `PR #${4520 + k} changes what gate ${k} decides. Merge it once green?`, options: SIGN_OFF })),
  noted4561({ cwd: '/repo', text: 'PR #4540 changes what the push gate decides. Merge it once green?', options: SIGN_OFF }),
  ...Array.from({ length: 16 }, (_, i) => noted4561({ cwd: '/repo', text: `The bigger version of job ${i + 1}: build it as well?`, options: ['Build the bigger version too', 'Stop at what was built'], guard: 'bigger-is-better', owed: `t${i + 1}` })),
]
const NEEDS_4561 = [
  { section: 'look', text: 'Not checked overnight: GitHub was not checked at all: the gh login could not be read (error connecting to api.github.com)' },
  { section: 'look', text: 'Done overnight, check it: Milestone touched overnight: o/r "Ungrouped"' },
  { section: 'parked', text: '24 calls were refused because auto mode\'s safety check gave no verdict. Every one only read, was sent again unchanged and ran, or was followed by its work being finished.', by: 's1', cwd: '/repo', settled: 'every one only read, ran when sent again, or had its work finished' },
]
type Built4561 = { questions: { question: string; options: { label: string }[] }[]; metadata: { source: string } }
const tool4561 = async ($: unknown, input: Record<string, unknown>, id: string) => (await ($ as $T).tool.call({ tool: MORNING_PICKER, tool_use_id: id, ...input } as never)) as { deny?: string; result?: string; context?: string[] }
const inputIn = (r: { result?: unknown; context?: string[] }): Built4561 => {
  const line = [typeof r.result === 'string' ? r.result : '', ...(r.context ?? [])].join('\n').split('\n').find(l => l.includes('exactly this input:')) ?? ''
  return JSON.parse(line.slice(line.indexOf('exactly this input:') + 'exactly this input:'.length))
}
const askPicker = async ($: unknown, built: Built4561, id: string) => (await ($ as $T).tool.call({ tool: 'AskUserQuestion', tool_use_id: id, ...built } as never)) as { deny?: string; result?: unknown; context?: string[] }

test('a morning shaped like 2026-12-06, which asked 35 pickers, asks its rows in pickers of one question, each answer handing over the next, with every row a fact settled said and never asked (#4561, #5123)', withDeps, async ($, on) => {
  const answers: Record<string, unknown> = {}
  const { w, clock } = world(on, {
    pickerAnswers: answers,
    gh: { pr: null, issues: { 4540: 'MERGED', 4601: 'MERGED', 4602: 'CLOSED', 44: 'CLOSED' } },
    files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${NIGHT_4561.join('\n')}\n`, [NEEDS_AT]: needsFixture(NEEDS_4561, true) },
  })
  await start($ as never, clock)
  for (const n of [4601, 4602, 4603, 4604, 4605, 4606]) expect(await call($ as never, bash(`gh pr merge ${n} --squash`, `m${n}`))).toMatch(/^Blocked overnight/)
  expect(await call($ as never, bash('git push origin --delete replaced-fix', 'b1'))).toMatch(/^Refused: sleep mode is on/)
  expect(await call($ as never, bash('gh pr close 44 --delete-branch', 'b2'))).toMatch(/^Refused: sleep mode is on/)
  expect(await call($ as never, bash('gh workflow disable ci.yml', 'b3'))).toMatch(/^Refused: sleep mode is on/)
  await command($ as never, 'wake')
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).toContain("This morning's pickers: every row above that needs Dan is asked in AskUserQuestion pickers of one question each, rows of a kind together as tick boxes, one picker after another, and every other row is settled on your recommendation.")
  expect(m).not.toMatch(/in its own AskUserQuestion picker, one at a time, whether to do each now/)
  // The guard's sixteen are asked through the guard, and are no rows of this mod's.
  expect(m).toContain("16 of the night's questions are the bigger is better guard's own")
  expect(m).not.toContain('The bigger version of job 1: build it as well?')
  expect(m).toContain('3.8 /repo: PR #4528 changes what gate 8 decides. Merge it once green?')
  expect(m).not.toContain('3.9 ')
  // What a fact settled is said with the fact, and is no row to ask.
  expect(m).toContain('Rows a fact settled since they were noted, numbered 11.n in the block below')
  for (const fact of ['PR #4540 changes what the push gate decides. Merge it once green?: not asked, since everything it names is closed or merged', 'not asked, since #4601 is closed or merged', 'not asked, since #4602 is closed or merged', 'delete the branch of a pull request closed without merging: not asked, since #44 is closed or merged', 'GitHub was not checked at all: the gh login could not be read (error connecting to api.github.com): not asked, since GitHub answers now', 'not asked, since every one only read, ran when sent again, or had its work finished'])
    expect(m).toContain(fact)
  expect(m).toContain('4.4 ')
  expect(m).not.toContain('4.5 ')
  expect(m).toContain('9.2 ')
  expect(m).not.toContain('9.3 ')
  expect(m).toContain('7.1 Done overnight, check it: Milestone touched overnight')
  expect(m).not.toContain('7.2 ')
  expect(m).not.toContain('8.1 ')

  await turnStart($, 'morning')
  const rows = [
    ...[1, 2, 3, 4, 5, 6, 7, 8].map(k => ({ n: `3.${k}`, kind: 'merge', says: `Pull request ${4520 + k} changes gate ${k}`, recommend: true, pr: 4520 + k, control: `what gate ${k} decides`, workCount: k === 2, needs: 'loosens-access', yes: SIGN_OFF[0], no: SIGN_OFF[1] })),
    ...[1, 2, 3, 4].map(k => ({ n: `4.${k}`, kind: 'do', says: `Merge pull request ${4602 + k}, held overnight`, recommend: false, needs: 'message-to-people' })),
    { n: '7.1', kind: 'look', says: 'A milestone was touched overnight: look into it now', recommend: false, needs: 'design' },
    { n: '9.1', kind: 'do', says: 'Delete the branch replaced-fix, the only copy of its work', recommend: false, needs: 'message-to-people' },
    { n: '9.2', kind: 'do', says: 'Turn off the ci.yml workflow', recommend: false, needs: 'message-to-people' },
  ]
  expect((await tool4561($, { rows: rows.slice(1) }, 'm0')).deny).toContain('every row this morning offered is asked or settled: 3.1 is missing')
  const made = await tool4561($, { rows }, 'm1')
  expect(made.deny).toBeUndefined()
  expect(made.result).toContain('This morning has 6 pickers, each of one question')
  const ask = async (built: Built4561, id: string, answer?: unknown) => {
    expect(built.questions).toHaveLength(1)
    expect(built.metadata).toEqual({ source: 'scope-modes-morning:m1' })
    if (answer !== undefined) answers[String(built.questions[0]?.question)] = answer
    const r = await askPicker($, built, id)
    expect(r.deny).toBeUndefined()
    return r
  }
  const one = inputIn(made)
  const first = await ask(one, 'q1', ['3.1 Merge #4521 (Recommended)', '3.3 Merge #4523 (Recommended)'])
  const said = (first.context ?? []).join('\n')
  expect(said).toContain('Dan ticked 3.1 (Pull request 4521 changes gate 1); 3.3 (Pull request 4523 changes gate 3). Do each once he has answered the pickers left')
  expect(said).toContain('Dan left 3.2 unticked, which is his answer "Hold it for me to read": go by it.')
  expect(said).toContain('5 pickers are left. Ask Dan now with AskUserQuestion')
  expect((await askPicker($, one, 'q1b')).deny).toContain('with nothing in it')
  const second = await ask(inputIn(first), 'q2', 'None of these: hold each one')
  const three = inputIn(second)
  const typed = await ask(three, 'q3', 'what does gate 7 guard?')
  expect((typed.context ?? []).join('\n')).toContain('Nothing is recorded for 3.7 and 3.8: he typed "what does gate 7 guard?" in place of ticking')
  expect(inputIn(typed)).toEqual(three)
  await turnEnd($, 'morning')
  await clock.settle()
  await turnStart($, 'later', 'Gate 7 is clear now')
  expect(inputIn(await tool4561($, {}, 'm2'))).toEqual(three)
  const third = await ask(three, 'q4', ['3.7 Merge #4527 (Recommended)'])
  const fourth = await ask(inputIn(third), 'q5', ['4.3 Merge pull request 4605, held overnight'])
  const fifth = await ask(inputIn(fourth), 'q6', 'None of these: run none (Recommended)')
  const last = await ask(inputIn(fifth), 'q7', 'None: leave it as reported (Recommended)')
  expect((last.context ?? []).join('\n')).not.toContain('exactly this input:')
  expect((await tool4561($, {}, 'm3')).deny).toBe('No row of this morning is left to ask Dan.')
  const recorded = Object.entries(w.files).filter(([path]) => path.startsWith(`${SLEEP}/answered/`)).map(([, text]) => JSON.parse(String(text)) as { text: string; answer: string })
  expect(recorded.map(r => [r.text.slice(0, 8), r.answer]).sort()).toEqual([
    ['PR #4521', 'Merge it once green'],
    ['PR #4522', 'Hold it for me to read'],
    ['PR #4523', 'Merge it once green'],
    ['PR #4524', 'Hold it for me to read'],
    ['PR #4525', 'Hold it for me to read'],
    ['PR #4526', 'Hold it for me to read'],
    ['PR #4527', 'Merge it once green'],
    ['PR #4528', 'Hold it for me to read'],
  ])
  await turnEnd($, 'later')
  await clock.settle()
  expect(w.asked).toHaveLength(7)
  expect(Object.keys(w.files).filter(path => path.startsWith(`${SLEEP}/morning/`))).toEqual([])
  const counted = String(w.files[`${SLEEP}/morning-pickers/g0/s1.jsonl`] ?? '').trim().split('\n').map(l => JSON.parse(l) as { asked: number; by: string })
  expect(counted.map(c => [c.by, c.asked])).toEqual([3, 1, 1, 1, 1].map(n => ['s1', n]))
})

test('a morning whose turn ends with pickers still waiting is brought back to Dan with his next message, answered so far or not (#5123)', withDeps, async ($, on) => {
  const answers: Record<string, unknown> = {}
  const { w, clock } = world(on, { pickerAnswers: answers, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }) } })
  await start($ as never, clock)
  for (const n of [4603, 4604, 4605, 4606]) expect(await call($ as never, bash(`gh pr merge ${n} --squash`, `m${n}`))).toMatch(/^Blocked overnight/)
  await command($ as never, 'wake')
  await clock.settle()
  await turnStart($, 'morning')
  const rows = [1, 2, 3, 4].map(k => ({ n: `4.${k}`, kind: 'do', says: `Merge pull request ${4602 + k}`, recommend: false, needs: 'message-to-people' }))
  const built = inputIn(await tool4561($, { rows }, 'm1'))
  answers[String(built.questions[0]?.question)] = 'None of these: run none (Recommended)'
  const first = await askPicker($, built, 'q1')
  await turnEnd($, 'morning')
  await clock.settle()
  const next = (await say($ as never, 'hello')) as { context?: string[] }
  expect(next.context?.join('\n')).toContain('call mcp__scope-modes__morning_picker with nothing in it')
  expect(inputIn(await tool4561($, {}, 'm2'))).toEqual(inputIn(first))
  expect(w.asked).toHaveLength(1)
})

test('a parked row that waits on something still to come is never asked, and the mod itself names it on Dan\'s screen (#5123)', withDeps, async ($, on) => {
  const parked = [{ section: 'parked', text: 'Issue 44 is parked until the vendor answers', by: 's1', cwd: '/repo' }]
  const { w, clock } = world(on, { pickerAnswers: {}, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NEEDS_AT]: needsFixture(parked, true) } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  expect(morningOf(w)[0]).toContain('8.1 ')
  const r = await tool4561($, { rows: [{ n: '8.1', kind: 'look', says: 'Issue 44 is parked', recommend: false, waitsOn: 'the vendor to answer' }] }, 'm1')
  expect(r.deny).toBeUndefined()
  expect(w.drawn).toContain('Not asked this morning, since what it waits on has not happened yet: 8.1 (Issue 44 is parked), waiting on the vendor to answer.')
  expect(r.result).toContain('He was shown which: do nothing more about it. 8.1 (Issue 44 is parked), waiting on the vendor to answer.')
  expect(r.result).not.toContain('exactly this input:')
  expect((await tool4561($, {}, 'm2')).deny).toBe('No row of this morning is left to ask Dan.')
})

const DO = (n: string, pr: number) => ({ n, kind: 'do', says: `Merge pull request ${pr}`, recommend: false, needs: 'message-to-people' })
const nightEnds = async ($: unknown, w: { files: Record<string, string> }, clock: { settle: () => Promise<unknown> }, generation: string, prs: number[]) => {
  w.files[CURRENT] = asleepRecord({ generation, workers: ['s1'], repos: CLOSED_NIGHT })
  for (const pr of prs) expect(await call($ as never, bash(`gh pr merge ${pr} --squash`, `h${pr}`))).toMatch(/^Blocked overnight/)
  await command($ as never, 'wake')
  await clock.settle()
}

test('rows an earlier morning left waiting come back when a later night ends in the same session with no row of its own (#5123)', withDeps, async ($, on) => {
  const answers: Record<string, unknown> = {}
  const { w, clock } = world(on, { pickerAnswers: answers, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }) } })
  await start($ as never, clock)
  await nightEnds($, w as never, clock, 'g0', [4601, 4602, 4603, 4604])
  const built = inputIn(await tool4561($, { rows: [4601, 4602, 4603, 4604].map((pr, k) => DO(`4.${k + 1}`, pr)) }, 'm1'))
  answers[String(built.questions[0]?.question)] = 'None of these: run none (Recommended)'
  await askPicker($, built, 'q1')
  await nightEnds($, w as never, clock, 'g1', [])
  await turnStart($, 'day2')
  await turnEnd($, 'day2')
  await clock.settle()
  expect(((await say($ as never, 'hello')) as { context?: string[] }).context?.join('\n')).toContain('call mcp__scope-modes__morning_picker with nothing in it')
  const back = await tool4561($, {}, 'm2')
  const again = inputIn(back)
  expect(again.questions[0]?.question).toContain('Still waiting from before: 4.4.')
  expect(again.questions[0]?.options.map(o => o.label)).toEqual(['None: run nothing (Recommended)', '4.4 Merge pull request 4604'])
  answers[String(again.questions[0]?.question)] = '4.4 Merge pull request 4604'
  expect((await askPicker($, again, 'q2')).context?.join('\n')).toContain('Dan ticked 4.4 (Merge pull request 4604).')
  expect((await tool4561($, {}, 'm3')).deny).toBe('No row of this morning is left to ask Dan.')
})

test("a later morning's pickers carry an earlier morning's waiting rows as pickers of their own, and neither morning's answer touches a row of the same number in the other (#5123)", withDeps, async ($, on) => {
  const answers: Record<string, unknown> = {}
  const { w, clock } = world(on, { pickerAnswers: answers, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }) } })
  await start($ as never, clock)
  await nightEnds($, w as never, clock, 'g0', [4601])
  await tool4561($, { rows: [DO('4.1', 4601)] }, 'm1')
  await nightEnds($, w as never, clock, 'g1', [4701, 4702])
  const made = await tool4561($, { rows: [DO('4.1', 4701), DO('4.2', 4702)] }, 'm2')
  expect(made.result).toContain('This morning has 2 pickers')
  expect(made.result).toContain('The last of them holds a row still waiting from an earlier morning.')
  expect(made.result).not.toContain('he was asked about before')
  const one = inputIn(made)
  expect(one.questions[0]?.options.map(o => o.label)).toEqual(['None of these: run none (Recommended)', '4.1 Merge pull request 4701', '4.2 Merge pull request 4702'])
  answers[String(one.questions[0]?.question)] = '4.1 Merge pull request 4701'
  const two = inputIn(await askPicker($, one, 'q1'))
  expect(two.questions[0]?.question).toContain('Still waiting from before: 4.1.')
  expect(two.questions[0]?.options.map(o => o.label)).toEqual(['None: run nothing (Recommended)', '4.1 Merge pull request 4601'])
  answers[String(two.questions[0]?.question)] = 'None: run nothing (Recommended)'
  expect((await askPicker($, two, 'q2')).context?.join('\n')).toContain('Dan left 4.1 (Merge pull request 4601) unticked: do not do it.')
  expect(w.drawn.at(-1)).toBe('Left unticked: 4.1 (Merge pull request 4601).')
  expect((await tool4561($, {}, 'm3')).deny).toBe('No row of this morning is left to ask Dan.')
})

test("an earlier morning's picker asked before this morning's rows are named neither marks one of them as put to Dan nor settles it (#5123)", withDeps, async ($, on) => {
  const answers: Record<string, unknown> = {}
  const { w, clock } = world(on, { pickerAnswers: answers, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }) } })
  await start($ as never, clock)
  await nightEnds($, w as never, clock, 'g0', [4601])
  await tool4561($, { rows: [DO('4.1', 4601)] }, 'm1')
  await nightEnds($, w as never, clock, 'g1', [4701])
  const both = await tool4561($, {}, 'm2')
  expect(both.result).toContain('4.1 still waits')
  const earlier = inputIn(both)
  await askPicker($, earlier, 'q1')
  const closed = await tool4561($, {}, 'm3')
  expect(closed.result).toContain('4.1 still waits')
  expect(closed.result).not.toContain('was put to Dan already')
  answers[String(earlier.questions[0]?.question)] = '4.1 Merge pull request 4601'
  await askPicker($, earlier, 'q2')
  expect((await tool4561($, {}, 'm4')).result).toContain('4.1 still waits')
  const { needs: _, ...settles } = DO('4.1', 4701)
  expect((await tool4561($, { rows: [settles] }, 'm5')).result).toContain('Leave as they are: 4.1 (Merge pull request 4701).')
})

test("what is drawn on Dan's screen after a morning picker is only what became of his answer: no picker input, tool name or instruction to the session (#5123)", withDeps, async ($, on) => {
  const answers: Record<string, unknown> = {}
  const { w, clock } = world(on, { pickerAnswers: answers, issueBodies: { 7: FLAG_BODY }, commentFails: { 7: 'HTTP 502: Bad Gateway' }, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${FLAG_NOTE}\n` } })
  await start($ as never, clock)
  await nightEnds($, w as never, clock, 'g0', [4601, 4602, 4603, 4604])
  const from = w.drawn.length
  const built = inputIn(await tool4561($, { rows: [...[4601, 4602, 4603, 4604].map((pr, k) => DO(`4.${k + 1}`, pr)), { ...FLAG_ROW, recommend: false, needs: 'only-dan-knows' }] }, 'm1'))
  const label = (b: Built4561, k: number) => String(b.questions[0]?.options[k]?.label)
  answers[String(built.questions[0]?.question)] = [label(built, 0), label(built, 1)]
  const settle = inputIn(await askPicker($, built, 'q1'))
  expect(settle.questions[0]?.options.map(o => o.label)).toEqual(['Only what I ticked', 'None of them'])
  answers[String(settle.questions[0]?.question)] = 'Only what I ticked'
  const next = inputIn(await askPicker($, settle, 'q2'))
  await askPicker($, next, 'q3')
  answers[String(next.questions[0]?.question)] = 'not today'
  await askPicker($, next, 'q4')
  answers[String(next.questions[0]?.question)] = label(next, 0)
  const flag = inputIn(await askPicker($, next, 'q5'))
  answers[String(flag.questions[0]?.question)] = label(flag, 0)
  await askPicker($, flag, 'q6')
  expect(w.drawn.slice(from)).toEqual([
    'Nothing is recorded yet for 4.1, 4.2 and 4.3: you ticked None as well as 4.1, so you are asked which you meant.',
    'Ticked: 4.1 (Merge pull request 4601). Left unticked: 4.2 and 4.3.',
    'Nothing is recorded for 4.4: you gave no answer, so it is asked again the next time you write here.',
    'Nothing is recorded for 4.4: you typed words in place of an answer, so it is asked again.',
    'Left unticked: 4.4.',
    'Your answer on o/r#7, "Keep the old flag?" ("Keep it"), could not be posted (HTTP 502: Bad Gateway), so it is not recorded as answered and is asked again.',
  ])
})

test("the guard's own question noted by a session that has closed is counted like any other question of one: asked through the guard here when it is this repository's, said as waiting when it is no open session's, and left to an open session that noted it (#4561)", withDeps, async ($, on) => {
  const guardNote = (n: Record<string, unknown>) => noted4561({ text: `The bigger version of job ${String(n.owed)}: build it as well?`, options: ['Build the bigger version too', 'Stop at what was built'], guard: 'bigger-is-better', ...n })
  const notes = [guardNote({ by: 's5', cwd: '/repo', owed: 't1' }), guardNote({ by: 's5', cwd: '/gone', owed: 't2' }), guardNote({ by: 's2', cwd: '/repo', owed: 't3' })]
  const { w, clock } = world(on, {
    open: [{ sessionId: 's2', extra: { 'scope-modes': { isInteractive: true } } }] as never,
    files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${notes.join('\n')}\n` },
  })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).toContain("1 of the night's questions is the bigger is better guard's own")
  expect(m).toContain('1 keep or build bigger question of the bigger is better guard was noted by a session that has closed, in the folder numbered 12.n in the block below.')
  expect(m).toContain('\n12.1 /gone: 1 question\n')
  expect(m).not.toContain('build it as well?')
})

test("the guard's own question noted in a worktree that is gone since is this repository's, so it is asked through the guard here (#4931)", withDeps, async ($, on) => {
  const note = noted4561({ by: 's5', cwd: '/repo/.claude/worktrees/fix-5', text: 'The bigger version of job t1: build it as well?', options: ['Build the bigger version too', 'Stop at what was built'], guard: 'bigger-is-better', owed: 't1' })
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${note}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).toContain("1 of the night's questions is the bigger is better guard's own")
  expect(m).not.toContain('12.1 ')
})

test('two questions of the same words, noted in two folders no repository is read for, each keep a number of their own (#5715)', withDeps, async ($, on) => {
  const notes = ['/one', '/two'].map(cwd => noted4561({ cwd, text: 'What should the archive be called?' }))
  const { w, clock } = world(on, { pickerAnswers: {}, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${notes.join('\n')}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).toContain('3.1 /one: What should the archive be called?')
  expect(m).toContain('3.2 /two: What should the archive be called?')
})

test('a night whose only rows are questions asked alone gets an answer from the tool, never a refusal: no picker of rows is built and each question is asked in its own picker (#4561)', withDeps, async ($, on) => {
  const answers: Record<string, unknown> = {}
  const notes = [noted4561({ cwd: '/repo', text: 'Which locale does the export use?', options: ['US English', 'UK English', 'Decide later'] }), noted4561({ cwd: '/repo', text: 'What should the archive be called?' })]
  const { w, clock } = world(on, { pickerAnswers: answers, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${notes.join('\n')}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).toContain('3.1 /repo: Which locale does the export use? (choices: US English / UK English / Decide later)')
  expect(m).toContain('3.2 /repo: What should the archive be called? (noted with no choices)')
  // Named as rows they are still refused, each sent to its own picker.
  expect((await tool4561($, { rows: [{ n: '3.1', kind: 'look', says: 'Which locale the export uses', recommend: false, needs: 'only-dan-knows', yes: 'US English', no: 'UK English' }], alone: ['3.2'] }, 'm0')).deny).toContain('row 3.1 was noted with 3 choices')
  const told = await tool4561($, { rows: [], alone: ['3.1', '3.2'] }, 'm1')
  expect(told.deny).toBeUndefined()
  expect(told.result).toBe('No row named in this call is one to tick, so it builds no picker. Now ask 3.1 and 3.2, each in its own AskUserQuestion picker, as the morning says.')
  const unasked = await tool4561($, { rows: [] }, 'm2')
  expect(unasked.deny).toContain('3.1 and 3.2 are missing')
  expect(unasked.deny).not.toContain('put to Dan already')
  const own = { questions: [{ question: '3.1 Which locale does the export use?', header: 'Locale', multiSelect: false, options: ['US English', 'UK English', 'Decide later'].map(label => ({ label, description: 'As noted overnight.' })) }] }
  answers[own.questions[0]?.question as string] = 'UK English'
  expect((await askPicker($, own as never, 'q1')).deny).toBeUndefined()
  expect(w.asked).toHaveLength(1)
  expect((await tool4561($, { rows: [], alone: ['3.1', '3.2'] }, 'm3')).deny).toContain('"alone" names 3.1, which is no question noted overnight still to ask')
  const left = await tool4561($, { rows: [], alone: ['3.2'] }, 'm4')
  expect(left.deny).toBeUndefined()
  expect(left.result).toContain('Now ask 3.2 in its own AskUserQuestion picker')
  const settled = await tool4561($, { rows: [{ n: '3.2', kind: 'look', says: 'What the archive is called', recommend: true, answer: 'Night log' }] }, 'm5')
  expect(settled.deny).toBeUndefined()
  expect(settled.result).toContain('3.2 (What the archive is called): Night log')
})

test('a question asked in its own picker counts as put to Dan once that picker reached him, answered or not (#5715)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { pickerAnswers: {}, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${noted4561({ cwd: '/repo', text: 'What should the archive be called?' })}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  expect((await tool4561($, { rows: [], alone: ['3.1'] }, 'm1')).deny).toBeUndefined()
  await askPicker($, { questions: [{ question: '3.1 What should the archive be called?', header: 'Name', multiSelect: false, options: ['Night log', 'Archive'].map(label => ({ label, description: 'A name.' })) }] } as never, 'q1')
  expect(w.asked).toHaveLength(1)
  expect((await tool4561($, { rows: [{ n: '3.1', kind: 'look', says: 'What the archive is called', recommend: true, answer: 'Night log' }] }, 'm2')).deny).toContain('name it in "alone"')
  expect((await tool4561($, { rows: [] }, 'm3')).deny).toContain('3.1 was put to Dan already')
})

test('a subagent, a picker of several questions this mod did not build, and a row with no plain words never reach Dan as the morning picker (#4561)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { pickerAnswers: {}, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }) } })
  await start($ as never, clock)
  expect(await call($ as never, bash('gh pr merge 4603 --squash', 'm1'))).toMatch(/^Blocked overnight/)
  await command($ as never, 'wake')
  await clock.settle()
  expect((await tool4561($, { rows: [{ n: '4.1', kind: 'do', says: 'Merge pull request 4603', recommend: false, needs: 'message-to-people' }], agentId: 'a1' }, 'm1')).deny).toContain('Only the main session')
  expect((await tool4561($, { rows: [{ n: '4.1', kind: 'do', says: '', recommend: false, needs: 'message-to-people' }] }, 'm1')).deny).toContain('row 4.1 needs "says"')
  const made = await tool4561($, { rows: [{ n: '4.1', kind: 'do', says: 'Merge pull request 4603', recommend: false, needs: 'message-to-people' }] }, 'm1')
  const built = inputIn(made)
  expect(built.questions[0]?.options.map(o => o.label)).toEqual(['None: run nothing (Recommended)', '4.1 Merge pull request 4603'])
  const several = { ...built, questions: [built.questions[0], { ...built.questions[0], question: 'Run the merge too?' }] }
  expect((await askPicker($, several as never, 'q1')).deny).toContain('This is not the morning picker scope modes built, to the letter')
  expect(w.asked).toEqual([])
})

test('a merge held in a worktree that is gone by the morning is still asked, and a path a held call only mentions settles nothing: the pull request outlives the worktree (#4561)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { gh: { pr: null, issues: { 4601: 'OPEN' } }, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }) } })
  await start($ as never, clock)
  expect(await call($ as never, bash('cd /repo/.claude/worktrees/fix-9 && gh pr merge 4601 --squash', 'm1'))).toMatch(/^Blocked overnight/)
  expect(await call($ as never, bash('gh pr merge 4602 --squash --body "built in /repo/.claude/worktrees/fix-9"', 'm2'))).toMatch(/^Blocked overnight/)
  await command($ as never, 'wake')
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).toContain('4.2 ')
  expect(m).not.toContain('is gone')
})
test('a morning whose rows all settle asks Dan nothing: the session is told what to do and what to leave, and each question is recorded as settled by the session, never as his answer (#5715)', withDeps, async ($, on) => {
  const notes = [noted4561({ cwd: '/repo', text: 'Which locale does the export use?', options: ['US English', 'UK English'] })]
  const { w, clock } = world(on, { pickerAnswers: {}, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${notes.join('\n')}\n` } })
  await start($ as never, clock)
  expect(await call($ as never, bash('gh pr merge 4603 --squash', 'm1'))).toMatch(/^Blocked overnight/)
  await command($ as never, 'wake')
  await clock.settle()
  const rows = [
    { n: '3.1', kind: 'look', says: 'Which locale the export uses', recommend: true, yes: 'US English', no: 'UK English' },
    { n: '4.1', kind: 'do', says: 'Merge pull request 4603', recommend: true },
  ]
  const made = await tool4561($, { rows }, 'm1')
  expect(made.deny).toBeUndefined()
  expect(made.result).toContain('No row named in this call needs Dan, so it builds no picker.')
  expect(made.result).toContain('Go by each answer you settled on, and do what it calls for: 3.1 (Which locale the export uses): US English. Do now, checking first that each is still needed: 4.1 (Merge pull request 4603).')
  expect(made.result).toContain('"Decided for you"')
  expect(made.result).not.toContain('exactly this input:')
  const recorded = Object.entries(w.files).filter(([path]) => path.startsWith(`${SLEEP}/answered/`)).map(([, text]) => JSON.parse(String(text)) as { answer: string; how?: string })
  expect(recorded.map(r => [r.answer, r.how])).toEqual([['US English', 'settled']])
  expect(w.asked).toEqual([])
  expect((await tool4561($, { rows }, 'm2')).deny).toContain('row 3.1 is no row this morning offered')
})

test('a morning with one row that needs him asks that row alone, and says what was settled beside it (#5715)', withDeps, async ($, on) => {
  const answers: Record<string, unknown> = {}
  const { w, clock } = world(on, { pickerAnswers: answers, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }) } })
  await start($ as never, clock)
  expect(await call($ as never, bash('gh pr merge 4603 --squash', 'm1'))).toMatch(/^Blocked overnight/)
  expect(await call($ as never, bash('gh pr merge 4604 --squash', 'm2'))).toMatch(/^Blocked overnight/)
  await command($ as never, 'wake')
  await clock.settle()
  const made = await tool4561($, { rows: [{ n: '4.1', kind: 'do', says: 'Merge pull request 4603', recommend: false }, { n: '4.2', kind: 'do', says: 'Merge pull request 4604, which emails every customer', recommend: false, needs: 'message-to-people' }] }, 'm1')
  expect(made.result).toContain('Leave as they are: 4.1 (Merge pull request 4603).')
  const built = inputIn(made)
  expect(built.questions).toHaveLength(1)
  expect(built.questions[0]?.options.map(o => o.label)).toEqual(['None: run nothing (Recommended)', '4.2 Merge pull request 4604, which emails eve...'])
  answers[String(built.questions[0]?.question)] = 'None: run nothing (Recommended)'
  expect((await askPicker($, built, 'q1')).deny).toBeUndefined()
  expect(w.asked).toHaveLength(1)
})

test('a row Dan left unanswered is his from then on: a later call asks it again and never settles it (#5715)', withDeps, async ($, on) => {
  const answers: Record<string, unknown> = {}
  const { w, clock } = world(on, { pickerAnswers: answers, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }) } })
  await start($ as never, clock)
  expect(await call($ as never, bash('gh pr merge 4603 --squash', 'm1'))).toMatch(/^Blocked overnight/)
  await command($ as never, 'wake')
  await clock.settle()
  const row = { n: '4.1', kind: 'do', says: 'Merge pull request 4603, which emails every customer', recommend: true }
  const built = inputIn(await tool4561($, { rows: [{ ...row, needs: 'message-to-people' }] }, 'm1'))
  answers[String(built.questions[0]?.question)] = 'who gets that email?'
  expect((await askPicker($, built, 'q1')).context?.join('\n')).toContain('Nothing is recorded for 4.1')
  for (const [id, again] of [['m2', row], ['m3', { ...row, needs: 'message-to-people' }]] as const) {
    const made = await tool4561($, { rows: [again] }, id)
    expect(made.deny).toBeUndefined()
    expect(inputIn(made).questions).toHaveLength(1)
    expect(made.result).not.toContain('settled on your own recommendation')
  }
  expect(w.asked).toHaveLength(1)
})

test('naming the proposed issues left unfiled needs no row, and is kept even where the rows beside it are refused (#5715)', withDeps, async ($, on) => {
  const issue = JSON.stringify({ v: 1, generation: 'g0', at: T0 - MIN, kind: 'issue', by: 's1', repo: 'o/r', title: 'Totals page is slow', priority: 'p3', labels: ['performance'], milestone: 'Ungrouped', text: 'Seen once.' })
  const { w, clock } = world(on, { pickerAnswers: {}, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${issue}\n` } })
  await start($ as never, clock)
  expect(await call($ as never, bash('gh pr merge 4603 --squash', 'm1'))).toMatch(/^Blocked overnight/)
  await command($ as never, 'wake')
  await clock.settle()
  expect(morningOf(w)[0]).toContain('1.1 o/r: Totals page is slow')
  const alone = await tool4561($, { unfiled: ['1.1'] }, 'm1')
  expect(alone.deny).toBeUndefined()
  expect(alone.result).toContain('1.1 is kept as left unfiled')
  expect(alone.result).toContain('4.1 still waits')
  const unheld = await tool4561($, { unfiled: ['1.9'] }, 'm1b')
  expect(`${unheld.deny ?? ''}${unheld.result ?? ''}`).toContain('no proposed issue is held under that number')
  const refused = await tool4561($, { rows: [], unfiled: ['1.1'] }, 'm2')
  expect(refused.deny).toContain('4.1 is missing')
  expect(refused.deny).toContain('1.1 is kept as left unfiled')
})

const FLAG_BODY = ['The bug.', '', '## Open questions', '', '- [ ] Keep the old flag?', ''].join('\n')
const FLAG_NOTE = noted4561({ repo: 'o/r', issue: 7, text: 'Keep the old flag?', options: ['Keep it', 'Drop it'] })
const FLAG_ROW = { n: '3.1', kind: 'look', says: 'Whether to keep the old flag', recommend: true, yes: 'Keep it', no: 'Drop it' }
const flagRecords = (w: { files: Record<string, unknown> }) => Object.entries(w.files).filter(([path]) => path.startsWith(`${SLEEP}/answered/`)).map(([, text]) => JSON.parse(String(text)) as { answer: string; how?: string })

const FLAG_G1 = `${FLAG_NOTE.replace('"g0"', '"g1"')}\n`
for (const { how, closes } of [
  { how: 'closed', closes: true },
  { how: 'built into a later picker and never shown', closes: false },
])
  test(`a question from the night that was ${how} is still his when the next morning offers it, and never settled without him (#5123)`, withDeps, async ($, on) => {
    const { w, clock } = world(on, { pickerAnswers: {}, issueBodies: { 7: FLAG_BODY }, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${FLAG_NOTE}\n` } })
    await start($ as never, clock)
    await nightEnds($, w as never, clock, 'g0', closes ? [] : [4601])
    const built = inputIn(await tool4561($, { rows: [...(closes ? [] : [DO('4.1', 4601)]), { ...FLAG_ROW, needs: 'design' }] }, 'm1'))
    if (closes) expect((await askPicker($, built, 'q1')).context?.join('\n')).toContain('still owed to him')
    w.files[NOTES.replace('g0', 'g1')] = FLAG_G1
    await nightEnds($, w as never, clock, 'g1', [])
    expect((await tool4561($, {}, 'm2')).result).toContain('3.1 still waits')
    const named = await tool4561($, { rows: [{ ...FLAG_ROW, recommend: false, answer: 'Drop it' }] }, 'm3')
    expect(named.result).not.toContain('settled on your own recommendation')
    expect(named.result).not.toContain('was put to Dan already')
    expect(inputIn(named).questions[0]?.options.map(o => o.label).join()).toContain('3.1 Whether to keep the old flag')
    expect(flagRecords(w)).toEqual([])
  })

test('a question asked alone and closed is still his when the next morning offers it (#5123)', withDeps, async ($, on) => {
  const note = noted4561({ repo: 'o/r', issue: 7, text: 'Keep the old flag?', options: ['Keep it', 'Drop it', 'Ask again in a month'] })
  const { w, clock } = world(on, { pickerAnswers: {}, issueBodies: { 7: FLAG_BODY }, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${note}\n` } })
  await start($ as never, clock)
  await nightEnds($, w as never, clock, 'g0', [])
  await tool4561($, { rows: [], alone: ['3.1'] }, 'm1')
  await askPicker($, { questions: [{ question: '3.1 Keep the old flag?', header: 'Flag', multiSelect: false, options: ['Keep it', 'Drop it', 'Ask again in a month'].map(label => ({ label, description: 'What it does.' })) }] } as never, 'q1')
  w.files[NOTES.replace('g0', 'g1')] = `${note.replace('"g0"', '"g1"')}\n`
  await nightEnds($, w as never, clock, 'g1', [])
  const named = await tool4561($, { rows: [{ ...FLAG_ROW, recommend: false, answer: 'Drop it' }] }, 'm2')
  expect(named.deny).toContain('name it in "alone" and ask it in its own picker')
  expect(flagRecords(w)).toEqual([])
})

for (const { name, heard, asks } of [
  { name: 'is asked while the interview he asked for is running', heard: T0, asks: true },
  { name: 'is settled once that interview has gone three hours without an answer', heard: T0 - 3 * 3_600_000, asks: false },
])
  test(`a question noted overnight ${name} (#5715)`, withDeps, async ($, on) => {
    const { w, clock } = world(on, { pickerAnswers: {}, issueBodies: { 7: FLAG_BODY }, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${FLAG_NOTE}\n` } })
    on('state.get', ($, e, next) => {
      const { plugin, key } = e as { plugin?: string; key?: string }
      const value = plugin !== 'picker-manners' ? undefined : key === 'interview' ? true : key === 'interviewAt' ? heard : undefined
      return value === undefined ? next(e) : ({ value: { value, version: 1 } } as never)
    })
    await start($ as never, clock)
    await command($ as never, 'wake')
    await clock.settle()
    const said = await tool4561($, { rows: [FLAG_ROW] }, 'm1')
    expect(said.deny).toBeUndefined()
    expect(flagRecords(w).map(r => r.how)).toEqual(asks ? [] : ['settled'])
  })

for (const [what, carried, asks] of [
  ['he typed in the session that handed over', [{ said: ['Ask me about the old flag, always.'], pasted: [] }], true],
  ['of a session whose words were not carried', [{ missing: 'the handoff was saved without them' }], false],
] as const)
  test(`a question noted overnight is ${asks ? 'asked' : 'refused as his'} on words ${what} (#5797)`, withDeps, async ($, on) => {
    const { w, clock } = world(on, { pickerAnswers: {}, issueBodies: { 7: FLAG_BODY }, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${FLAG_NOTE}\n` } })
    on('state.get', ($, e, next) => {
      const { plugin, key } = e as { plugin?: string; key?: string }
      return plugin === 'handoff' && key === 'carried' ? ({ value: { value: carried, version: 1 } } as never) : next(e)
    })
    await start($ as never, clock)
    await command($ as never, 'wake')
    await clock.settle()
    const said = await tool4561($, { rows: [{ ...FLAG_ROW, needs: 'he-asked', quote: 'ask me about the old flag' }] }, 'm1')
    if (asks) expect(said.deny).toBeUndefined()
    else expect(said.deny).toContain('could not be read (the handoff was saved without them)')
    expect(flagRecords(w)).toEqual([])
  })

test('a question settled whose post fails is still to settle, and posts when it is settled again (#5715)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { pickerAnswers: {}, issueBodies: { 7: FLAG_BODY }, commentFails: { 7: 'HTTP 502: Bad Gateway' }, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${FLAG_NOTE}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const failed = await tool4561($, { rows: [FLAG_ROW] }, 'm1')
  expect(failed.result).toContain('could not be posted (HTTP 502: Bad Gateway), so it is not recorded: name row 3.1 to this tool again.')
  expect(w.toasts.filter(t => t.includes('could not be posted'))).toEqual(['What the session settled for you on o/r#7, "Keep the old flag?" ("Keep it"), could not be posted (HTTP 502: Bad Gateway), so it is not recorded, and the session tries again.'])
  expect(failed.result).not.toContain('is asked again')
  expect(failed.result).not.toContain('Go by each answer you settled on')
  expect(flagRecords(w)).toEqual([])
  w.o.commentFails = {}
  const again = await tool4561($, { rows: [FLAG_ROW] }, 'm2')
  expect(again.deny).toBeUndefined()
  expect(w.comments.map(c => c.body.split(',')[0])).toEqual(['**Settled without asking Dan'])
  expect(w.comments[0]?.body).toContain('by the session that took up the morning: its own choice, or what had happened since the question was noted.')
  expect(flagRecords(w).map(r => [r.answer, r.how])).toEqual([['Keep it', 'settled']])
  expect((await tool4561($, { rows: [FLAG_ROW] }, 'm3')).deny).toContain('row 3.1 is no row this morning offered')
})

test('a question another session has begun posting for Dan stays to be settled until his answer has landed, and is never settled over it (#5715)', withDeps, async ($, on) => {
  const key = settledKey('o/r', { issue: 7, text: 'Keep the old flag?' })
  const { w, clock } = world(on, { pickerAnswers: {}, issueBodies: { 7: FLAG_BODY }, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${FLAG_NOTE}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  w.files[`${SLEEP}/morning-posts/${key}`] = 's2'
  const begun = await tool4561($, { rows: [FLAG_ROW] }, 'm1')
  expect(begun.result).toContain('no record says his answer landed')
  expect(begun.result).toContain('name row 3.1 to this tool again')
  expect(begun.result).toContain(`remove ${SLEEP}/morning-posts/${key}`)
  expect(begun.result).not.toContain('Go by each answer you settled on')
  expect(w.comments).toEqual([])
  w.files[`${SLEEP}/answered/${key}.json`] = JSON.stringify({ repo: 'o/r', issue: 7, text: 'Keep the old flag?', answer: 'Drop it', at: T0, by: 's2' })
  const landed = await tool4561($, { rows: [FLAG_ROW] }, 'm2')
  expect(landed.result).toContain('Dan answered 3.1 himself')
  expect(landed.result).not.toContain('Go by each answer you settled on')
  expect(w.comments).toEqual([])
  expect((await tool4561($, { rows: [FLAG_ROW] }, 'm3')).deny).toContain('row 3.1 is no row this morning offered')
})

test('a question Dan answered at bedtime, which leaves no claim, is never settled over (#5715)', withDeps, async ($, on) => {
  const key = settledKey('o/r', { issue: 7, text: 'Keep the old flag?' })
  const { w, clock } = world(on, { pickerAnswers: {}, issueBodies: { 7: FLAG_BODY }, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${FLAG_NOTE}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const his = JSON.stringify({ repo: 'o/r', issue: 7, text: 'Keep the old flag?', answer: 'Drop it', at: T0, by: 's2' })
  w.files[`${SLEEP}/answered/${key}.json`] = his
  const r = await tool4561($, { rows: [FLAG_ROW] }, 'm1')
  expect(r.result).toContain('Dan answered 3.1 himself')
  expect(r.result).not.toContain('Go by each answer you settled on')
  expect(w.comments).toEqual([])
  expect(w.files[`${SLEEP}/answered/${key}.json`]).toBe(his)
})

test('a question another session settled first is said to stand as posted, never beside this session\'s own choice (#5715)', withDeps, async ($, on) => {
  const key = settledKey('o/r', { issue: 7, text: 'Keep the old flag?' })
  const { w, clock } = world(on, { pickerAnswers: {}, issueBodies: { 7: FLAG_BODY }, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${FLAG_NOTE}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  w.files[`${SLEEP}/morning-posts/${key}-settled`] = 's2'
  w.files[`${SLEEP}/answered/${key}.json`] = JSON.stringify({ repo: 'o/r', issue: 7, text: 'Keep the old flag?', answer: 'Drop it', at: T0, by: 's2', how: 'settled' })
  const r = await tool4561($, { rows: [FLAG_ROW] }, 'm1')
  expect(r.result).toContain('is posted on o/r#7 already, by another session')
  expect(r.result).toContain('Go by what is posted there.')
  expect(r.result).not.toContain('Go by each answer you settled on')
  expect(w.comments).toEqual([])
})

test('a question Dan ticked whose post fails is asked again, still with no recommendation where only he has the fact (#5715)', withDeps, async ($, on) => {
  const answers: Record<string, unknown> = {}
  const { w, clock } = world(on, { pickerAnswers: answers, issueBodies: { 7: FLAG_BODY }, commentFails: { 7: 'HTTP 502: Bad Gateway' }, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${FLAG_NOTE}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const built = inputIn(await tool4561($, { rows: [{ ...FLAG_ROW, recommend: false, needs: 'only-dan-knows' }] }, 'm1'))
  const [question] = built.questions
  answers[String(question?.question)] = question?.options.find(o => o.label.startsWith('3.1'))?.label
  const answered = (await askPicker($, built, 'q1')).context?.join('\n')
  expect(answered).toContain('could not be posted (HTTP 502: Bad Gateway), so it is not recorded as answered and is asked again')
  expect(answered).toContain('Call mcp__scope-modes__morning_picker again with row 3.1')
  expect(answered).not.toContain('Do each now')
  w.o.commentFails = {}
  const again = await tool4561($, { rows: [{ ...FLAG_ROW, recommend: false }] }, 'm2')
  expect(again.deny).toBeUndefined()
  const second = inputIn(again)
  expect(second.questions[0]?.question).toMatch(/3\.1 is yours to say\.$/)
  expect(second.questions[0]?.options.map(o => o.label).join('\n')).not.toContain('(Recommended)')
  expect((await askPicker($, second, 'q2')).context?.join('\n')).toContain('is posted on o/r#7 as his dated decision')
  expect((await tool4561($, { rows: [FLAG_ROW] }, 'm3')).deny).toContain('row 3.1 is no row this morning offered')
})

test('a row whose post failed is named again by itself, while another already put to Dan waits for his answer (#5715)', withDeps, async ($, on) => {
  const second = noted4561({ repo: 'o/r', issue: 8, text: 'Keep the old name?', options: ['Keep it', 'Drop it'] })
  const { w, clock } = world(on, { pickerAnswers: {}, issueBodies: { 7: FLAG_BODY, 8: FLAG_BODY.replace('flag', 'name') }, commentFails: { 8: 'HTTP 502: Bad Gateway' }, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${FLAG_NOTE}\n${second}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const name = { ...FLAG_ROW, n: '3.2', says: 'Whether to keep the old name' }
  const first = await tool4561($, { rows: [{ ...FLAG_ROW, recommend: false, needs: 'only-dan-knows' }, name] }, 'm1')
  expect(first.result).toContain('name row 3.2 to this tool again.')
  w.o.commentFails = {}
  const again = await tool4561($, { rows: [name] }, 'm2')
  expect(again.deny).toBeUndefined()
  expect(inputIn(again)).toEqual(inputIn(first))
  expect(again.result).not.toContain('put to Dan already')
  expect(w.comments.map(c => c.issue)).toEqual(['8'])
})

test('an answer to a question asked in its own picker whose post fails is asked again in its own picker (#5715)', withDeps, async ($, on) => {
  const note = noted4561({ repo: 'o/r', issue: 7, text: 'Keep the old flag?', options: ['Keep it', 'Drop it', 'Rename it'] })
  const asked = '3.1 Keep the old flag?'
  const { clock } = world(on, { pickerAnswers: { [asked]: 'Drop it' }, issueBodies: { 7: FLAG_BODY }, commentFails: { 7: 'HTTP 502: Bad Gateway' }, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${note}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const question = { question: asked, header: 'Flag', multiSelect: false, options: ['Keep it', 'Drop it', 'Rename it'].map(label => ({ label, description: 'x' })) }
  const said = (await askPicker($, { questions: [question], metadata: { needs: 'only-dan-knows' } } as never, 'q1')).context?.join('\n')
  expect(said).toContain('is not recorded as answered and is asked again')
  expect(said).toContain('Ask 3.1 again in its own AskUserQuestion picker, its question opening with exactly these words, since his answer is recorded only for them: "3.1 Keep the old flag?"')
  expect(said).not.toContain('Call mcp__scope-modes__morning_picker again')
})

test('an "unfiled" that is no list of numbers is refused by name, and nothing beside it is built (#5715)', withDeps, async ($, on) => {
  const { clock } = world(on, { pickerAnswers: {}, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${noted4561({ repo: 'o/r', issue: 1, text: 'Keep flag 1?', options: ['Keep it', 'Drop it'] })}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  for (const unfiled of ['1.1', { n: '1.1' }, [1.1], null])
    expect((await tool4561($, { rows: [FLAG_ROW], unfiled }, 'm1')).deny).toContain('"unfiled" is not a list of proposal numbers')
})

test('a row already put to Dan is never named as one still to name when issues are left unfiled (#5715)', withDeps, async ($, on) => {
  const issue = JSON.stringify({ v: 1, generation: 'g0', at: T0 - MIN, kind: 'issue', by: 's1', repo: 'o/r', title: 'Totals page is slow', priority: 'p3', labels: ['performance'], milestone: 'Ungrouped', text: 'Seen once.' })
  const { clock } = world(on, { pickerAnswers: {}, issueBodies: { 7: FLAG_BODY }, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${FLAG_NOTE}\n${issue}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const built = await tool4561($, { rows: [{ ...FLAG_ROW, recommend: false, needs: 'only-dan-knows' }] }, 'm1')
  const unsent = await tool4561($, { unfiled: ['1.1'] }, 'm2')
  expect(inputIn(unsent)).toEqual(inputIn(built))
  expect(unsent.result).not.toContain('still waits')
  await askPicker($, inputIn(built), 'q1')
  const left = await tool4561($, { unfiled: ['1.1'] }, 'm3')
  expect(left.result).toContain('1.1 is kept as left unfiled')
  expect(inputIn(left)).toEqual(inputIn(built))
  expect(left.result).not.toContain('still waits')
})

test('rows named again while pickers wait keep every other row still waiting, and no row is asked twice (#5715, #5123)', withDeps, async ($, on) => {
  const answers: Record<string, unknown> = {}
  const issues = [1, 2, 3, 4, 5]
  const notes = issues.map(i => noted4561({ repo: 'o/r', issue: i, text: `Keep flag ${i}?`, options: ['Keep it', 'Drop it'] }))
  const { w, clock } = world(on, { pickerAnswers: answers, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${notes.join('\n')}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const rows = issues.map(i => ({ ...FLAG_ROW, n: `3.${i}`, says: `Whether to keep flag ${i}`, recommend: false, needs: 'only-dan-knows' }))
  const asked = (built: Built4561) => built.questions.flatMap(q => q.options.map(o => /^3\.\d/.exec(o.label)?.[0]).filter(Boolean))
  expect((await tool4561($, { rows }, 'm1')).deny).toBeUndefined()
  const again = inputIn(await tool4561($, { rows: [{ ...rows[4], says: 'Whether to keep the fifth flag' }] }, 'm2'))
  expect(asked(again)).toHaveLength(3)
  answers[String(again.questions[0]?.question)] = again.questions[0]?.options.find(o => o.label.startsWith('None'))?.label
  const rest = inputIn(await askPicker($, again, 'q1'))
  expect([...asked(again), ...asked(rest)].sort()).toEqual(['3.1', '3.2', '3.3', '3.4', '3.5'])
  expect(w.asked).toHaveLength(1)
})

test('a picker he closed is not asked again in the same breath, and the same one comes back when the tool is called with nothing (#5123)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { pickerAnswers: {}, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }) } })
  await start($ as never, clock)
  expect(await call($ as never, bash('gh pr merge 4603 --squash', 'h1'))).toMatch(/^Blocked overnight/)
  await command($ as never, 'wake')
  await clock.settle()
  const built = inputIn(await tool4561($, { rows: [{ n: '4.1', kind: 'do', says: 'Merge pull request 4603', recommend: false, needs: 'message-to-people' }] }, 'm1'))
  const said = (await askPicker($, built, 'q1')).context?.join('\n') ?? ''
  expect(said).toContain('Nothing is recorded for 4.1: he gave that question no answer.')
  expect(said).toContain('Do not ask it again now: the next time he writes in this session')
  expect(inputIn(await tool4561($, {}, 'm2'))).toEqual(built)
  expect(w.asked).toHaveLength(1)
})

test("an earlier morning's question whose answer could not be posted stays in the pickers left, and is asked from there (#5123)", withDeps, async ($, on) => {
  const answers: Record<string, unknown> = {}
  const { w, clock } = world(on, { pickerAnswers: answers, issueBodies: { 7: FLAG_BODY }, commentFails: { 7: 'HTTP 502: Bad Gateway' }, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${FLAG_NOTE}\n` } })
  await start($ as never, clock)
  await nightEnds($, w as never, clock, 'g0', [])
  await tool4561($, { rows: [{ ...FLAG_ROW, recommend: false, needs: 'only-dan-knows' }] }, 'm1')
  await nightEnds($, w as never, clock, 'g1', [])
  expect((await tool4561($, { rows: [{ ...FLAG_ROW, recommend: false, needs: 'only-dan-knows' }] }, 'm2')).deny).toContain('row 3.1 is no row this morning offered')
  const carried = inputIn(await tool4561($, {}, 'm3'))
  expect(carried.questions[0]?.question).toContain('Still waiting from before: 3.1.')
  const tick = carried.questions[0]?.options.find(o => o.label.startsWith('3.1'))?.label
  answers[String(carried.questions[0]?.question)] = tick
  const failed = (await askPicker($, carried, 'q1')).context?.join('\n') ?? ''
  expect(failed).toContain('could not be posted (HTTP 502: Bad Gateway), so it is not recorded as answered and is asked again')
  expect(failed).toContain('3.1 is a row of an earlier morning, which the tool no longer takes by name: it is kept in the pickers left, so ask it from there.')
  expect(failed).not.toContain('Dan ticked 3.1')
  const again = inputIn({ context: [failed] })
  expect(again.questions[0]?.question).toContain('Still waiting from before: 3.1.')
  expect(inputIn(await tool4561($, {}, 'm4'))).toEqual(again)
  w.o.commentFails = {}
  answers[String(again.questions[0]?.question)] = tick
  expect((await askPicker($, again, 'q2')).context?.join('\n')).toContain('is posted on o/r#7 as his dated decision')
  expect(flagRecords(w).map(r => r.answer)).toEqual(['Keep it'])
  expect((await tool4561($, {}, 'm5')).deny).toBe('No row of this morning is left to ask Dan.')
})

test('what Dan ticked is handed to the session to do once a later picker goes unanswered, and by the tool called with nothing, once (#5123)', withDeps, async ($, on) => {
  const answers: Record<string, unknown> = {}
  const { w, clock } = world(on, { pickerAnswers: answers, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }) } })
  await start($ as never, clock)
  await nightEnds($, w as never, clock, 'g0', [4601, 4602, 4603, 4604, 4605, 4606, 4607])
  const rows = [4601, 4602, 4603, 4604, 4605, 4606, 4607].map((pr, k) => DO(`4.${k + 1}`, pr))
  const one = inputIn(await tool4561($, { rows }, 'm1'))
  answers[String(one.questions[0]?.question)] = ['4.1 Merge pull request 4601', '4.3 Merge pull request 4603']
  const first = await askPicker($, one, 'q1')
  expect(first.context?.join('\n')).toContain('Dan ticked 4.1 (Merge pull request 4601); 4.3 (Merge pull request 4603). Do each once he has answered the pickers left')
  const HELD = 'He ticked 4.1 (Merge pull request 4601); 4.3 (Merge pull request 4603) in the pickers he answered before. Do each now, checking first that it is still needed: they do not wait on the rows still owed to him.'
  const two = inputIn(first)
  const closed = (await askPicker($, two, 'q2')).context?.join('\n') ?? ''
  expect(closed).toContain('Nothing is recorded for 4.4, 4.5 and 4.6: he gave that question no answer.')
  expect(closed).toContain(HELD)
  expect((await tool4561($, {}, 'm2')).result).not.toContain('He ticked')
  answers[String(two.questions[0]?.question)] = '4.5 Merge pull request 4605'
  const second = await askPicker($, two, 'q3')
  expect(second.context?.join('\n')).toContain('Dan ticked 4.5 (Merge pull request 4605). Do it once he has answered the pickers left')
  const back = await tool4561($, {}, 'm3')
  expect(back.result).toContain('He ticked 4.5 (Merge pull request 4605) in the pickers he answered before. Do it now, checking first that it is still needed: it does not wait on the rows still owed to him.')
  expect(inputIn(back)).toEqual(inputIn(second))
  expect((await tool4561($, {}, 'm4')).result).not.toContain('He ticked')
  const three = inputIn(back)
  answers[String(three.questions[0]?.question)] = '4.7 Merge pull request 4607'
  const last = (await askPicker($, three, 'q4')).context?.join('\n') ?? ''
  expect(last).toContain('Dan ticked 4.7 (Merge pull request 4607). Do it now')
  expect(last).not.toContain('He ticked')
})

test('the last picker restates what he ticked in the ones before it, so nothing ticked waits on what the session remembers (#5123)', withDeps, async ($, on) => {
  const answers: Record<string, unknown> = {}
  const { w, clock } = world(on, { pickerAnswers: answers, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }) } })
  await start($ as never, clock)
  await nightEnds($, w as never, clock, 'g0', [4601, 4602, 4603, 4604])
  const one = inputIn(await tool4561($, { rows: [4601, 4602, 4603, 4604].map((pr, k) => DO(`4.${k + 1}`, pr)) }, 'm1'))
  answers[String(one.questions[0]?.question)] = '4.2 Merge pull request 4602'
  const two = inputIn(await askPicker($, one, 'q1'))
  answers[String(two.questions[0]?.question)] = 'None: run nothing (Recommended)'
  const last = (await askPicker($, two, 'q2')).context?.join('\n') ?? ''
  expect(last).toContain('That was the last picker. He ticked 4.2 (Merge pull request 4602) in the pickers he answered before. Do it now, checking first that it is still needed.')
})

test('a row the session settled whose record failed is never listed as one to ask Dan after the last picker: it is named to the tool again (#5123)', withDeps, async ($, on) => {
  const answers: Record<string, unknown> = {}
  const second = noted4561({ repo: 'o/r', issue: 8, text: 'Keep the old name?', options: ['Keep it', 'Drop it'] })
  const { clock } = world(on, { pickerAnswers: answers, issueBodies: { 7: FLAG_BODY, 8: FLAG_BODY.replace('flag', 'name') }, commentFails: { 8: 'HTTP 502: Bad Gateway' }, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${FLAG_NOTE}\n${second}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const made = await tool4561($, { rows: [{ ...FLAG_ROW, recommend: false, needs: 'only-dan-knows' }, { ...FLAG_ROW, n: '3.2', says: 'Whether to keep the old name' }] }, 'm1')
  expect(made.result).toContain('name row 3.2 to this tool again.')
  const built = inputIn(made)
  answers[String(built.questions[0]?.question)] = built.questions[0]?.options.find(o => o.label.startsWith('3.1'))?.label
  const last = (await askPicker($, built, 'q1')).context?.join('\n') ?? ''
  expect(last).not.toContain('Still to ask')
  expect(last).toContain('What you settled for 3.2 could not be recorded, so it is still to settle: name it to mcp__scope-modes__morning_picker again.')
})

test('a session that ends with pickers waiting carries none of them, nor the rows behind them, into the next conversation (#5123)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { pickerAnswers: {}, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }) } })
  await start($ as never, clock)
  await nightEnds($, w as never, clock, 'g0', [4601])
  await turnStart($, 'morning')
  expect((await tool4561($, { rows: [DO('4.1', 4601)] }, 'm1')).deny).toBeUndefined()
  await $.session.end({ sessionId: 's1', reason: 'clear' } as never)
  await turnStart($, 'new')
  await turnEnd($, 'new')
  await clock.settle()
  expect(((await say($ as never, 'hello')) as { context?: string[] }).context?.join('\n') ?? '').not.toContain('morning_picker')
  expect((await tool4561($, {}, 'm2')).deny).toBe('There is no morning to ask about in this session: sleep mode handed it no rows.')
  expect(w.asked).toHaveLength(0)
})

test('a question whose picker failed before Dan saw it is not taken as put to him (#5715)', withDeps, async ($, on) => {
  const issue = JSON.stringify({ v: 1, generation: 'g0', at: T0 - MIN, kind: 'issue', by: 's1', repo: 'o/r', title: 'Totals page is slow', priority: 'p3', labels: ['performance'], milestone: 'Ungrouped', text: 'Seen once.' })
  const asked = '3.1 Keep the old flag?'
  const { w, clock } = world(on, { issueAnswers: { [asked]: '__failed' }, issueBodies: { 7: FLAG_BODY }, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${FLAG_NOTE}\n${issue}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const question = { question: asked, header: 'Flag', multiSelect: false, options: [{ label: 'Keep it', description: 'x' }, { label: 'Drop it', description: 'y' }] }
  await askPicker($, { questions: [question], metadata: { needs: 'only-dan-knows' } } as never, 'q1')
  expect((await tool4561($, { unfiled: ['1.1'] }, 'm1')).result).not.toContain('put to Dan already')
  w.o.pickerAnswers = {}
  await askPicker($, { questions: [question], metadata: { needs: 'only-dan-knows' } } as never, 'q2')
  expect((await tool4561($, { unfiled: ['1.1'] }, 'm2')).result).toContain('3.1 was put to Dan already')
})

test('his answer is never called posted on the strength of what a session settled (#5715)', withDeps, async ($, on) => {
  const key = settledKey('o/r', { issue: 7, text: 'Keep the old flag?' })
  const asked = '3.1 Keep the old flag?'
  const { w, clock } = world(on, { pickerAnswers: { [asked]: 'Drop it' }, issueBodies: { 7: FLAG_BODY }, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${FLAG_NOTE}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  w.files[`${SLEEP}/morning-posts/${key}`] = 's2'
  w.files[`${SLEEP}/answered/${key}.json`] = JSON.stringify({ repo: 'o/r', issue: 7, text: 'Keep the old flag?', answer: 'Keep it', at: T0, by: 's3', how: 'settled' })
  const question = { question: asked, header: 'Flag', multiSelect: false, options: [{ label: 'Keep it', description: 'x' }, { label: 'Drop it', description: 'y' }] }
  const said = (await askPicker($, { questions: [question], metadata: { needs: 'only-dan-knows' } } as never, 'q1')).context?.join('\n')
  expect(said).toContain('no record says the post landed')
  expect(said).not.toContain('is posted on o/r#7 already')
  expect(w.comments).toEqual([])
})

test('an answer Dan gives after a session settled the same question is posted as his decision and replaces what was settled (#5715)', withDeps, async ($, on) => {
  const asked = '3.1 Keep the old flag?'
  const { w, clock } = world(on, { pickerAnswers: { [asked]: 'Drop it' }, issueBodies: { 7: FLAG_BODY }, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${FLAG_NOTE}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  await tool4561($, { rows: [FLAG_ROW] }, 'm1')
  expect(w.edits.at(-1)?.body).toContain('Keep it, settled without asking Dan)')
  w.o.issueBodies = { 7: w.edits.at(-1)?.body as string }
  const question = { question: asked, header: 'Flag', multiSelect: false, options: [{ label: 'Keep it', description: 'x' }, { label: 'Drop it', description: 'y' }] }
  const r = await askPicker($, { questions: [question] } as never, 'q1')
  expect(w.comments).toHaveLength(2)
  expect(w.comments[1]?.body).toMatch(/^\*\*Decision from Dan, [^]*Answer: Drop it$/)
  expect(r.context?.join('\n')).toContain('Dan\'s answer to 3.1 ("Drop it") is posted on o/r#7 as his dated decision')
  expect(flagRecords(w).map(x => [x.answer, x.how])).toEqual([['Drop it', undefined]])
  expect(w.edits.at(-1)?.body).toMatch(/- \[x\] Keep the old flag\? \(answered \d{4}-\d{2}-\d{2} ET: Drop it\)/)
  expect(w.edits.at(-1)?.body).not.toContain('settled without asking Dan')
})

// The last line of the file (#3446): its closing checks read every world above.
closingChecks({ holds: ['morning'] })
