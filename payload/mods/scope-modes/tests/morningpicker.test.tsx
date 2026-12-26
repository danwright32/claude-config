import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { settledKey } from '../hooks/settled.ts'
import { asleepRecord, bash, call, closingChecks, command, CURRENT, MIN, SLEEP, start, T0, type $T, withDeps, world } from './engine-harness.tsx'

const NOTES = `${SLEEP}/notes/g0.jsonl`
const NEEDS_AT = `${SLEEP}/notes/g0.needs.json`
const needsFixture = (rows: Record<string, unknown>[], final = false) => JSON.stringify({ v: 1, generation: 'g0', final, rows })
const CLOSED_NIGHT = { mayDeploy: [], mergeOnly: [], closed: [{ repo: 'o/r', why: 'o/r waits overnight' }] }
const morningOf = (w: { prompts: string[] }) => w.prompts.filter(p => p.startsWith('Dan is up'))
type Turns = { turn: { start: (e: never) => Promise<unknown>; complete: (e: never) => Promise<unknown> } }
const turnStart = ($: unknown, turnId: string, text = 'go') => ($ as Turns).turn.start({ text, turnId } as never)
const turnEnd = ($: unknown, turnId: string, reason = 'answer') => ($ as Turns).turn.complete({ answer: 'Done.', durationMs: 1, isAborted: false, turnId, reason } as never)

// #4561: the morning of 2026-12-06 asked 35 pickers, one a row: 16 keep or build bigger, 8 merge sign
// offs, 6 held commands, 3 refused actions, and 2 asked again after a typed reply. A morning of that
// shape, in words of its own, replayed here: every AskUserQuestion call that reaches the dialog is
// counted, and the count the next night's report reads is kept.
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
// What the bigger is better guard's batch tool hands over for sixteen such rows, as its own tests pin it.
const GUARD_BESIDE = {
  source: 'bigger-is-better-owed:b1',
  question: {
    question: ['16 jobs were built as you asked while you were gone, each with a bigger version on offer:', ...[1, 2, 3, 4, 5, 6, 7, 8].map(k => `${k}. Job ${k}`), "and 8 more, named in the guard's line above.", '', 'Recommended: keep all 16 as built. Each was a small fix.'].join('\n'),
    header: 'On return',
    multiSelect: false,
    options: [
      { label: 'Keep all 16 as built (Recommended)', description: 'No bigger version is built.' },
      { label: 'Choose which myself', description: 'Nothing is recorded yet: you tick or name them, then confirm that here.' },
    ],
  },
  rows: Array.from({ length: 16 }, (_, i) => ({ key: `t${i + 1}`, label: `Job ${i + 1}`, description: 'You get: a faster page' })),
}
type Built4561 = { questions: { question: string; options: { label: string }[] }[]; metadata: { source: string; parts: string[] } }
const tool4561 = async ($: unknown, input: Record<string, unknown>, id: string) => (await ($ as $T).tool.call({ tool: MORNING_PICKER, tool_use_id: id, ...input } as never)) as { deny?: string; result?: string; context?: string[] }
const inputIn = (r: { result?: string }): Built4561 => {
  const line = String(r.result).split('\n').find(l => l.includes('exactly this input:')) ?? ''
  return JSON.parse(line.slice(line.indexOf('exactly this input:') + 'exactly this input:'.length))
}
const askPicker = async ($: unknown, built: Built4561, id: string) => (await ($ as $T).tool.call({ tool: 'AskUserQuestion', tool_use_id: id, ...built } as never)) as { deny?: string; result?: unknown; context?: string[] }

