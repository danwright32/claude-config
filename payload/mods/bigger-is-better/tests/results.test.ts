import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { OWED_SOURCE, readOwed } from '../hooks/owed.ts'
import { handedKey } from '../hooks/handed.ts'
import { KEEP_DAYS, passKey } from '../hooks/passes.ts'
import { GREW_TEST_BAR, RESULT_FORMAT, RESULT_SCHEMA, readResult, results as resultsFeature } from '../hooks/results.ts'
import { HUNDRED, TWO, WORDS_ONLY, withPath } from './fixtures.ts'
import { FORMAT_1_PICKED } from './stored-format-1.ts'
import { APP, KIT, KIT_SCOPE_LIVE, OLD_RELEASE, T0, answered, ask, engine, handed, offer, onBranch, said, start, treeWorld, type R, type T$, type TW } from './world.ts'

const RESULT = 'mcp__bigger-is-better__result'
const CLAIM = 'mcp__bigger-is-better__claim'
const EXEMPT = 'mcp__bigger-is-better__exempt'
const COVER = 'mcp__bigger-is-better__cover'
const RELEASE = 'mcp__bigger-is-better__release'
const FAILED = 'The bigger is better guard could not '
const BRANCH = '12-faster-export'
const SHOWN = `${BRANCH} in app`
const SUBJECT = `${APP}@${BRANCH}`
const FILE = `${APP}/src/export.ts`
const MERGE = 'gh pr merge 34 --squash'
const RAN = { result: 'ran beneath' }
const DAY = 24 * 60 * 60 * 1000
const HOUR = 60 * 60 * 1000
const iso = (ms: number) => new Date(ms).toISOString()

type On = Parameters<typeof treeWorld>[1]
const tool = async ($: T$, name: string, input: object, extra: object = {}) => (await $.tool.call({ tool: name, tool_use_id: 't1', ...input, ...extra } as never)) as R
/** A world with the invented app checked out on a branch that names issue 12, and a session started. */
const app = async ($: T$, on: On, isInteractive = true) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch(BRANCH, [12])
  await start($, w, isInteractive)
  return w
}
/** A job claimed under Dan's answer to an offer: the bigger version, unless told otherwise. */
const built = async ($: T$, w: TW, input: object = HUNDRED, id = 'o1', answer = 'Bigger (Recommended)', path = FILE) => {
  await answered($, w, id, input, answer)
  expect((await tool($, CLAIM, { offer: id, path })).deny).toBeUndefined()
}
/** A pull request as gh answers for it: open, from the job's branch, within the size the bigger version stated. */
const pr = (over: object = {}) => ({
  number: 34,
  state: 'OPEN',
  headRefName: BRANCH,
  closingIssuesReferences: [],
  additions: 300,
  deletions: 40,
  changedFiles: 1,
  files: [{ path: 'src/export.ts', additions: 300, deletions: 40, changeType: 'MODIFIED' }],
  ...over,
})
const merge = ($: T$, w: TW, command = MERGE) => w.call($, 'Bash', { command })
/** The lookups the results feature made: the one read of a pull request that asks for its counts. */
const lookups = (w: TW) => w.counts.gh.filter(a => a[1] === 'pr' && a[2] === 'view' && a.join(' ').includes('additions'))
const result = ($: T$, input: object, id = 't1') => tool($, RESULT, { offer: 'o1', path: FILE, ...input }, { tool_use_id: id })
const FORTY = { label: 'measured', measured: 'the export wrote 40 rows a second', number: 40, basis: 'timed over 20 runs of the export on the test file' }
const ONE_TEN = { label: 'measured', measured: 'the export wrote 110 rows a second', number: 110, basis: 'timed over 20 runs of the export on the test file' }
const kinds = (lines: Record<string, unknown>[]) => lines.map(l => l.kind)
const of = (lines: Record<string, unknown>[], kind: string) => lines.filter(l => l.kind === kind)
const kept = (w: TW) => w.kept('result:')
/** A later session in the same checkout and the same store. */
const again = async ($: T$, w: TW, session: string, isInteractive = true) => {
  w.tctl.session = session
  await start($, w, isInteractive)
}
/** A turn's end, with what the guard does off its path settled. */
const end = async ($: T$, w: TW) => {
  const r = (await ($ as unknown as { classic: { Stop: (e: never) => Promise<unknown> } }).classic.Stop({ hook_event_name: 'Stop', stop_hook_active: false } as never)) as { block?: string }
  await w.clock.settle()
  return r
}
/** The call the guard hands over for a question it owes, read out of what it said. */
const callIn = (text: string | undefined): { questions: Record<string, unknown>[]; metadata: { source: string } } => {
  const line = (text ?? '').split('\n').find(l => l.startsWith('{') && l.includes(`"${OWED_SOURCE}:`))
  if (line === undefined) throw new Error(`no call for a question in: ${text}`)
  return JSON.parse(line)
}
const chose = async ($: T$, w: TW, call: object, label: string) => {
  w.ctl.answer = label
  const r = await ask($, call)
  expect(r.deny).toBeUndefined()
  return r
}

// The questions as Dan reads them, written out here and never taken from the code under test.
const SHORT_QUESTION = [
  `The bigger version for ${SHOWN} came in short of what it promised.`,
  'Promised: the export writes 100 rows a second (target 100 rows a second, higher is better).',
  'Measured: the export wrote 40 rows a second (40 rows a second).',
  'Basis, measured: timed over 20 runs of the export on the test file.',
  'Ship it as it is, keep going, or fall back to the version you asked for?',
].join('\n')
const SHORT_OPTIONS = [
  { label: 'Ship as is', description: 'The result ships short of the promise. The merge is no longer held for it.' },
  { label: 'Keep going', description: 'The session keeps building toward the promise and records a new result. The merge stays held until then.' },
  { label: 'Fall back', description: 'The bigger version is taken out and the version you asked for ships instead.' },
]
const SHIPPED_QUESTION = [
  `The bigger version for ${SHOWN} has shipped and came in short of what it promised.`,
  'Promised: the export writes 100 rows a second (target 100 rows a second, higher is better).',
  'Measured: the export wrote 40 rows a second (40 rows a second).',
  'Basis, measured: timed over 20 runs of the export on the test file.',
  'Keep it, keep going, or roll it back?',
].join('\n')
const SHIPPED_OPTIONS = [
  { label: 'Keep it', description: 'What shipped stays. Nothing more is built for it.' },
  { label: 'Keep going', description: 'A new job: the session offers you the work that closes the gap before its first change.' },
  { label: 'Roll it back', description: 'A new job: the session offers you two versions of the rollback before its first change.' },
]
// What the session is told once Dan chose to roll back, which starts a job and changes nothing itself.
const ROLL_BACK_TOLD =
  'Dan chose Roll it back: it is a new job, and nothing is rolled back on this answer. Work out what rolling it back takes, make the offer for it with mcp__bigger-is-better__offer and ask him, before its first change.'
const SIDE_BY_SIDE_QUESTION = [
  `The guard cannot tell whether the bigger version for ${SHOWN} met what it promised.`,
  'Promised: the report opens without a visible wait.',
  'Measured: the report opened in under a second on each of 10 loads.',
  'Basis, measured: watched on the staging copy with the cache cold.',
  'Did it meet the promise? If not: ship it as it is, keep going, or fall back to the version you asked for?',
].join('\n')
const REMOVAL_QUESTION = [
  `Pull request #34 for ${SHOWN} deletes 1 file the bigger version did not list among the files it deletes:`,
  'src/legacy/query.ts',
  'It lists no file.',
  'Allow the deletion, or keep the file?',
].join('\n')
const DELETES = pr({
  deletions: 160,
  changedFiles: 2,
  files: [
    { path: 'src/export.ts', additions: 300, deletions: 40, changeType: 'MODIFIED' },
    { path: 'src/legacy/query.ts', additions: 0, deletions: 120, changeType: 'DELETED' },
  ],
})

// ---- The result tool ----

test('the result tool is offered with its fields, and refuses a subagent and an input that is no result, each naming every fault', KIT, async ($, on) => {
  const w = await app($, on)
  const offered = w.tools.find(t => t.name === 'result')
  expect(offered?.isDeferred).toBe(false)
  expect(offered?.inputSchema).toEqual(RESULT_SCHEMA)
  expect(Object.keys(RESULT_SCHEMA.properties)).toEqual(['offer', 'path', 'label', 'measured', 'number', 'basis', 'date'])
  expect(RESULT_SCHEMA.required).toEqual(['offer', 'path', 'label', 'basis'])
  await built($, w)
  const sub = await tool($, RESULT, { offer: 'o1', path: FILE, ...FORTY }, { agentId: 'a1' })
  expect(sub.deny).toContain('Only the main session records a result.')
  for (const [input, fault] of [
    [{ ...FORTY, label: 'guessed' }, '"label" must be one of: measured, estimated, after-ship'],
    [{ ...FORTY, basis: ' ' }, '"basis" must say what the result rests on'],
    [{ ...FORTY, measured: undefined }, '"measured" must say what was measured, in a sentence'],
    [{ ...FORTY, number: '40' }, '"number" must be the measured number, written as a number'],
    [{ ...FORTY, date: '2026-12-09' }, '"date" is given only with the label after-ship'],
    [{ ...FORTY, offer: 'no such id!' }, '"offer" must be the id of an offer'],
    [{ ...FORTY, path: 'src/export.ts' }, '"path" must be the absolute path'],
    [{ ...FORTY, verdict: 'met' }, 'the result tool has no place for "verdict"'],
    [{ label: 'after-ship', basis: 'the nightly export log' }, '"date" must be the day it can be measured, as YYYY-MM-DD'],
    [{ label: 'after-ship', basis: 'the nightly export log', date: '2026-12-01' }, '"date" is a day already past'],
    [{ label: 'after-ship', basis: 'the nightly export log', date: '2026-12-09', measured: 'fast', number: 3 }, 'with after-ship nothing is measured yet, so "measured" and "number" are left out'],
  ] as const) {
    const r = await result($, input)
    expect(r.deny).toContain('The bigger is better guard refused this result: ')
    expect(r.deny).toContain(fault)
    expect(r.deny).toContain('Nothing was recorded.')
  }
  expect(kept(w)).toEqual([])
  expect(of(w.decisions(), 'result')).toEqual([])
  expect(of(w.events(), 'result-refused').map(l => l.why)).toEqual(['subagent', ...Array(11).fill('input')])
})

test('a result is refused where no job is built under a bigger pick of its offer: an unknown offer, one picked as asked, one never claimed', KIT, async ($, on) => {
  const w = await app($, on)
  expect((await result($, { ...FORTY, offer: 'o9' })).deny).toContain("No job in app is built under Dan's pick of the bigger version of offer o9")
  await built($, w, HUNDRED, 'o2', 'As asked')
  expect((await result($, { ...FORTY, offer: 'o2' })).deny).toContain("No job in app is built under Dan's pick of the bigger version of offer o2")
  await answered($, w, 'o3', HUNDRED)
  expect((await result($, { ...FORTY, offer: 'o3' })).deny).toContain('offer o3')
  expect((await result($, { ...FORTY, path: '/elsewhere/x.ts' })).deny).toContain('/elsewhere/x.ts is in no git checkout')
  expect(kept(w)).toEqual([])
  expect(of(w.events(), 'result-refused').map(l => l.why)).toEqual(['no-bigger-job', 'no-bigger-job', 'no-bigger-job', 'no-checkout'])
})

test('promised 100 and measured 110 is recorded as met, with the kind of work and what it is for (R11), and Dan is shown one line', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  const before = w.logs.length
  const r = await result($, ONE_TEN)
  expect(r.deny).toBeUndefined()
  expect(said(r)).toContain('met what was promised')
  expect(kept(w)).toEqual([
    {
      v: RESULT_FORMAT,
      offer: 'o1',
      subject: SUBJECT,
      main: APP,
      shown: SHOWN,
      at: iso(T0),
      session: 's1',
      headless: false,
      kindOfWork: 'number goal',
      whatItIsFor: 'internal tool screen',
      promised: { text: 'the export writes 100 rows a second', number: 100, unit: 'rows a second', direction: 'higher' },
      label: 'measured',
      verdict: 'met',
      shipped: false,
      basis: FORTY.basis,
      measured: { text: 'the export wrote 110 rows a second', number: 110 },
    },
  ])
  expect(readResult('o1', kept(w)[0])).toEqual({ result: kept(w)[0] })
  expect(w.logs.slice(before)).toEqual([`Result for ${SHOWN} (offer o1), measured: the export wrote 110 rows a second. Promised: the export writes 100 rows a second. Met.`])
  expect(w.decisions().at(-1)).toMatchObject({ kind: 'result', offer: 'o1', label: 'measured', verdict: 'met', shipped: false, kindOfWork: 'number goal', whatItIsFor: 'internal tool screen', subject: SUBJECT, measured: { number: 110 }, promised: { number: 100 } })
  expect(w.kept('owed:')).toEqual([])
})

test('promised 100 and measured 40 is recorded short: the question is kept, Dan is shown a line, and the session is handed the call that asks him', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  const before = w.logs.length
  const r = await result($, FORTY)
  expect(r.deny).toBeUndefined()
  expect(handed(r)).toEqual({ questions: [{ question: SHORT_QUESTION, header: 'Result', options: SHORT_OPTIONS, multiSelect: false }], metadata: { source: `${OWED_SOURCE}:t1` } })
  expect(kept(w)[0]).toMatchObject({ verdict: 'short', shipped: false, question: 't1', measured: { number: 40 } })
  expect(w.kept('owed:')).toHaveLength(1)
  expect(w.kept('owed:')[0]).toMatchObject({ v: 2, id: 't1', kind: 'worded', subject: SUBJECT, main: APP, offer: 'o1', due: { by: 'asked' } })
  expect(w.logs.slice(before)).toEqual([`Result for ${SHOWN} (offer o1), measured: the export wrote 40 rows a second. Promised: the export writes 100 rows a second. Short of what was promised: the session asks you before it ships.`])
  expect(kinds(w.decisions()).slice(-3)).toEqual(['owed', 'result', 'shortfall'])
  expect(w.decisions().at(-1)).toMatchObject({ kind: 'shortfall', offer: 'o1', owed: 't1', verdict: 'short', shipped: false, subject: SUBJECT })
})

test('a promise where lower is better is met at or under its number and short over it, and an estimate is judged the same and said to be one', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, TWO)
  const under = await result($, { label: 'estimated', measured: 'the page should load in about 0.4 seconds', number: 0.4, basis: 'the query time on the staging copy plus the render time measured today' })
  expect(said(under)).toContain('met what was promised')
  expect(w.logs.at(-1)).toContain('(offer o1), estimated: the page should load in about 0.4 seconds.')
  expect(kept(w)[0]).toMatchObject({ label: 'estimated', verdict: 'met' })
  const over = await result($, { label: 'measured', measured: 'the page loads in 0.9 seconds', number: 0.9, basis: 'timed over 20 loads' }, 't2')
  expect(kept(w)[0]).toMatchObject({ label: 'measured', verdict: 'short', question: 't2' })
  expect(handed(over).questions[0]?.question).toContain('Promised: the page loads in 0.4 seconds (target 0.4 seconds, lower is better).')
})

test('a promise or a result with no number is put side by side and asked, with an answer that it met the promise', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, WORDS_ONLY)
  const r = await result($, { label: 'measured', measured: 'the report opened in under a second on each of 10 loads', basis: 'watched on the staging copy with the cache cold' })
  expect(handed(r).questions[0]).toEqual({
    question: SIDE_BY_SIDE_QUESTION,
    header: 'Result',
    options: [{ label: 'It met the promise', description: 'Recorded as met. The merge is no longer held for it.' }, ...SHORT_OPTIONS],
    multiSelect: false,
  })
  expect(kept(w)[0]).toMatchObject({ verdict: 'unjudged', question: 't1' })
  expect(w.logs.at(-1)).toContain('The guard cannot compare the two, so the session asks you.')
  const told = await chose($, w, handed(r), 'It met the promise')
  expect(said(told)).toContain('Dan chose It met the promise: it is recorded as met.')
  await built($, w, HUNDRED, 'o2')
  const wordy = await result($, { offer: 'o2', label: 'measured', measured: 'the export is plainly quicker', basis: 'one run by eye' }, 't2')
  expect(handed(wordy).questions[0]?.question).toContain('The guard cannot tell whether')
  expect(w.kept('result:').find(x => x.offer === 'o2')).toMatchObject({ verdict: 'unjudged' })
})

test("Dan's choice on a short result is read from the dialog, kept on the question, and the session is told what it means", KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  const r = await result($, FORTY)
  const told = await chose($, w, handed(r), 'Fall back')
  expect(said(told)).toContain('Dan chose Fall back: take the bigger version out and ship the version he asked for (Cache the report query for ten minutes). The guard no longer holds the merge for this result. Recorded on t1.')
  expect(w.kept('owed:')[0]).toMatchObject({ answer: { chose: 'fall-back', session: 's1' } })
  expect(w.decisions().at(-1)).toMatchObject({ kind: 'owed-answered', owed: 't1', owedKind: 'worded', chose: 'fall-back', label: 'Fall back', question: SHORT_QUESTION, offer: 'o1' })
  const twice = await ask($, handed(r))
  expect(twice.deny).toContain('was already answered: Dan chose Fall back')
})

test('a short result holds the turn end once, as every question the guard owes does, with the call that asks it', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, FORTY)
  const held = await end($, w)
  expect(held.block).toContain('The bigger is better guard owes Dan 1 question before this turn ends.')
  expect(held.block).toContain(`1. the short result for ${SHOWN} (made just now):`)
  expect(callIn(held.block).questions[0]?.question).toBe(SHORT_QUESTION)
})

test('a new result for the same offer replaces the old one and takes back its open question', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  const first = await result($, FORTY)
  const second = await result($, { ...FORTY, measured: 'the export wrote 70 rows a second', number: 70 }, 't2')
  expect(kept(w)).toHaveLength(1)
  expect(kept(w)[0]).toMatchObject({ verdict: 'short', question: 't2', measured: { number: 70 } })
  expect(w.kept('owed:').map(o => o.id)).toEqual(['t2'])
  expect(of(w.events(), 'owed-withdrawn')).toMatchObject([{ owed: 't1' }])
  expect((await ask($, handed(first))).deny).toContain('This source names no question the bigger is better guard owes Dan.')
  await result($, ONE_TEN, 't3')
  expect(kept(w)[0]).toMatchObject({ verdict: 'met' })
  expect(kept(w)[0]?.question).toBeUndefined()
  expect(w.kept('owed:')).toEqual([])
  expect(handed(second).metadata.source).toBe(`${OWED_SOURCE}:t2`)
})

test('an after-ship result is kept with its day, asks nothing, and its merge is not held', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  const r = await result($, { label: 'after-ship', basis: 'the nightly export log, once a week of real runs is in', date: '2026-12-09' })
  expect(r.deny).toBeUndefined()
  expect(said(r)).toContain('listed at each session start in app from 2026-12-10 until a result is recorded')
  expect(kept(w)[0]).toMatchObject({ label: 'after-ship', verdict: 'pending', date: '2026-12-09', basis: 'the nightly export log, once a week of real runs is in', shipped: false })
  expect(kept(w)[0]?.measured).toBeUndefined()
  expect(w.kept('owed:')).toEqual([])
  expect(w.logs.at(-1)).toBe(`Result for ${SHOWN} (offer o1) can only be measured after it ships: the nightly export log, once a week of real runs is in. Due after 2026-12-09. Promised: the export writes 100 rows a second.`)
  expect(w.decisions().at(-1)).toMatchObject({ kind: 'result', label: 'after-ship', verdict: 'pending', date: '2026-12-09' })
  expect(await merge($, w)).toEqual(RAN)
  expect(w.drawn).toEqual([])
})

test("a stored result names the format that wrote it and is read by that format's reader: a changed field or another format is no result", KIT, async () => {
  const good = {
    v: 1,
    offer: 'o1',
    subject: SUBJECT,
    main: APP,
    shown: SHOWN,
    at: iso(T0),
    session: 's1',
    headless: false,
    kindOfWork: 'number goal',
    whatItIsFor: 'internal tool screen',
    promised: { text: 'the export writes 100 rows a second', number: 100, unit: 'rows a second', direction: 'higher' },
    label: 'measured',
    verdict: 'short',
    shipped: false,
    basis: 'timed over 20 runs',
    measured: { text: 'the export wrote 40 rows a second', number: 40 },
    question: 't1',
    answer: { at: iso(T0 + HOUR), chose: 'ship' },
  }
  expect(readResult('o1', good)).toEqual({ result: good })
  expect(readResult('o1', { ...good, v: 2 })).toEqual({ unread: 'it was written under format 2, and this version of the guard reads only format 1' })
  expect(readResult('o1', { ...good, v: undefined })).toEqual({ unread: 'it names no format it was written under' })
  expect(readResult('o1', 'short')).toEqual({ unread: 'it names no format it was written under' })
  for (const [change, why] of [
    [{ offer: 'o2' }, 'it is the result of another offer'],
    [{ main: 'app' }, 'it does not say what job it is the result of'],
    [{ at: 'yesterday' }, 'it does not say when it was written'],
    [{ kindOfWork: 'a rewrite' }, 'its kind of work is outside the list'],
    [{ whatItIsFor: undefined }, 'what it is for is outside the list'],
    [{ promised: { number: 100 } }, 'it does not say what was promised'],
    [{ label: 'guessed' }, 'its label is none a result has'],
    [{ verdict: 'fine' }, 'its verdict is none a result has'],
    [{ verdict: 'pending' }, 'its verdict does not go with its label'],
    [{ measured: { number: 40 } }, 'it does not say what was measured, or on what basis'],
    [{ label: 'after-ship', verdict: 'pending' }, 'it is due after shipping and does not say which day'],
    [{ verdict: 'met' }, 'it holds a question, which only a result short of its promise or not judged has'],
    [{ question: undefined }, 'it holds an answer and no question'],
    [{ answer: { at: iso(T0), chose: 7 } }, 'it holds an answer and its record of that does not read'],
    [{ shipped: 'yes' }, 'it does not say whether the job had shipped'],
  ] as const)
    expect(readResult('o1', { ...good, ...change })).toEqual({ unread: why })
})