test('a morning shaped like 2026-12-06, which asked 35 pickers, asks 2: the one picker and the read back of its page, with every row a fact settled said and never asked (#4561)', withDeps, async ($, on) => {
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
  // One picker, built by the tool, in place of a picker a row.
  expect(m).toContain("This morning's one picker: every row above that needs Dan is asked in ONE AskUserQuestion call, never a picker a row, and every other row is settled on your recommendation.")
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
  // A row left out is refused: nothing that needs Dan is dropped.
  expect((await tool4561($, { rows: rows.slice(1), beside: GUARD_BESIDE }, 'm0')).deny).toContain('every row this morning offered is asked or settled: 3.1 is missing')
  const made = await tool4561($, { rows, beside: GUARD_BESIDE }, 'm1')
  expect(made.deny).toBeUndefined()
  const built = inputIn(made)
  expect(built.questions).toHaveLength(4)
  expect(built.metadata.parts).toEqual(['bigger-is-better-owed:b1', 'scope-modes-morning:m1', 'scope-modes-morning:m1', 'scope-modes-morning:m1'])
  expect(String(made.result)).toContain('7 rows do not fit in the picker (4.1, 4.2, 4.3, 4.4, 9.1, 9.2, 7.1) and are on a page')
  const pagePath = `${SLEEP}/morning/m1.html`
  expect(w.files[pagePath]).toContain('value="9.2"')
  // Picker 1: he keeps all sixteen, ticks two of the first three merges, holds the next three, and types into the last question.
  answers[String(built.questions[0]?.question)] = 'Keep all 16 as built (Recommended)'
  answers[String(built.questions[1]?.question)] = ['3.1 Merge #4521 (Recommended)', '3.3 Merge #4523 (Recommended)']
  answers[String(built.questions[2]?.question)] = 'None: hold each one'
  answers[String(built.questions[3]?.question)] = 'what does gate 7 guard?'
  const first = await askPicker($, built, 'q1')
  expect(first.deny).toBeUndefined()
  const said = (first.context ?? []).join('\n')
  expect(said).toContain('Dan ticked 3.1 (Pull request 4521 changes gate 1); 3.3 (Pull request 4523 changes gate 3).')
  expect(said).toContain('Dan left 3.2, 3.4, 3.5, 3.6 unticked: do none of them.')
  expect(said).toContain('Nothing is recorded for 3.7, 3.8: he typed "what does gate 7 guard?" in place of ticking')
  // His answers are on record as the noted choices, word for word, and what he typed recorded nothing.
  const recorded = Object.entries(w.files).filter(([path]) => path.startsWith(`${SLEEP}/answered/`)).map(([, text]) => JSON.parse(String(text)) as { text: string; answer: string })
  expect(recorded.map(r => [r.text.slice(0, 8), r.answer]).sort()).toEqual([
    ['PR #4521', 'Merge it once green'],
    ['PR #4522', 'Hold it for me to read'],
    ['PR #4523', 'Merge it once green'],
    ['PR #4524', 'Hold it for me to read'],
    ['PR #4525', 'Hold it for me to read'],
    ['PR #4526', 'Hold it for me to read'],
  ])
  // The same call sent again is refused: an answered picker is spent.
  expect((await askPicker($, built, 'q1b')).deny).toBeDefined()
  const onceMore = await tool4561($, { rows: rows.filter(r => ['3.7', '3.8'].includes(r.n)) }, 'm1b')
  expect(onceMore.deny).toBeUndefined()
  expect(inputIn(onceMore).questions).toHaveLength(1)
  expect(onceMore.result).toMatch(/4\.1, 4\.2, 4\.3, 4\.4[^\n]* wait on this morning's page/)
  await turnEnd($, 'morning')
  await clock.settle()
  await turnStart($, 'paste', 'Morning ticks m1: 4.3 | other: none')
  // The page: he ticks one held merge, copies and pastes, and the read back is the second picker.
  expect((await tool4561($, { pasted: '4.3 please' }, 'm2')).deny).toContain('it begins "Morning ticks m1:"')
  const back = await tool4561($, { pasted: 'Morning ticks m1: 4.3 | other: none' }, 'm2')
  expect(back.deny).toBeUndefined()
  const read = inputIn(back)
  expect(read.questions).toHaveLength(1)
  expect(read.questions[0]?.question).toContain('From the page, you ticked 1 of its 7 rows:\n4.3 Merge pull request 4605, held overnight\nLeft unticked: 4.1, 4.2, 4.4, 9.1, 9.2 and 7.1.')
  answers[String(read.questions[0]?.question)] = 'Record these ticks'
  const second = await askPicker($, read, 'q2')
  expect((second.context ?? []).join('\n')).toContain('Dan ticked 4.3 (Merge pull request 4605, held overnight).')
  await turnEnd($, 'paste')
  await clock.settle()
  // Thirty five pickers on the morning this replays; two here, with the two refused calls never reaching him.
  expect(w.asked).toHaveLength(2)
  // Kept for the next night's report: the morning turn's one, then the read back asked after it.
  const counted = String(w.files[`${SLEEP}/morning-pickers/g0/s1.jsonl`] ?? '').trim().split('\n').map(l => JSON.parse(l) as { asked: number; by: string })
  expect(counted.map(c => [c.by, c.asked])).toEqual([['s1', 1], ['s1', 1]])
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

test('a night whose only rows are questions asked alone gets an answer from the tool, never a refusal: no one picker is built and each question is asked in its own picker (#4561)', withDeps, async ($, on) => {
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
  expect(told.result).toBe('No row named in this call is one to tick, so it builds no picker. Ask 3.1 and 3.2 now, each in its own AskUserQuestion picker, as the morning says.')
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
  expect(left.result).toContain('Ask 3.2 now')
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
  expect((await tool4561($, { rows: [{ n: '4.1', kind: 'do', says: 'Merge pull request 4603', recommend: false, needs: 'message-to-people' }], beside: { source: 'scope-modes-morning:x', question: {} } }, 'm1')).deny).toContain('"beside" is not a question a guard handed over')
  const made = await tool4561($, { rows: [{ n: '4.1', kind: 'do', says: 'Merge pull request 4603', recommend: false, needs: 'message-to-people' }] }, 'm1')
  const built = inputIn(made)
  expect(built.questions[0]?.options.map(o => o.label)).toEqual(['None: run nothing (Recommended)', '4.1 Merge pull request 4603'])
  // A call of several questions under the morning's source that is not the one this mod built and keeps.
  const several = { questions: [built.questions[0], { ...built.questions[0], question: 'Run the merge too?' }], metadata: { source: built.metadata.source, parts: [built.metadata.source, built.metadata.source] } }
  expect((await askPicker($, several as never, 'q1')).deny).toContain('This is not the morning picker scope modes built, to the letter')
  expect(w.asked).toEqual([])
})

test("a page that holds only the other guard's rows, pasted with none ticked, is answered in words: no picker with no question is built (#4561)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { pickerAnswers: {}, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }) } })
  await start($ as never, clock)
  expect(await call($ as never, bash('gh pr merge 4603 --squash', 'm1'))).toMatch(/^Blocked overnight/)
  await command($ as never, 'wake')
  await clock.settle()
  const made = await tool4561($, { rows: [{ n: '4.1', kind: 'do', says: 'Merge pull request 4603', recommend: false, needs: 'message-to-people' }], beside: GUARD_BESIDE }, 'm1')
  expect(made.deny).toBeUndefined()
  expect(made.result).toContain("The other guard's rows are on a page")
  const back = await tool4561($, { pasted: 'Morning ticks m1: none | other: none' }, 'm2')
  expect(back.deny).toBeUndefined()
  expect(back.result).toBe(
    'Nothing was built to ask: the page held no row of this morning\'s own, and Dan ticked none of the bigger is better guard\'s rows on it. If he chose to pick those himself, call mcp__bigger-is-better__batch again with "ticked": [] beside the same "bigger" and "why", and ask with the input it hands back: his answer there is what keeps each as built. If he already answered the guard\'s question in the picker, nothing more is needed.',
  )
  // A tick on one of the guard's rows is still read back by that guard alone.
  expect((await tool4561($, { pasted: 'Morning ticks m1: none | other: t3' }, 'm3')).deny).toContain('call mcp__bigger-is-better__batch again with "ticked": ["t3"]')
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
  const beside = await tool4561($, { rows: [], beside: { source: 'nobody' }, unfiled: ['1.1'] }, 'm3')
  expect(beside.deny).toContain('"beside" is not a question a guard handed over')
  expect(beside.deny).toContain('1.1 is kept as left unfiled')
})

const FLAG_BODY = ['The bug.', '', '## Open questions', '', '- [ ] Keep the old flag?', ''].join('\n')
const FLAG_NOTE = noted4561({ repo: 'o/r', issue: 7, text: 'Keep the old flag?', options: ['Keep it', 'Drop it'] })
const FLAG_ROW = { n: '3.1', kind: 'look', says: 'Whether to keep the old flag', recommend: true, yes: 'Keep it', no: 'Drop it' }
const flagRecords = (w: { files: Record<string, unknown> }) => Object.entries(w.files).filter(([path]) => path.startsWith(`${SLEEP}/answered/`)).map(([, text]) => JSON.parse(String(text)) as { answer: string; how?: string })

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
  expect(again.result).toContain('3.1 is in the picker already built')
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
  expect(said).toContain('Ask 3.1 again in its own AskUserQuestion picker')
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
  expect(unsent.result).toContain('3.1 is in the picker already built')
  expect(unsent.result).not.toContain('still waits')
  await askPicker($, inputIn(built), 'q1')
  const left = await tool4561($, { unfiled: ['1.1'] }, 'm3')
  expect(left.result).toContain('1.1 is kept as left unfiled')
  expect(left.result).toContain('3.1 was put to Dan already')
  expect(left.result).not.toContain('still waits')
})