// ---- The merge hold ----

test("a record of what an agent branch is built under that does not read is said at each merge command as the guard's own failure, and a merge under Dan's pick is still held", KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  await result($, FORTY)
  // An agent's released pass on another branch, whose record of the offer it is built under does not read.
  const agentSubject = `${APP}@worktree-agent-a1`
  const mine = w.kept('pass:')[0] as Record<string, unknown>
  const { offer: _o, picked: _p, ...rest } = mine
  w.store[await passKey(agentSubject, false, String(mine.session))] = { ...rest, subject: agentSubject, kind: 'released', from: 'tool', agent: 'a1', lasting: false }
  w.store[await handedKey(agentSubject)] = { v: 9, subject: agentSubject }
  w.logs.length = 0
  const held = await merge($, w)
  expect(held.deny).toContain(`The bigger is better guard is holding this merge of pull request #34 (${SHOWN}), a job built under Dan's pick of the bigger version (offer o1).`)
  expect(of(w.events(), 'merge-hold-unread')).toEqual([])
  const failures = w.logs.filter(l => l.startsWith(FAILED))
  expect(failures).toHaveLength(1)
  expect(failures[0]).toContain(`${FAILED}read what 1 agent branch is built under before a merge (`)
  expect(failures[0]).toContain('so a released job built on it is not sized at its merge, and this is said at each merge command until the record reads')
  expect((await merge($, w)).deny).toContain('holding this merge of pull request #34')
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([failures[0], failures[0]])
})

test('promised 100 and measured 40 hold the merge until the shortfall question is answered, and measured 110 does not', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  const short = await result($, FORTY)
  const held = await merge($, w)
  expect(held.deny).toContain(`The bigger is better guard is holding this merge of pull request #34 (${SHOWN}), a job built under Dan's pick of the bigger version (offer o1).`)
  expect(held.deny).toContain('Its result came in short of what was promised and Dan has not answered.')
  expect(callIn(held.deny)).toEqual(handed(short))
  expect(w.drawn).toEqual([
    { toolUseId: 'c1', guard: 'Bigger is better guard', reason: `This merge of pull request #34 is held: the result for ${SHOWN} came in short of what was promised and you have not answered.`, safeWay: 'The session asks you the question, then sends the same merge again.' },
  ])
  expect(of(w.events(), 'merge-held')).toMatchObject([{ pr: 34, offers: ['o1'], why: ['short-unanswered'] }])
  expect(lookups(w)).toHaveLength(1)
  expect((await merge($, w)).deny).toContain('Dan has not answered')
  await chose($, w, handed(short), 'Ship as is')
  expect(await merge($, w)).toEqual(RAN)
  expect(w.drawn).toHaveLength(2)
  expect(of(w.events(), 'merge-passed').at(-1)).toMatchObject({ pr: 34, offers: ['o1'] })
  expect(kept(w)[0]).toMatchObject({ answer: { chose: 'ship' } })
  // A second measurement: short again holds again, and 110 lets the merge through with no question.
  await result($, FORTY, 't2')
  expect((await merge($, w)).deny).toContain('Dan has not answered')
  await result($, ONE_TEN, 't3')
  expect(await merge($, w)).toEqual(RAN)
  expect(w.kept('owed:').filter(o => o.answer === undefined)).toEqual([])
})

test('a merge for a job under a bigger pick with no result is held before it runs, with a blocked card under the id of the held call', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  w.tctl.denied = 'refused beneath by another guard'
  const held = await merge($, w)
  expect(held.deny).toContain('No result is recorded for it.')
  expect(held.deny).toContain(`Record what was measured beside what was promised (the export writes 100 rows a second) with ${RESULT}`)
  expect(held.deny).toContain('label after-ship and its date')
  expect(held.deny).toContain('Then send the same merge again.')
  expect(w.drawn).toMatchObject([{ toolUseId: 'c1', guard: 'Bigger is better guard', reason: `This merge of pull request #34 is held: no result is recorded for ${SHOWN}, built under your pick of the bigger version.` }])
  expect(of(w.events(), 'merge-held')).toMatchObject([{ pr: 34, offers: ['o1'], why: ['no-result'] }])
  // Held ahead of the call: the command reached nothing beneath the guard.
  expect(w.reached.filter(t => t === 'Bash')).toEqual([])
  w.tctl.denied = undefined
  await result($, ONE_TEN)
  expect(await merge($, w)).toEqual(RAN)
})

test('Dan choosing Keep going holds the merge until a new result is recorded, and Fall back lets it through', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  const short = await result($, FORTY)
  const told = await chose($, w, handed(short), 'Keep going')
  expect(said(told)).toContain(`Dan chose Keep going: keep building toward what was promised, then record the new result with ${RESULT}. The guard holds the merge until then.`)
  const held = await merge($, w)
  expect(held.deny).toContain('Dan chose Keep going on its short result, so it is held until a new result is recorded')
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ why: ['keep-going'] })
  const next = await result($, { ...FORTY, measured: 'the export wrote 80 rows a second', number: 80 }, 't2')
  expect((await merge($, w)).deny).toContain('Dan has not answered')
  await chose($, w, handed(next), 'Fall back')
  expect(await merge($, w)).toEqual(RAN)
})

test('a merge for a job with no bigger pick makes no lookup before it runs and is never held', KIT, async ($, on) => {
  const w = await app($, on)
  w.tctl.prs['34'] = DELETES
  expect(await merge($, w)).toEqual(RAN)
  expect((await tool($, EXEMPT, { reason: 'small mechanical edit', why: 'renaming one helper in two files', kindOfWork: 'upkeep', whatItIsFor: 'config and tooling', path: FILE })).deny).toBeUndefined()
  expect(await merge($, w)).toEqual(RAN)
  // No offer on record for the job: nothing is looked up at all.
  expect(lookups(w)).toEqual([])
  // Picked as asked: a merge refused beneath was looked up by nobody, so nothing is read ahead of the call.
  await built($, w, HUNDRED, 'o2', 'As asked')
  w.tctl.denied = 'refused beneath by another guard'
  expect((await merge($, w)).deny).toBe('refused beneath by another guard')
  expect(lookups(w)).toEqual([])
  w.tctl.denied = undefined
  expect(await merge($, w)).toEqual(RAN)
  expect(w.drawn).toEqual([])
  expect(of(w.events(), 'merge-held')).toEqual([])
  expect(of(w.decisions(), 'removed')).toEqual([])
  expect(w.kept('owed:')).toEqual([])
})

test('a pull request deleting a file the picked version did not list is held and asked, and passes once Dan allows the deletion', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = DELETES
  const held = await merge($, w)
  expect(held.deny).toContain('It deletes 1 file the picked version did not list among the files it deletes (src/legacy/query.ts), and Dan has not answered.')
  const call = callIn(held.deny)
  expect(call.questions[0]).toEqual({
    question: REMOVAL_QUESTION,
    header: 'Removal',
    options: [
      { label: 'Allow the deletion', description: 'The file goes as the pull request has it. The merge is no longer held for it.' },
      { label: 'Keep the file', description: 'The session restores it on the branch before the merge.' },
    ],
    multiSelect: false,
  })
  expect(w.drawn).toMatchObject([{ toolUseId: 'c1', reason: `This merge of pull request #34 is held: it deletes 1 file the bigger version for ${SHOWN} did not list among the files it deletes, and you have not answered.` }])
  expect(of(w.decisions(), 'removed')).toMatchObject([{ offer: 'o1', pr: 34, count: 1, files: ['src/legacy/query.ts'], listed: [], offerFormat: 3, subject: SUBJECT }])
  expect(of(w.events(), 'merge-held')).toMatchObject([{ why: ['removal-unanswered'] }])
  // Held again, the same question and no second decisions line.
  expect(callIn((await merge($, w)).deny)).toEqual(call)
  expect(of(w.decisions(), 'removed')).toHaveLength(1)
  expect(w.kept('owed:')).toHaveLength(1)
  const told = await chose($, w, call, 'Allow the deletion')
  expect(said(told)).toContain('Dan chose Allow the deletion: the guard no longer holds the merge for this file.')
  expect(await merge($, w)).toEqual(RAN)
  // Another file deleted later is another question.
  w.tctl.prs['34'] = pr({ files: [...DELETES.files, { path: 'src/legacy/range.ts', additions: 0, deletions: 30, changeType: 'DELETED' }] })
  expect((await merge($, w)).deny).toContain('It deletes 1 file the picked version did not list among the files it deletes (src/legacy/range.ts)')
})

const deleted = (path: string) => ({ path, additions: 0, deletions: 120, changeType: 'DELETED' })
// HUNDRED with each of its other facts kept to a row: the picker has rows to spare for what a
// version takes away and for the files it deletes only then.
const SHORT_HUNDRED = (
  [
    ['asked.risk', 'a stale figure'],
    ['bigger.risk', 'a failed nightly run'],
    ['bigger.promises.text', 'Writes 100 rows a second'],
    ['reason', 'The nightly table removes the slow query.'],
  ] as const
).reduce<unknown>((offer, [path, value]) => withPath(offer, path, value), HUNDRED)
const LISTS_BOTH = withPath(SHORT_HUNDRED, 'bigger.removesPaths', ['src/legacy/query.ts', 'src/legacy/range.ts'])

test('R25: a pull request deleting exactly the files the picked version lists by path merges with no question, and a renamed file is no deletion', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, LISTS_BOTH)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr({ files: [deleted('src/legacy/query.ts'), deleted('src/legacy/range.ts'), { path: 'src/report/table.ts', additions: 2, deletions: 2, changeType: 'RENAMED' }] })
  expect(await merge($, w)).toEqual(RAN)
  expect(of(w.decisions(), 'removed')).toEqual([])
  expect(w.kept('owed:')).toEqual([])
  expect(w.drawn).toEqual([])
})

test('R25: a file of the same name in another folder, and one whose path differs only in case, is not the file the picked version lists, and each is asked about', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, LISTS_BOTH)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr({ files: [deleted('src/legacy/query.ts'), deleted('src/report/query.ts'), deleted('src/legacy/Range.ts'), deleted('legacy/range.ts')] })
  const held = await merge($, w)
  expect(held.deny).toContain('It deletes 3 files the picked version did not list among the files it deletes (src/report/query.ts, src/legacy/Range.ts, legacy/range.ts), and Dan has not answered.')
  expect((callIn(held.deny).questions[0]?.question as string).split('\n')).toEqual([
    `Pull request #34 for ${SHOWN} deletes 3 files the bigger version did not list among the files it deletes:`,
    'src/report/query.ts',
    'src/legacy/Range.ts',
    'legacy/range.ts',
    'It lists: src/legacy/query.ts; src/legacy/range.ts.',
    'Allow the deletion, or keep the files?',
  ])
  expect(of(w.decisions(), 'removed')).toMatchObject([{ count: 3, files: ['src/report/query.ts', 'src/legacy/Range.ts', 'legacy/range.ts'], listed: ['src/legacy/query.ts', 'src/legacy/range.ts'], offerFormat: 3 }])
})

test('R25: a sentence under removes that names a file, by its path or by its name, lists no file: its deletion is asked about', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, withPath(SHORT_HUNDRED, 'bigger.removes', ['the old live query in src/legacy/query.ts', 'Range.ts, the date range filter', 'drop the old data.ts loader']))
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr({ files: [deleted('src/legacy/query.ts'), deleted('src/legacy/range.ts'), deleted('src/a.ts')] })
  const held = await merge($, w)
  expect(held.deny).toContain('It deletes 3 files the picked version did not list among the files it deletes (src/legacy/query.ts, src/legacy/range.ts, src/a.ts), and Dan has not answered.')
  expect((callIn(held.deny).questions[0]?.question as string).split('\n').at(-2)).toBe('It lists no file.')
  expect(of(w.decisions(), 'removed')).toMatchObject([{ count: 3, listed: [], offerFormat: 3 }])
})

/** The offer under `id` put back as format 1 of the store wrote it: the same answer and the fields format 1 held, with no list of paths on either version and nothing a version is explained by. */
const asFormat1 = (w: TW, id = 'o1') => {
  const kept = JSON.parse(JSON.stringify(w.store[`offer:${id}`])) as { offer: Record<string, unknown> & { asked: Record<string, unknown>; bigger: Record<string, unknown> } }
  for (const key of ['subject', 'now']) delete kept.offer[key]
  for (const version of [kept.offer.asked, kept.offer.bigger]) for (const key of ['removesPaths', 'gets', 'change', 'plan', 'breaks', 'noticedBy']) delete version[key]
  w.store[`offer:${id}`] = { ...kept, v: 1 }
}

test('an offer stored under format 1 lists no file by path, so every file its pull request deletes is asked about, one its removes names included, in words that say why', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, withPath(SHORT_HUNDRED, 'bigger.removes', ['the old live query in src/legacy/query.ts', 'Range.ts, the date range filter']))
  asFormat1(w)
  const before = JSON.stringify(w.store['offer:o1'])
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr({ files: [deleted('src/legacy/query.ts'), deleted('src/legacy/range.ts'), { path: 'src/report/table.ts', additions: 2, deletions: 2, changeType: 'RENAMED' }] })
  const held = await merge($, w)
  expect(held.deny).toContain('It deletes 2 files (src/legacy/query.ts, src/legacy/range.ts). The picked version was offered before an offer listed the files it deletes by path, so each is asked about, and Dan has not answered.')
  expect(held.deny).not.toContain('did not list')
  const call = callIn(held.deny)
  expect((call.questions[0]?.question as string).split('\n')).toEqual([
    `Pull request #34 for ${SHOWN} deletes 2 files. The bigger version was offered before an offer listed the files it deletes by path, so each is asked about:`,
    'src/legacy/query.ts',
    'src/legacy/range.ts',
    'It said it removes: the old live query in src/legacy/query.ts; Range.ts, the date range filter.',
    'Allow the deletion, or keep the files?',
  ])
  expect(w.drawn).toMatchObject([{ reason: `This merge of pull request #34 is held: it deletes 2 files for ${SHOWN}. The bigger version was offered before an offer listed the files it deletes by path, so each is asked about, and you have not answered.` }])
  expect(of(w.decisions(), 'removed')).toMatchObject([{ count: 2, files: ['src/legacy/query.ts', 'src/legacy/range.ts'], listed: [], offerFormat: 1 }])
  // The stored offer is judged as it lies, and never written again under another format.
  expect(JSON.stringify(w.store['offer:o1'])).toBe(before)
  await chose($, w, call, 'Allow the deletion')
  expect(await merge($, w)).toEqual(RAN)
  expect(JSON.stringify(w.store['offer:o1'])).toBe(before)
})

test('an offer as format 1 wrote it is still claimed under, its result judged against its promise, and a file its pull request deletes asked about, with the stored offer left as it was', KIT, async ($, on) => {
  const w = await app($, on)
  const written = JSON.stringify(FORMAT_1_PICKED)
  w.store['offer:f1picked'] = JSON.parse(written)
  expect((await tool($, CLAIM, { offer: 'f1picked', path: FILE })).deny).toBeUndefined()
  const r = await tool($, RESULT, { offer: 'f1picked', path: FILE, label: 'measured', measured: 'the page loaded in 0.3 seconds', number: 0.3, basis: 'timed over 20 loads of the report page' })
  expect(r.deny).toBeUndefined()
  expect(kept(w)).toMatchObject([{ offer: 'f1picked', verdict: 'met' }])
  w.tctl.prs['34'] = DELETES
  const held = await merge($, w)
  expect(held.deny).toContain('It deletes 1 file (src/legacy/query.ts). The picked version was offered before an offer listed the files it deletes by path, so each is asked about, and Dan has not answered.')
  expect((callIn(held.deny).questions[0]?.question as string).split('\n').at(-2)).toBe('It said it removes: the live query path; the date range filter beyond 90 days.')
  expect(JSON.stringify(w.store['offer:f1picked'])).toBe(written)
})

test('an offer stored under format 1 whose pull request deletes no file merges with no question', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  asFormat1(w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr()
  expect(await merge($, w)).toEqual(RAN)
  expect(w.kept('owed:')).toEqual([])
})

test('Dan choosing Keep the file holds the merge while the pull request still deletes it', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = DELETES
  const told = await chose($, w, callIn((await merge($, w)).deny), 'Keep the file')
  expect(said(told)).toContain('Dan chose Keep the file: restore src/legacy/query.ts on the branch before merging. The guard holds the merge while the pull request still deletes it.')
  const held = await merge($, w)
  expect(held.deny).toContain('Dan chose Keep the file, and the pull request still deletes src/legacy/query.ts. Restore it on the branch.')
  expect(w.drawn.at(-1)).toMatchObject({ reason: `This merge of pull request #34 is held: it still deletes 1 file you chose to keep, for ${SHOWN}.`, safeWay: 'The session restores the file on the branch, then sends the same merge again.' })
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ why: ['removal-kept'] })
  w.tctl.prs['34'] = pr()
  expect(await merge($, w)).toEqual(RAN)
})

test('the question about deleted files is worded for several files where the pull request deletes several', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr({ files: [...DELETES.files, { path: 'src/legacy/range.ts', additions: 0, deletions: 30, changeType: 'DELETED' }] })
  const call = callIn((await merge($, w)).deny)
  expect((typeof call.questions[0]?.question === 'string' ? call.questions[0].question : 'the held call carries no question').split('\n').at(0)).toBe(`Pull request #34 for ${SHOWN} deletes 2 files the bigger version did not list among the files it deletes:`)
  expect((typeof call.questions[0]?.question === 'string' ? call.questions[0].question : 'the held call carries no question').split('\n').at(-1)).toBe('Allow the deletion, or keep the files?')
  expect(call.questions[0]?.options).toEqual([
    { label: 'Allow the deletion', description: 'The files go as the pull request has it. The merge is no longer held for them.' },
    { label: 'Keep the files', description: 'The session restores them on the branch before the merge.' },
  ])
  const told = await chose($, w, call, 'Keep the files')
  expect(said(told)).toContain('Dan chose Keep the files: restore src/legacy/query.ts, src/legacy/range.ts on the branch before merging. The guard holds the merge while the pull request still deletes them.')
  expect((await merge($, w)).deny).toContain('Dan chose Keep the files, and the pull request still deletes src/legacy/query.ts, src/legacy/range.ts. Restore them on the branch.')
  expect(w.drawn.at(-1)).toMatchObject({ reason: `This merge of pull request #34 is held: it still deletes 2 files you chose to keep, for ${SHOWN}.`, safeWay: 'The session restores the files on the branch, then sends the same merge again.' })
})

test('a pull request of more files than gh lists is said to be read short, and is not held for what was not read', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr({ changedFiles: 140 })
  expect(await merge($, w)).toEqual(RAN)
  expect(w.logs.at(-1)).toBe(`${FAILED}read every file of pull request 34 before its merge (gh listed 1 of its 140 files), so a deletion among the rest was not checked against the files the picked version lists as deleted; the error is kept in ~/.claude-bigger-is-better/errors.jsonl.`)
})

test('R13: a lookup that fails, a merge command that cannot be read and a store that cannot be read each pass the merge with a visible line', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = 'HTTP 502: bad gateway'
  expect(await merge($, w)).toEqual(RAN)
  expect(w.logs.some(l => l.startsWith(`${FAILED}read pull request 34 before its merge (HTTP 502: bad gateway), so the merge was not held for a result or a deleted file`))).toBe(true)
  expect(of(w.events(), 'merge-hold-unread').at(-1)).toMatchObject({ why: 'gh-failed', pr: '34' })
  const helped = 'bash merge-when-ready.sh "$PR"'
  w.tctl.helper[helped] = { sub: 'pr', act: 'merge', flags: [], positionals: [], unreadable: true }
  expect(await merge($, w, helped)).toEqual(RAN)
  expect(w.logs.some(l => l.startsWith(`${FAILED}read which pull request a merge command is for (its words cannot be read), so the merge was not held`))).toBe(true)
  expect(of(w.events(), 'merge-hold-unread').at(-1)).toMatchObject({ why: 'unreadable-command' })
  w.tctl.prs['34'] = pr()
  w.ctl.getFails = true
  expect(await merge($, w)).toEqual(RAN)
  w.ctl.getFails = false
  expect(w.logs.some(l => l.startsWith(`${FAILED}judge a merge before it ran (the store could not be read), so the merge was not held`))).toBe(true)
  expect(w.drawn).toEqual([])
  expect((await merge($, w)).deny).toContain('No result is recorded for it.')
})