test('a row of a picker built and never sent is still to ask, until that picker reaches him (#5715)', withDeps, async ($, on) => {
  const second = noted4561({ repo: 'o/r', issue: 8, text: 'Keep the old name?', options: ['Keep it', 'Drop it'] })
  const { w, clock } = world(on, { pickerAnswers: {}, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${FLAG_NOTE}\n${second}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const flag = { ...FLAG_ROW, recommend: false, needs: 'only-dan-knows' }
  const name = { ...flag, n: '3.2', says: 'Whether to keep the old name' }
  expect((await tool4561($, { rows: [flag, name] }, 'm1')).deny).toBeUndefined()
  expect((await tool4561($, { rows: [name] }, 'm2')).deny).toContain('3.1 is missing')
  const built = await tool4561($, { rows: [flag, name] }, 'm3')
  await askPicker($, inputIn(built), 'q1')
  expect(w.asked).toHaveLength(1)
  const again = await tool4561($, { rows: [name] }, 'm4')
  expect(again.deny).toBeUndefined()
  expect(again.result).toContain('3.1 was put to Dan already')
  expect(again.result).toContain('name it again only where he gave none')
})

test('a row on the page is still to answer once the picker beside it reached him, until the page is read back (#5715)', withDeps, async ($, on) => {
  const issues = Array.from({ length: 20 }, (_, k) => k + 1)
  const notes = issues.map(i => noted4561({ repo: 'o/r', issue: i, text: `Keep flag ${i}?`, options: ['Keep it', 'Drop it'] }))
  const { w, clock } = world(on, { pickerAnswers: {}, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${notes.join('\n')}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const rows = issues.map(i => ({ ...FLAG_ROW, n: `3.${i}`, says: `Whether to keep flag ${i}`, recommend: false, needs: 'only-dan-knows' }))
  const built = await tool4561($, { rows }, 'm1')
  expect(built.result).toContain('do not fit in the picker')
  const onPage = /do not fit in the picker \(([^)]*)\)/.exec(String(built.result))?.[1]?.split(', ') ?? []
  const inPicker = rows.filter(r => !onPage.includes(r.n))
  expect(onPage.length).toBeGreaterThan(0)
  expect(inPicker.length).toBeGreaterThan(0)
  await askPicker($, inputIn(built), 'q1')
  const again = await tool4561($, { rows: inPicker.slice(0, 1) }, 'm2')
  expect(again.deny).toBeUndefined()
  expect(again.result).toContain(`${onPage.join(', ')} wait on this morning's page for Dan to tick and paste back`)
  expect(again.result).not.toContain(`${onPage[0]} was put to Dan already`)
  const paged = rows.filter(r => onPage.includes(r.n))
  const replaced = await tool4561($, { rows: paged.slice(0, 1) }, 'm2b')
  expect(replaced.deny).toContain(`it would replace this morning's page, where ${onPage.slice(1, -1).join(', ')} and ${onPage.at(-1)} still wait for Dan`)
  w.refusing = true
  const unwritten = await tool4561($, { rows }, 'm2c')
  expect(unwritten.deny).toContain('could not be written')
  w.refusing = false
  await turnEnd($, 'morning')
  await clock.settle()
  await turnStart($, 'paste', `Morning ticks m1: ${onPage[0]} | other: none`)
  const page = await tool4561($, { pasted: `Morning ticks m1: ${onPage[0]} | other: none` }, 'm3')
  expect(page.deny).toBeUndefined()
  await askPicker($, inputIn(page), 'q2')
  const unconfirmed = await tool4561($, { rows: inPicker.slice(0, 1) }, 'm4')
  expect(unconfirmed.result).toContain(`${onPage.join(', ')} wait on this morning's page`)
  const secondRead = inputIn(await tool4561($, { pasted: `Morning ticks m1: ${onPage[0]} | other: none` }, 'm5'))
  w.o.pickerAnswers = { [String(secondRead.questions[0]?.question)]: 'Record these ticks' }
  await askPicker($, secondRead, 'q3')
  const last = await tool4561($, { rows: inPicker.slice(0, 1) }, 'm6')
  expect(last.result).not.toContain("wait on this morning's page")
  expect(last.result).toContain('put to Dan already')
})

test("one night's page is never read back once another night's rows are set (#5715)", withDeps, async ($, on) => {
  const issues = Array.from({ length: 20 }, (_, k) => k + 1)
  const questions = issues.map(i => ({ repo: 'o/r', issue: i, text: `Keep flag ${i}?`, options: ['Keep it', 'Drop it'] }))
  const { w, clock } = world(on, { pickerAnswers: {}, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${questions.map(q => noted4561(q)).join('\n')}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const rows = issues.map(i => ({ ...FLAG_ROW, n: `3.${i}`, says: `Whether to keep flag ${i}`, recommend: false, needs: 'only-dan-knows' }))
  expect((await tool4561($, { rows }, 'm1')).result).toContain('do not fit in the picker')
  w.files[CURRENT] = asleepRecord({ generation: 'g1', workers: ['s1'], repos: CLOSED_NIGHT })
  w.files[NOTES.replace('g0', 'g1')] = `${noted4561({ repo: 'o/r', issue: 99, text: 'Keep the new flag?', options: ['Keep it', 'Drop it'] }).replace('"g0"', '"g1"')}\n`
  await command($ as never, 'wake')
  await clock.settle()
  expect((await tool4561($, { rows: [{ ...FLAG_ROW, n: '3.20' }] }, 'm1c')).deny).toContain('row 3.20 is no row this morning offered')
  expect((await tool4561($, { pasted: 'Morning ticks m1: none | other: none' }, 'm2')).deny).toContain('There is no morning page to read back')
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

test('the proposed issues left unfiled are kept even where the call beside them reads back a page (#5715)', withDeps, async ($, on) => {
  const issue = JSON.stringify({ v: 1, generation: 'g0', at: T0 - MIN, kind: 'issue', by: 's1', repo: 'o/r', title: 'Totals page is slow', priority: 'p3', labels: ['performance'], milestone: 'Ungrouped', text: 'Seen once.' })
  const { clock } = world(on, { pickerAnswers: {}, files: { [CURRENT]: asleepRecord({ workers: ['s1'], repos: CLOSED_NIGHT }), [NOTES]: `${issue}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const made = await tool4561($, { pasted: 'Morning ticks m1: none', unfiled: ['1.1'] }, 'm1')
  expect(made.deny).toContain('There is no morning page to read back')
  expect(made.deny).toContain('1.1 is kept as left unfiled')
})

// The last line of the file (#3446): its closing checks read every world above.
closingChecks({ holds: ['morning'] })