test('R13: where the stored offer no longer reads, a deletion is not checked against the files it lists as deleted, and the merge passes with a visible line', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = DELETES
  ;(w.store['offer:o1'] as Record<string, unknown>).v = 9
  expect(await merge($, w)).toEqual(RAN)
  expect(w.logs.some(l => l.startsWith(`${FAILED}read the files offer o1 lists among those it deletes (`) && l.includes('so the files pull request 34 deletes were not checked against it'))).toBe(true)
  expect(of(w.decisions(), 'removed')).toEqual([])
  expect(w.kept('owed:')).toEqual([])
})

test("a merge run in another folder than the session's is judged in that folder's checkout", KIT, async ($, on) => {
  const w = treeWorld($, on)
  const OTHER = '/w/billing'
  w.trees[APP] = onBranch('main')
  w.trees[OTHER] = onBranch(BRANCH, [12], { main: OTHER, remote: 'git@github.com:sam/billing.git' })
  await start($, w)
  await built($, w, HUNDRED, 'o1', 'Bigger (Recommended)', `${OTHER}/src/export.ts`)
  w.tctl.prs['34'] = pr()
  const there = `( cd ${OTHER} && exec gh pr merge 34 --squash )`
  w.tctl.pipeline[there] = [{ words: ['gh', 'pr', 'merge', '34', '--squash'], folder: OTHER }]
  expect((await merge($, w, there)).deny).toContain(`holding this merge of pull request #34 (${BRANCH} in billing)`)
  // The same words run in the session's own folder are a merge in the app, which has no job on record.
  expect(await merge($, w)).toEqual(RAN)
  const lost = '( cd "$SOMEWHERE" && exec gh pr merge 34 --squash )'
  w.tctl.pipeline[lost] = [{ words: ['gh', 'pr', 'merge', '34', '--squash'], folder: null }]
  expect(await merge($, w, lost)).toEqual(RAN)
  expect(w.logs.at(-1)).toContain(`${FAILED}read which pull request a merge command is for (the folder it runs in cannot be followed), so the merge was not held`)
})

test('a command that only mentions a merge, and a pull request already merged or closed, are not held', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  expect(await merge($, w, 'git log --merges -3')).toEqual(RAN)
  expect(await merge($, w, 'gh pr view 34 --json mergeable')).toEqual(RAN)
  expect(lookups(w)).toEqual([])
  w.tctl.prs['34'] = pr({ state: 'CLOSED' })
  expect(await merge($, w)).toEqual(RAN)
  w.tctl.prs['34'] = pr({ state: 'MERGED' })
  expect(await merge($, w)).toEqual(RAN)
  expect(w.drawn).toEqual([])
  expect(of(w.events(), 'merge-held')).toEqual([])
})

test('a pull request from another branch, or naming another repository, is not held for this job', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr({ headRefName: '13-export-retry' })
  expect(await merge($, w)).toEqual(RAN)
  w.tctl.prs['34'] = pr()
  expect(await merge($, w, 'gh pr merge 34 --squash --repo sam/billing')).toEqual(RAN)
  expect(lookups(w)).toHaveLength(1)
  expect(of(w.events(), 'merge-held')).toEqual([])
  expect((await merge($, w, 'gh pr merge 34 --squash --repo sam/app')).deny).toContain('No result is recorded for it.')
  // An issue the offer covers is the job too: a pull request from another branch that closes it.
  expect((await tool($, COVER, { offer: 'o1', issues: [13], path: APP })).deny).toBeUndefined()
  w.tctl.prs['35'] = pr({ number: 35, headRefName: 'export-retry', closingIssuesReferences: [{ number: 13 }] })
  expect((await merge($, w, 'gh pr merge 35 --squash')).deny).toContain('holding this merge of pull request #35 (issue 13 in app)')
})

// ---- A job that grew ----

/** A job claimed and recorded under the bigger pick, its pull request merged with the size given: each merge that lands ends the pass, so each size is measured on a job of its own. */
const mergedAt = async ($: T$, on: On, over: object | string, answer = 'Bigger (Recommended)') => {
  const w = await app($, on)
  w.tctl.mergesLand = true
  await built($, w, HUNDRED, 'o1', answer)
  if (answer !== 'As asked') await result($, ONE_TEN)
  w.tctl.prs['34'] = typeof over === 'string' ? over : pr(over)
  expect(await merge($, w)).toEqual(RAN)
  return w
}

test('a job past the test bar is logged as grown once and never held, and every sized merge leaves its measure for setting the bar', KIT, async ($, on) => {
  const w = await mergedAt($, on, { additions: 1200, deletions: 61, changedFiles: 9 })
  expect(await merge($, w)).toEqual(RAN)
  expect(GREW_TEST_BAR).toEqual({ ratio: 3 })
  expect(of(w.decisions(), 'grew')).toMatchObject([{ offer: 'o1', picked: 'bigger', pr: 34, stated: { files: 7, lines: 420 }, counted: { files: 9, lines: 1261 }, bar: 'GREW_TEST_BAR', ratio: 3, subject: SUBJECT }])
  expect(of(w.events(), 'merge-size')).toMatchObject([{ offer: 'o1', picked: 'bigger', pr: 34, stated: { files: 7, lines: 420 }, counted: { files: 9, lines: 1261 } }])
  expect(w.drawn).toEqual([])
})

test('at the test bar itself nothing grew: three times the stated lines, and three times the stated files', KIT, async ($, on) => {
  const w = await mergedAt($, on, { additions: 1260, deletions: 0, changedFiles: 21 })
  expect(of(w.decisions(), 'grew')).toEqual([])
  expect(of(w.events(), 'merge-size')).toHaveLength(1)
})

test('one file past the test bar grew, however few its lines', KIT, async ($, on) => {
  const w = await mergedAt($, on, { additions: 10, deletions: 0, changedFiles: 22 })
  expect(of(w.decisions(), 'grew')).toMatchObject([{ pr: 34, counted: { files: 22, lines: 10 } }])
})

test('R9: a released job that grew is logged once its merge has returned, and a merge refused beneath is looked up by nobody', KIT, async ($, on) => {
  const w = await app($, on, false)
  w.tctl.mergesLand = true
  await offer($, HUNDRED, 'o1')
  expect((await tool($, RELEASE, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  w.tctl.prs['34'] = pr({ additions: 900, deletions: 0, changedFiles: 3 })
  w.tctl.denied = 'refused beneath by another guard'
  expect((await merge($, w)).deny).toBe('refused beneath by another guard')
  expect(lookups(w)).toEqual([])
  w.tctl.denied = undefined
  expect(await merge($, w)).toEqual(RAN)
  expect(lookups(w)).toHaveLength(1)
  expect(of(w.decisions(), 'grew')).toMatchObject([{ offer: 'o1', picked: 'released', pr: 34, stated: { files: 2, lines: 40 }, counted: { files: 3, lines: 900 }, subject: SUBJECT }])
  expect(w.drawn).toEqual([])
})

test('R7: a job Dan picked as asked that grew past the version he picked is logged the same way, against the size of that version', KIT, async ($, on) => {
  const w = await mergedAt($, on, { additions: 100, deletions: 21, changedFiles: 2 }, 'As asked')
  expect(of(w.decisions(), 'grew')).toMatchObject([{ offer: 'o1', picked: 'asked', stated: { files: 2, lines: 40 }, counted: { files: 2, lines: 121 } }])
})

test('R7: a job Dan picked as asked within its stated size is not logged as grown', KIT, async ($, on) => {
  const w = await mergedAt($, on, { additions: 100, deletions: 20, changedFiles: 2 }, 'As asked')
  expect(of(w.decisions(), 'grew')).toEqual([])
})

test('R7: a size that cannot be read after the merge is said, and nothing is logged as grown', KIT, async ($, on) => {
  const w = await mergedAt($, on, 'HTTP 502: bad gateway', 'As asked')
  expect(w.logs.some(l => l.startsWith(`${FAILED}read the size of pull request 34 after its merge (HTTP 502: bad gateway), so whether that job grew past the version picked is not logged`))).toBe(true)
  expect(of(w.decisions(), 'grew')).toEqual([])
})

// ---- The session start's lists ----

test('a result due after shipping is listed at each session start once its day has passed, until a result is recorded, and a shortfall found then asks keep, keep going or roll back', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, { label: 'after-ship', basis: 'the nightly export log, once a week of real runs is in', date: '2026-12-09' })
  const dayEnds = new Date(2026, 11, 10).getTime()
  await w.clock.advance(dayEnds - T0 - 1000)
  await again($, w, 's2')
  expect(w.logs.filter(l => l.includes('due after shipping'))).toEqual([])
  await w.clock.advance(2000)
  for (const session of ['s3', 's4']) await again($, w, session)
  const due = `The bigger is better guard has 1 result due after shipping in app: ${SHOWN} (offer o1, due after 2026-12-09, promised the export writes 100 rows a second). Tell the session to measure each and record it with the result tool.`
  expect(w.logs.filter(l => l.includes('due after shipping'))).toEqual([due, due])
  expect(of(w.events(), 'owed-listed').at(-1)).toMatchObject({ resultsDue: 1, resultsUnrecorded: 0, said: true })
  const r = await result($, FORTY)
  expect(handed(r).questions[0]).toEqual({ question: SHIPPED_QUESTION, header: 'Result', options: SHIPPED_OPTIONS, multiSelect: false })
  expect(kept(w)[0]).toMatchObject({ label: 'measured', verdict: 'short', shipped: true })
  expect(w.logs.at(-1)).toContain('Short of what was promised: the session asks you whether to keep it.')
  const told = await chose($, w, handed(r), 'Roll it back')
  expect(said(told)).toContain(`${ROLL_BACK_TOLD} Recorded on t1.`)
  await again($, w, 's5')
  expect(w.logs.filter(l => l.includes('due after shipping'))).toHaveLength(2)
})

test('Dan choosing Roll it back is kept on the result and starts a new job with an offer of its own: the session is told to change nothing first, no pass is written, and a change made for it is judged as any other', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr({ state: 'MERGED' })
  expect(await merge($, w)).toEqual(RAN)
  await again($, w, 's2')
  const r = await result($, { ...FORTY, path: `${APP}/README.md` })
  const passes = JSON.stringify(w.kept('pass:'))
  const told = await chose($, w, handed(r), 'Roll it back')
  expect(said(told)).toContain(`${ROLL_BACK_TOLD} Recorded on t1.`)
  expect(said(told)).not.toMatch(/revert/i)
  expect(w.kept('owed:')[0]).toMatchObject({ answer: { chose: 'roll-back', session: 's2' } })
  expect(w.decisions().at(-1)).toMatchObject({ kind: 'owed-answered', owed: 't1', owedKind: 'worded', chose: 'roll-back', label: 'Roll it back', question: SHIPPED_QUESTION, offer: 'o1' })
  // The job's own pass ended at its merge, so a change made now has no pass unless his answer wrote one.
  expect(of(w.events(), 'would-have-held')).toEqual([])
  await w.call($, 'Edit', { file_path: FILE, old_string: 'a', new_string: 'b' })
  expect(of(w.events(), 'would-have-held')).toMatchObject([{ subject: SUBJECT, tool: 'Edit', file: 'src/export.ts' }])
  expect(w.kept('pass:')).toHaveLength(1)
  expect(JSON.stringify(w.kept('pass:'))).toBe(passes)
  await again($, w, 's3')
  expect(kept(w)[0]).toMatchObject({ verdict: 'short', shipped: true, answer: { chose: 'roll-back' } })
})

test('a bigger pick whose pull request merged with no result is listed at every session start until one is recorded', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  // Merged on GitHub's page: the session's merge command finds it done, and the guard sees the merge.
  w.tctl.prs['34'] = pr({ state: 'MERGED' })
  expect(await merge($, w)).toEqual(RAN)
  expect(w.kept('pass:')[0]).toMatchObject({ ended: { why: 'merged', pr: 34 } })
  for (const session of ['s2', 's3']) await again($, w, session)
  const line = `The bigger is better guard found 1 bigger pick in app whose pull request merged with no result recorded: ${SHOWN} (offer o1, pull request #34, promised the export writes 100 rows a second). Tell the session to measure each and record it with the result tool.`
  expect(w.logs.filter(l => l.includes('with no result recorded'))).toEqual([line, line])
  expect(kept(w)).toMatchObject([{ offer: 'o1', label: 'unrecorded', verdict: 'pending', shipped: true, pr: 34, subject: SUBJECT }])
  expect(of(w.events(), 'result-missing')).toMatchObject([{ offer: 'o1', pr: 34, by: 'pass-ended' }])
  expect(of(w.events(), 'owed-listed').at(-1)).toMatchObject({ resultsDue: 0, resultsUnrecorded: 1 })
  // Measured now, it has shipped: a shortfall asks keep, keep going or roll back.
  const r = await result($, { ...FORTY, path: `${APP}/README.md` })
  expect(handed(r).questions[0]?.options).toEqual(SHIPPED_OPTIONS)
  const told = await chose($, w, handed(r), 'Keep going')
  expect(said(told)).toContain('Dan chose Keep going: it is a new job. Work out what closes the gap, make the offer for it with mcp__bigger-is-better__offer and ask him, before its first change.')
  await again($, w, 's4')
  expect(w.logs.filter(l => l.includes('with no result recorded'))).toHaveLength(2)
})

test('a bigger pick merged where the session ran no merge is found from GitHub at a session start, asked once', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await w.clock.advance(2 * HOUR)
  w.tctl.lists[BRANCH] = [{ number: 30, mergedAt: iso(T0 - DAY) }]
  await again($, w, 's2')
  expect(w.logs.filter(l => l.includes('with no result recorded'))).toEqual([])
  w.tctl.lists[BRANCH] = [
    { number: 30, mergedAt: iso(T0 - DAY) },
    { number: 34, mergedAt: iso(T0 + HOUR) },
  ]
  for (const session of ['s3', 's4']) await again($, w, session)
  expect(w.logs.filter(l => l.includes('with no result recorded'))).toHaveLength(2)
  expect(w.logs.at(-1)).toContain(`${SHOWN} (offer o1, pull request #34, promised the export writes 100 rows a second)`)
  expect(of(w.events(), 'result-missing')).toMatchObject([{ offer: 'o1', pr: 34, by: 'github' }])
  const asked = w.counts.gh.filter(a => a[1] === 'pr' && a[2] === 'list')
  expect(asked).toHaveLength(2)
  expect(asked[0]).toEqual(['gh', 'pr', 'list', '--head', BRANCH, '--state', 'merged', '--json', 'number,mergedAt', '--limit', '20'])
  w.tctl.lists[BRANCH] = 'HTTP 502: bad gateway'
  await result($, ONE_TEN)
  await again($, w, 's5')
  expect(w.counts.gh.filter(a => a[1] === 'pr' && a[2] === 'list')).toHaveLength(2)
})

test('R13: a start that cannot ask GitHub about a bigger pick says so, and still lists what its own records hold', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.lists[BRANCH] = 'HTTP 502: bad gateway'
  w.store['result:o7'] = {
    v: 1, offer: 'o7', subject: `${APP}@7-old-report`, main: APP, shown: '7-old-report in app', at: iso(T0 - 9 * DAY), session: 's0', headless: false,
    kindOfWork: 'number goal', whatItIsFor: 'internal tool screen', promised: { text: 'the report loads in 2 seconds' }, label: 'after-ship', verdict: 'pending', shipped: false, basis: 'the page timer', date: '2026-11-28',
  }
  w.store['result:o8'] = { v: 7, offer: 'o8' }
  await again($, w, 's2')
  expect(w.logs.some(l => l.startsWith(`${FAILED}ask GitHub whether the bigger pick for ${SHOWN} merged with no result (HTTP 502: bad gateway), so it is not listed at this start`))).toBe(true)
  expect(w.logs.some(l => l.startsWith(`${FAILED}read 1 of the results it keeps (it was written under format 7, and this version of the guard reads only format 1), so what could not be read is not listed`))).toBe(true)
  expect(w.logs.at(-1)).toContain('has 1 result due after shipping in app: 7-old-report in app (offer o7, due after 2026-11-28, promised the report loads in 2 seconds)')
})

test('a start that cannot ask GitHub about a bigger pick because the folder gh runs in is gone says so as a gone folder is said, once a session for that folder', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.gone = [APP]
  await again($, w, 's2')
  const told = w.logs.filter(l => l.includes('ask GitHub whether the bigger pick'))
  expect(told).toHaveLength(1)
  expect(told[0]).toContain(`${FAILED}ask GitHub whether the bigger pick for ${SHOWN} merged with no result: the folder ${APP} it runs gh in is gone, so it is not listed at this start. This is said once a session for that folder`)
})

test('nothing is listed in another repository, with nobody at the prompt, while Dan is away or asleep', KIT_SCOPE_LIVE, async ($, on) => {
  const w = treeWorld($, on)
  const OTHER = '/w/billing'
  w.trees[APP] = onBranch('main')
  w.trees[OTHER] = onBranch(BRANCH, [12], { main: OTHER })
  await start($, w)
  const due = (main: string, offer: string) => ({
    v: 1, offer, subject: `${main}@7-old-report`, main, shown: `7-old-report in ${main.split('/').pop()}`, at: iso(T0 - 9 * DAY), session: 's0', headless: false,
    kindOfWork: 'number goal', whatItIsFor: 'internal tool screen', promised: { text: 'the report loads in 2 seconds' }, label: 'after-ship', verdict: 'pending', shipped: false, basis: 'the page timer', date: '2026-11-28',
  })
  w.store['result:o7'] = due(OTHER, 'o7')
  await again($, w, 's2')
  expect(w.logs).toEqual([])
  w.store['result:o8'] = due(APP, 'o8')
  await again($, w, 's3', false)
  w.tctl.place = 'away'
  await again($, w, 's4')
  w.tctl.place = undefined
  w.tctl.asleep = true
  await again($, w, 's5')
  expect(w.logs).toEqual([])
  expect(of(w.events(), 'owed-listed').map(e => [e.resultsDue, e.said])).toEqual([[1, false], [1, false], [1, false]])
  w.tctl.asleep = false
  await again($, w, 's6')
  expect(w.logs).toHaveLength(1)
  expect(w.logs[0]).toContain('has 1 result due after shipping in app: 7-old-report in app (offer o8')
})

test('a settled result is removed once it is KEEP_DAYS old and no pass names its offer, and one still waiting never is', KIT, async ($, on) => {
  const w = await app($, on)
  const stored = (offer: string, over: object) => ({
    v: 1, offer, subject: `${APP}@7-old-report`, main: APP, shown: '7-old-report in app', at: iso(T0), session: 's1', headless: false,
    kindOfWork: 'number goal', whatItIsFor: 'internal tool screen', promised: { text: 'the report loads in 2 seconds', number: 2, unit: 'seconds', direction: 'lower' },
    label: 'measured', verdict: 'met', shipped: false, basis: 'timed over 20 loads', measured: { text: 'it loads in 1.8 seconds', number: 1.8 }, ...over,
  })
  await built($, w)
  await result($, ONE_TEN)
  w.store['result:o5'] = stored('o5', {})
  w.store['result:o6'] = stored('o6', { verdict: 'short', question: 'q6', answer: { at: iso(T0), chose: 'ship' } })
  w.store['result:o7'] = stored('o7', { verdict: 'short', question: 'q7' })
  w.store['result:o8'] = stored('o8', { label: 'after-ship', verdict: 'pending', date: '2026-12-03', measured: undefined })
  await w.clock.advance(KEEP_DAYS * DAY - HOUR)
  await again($, w, 's2')
  expect(kept(w)).toHaveLength(5)
  await w.clock.advance(2 * HOUR)
  await again($, w, 's3')
  // The met one of a job whose pass still stands is kept: the list of merges with no result reads it.
  expect(kept(w).map(r => r.offer).sort()).toEqual(['o1', 'o7', 'o8'])
  expect(of(w.events(), 'result-removed').map(e => [e.offer, e.verdict, e.keepDays])).toEqual([['o5', 'met', KEEP_DAYS], ['o6', 'short', KEEP_DAYS]])
})

// ---- Results beside an urgent patch whose checkout has no GitHub remote ----

const PATCH_BRANCH = 'hotfix-signin'
const GH_NO_REMOTES = 'no git remotes found'
const DUE_DAY_ENDS = new Date(2026, 11, 10).getTime()
// The lines as Dan reads them, written out here and never taken from the code under test.
const RESULT_DUE = `The bigger is better guard has 1 result due after shipping in app: ${SHOWN} (offer o1, due after 2026-12-09, promised the export writes 100 rows a second). Tell the session to measure each and record it with the result tool.`
const NO_REMOTE_LISTED =
  'The bigger is better guard cannot ask GitHub about 1 urgent patch in app, where the checkout has no GitHub remote: the patch for hotfix-signin in app (made 1 hour ago). The deeper fix after it comes due only from a merge the guard sees itself. To settle it, tell the session to ask you about it.'
const NO_REMOTE_ONCE = 'cannot ask GitHub whether the urgent patch for hotfix-signin in app merged'
/** An urgent patch as the store holds it while it waits on a merge, made an hour before the result came due. */
const patchWaiting = (main = APP) => ({
  v: 1, id: 't7', kind: 'urgent', subject: `${main}@${PATCH_BRANCH}`, main, branch: PATCH_BRANCH, lasting: true, shown: `${PATCH_BRANCH} in app`,
  at: iso(DUE_DAY_ENDS + 1000 - HOUR), session: 's1', headless: false, broken: 'Sign in fails for every agent since the 2 PM deploy.',
})
/** The same patch once Dan was told its checkout has no GitHub remote. */
const patchNoRemote = (main = APP) => ({ ...patchWaiting(main), v: 3, remoteless: { at: iso(DUE_DAY_ENDS + 1000 - HOUR), why: 'no-remote' } })
/** A result due after shipping whose day has passed, and gh answering for the patch's branch as it does in a checkout with no remote. */
const resultDue = async ($: T$, w: TW) => {
  await built($, w)
  await result($, { label: 'after-ship', basis: 'the nightly export log, once a week of real runs is in', date: '2026-12-09' })
  await w.clock.advance(DUE_DAY_ENDS - T0 + 1000)
  w.tctl.lists[PATCH_BRANCH] = GH_NO_REMOTES
}
/** A shortfall measured after the job shipped: the question the results feature words is in the store, under t1. */
const wordedOwed = async ($: T$, w: TW) => {
  await built($, w)
  w.tctl.prs['34'] = pr({ state: 'MERGED' })
  expect(await merge($, w)).toEqual(RAN)
  await again($, w, 's2')
  await result($, { ...FORTY, path: `${APP}/README.md` })
  expect(w.kept('owed:')).toMatchObject([{ v: 2, id: 't1', kind: 'worded' }])
}

test('a start with a result due and a patch whose checkout has no GitHub remote says the results line first and the no remote line last, each once', KIT, async ($, on) => {
  const w = await app($, on)
  await resultDue($, w)
  w.store['owed:t7'] = patchNoRemote()
  const before = w.logs.length
  await again($, w, 's2')
  expect(w.logs.slice(before)).toEqual([RESULT_DUE, NO_REMOTE_LISTED])
})

test('the record of a start with a result due and a patch with no remote counts both', KIT, async ($, on) => {
  const w = await app($, on)
  await resultDue($, w)
  w.store['owed:t7'] = patchNoRemote()
  await again($, w, 's2')
  expect(of(w.events(), 'owed-listed').at(-1)).toMatchObject({ repo: APP, due: 0, waiting: 0, remoteless: 1, resultsDue: 1, resultsUnrecorded: 0, said: true })
})

test('a patch found to have no remote at the start that also has a result due is said once by the lookup and left out of the list, beside the one results line', KIT, async ($, on) => {
  const w = await app($, on)
  await resultDue($, w)
  w.store['owed:t7'] = patchWaiting()
  const before = w.logs.length
  await again($, w, 's2')
  const lines = w.logs.slice(before)
  expect(lines).toHaveLength(2)
  expect(lines.filter(l => l === RESULT_DUE)).toHaveLength(1)
  expect(lines.filter(l => l.includes(NO_REMOTE_ONCE))).toHaveLength(1)
  expect(w.kept('owed:')).toMatchObject([{ v: 3, remoteless: { why: 'no-remote' } }])
  expect(of(w.events(), 'owed-listed').at(-1)).toMatchObject({ remoteless: 1, resultsDue: 1, said: true })
})

test('a start with a result due and no urgent question open here says the results line and no line about a remote', KIT, async ($, on) => {
  const w = await app($, on)
  await resultDue($, w)
  let before = w.logs.length
  await again($, w, 's2')
  expect(w.logs.slice(before)).toEqual([RESULT_DUE])
  expect(of(w.events(), 'owed-listed').at(-1)).toMatchObject({ due: 0, waiting: 0, remoteless: 0, resultsDue: 1, said: true })
  // The one patch with no remote is another repository's: it is no question of this one.
  w.store['owed:t7'] = patchNoRemote('/w/billing')
  before = w.logs.length
  await again($, w, 's3')
  expect(w.logs.slice(before)).toEqual([RESULT_DUE])
  expect(of(w.events(), 'owed-listed').at(-1)).toMatchObject({ due: 0, waiting: 0, remoteless: 0, resultsDue: 1, said: true })
})

test('a question the results feature worded and a patch with no remote in one store are each read by the reader of their own format, and a start lists both', KIT, async ($, on) => {
  const w = await app($, on)
  await wordedOwed($, w)
  const worded = w.kept('owed:')[0] as Record<string, unknown>
  const patch = { ...patchNoRemote(), at: iso(T0), remoteless: { at: iso(T0), why: 'no-remote' } }
  w.store['owed:t7'] = patch
  expect(readOwed('t1', worded)).toMatchObject({ owed: { v: 2, kind: 'worded', due: { by: 'asked' }, worded: { header: 'Result' } } })
  expect(readOwed('t7', patch)).toEqual({ owed: patch })
  // Each under the other's number is judged by that format's reader, which holds no such question.
  expect(readOwed('t1', { ...worded, v: 3 })).toEqual({ unread: 'its kind is none a question has' })
  expect(readOwed('t7', { ...patch, v: 2 })).toEqual({ unread: 'it is not a question another feature of the guard worded, the one kind this format holds' })
  w.tctl.lists[PATCH_BRANCH] = GH_NO_REMOTES
  const before = w.logs.length
  await again($, w, 's3')
  const lines = w.logs.slice(before)
  expect(lines.filter(l => l.startsWith(`${FAILED}read`))).toEqual([])
  expect(lines.filter(l => l.includes('has 1 question waiting on you in app'))).toHaveLength(1)
  expect(lines.filter(l => l.includes('cannot ask GitHub about 1 urgent patch in app, where the checkout has no GitHub remote: the patch for hotfix-signin in app'))).toHaveLength(1)
  expect(of(w.events(), 'owed-listed').at(-1)).toMatchObject({ due: 1, waiting: 0, remoteless: 1 })
})

test('a question the results feature worded is never rewritten under the format of a patch with no remote or under format 1, whatever GitHub answers for its checkout', KIT, async ($, on) => {
  const w = await app($, on)
  await wordedOwed($, w)
  const stored = JSON.stringify(w.kept('owed:'))
  w.tctl.lists[BRANCH] = GH_NO_REMOTES
  await w.clock.advance(HOUR)
  await again($, w, 's3')
  await end($, w)
  expect(JSON.stringify(w.kept('owed:'))).toBe(stored)
  w.tctl.lists[BRANCH] = []
  await w.clock.advance(HOUR)
  await again($, w, 's4')
  await end($, w)
  expect(JSON.stringify(w.kept('owed:'))).toBe(stored)
  expect(of(w.events(), 'owed-remoteless')).toEqual([])
  expect(of(w.events(), 'owed-remote-found')).toEqual([])
})

// ---- The hold's hook failing outside its own handling ----

type Catch = ($: unknown, e: unknown, next: unknown) => unknown
const mergeCatch = (): Catch => {
  let caught: Catch | undefined
  const record = (name: string, matcher: unknown) => ({
    catch: (c: Catch) => void (name === 'tool.call' && (matcher as { tool?: string } | undefined)?.tool === 'Bash' && (caught = c)),
  })
  resultsFeature(record as never, () => {})
  if (caught === undefined) throw new Error('the results feature registered no catch on the hook that holds a merge')
  return caught
}
const cutNext = (called: boolean, settled?: unknown) => {
  const next = Object.assign(async () => ((next.times += 1), settled), { called, times: 0, error: { kind: 'error', message: 'the hook was cut here' } })
  return next
}

test('the hold cut by the engine answers nothing for a command with no merge in it, refuses a merge it had not passed on, and replays one that ran', KIT, async () => {
  const w = engine()
  for (const command of ['ls -la', 'git status', undefined, 7]) {
    const next = cutNext(false)
    expect(await mergeCatch()(w.$, { tool: 'Bash', tool_use_id: 'c1', command }, next)).toBeUndefined()
    expect(next.times).toBe(0)
  }
  const before = cutNext(false)
  expect(await mergeCatch()(w.$, { tool: 'Bash', tool_use_id: 'c1', command: MERGE }, before)).toEqual({
    deny: 'Blocked: the bigger is better guard could not check this call (it failed), so the call was refused and did not run. This is not a judgement of what the call does: send the same call again. If it keeps happening, tell Dan.',
  })
  expect(before.times).toBe(0)
  const after = cutNext(true, RAN)
  expect(await mergeCatch()(w.$, { tool: 'Bash', tool_use_id: 'c1', command: MERGE }, after)).toEqual(RAN)
  expect(after.times).toBe(1)
  expect(w.logs).toEqual([])
})

// ---- Only a merge that landed is sized ----

test('R30: a merge command that ran and did not merge is not sized, and the merge that lands later in the session is', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr({ additions: 1200, deletions: 61, changedFiles: 9 })
  expect(await merge($, w)).toEqual(RAN)
  expect(of(w.events(), 'merge-size')).toEqual([])
  expect(of(w.decisions(), 'grew')).toEqual([])
  expect(of(w.events(), 'merge-unsized')).toMatchObject([{ pr: 34, state: 'OPEN' }])
  w.tctl.mergesLand = true
  expect(await merge($, w)).toEqual(RAN)
  expect(of(w.events(), 'merge-size')).toMatchObject([{ offer: 'o1', pr: 34, counted: { files: 9, lines: 1261 } }])
  expect(of(w.decisions(), 'grew')).toHaveLength(1)
})

test('a merge whose worktree is gone once the command has returned is sized from the main working tree, and the gone folder is logged once', KIT, async ($, on) => {
  const w = treeWorld($, on)
  const WT = '/w/app-wt'
  w.trees[APP] = onBranch('main')
  w.trees[WT] = onBranch(BRANCH, [12], { gitdir: `${APP}/.git/worktrees/app-wt` })
  await start($, w)
  await built($, w, HUNDRED, 'o1', 'Bigger (Recommended)', `${WT}/src/export.ts`)
  expect((await tool($, RESULT, { offer: 'o1', path: `${WT}/src/export.ts`, ...ONE_TEN })).deny).toBeUndefined()
  w.tctl.prs['34'] = pr({ additions: 1200, deletions: 61 })
  w.tctl.mergesLand = true
  w.tctl.goneOnMerge = [WT]
  const there = `( cd ${WT} && exec gh pr merge 34 --squash )`
  w.tctl.pipeline[there] = [{ words: ['gh', 'pr', 'merge', '34', '--squash'], folder: WT }]
  expect(await merge($, w, there)).toEqual(RAN)
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
  expect(of(w.events(), 'merge-size')).toMatchObject([{ offer: 'o1', pr: 34, counted: { files: 1, lines: 1261 } }])
  expect(of(w.events(), 'folder-gone')).toMatchObject([{ folder: WT, program: 'gh', instead: APP }])
})

const WT = '/w/app-wt'
/** The app's main working tree on its default branch, and a worktree of it on the job's branch. */
const withWorktree = async ($: T$, on: On) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('main')
  w.trees[WT] = onBranch(BRANCH, [12], { gitdir: `${APP}/.git/worktrees/app-wt` })
  await start($, w)
  return w
}
/** A job built under the bigger pick in the worktree, and its merge, which names its pull request and removes the worktree as it runs. */
const mergedAway = async ($: T$, w: TW, id: string, number: number) => {
  w.tctl.gone = []
  await built($, w, HUNDRED, id, 'Bigger (Recommended)', `${WT}/src/export.ts`)
  expect((await tool($, RESULT, { offer: id, path: `${WT}/src/export.ts`, ...ONE_TEN })).deny).toBeUndefined()
  w.tctl.prs[String(number)] = pr({ number })
  w.tctl.mergesLand = true
  w.tctl.goneOnMerge = [WT]
  const there = `( cd ${WT} && exec gh pr merge ${number} --squash )`
  w.tctl.pipeline[there] = [{ words: ['gh', 'pr', 'merge', String(number), '--squash'], folder: WT }]
  expect(await merge($, w, there)).toEqual(RAN)
}

test('a folder a program fell back from is logged as gone once a session, and again in a later session', KIT, async ($, on) => {
  const w = await withWorktree($, on)
  await mergedAway($, w, 'o1', 34)
  expect(of(w.events(), 'folder-gone').map(e => e.session)).toEqual(['s1'])
  await again($, w, 's2')
  await mergedAway($, w, 'o2', 35)
  await mergedAway($, w, 'o3', 36)
  expect(of(w.events(), 'merge-size').map(e => e.pr)).toEqual([34, 35, 36])
  expect(of(w.events(), 'folder-gone').map(e => e.session)).toEqual(['s1', 's2'])
})

test('where the list of gone folders cannot be read, a merge whose worktree is gone is still sized, the folder is logged, and the failure is said', KIT, async ($, on) => {
  const w = await withWorktree($, on)
  w.ctl.stateUnread = ['foldersGone']
  await mergedAway($, w, 'o1', 34)
  expect(of(w.events(), 'merge-size').map(e => e.pr)).toEqual([34])
  const logged = of(w.events(), 'folder-gone')
  expect(logged.length).toBeGreaterThan(0)
  expect(logged.every(e => e.folder === WT && e.program === 'gh' && e.instead === APP)).toBe(true)
  const told = w.logs.filter(l => l.startsWith(FAILED))
  expect(told).toHaveLength(logged.length)
  expect(told.every(l => l.startsWith(`${FAILED}keep that ${WT} is gone (the state could not be read), so its folder-gone line is written again the next time a program falls back from it`))).toBe(true)
})

test('where the state refuses the note that a folder is gone, the folder is still logged each time a program falls back from it, and the failure to keep it is said', KIT, async ($, on) => {
  const w = await withWorktree($, on)
  w.ctl.stateRefused = ['foldersGone']
  await mergedAway($, w, 'o1', 34)
  expect(of(w.events(), 'merge-size').map(e => e.pr)).toEqual([34])
  const logged = of(w.events(), 'folder-gone')
  expect(logged.length).toBeGreaterThan(0)
  expect(logged.every(e => e.folder === WT && e.program === 'gh' && e.instead === APP)).toBe(true)
  const told = w.logs.filter(l => l.startsWith(FAILED))
  expect(told).toHaveLength(logged.length)
  expect(told.every(l => l.startsWith(`${FAILED}keep that ${WT} is gone (the state did not take the note of it), so its folder-gone line is written again the next time a program falls back from it`))).toBe(true)
})

test('a folder a program fell back from, whose note loses to another call noting another folder, is logged as gone once and nothing is said', KIT, async ($, on) => {
  const w = await withWorktree($, on)
  w.ctl.stateRaced = { key: 'foldersGone', value: { session: 's1', folders: ['/w/billing'] } }
  await mergedAway($, w, 'o1', 34)
  await mergedAway($, w, 'o2', 35)
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
  expect(of(w.events(), 'folder-gone')).toMatchObject([{ folder: WT, program: 'gh', instead: APP }])
  expect(of(w.events(), 'merge-size').map(e => e.pr)).toEqual([34, 35])
})

test('a folder a program fell back from, whose note loses to another call noting the same folder, is left to that call to log', KIT, async ($, on) => {
  const w = await withWorktree($, on)
  w.ctl.stateRaced = { key: 'foldersGone', value: { session: 's1', folders: [WT] } }
  await mergedAway($, w, 'o1', 34)
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
  expect(of(w.events(), 'folder-gone')).toEqual([])
  expect(of(w.events(), 'merge-size').map(e => e.pr)).toEqual([34])
})

test('R30: a merge command that only queues the merge is not sized', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.mergesLand = true
  w.tctl.prs['34'] = pr()
  expect(await merge($, w, 'gh pr merge 34 --squash --auto')).toEqual(RAN)
  expect(of(w.events(), 'merge-size')).toEqual([])
  expect(of(w.events(), 'merge-unsized')).toMatchObject([{ pr: 34, state: 'OPEN' }])
})

/**
 * A job built in a worktree, its merge command naming no pull request and removing the worktree as
 * it runs, while the main working tree is parked on a branch whose own pull request (99, far
 * larger) merged earlier. gh naming no pull request answers for the branch of the folder it runs in.
 */
const mergedNamingNone = async ($: T$, on: On, answer: string) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('parked-branch')
  w.trees[WT] = onBranch(BRANCH, [12], { gitdir: `${APP}/.git/worktrees/app-wt` })
  await start($, w)
  await built($, w, HUNDRED, 'o1', answer, `${WT}/src/export.ts`)
  if (answer !== 'As asked') expect((await tool($, RESULT, { offer: 'o1', path: `${WT}/src/export.ts`, ...ONE_TEN })).deny).toBeUndefined()
  w.tctl.prs['34'] = pr()
  w.tctl.prs['99'] = { ...pr({ number: 99, headRefName: 'parked-branch', additions: 5000, deletions: 0, changedFiles: 40 }), state: 'MERGED' }
  w.tctl.prsHere = { [WT]: '34', [APP]: '99' }
  w.tctl.mergesLand = true
  w.tctl.goneOnMerge = [WT]
  const there = `( cd ${WT} && exec gh pr merge --squash )`
  w.tctl.pipeline[there] = [{ words: ['gh', 'pr', 'merge', '--squash'], folder: WT }]
  expect(await merge($, w, there)).toEqual(RAN)
  return w
}

test('R30: a merge naming no pull request, whose worktree is gone once it has returned, is sized as the pull request read before it ran and never as the one of the branch the main working tree is on', KIT, async ($, on) => {
  const w = await mergedNamingNone($, on, 'Bigger (Recommended)')
  expect(of(w.events(), 'merge-size').map(e => e.pr)).toEqual([34])
  expect(of(w.events(), 'merge-size')).toMatchObject([{ offer: 'o1', picked: 'bigger', pr: 34, counted: { files: 1, lines: 340 } }])
  expect(of(w.decisions(), 'grew')).toEqual([])
  // The size is read. The one line said is the watcher's own, which reads a merge by no reading taken before it.
  const told = w.logs.filter(l => l.startsWith(FAILED))
  expect(told).toHaveLength(1)
  expect(told[0]).toContain(`${FAILED}read whether pull request of this branch merged (the folder it was merged from, ${WT}, is gone`)
})

test('R30: a merge naming no pull request and read by nobody before it ran, whose worktree is gone once it has returned, is not sized and is said', KIT, async ($, on) => {
  const w = await mergedNamingNone($, on, 'As asked')
  expect(of(w.events(), 'merge-size')).toEqual([])
  expect(of(w.decisions(), 'grew')).toEqual([])
  expect(w.logs.filter(l => l.startsWith(`${FAILED}read the size of pull request of this branch after its merge (`) && l.includes('/w/app-wt') && l.includes('so whether that job grew past the version picked is not logged'))).toHaveLength(1)
  expect(w.counts.gh.filter(a => a[1] === 'pr' && a[2] === 'view')).toEqual([])
})

test('R30: a second reading that answers for another pull request than the one read before the merge is not sized and is said', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs[BRANCH] = pr()
  w.tctl.prsOnMerge = { [BRANCH]: { ...pr({ number: 77, additions: 5000, deletions: 0, changedFiles: 40 }), state: 'MERGED' } }
  expect(await merge($, w, `gh pr merge ${BRANCH} --squash`)).toEqual(RAN)
  expect(of(w.events(), 'merge-size')).toEqual([])
  expect(of(w.decisions(), 'grew')).toEqual([])
  expect(
    w.logs.filter(l =>
      l.startsWith(`${FAILED}read the size of pull request ${BRANCH} after its merge (GitHub answered for pull request 77, and the one read before the merge was 34), so whether that job grew past the version picked is not logged`),
    ),
  ).toHaveLength(1)
})

// ---- A Claude Code older than the store's versions ----

const TOO_OLD =
  'The bigger is better guard cannot judge changes in this session: this Claude Code is 2.1.328, too old for it, and the guard needs 2.1.333 or newer. No claim, cover or exemption is kept, and nothing is held. This is said once a session; the error is kept in ~/.claude-bigger-is-better/errors.jsonl.'
const TOLD_BEFORE = 'The bigger is better guard recorded nothing: this Claude Code is too old for it, as its earlier line in this session says.'

// The release is read once a load of the mod, so the world is put on the old release before the
// guard first reads the store through its versioned read.

test('R28: on a Claude Code too old for the guard, a first result is refused in the one line Dan is shown, with no advice to send it again, and the one after it in a few words', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED)
  w.logs.length = 0
  w.ctl.release = OLD_RELEASE
  expect((await result($, ONE_TEN)).deny).toBe(TOO_OLD)
  const after = await result($, ONE_TEN)
  expect(after.deny).toBe(TOLD_BEFORE)
  expect(after.result).toBeUndefined()
  expect(w.logs).toEqual([TOO_OLD])
  expect(w.errors()).toHaveLength(1)
  expect(of(w.events(), 'too-old')).toHaveLength(1)
  expect(kept(w)).toEqual([])
})

test('on a Claude Code new enough, a result the store cannot be read for is still refused with the advice to send it again', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.readsLeft = 0
  const r = await result($, ONE_TEN)
  expect(r.deny).toBe(`${FAILED}read what it keeps for offer o1 (the store could not be read), so nothing was recorded; the error is kept in ~/.claude-bigger-is-better/errors.jsonl. Send it again, and if it fails again tell Dan.`)
  expect(kept(w)).toEqual([])
})
