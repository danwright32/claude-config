import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { OWED_SOURCE, callFor, readOwed } from '../hooks/owed.ts'
import { handedKey } from '../hooks/handed.ts'
import { KEEP_DAYS, keepPass, passKey, type Pass } from '../hooks/passes.ts'
import { asked } from '../hooks/asked.ts'
import { QUESTION_COLUMNS, askFault, columnsIn } from '../hooks/mod-kit/shown.ts'
import { ROWS_ABOVE_QUESTION, pickerRows } from '../hooks/offer.ts'
import { GREW_TEST_BAR, MERGE_SIZE_WAIT, RESULT_FORMAT, RESULT_SCHEMA, judgedApart, passedFor, readResult, resultParts, results as resultsFeature, type Hold, type Result } from '../hooks/results.ts'
import { tally } from '../hooks/review.ts'
import settledQuestions from './bigger-is-better-questions.fixture.ts'
import { HUNDRED, NONE, TWO, WORDS_ONLY, withPath } from './fixtures.ts'
import { API_MERGE_FIXTURES } from './mod-kit/tests/api-merge-fixtures.ts'
import { FORMAT_1_PICKED } from './stored-format-1.ts'
import { FORMAT_4_JUDGE } from './stored-format-4.ts'
import { APP, HOME, KIT, KIT_SCOPE_LIVE, OLD_RELEASE, T0, answered, answeredUnread, ask, atRest, daysMeasured, engine, handed, offer, onBranch, said, start, treeWorld, type R, type T$, type TW } from './world.ts'

daysMeasured()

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
const SEARCHED = 5_000
const replacedOne = (why: string) => `The bigger is better guard replaced 1 pass it kept that did not read as one (${why}) with a claim under Dan's pick; its shape is kept in ~/.claude-bigger-is-better/errors.jsonl, and none of its text.`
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

const RECOMMEND = 'mcp__bigger-is-better__recommend'
// A why shares one row with "Recommended: <label>. ", so it is short.
const WHY = 'Short by more than half.'
/** The session's recommendation given on the question `text` names, and the call the guard then hands over. */
const recommended = async ($: T$, text: string | undefined, chose: string, why = WHY, reply?: string) => {
  const question = /"question": "([^"]+)"/.exec(text ?? '')?.[1]
  if (question === undefined) throw new Error(`no question to recommend on in: ${text}`)
  const r = (await $.tool.call({ tool: RECOMMEND, tool_use_id: `rec-${question}`, question, why, ...(reply !== undefined ? { reply } : {}), recommend: chose } as never)) as R
  expect(r.deny).toBeUndefined()
  return callIn(said(r).replace('exactly this input: ', 'exactly this input:\n'))
}
type Call = ReturnType<typeof callIn>
const textOf = (call: Call) => call.questions[0]?.question as string
const labelsOf = (call: Call) => (call.questions[0]?.options as { label: string; description: string }[]).map(o => o.label)

// What Dan reads, written out here and never taken from the code under test. The answers of the
// decide step differ before and after the job ships.
const HELD_LABELS = ['Keep building until it meets it', 'Ship it as it is', 'Ship what I asked for instead']
const LIVE_LABELS = ['Close the gap, two versions first', 'Keep it as shipped', 'Roll it back, two versions first']
const NEEDS = 'It is not asked yet: it needs your recommendation first.'
const LETS_GO =
  'The guard no longer holds the merge for this result. Where the title or description of the pull request holds it for Dan because of this result, take that out, leave any hold there for another reason, and merge it once its checks pass.'
// What the session is told once Dan chose to roll back, which starts a job and changes nothing itself.
const ROLL_BACK_TOLD =
  'Dan chose Roll it back, two versions first: it is a new job, and nothing is rolled back on this answer. Work out what rolling it back takes, make the offer for it with mcp__bigger-is-better__offer and ask him, before its first change.'
const NAME = 'The bigger version of making the report page faster'
// Each part is one line, with a blank line between each two.
const FIGURES = [
  'You picked its bigger version on 2026-12-02.',
  '',
  'Promised: the export writes 100 rows a second (target 100 rows a second, higher is better)',
  '',
  'Measured: the export wrote 40 rows a second (40 rows a second); timed over 20 runs of the export on the test file',
  '',
]
/** The question of a result short by its number, before the job ships, with the answer recommended. */
const SHORT_TEXT = [`${NAME} is not live yet and short of its promise: what now?`, '', ...FIGURES, `Recommended: Keep building until it meets it. ${WHY}`].join('\n')
/** The same once the job has shipped. */
const SHIPPED_TEXT = [`${NAME} is live and short of its promise: what now?`, '', ...FIGURES, `Recommended: Close the gap, two versions first. ${WHY}`].join('\n')
// What a record keeps of the first: the sentence, the facts whole, and a line an answer.
const SHORT_RECORD = [
  `${NAME} is not live yet and short of its promise: what now?`,
  'You picked its bigger version on 2026-12-02.',
  'Promised: the export writes 100 rows a second (target 100 rows a second, higher is better)',
  'Measured: the export wrote 40 rows a second (40 rows a second); timed over 20 runs of the export on the test file',
  'Keep building until it meets it: its merge stays held for a new result',
  'Ship it as it is: it ships short, its merge no longer held',
  'Ship what I asked for instead: the bigger version is taken out first',
].join('\n')
const PICKED_ON = 'You picked its bigger version on 2026-12-02.'
/** The question about deleted files as the dialog draws it once an answer is recommended: the sentence, the day, any other fact, the files a row each with no blank line between them, and the recommendation. */
const removalText = (sentence: string, files: readonly string[], label: string, why: string, facts: readonly string[] = []) =>
  [sentence, '', PICKED_ON, '', ...facts.flatMap(f => [f, '']), ...files, '', `Recommended: ${label}. ${why}`].join('\n')
/** The lines of a question a held merge says is not asked yet, as it stands with no recommendation. */
const standing = (deny: string | undefined): string[] => ((deny ?? '').split('The question as it stands:\n')[1] ?? '').split('\nThen send the same merge again.')[0]?.trimEnd().split('\n') ?? []
/** The call a held merge hands over for a question the session has recommended on. */
const heldCall = (deny: string | undefined) => callIn((deny ?? '').replace('exactly this input: ', 'exactly this input:\n'))
const questionIn = (text: string | undefined): string => /"question": "([^"]+)"/.exec(text ?? '')?.[1] ?? ''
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
  expect(Object.keys(RESULT_SCHEMA.properties)).toEqual(['offer', 'path', 'label', 'measured', 'number', 'parts', 'basis', 'date'])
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
    [{ label: 'after-ship', basis: 'the nightly export log', date: '2026-12-09', parts: [] }, 'with after-ship nothing is measured yet, so "parts" is left out'],
    [{ ...FORTY, parts: 'the export writes 100 rows a second' }, '"parts" must be a list of 1 to 12 parts'],
    [{ ...FORTY, parts: [{ quote: 'the export writes', mark: 'yes', evidence: '' }] }, '"mark" of part 1 must be one of: met, short; "evidence" of part 1 must say what was measured or read, and where'],
  ] as const) {
    const r = await result($, input)
    expect(r.deny).toContain('The bigger is better guard refused this result: ')
    expect(r.deny).toContain(fault)
    expect(r.deny).toContain('Nothing was recorded.')
  }
  expect(kept(w)).toEqual([])
  expect(of(w.decisions(), 'result')).toEqual([])
  expect(of(w.events(), 'result-refused').map(l => l.why)).toEqual(['subagent', ...Array(14).fill('input')])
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

// ---- A job claimed under one offer, on a branch another offer then claimed ----

const DISPATCH = 'mcp__bigger-is-better__dispatch'
const jobsKept = (w: TW) => w.kept('claimed:')
/** An issue dispatched under an offer Dan picked the bigger version of, and its agent's claim of the branch `path` is on. */
const agentBuilt = async ($: T$, w: TW, id = 'o1', agent = 'a1', issue = 12, path = FILE) => {
  if (w.store[`offer:${id}`] === undefined) await answered($, w, id, HUNDRED)
  expect((await tool($, DISPATCH, { issue, offer: id, path: APP })).deny).toBeUndefined()
  expect((await tool($, CLAIM, { issue, path }, { agentId: agent })).deny).toBeUndefined()
}

test('a result for a job an agent claimed under the bigger pick is recorded after its issue was dispatched again under another offer and a second agent claimed the branch', KIT, async ($, on) => {
  const w = await app($, on)
  await agentBuilt($, w)
  await agentBuilt($, w, 'o2', 'a2')
  expect(w.kept('pass:').map(p => [p.subject, p.offer])).toEqual([[SUBJECT, 'o2']])
  const r = await result($, ONE_TEN)
  expect(r.deny).toBeUndefined()
  expect(kept(w)).toMatchObject([{ offer: 'o1', subject: SUBJECT, shown: SHOWN, verdict: 'met' }])
  expect(of(w.decisions(), 'claimed').at(-1)).toMatchObject({ offer: 'o2', agent: 'a2', replaced: [{ what: 'pass', kind: 'claimed', offer: 'o1' }] })
})

test('a result for a job an agent claimed under the bigger pick is recorded after the main session claimed the branch under another offer', KIT, async ($, on) => {
  const w = await app($, on)
  await agentBuilt($, w)
  await built($, w, HUNDRED, 'o2')
  expect(w.kept('pass:').map(p => [p.subject, p.offer])).toEqual([[SUBJECT, 'o2']])
  expect((await result($, ONE_TEN)).deny).toBeUndefined()
  expect(kept(w)).toMatchObject([{ offer: 'o1', subject: SUBJECT, verdict: 'met' }])
  expect(of(w.decisions(), 'claimed').at(-1)).toMatchObject({ offer: 'o2', replaced: [{ what: 'pass', kind: 'claimed', offer: 'o1' }] })
})

test('a second claim of a branch under the same offer keeps one job for the offer, and its result is recorded', KIT, async ($, on) => {
  const w = await app($, on)
  await agentBuilt($, w)
  await agentBuilt($, w, 'o1', 'a2')
  expect(jobsKept(w)).toMatchObject([{ v: 1, offer: 'o1', jobs: [{ subject: SUBJECT, agent: 'a2', picked: 'bigger' }] }])
  expect((jobsKept(w)[0]?.jobs as unknown[]).length).toBe(1)
  expect((await result($, ONE_TEN)).deny).toBeUndefined()
  expect(kept(w)).toMatchObject([{ offer: 'o1', subject: SUBJECT, verdict: 'met' }])
})

test('whichever two claims land on a job, by an agent, the main session or a cover, under one offer or two, a result for a claimed job is recorded and one for an offer nobody claimed is refused', KIT, async ($, on) => {
  const w = await app($, on)
  const KINDS = ['agent', 'main', 'cover'] as const
  let n = 100
  for (const first of KINDS)
    for (const second of KINDS)
      for (const same of [true, false]) {
        n += 1
        const issue = n
        const branch = `${issue}-job`
        const root = `${APP}/.claude/worktrees/${branch}`
        const file = `${root}/src/job.ts`
        const said = `${first} then ${second}, ${same ? 'one offer' : 'two offers'}`
        w.trees[root] = onBranch(branch, [issue], { gitdir: `${APP}/.git/worktrees/${branch}` })
        const claim = async (kind: (typeof KINDS)[number], id: string, agent: string) => {
          if (w.store[`offer:${id}`] === undefined) await answered($, w, id, HUNDRED)
          const r =
            kind === 'agent'
              ? ((await tool($, DISPATCH, { issue, offer: id, path: APP })).deny ?? (await tool($, CLAIM, { issue, path: file }, { agentId: agent })).deny)
              : kind === 'main'
                ? (await tool($, CLAIM, { offer: id, path: file })).deny
                : (await tool($, COVER, { offer: id, issues: [issue], path: APP })).deny
          expect(`${said}: ${r ?? 'claimed'}`).toBe(`${said}: claimed`)
        }
        const [a, b, c] = [`a${n}`, same ? `a${n}` : `b${n}`, `c${n}`]
        await claim(first, a, 'a1')
        await claim(second, b, 'a2')
        await answered($, w, c, HUNDRED)
        for (const id of new Set([a, b])) {
          const r = await tool($, RESULT, { offer: id, path: file, ...ONE_TEN }, { tool_use_id: `r-${id}` })
          expect(`${said}, offer ${id}: ${r.deny ?? 'recorded'}`).toBe(`${said}, offer ${id}: recorded`)
        }
        const none = await tool($, RESULT, { offer: c, path: file, ...ONE_TEN }, { tool_use_id: `r-${c}` })
        expect(`${said}: ${none.deny ?? 'recorded'}`).toContain('no claim under it is recorded')
        expect(w.store[`result:${c}`]).toBeUndefined()
      }
  expect(n).toBe(118)
})

test('a refused result says what the guard found: the offer and its pick, a dispatch naming it, a claim under it, and the offer that claim was written over by', KIT, async ($, on) => {
  const w = await app($, on)
  const refusedFor = async (id: string) => (await result($, { ...FORTY, offer: id })).deny ?? ''
  expect(await refusedFor('o9')).toBe(
    "No job in app is built under Dan's pick of the bigger version of offer o9. What the guard found: no offer is stored under o9; no dispatch it keeps names that offer; no claim under it is recorded. A result is recorded for a job claimed under his pick of a bigger version, with the path of a file in that job's repository. Nothing was recorded.",
  )
  await offer($, HUNDRED, 'o8')
  expect(await refusedFor('o8')).toContain("What the guard found: offer o8 is stored and still waits on Dan's choice; no dispatch it keeps names that offer; no claim under it is recorded.")
  await answered($, w, 'o3', HUNDRED)
  expect(await refusedFor('o3')).toContain('What the guard found: offer o3 is stored and Dan picked the bigger version; no dispatch it keeps names that offer; no claim under it is recorded.')
  expect((await tool($, DISPATCH, { issue: 12, offer: 'o3', path: APP })).deny).toBeUndefined()
  expect(await refusedFor('o3')).toContain('What the guard found: offer o3 is stored and Dan picked the bigger version; a dispatch names it for issue #12 in app; no claim under it is recorded.')
  await built($, w, HUNDRED, 'o2', 'As asked')
  expect(await refusedFor('o2')).toContain(`What the guard found: offer o2 is stored and Dan picked the version he asked for, not the bigger one; no dispatch it keeps names that offer; a claim under it is recorded for ${SHOWN}.`)
  await built($, w, HUNDRED, 'o4', 'As asked')
  expect(await refusedFor('o2')).toContain(`a claim under it is recorded for ${SHOWN}, written over by a claim under offer o4.`)
  w.trees['/w/other'] = onBranch('7-other-job', [7], { main: '/w/other' })
  await built($, w, HUNDRED, 'o5', 'Bigger (Recommended)', '/w/other/src/x.ts')
  expect(await refusedFor('o5')).toContain('What the guard found: offer o5 is stored and Dan picked the bigger version; no dispatch it keeps names that offer; a claim under it is recorded for 7-other-job in other, which is not in the repository of the path given.')
  expect(kept(w)).toEqual([])
  expect(of(w.events(), 'result-refused').at(-1)).toMatchObject({ why: 'no-bigger-job', offer: 'o5', stored: 'picked', picked: 'bigger', dispatched: 0, claimed: 1, here: 0 })
  expect(of(w.events(), 'result-refused')[0]).toMatchObject({ why: 'no-bigger-job', offer: 'o9', stored: 'none', dispatched: 0, claimed: 0, here: 0 })
})

// A linked worktree of the app whose HEAD holds a commit: on no branch, or mid rebase of the branch `over` names.
const PARKED = `${APP}/.claude/worktrees/parked`
const parked = (w: TW, over: Parameters<typeof onBranch>[2] = {}) => {
  w.trees[PARKED] = onBranch('x', [], { head: '4f2a9c1d0e\n', gitdir: `${APP}/.git/worktrees/parked`, ...over })
}

test('#4743 R4: a result refused for a claim kept for a checkout on no branch says that is why, with the way out, and never that the claim is in another repository', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED)
  // As the guard kept such a claim before it refused one: a pass for the checkout's own folder, and the job beside it.
  const at = iso(T0)
  w.store[await passKey(`tree:${APP}`, false, 's1')] = { v: 1, subject: `tree:${APP}`, kind: 'claimed', from: 'dan', at, session: 's1', headless: false, agent: null, lasting: false, used: at, kindOfWork: 'number goal', whatItIsFor: 'internal tool screen', offer: 'o1', picked: 'bigger' }
  w.store['claimed:o1'] = { v: 1, offer: 'o1', jobs: [{ subject: `tree:${APP}`, picked: 'bigger', lasting: false, session: 's1', agent: null, at, kindOfWork: 'number goal', whatItIsFor: 'internal tool screen' }] }
  const r = await result($, ONE_TEN)
  expect(r.deny).toContain(
    "What the guard found: offer o1 is stored and Dan picked the bigger version; no dispatch it keeps names that offer; a claim under it is recorded for the checkout app, which was on no branch when it was claimed, so no result can be recorded under that claim: claim offer o1 again from the job's branch, then send the result again.",
  )
  expect(r.deny).not.toContain('not in the repository of the path given')
  expect(kept(w)).toEqual([])
  expect(of(w.events(), 'result-refused').at(-1)).toMatchObject({ why: 'no-bigger-job', offer: 'o1', claimed: 1, here: 0 })
  // The way out it names: the claim sent again from the branch, then the result.
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  expect((await result($, ONE_TEN, 't2')).deny).toBeUndefined()
  expect(kept(w)).toMatchObject([{ offer: 'o1', subject: SUBJECT }])
})

test('#4743 R5: a result sent with a path in a linked worktree on no branch, or mid rebase, is recorded for the job of its repository', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  parked(w)
  expect((await result($, { ...ONE_TEN, path: `${PARKED}/src/export.ts` })).deny).toBeUndefined()
  expect(kept(w)).toMatchObject([{ offer: 'o1', subject: SUBJECT }])
  delete w.store['result:o1']
  parked(w, { rebasing: '15-other-work', issues: [15] })
  expect((await result($, { ...ONE_TEN, path: `${PARKED}/src/export.ts` }, 't2')).deny).toBeUndefined()
  expect(kept(w)).toMatchObject([{ offer: 'o1', subject: SUBJECT }])
})

test('#4743 R5: a merge run from a linked worktree on no branch is held for a job of its repository that has no result', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  parked(w)
  w.tctl.prs['34'] = pr()
  const there = `( cd ${PARKED} && exec gh pr merge 34 --squash )`
  w.tctl.pipeline[there] = [{ words: ['gh', 'pr', 'merge', '34', '--squash'], folder: PARKED }]
  expect((await merge($, w, there)).deny).toContain(`holding this merge of pull request #34 (${SHOWN}), a job built under Dan's pick of the bigger version (offer o1). No result is recorded for it.`)
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: 34, offers: ['o1'], why: ['no-result'] })
  expect((await result($, ONE_TEN)).deny).toBeUndefined()
  expect(await merge($, w, there)).toEqual(RAN)
})

test('#4743 R1: a merge naming no pull request, run from a worktree mid rebase, is judged as the merge of the branch being rebased', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  parked(w, { rebasing: BRANCH, issues: [12] })
  w.tctl.prs['34'] = pr()
  w.tctl.lists[BRANCH] = [{ number: 34, headRefName: BRANCH }]
  const there = `( cd ${PARKED} && exec gh pr merge --squash )`
  w.tctl.pipeline[there] = [{ words: ['gh', 'pr', 'merge', '--squash'], folder: PARKED }]
  expect((await merge($, w, there)).deny).toContain(`holding this merge of pull request #34 (${SHOWN}), a job built under Dan's pick of the bigger version (offer o1). No result is recorded for it.`)
})

test('a store written before the jobs claimed under an offer were kept still reads: its claim is found for a result, and is kept once another offer claims the branch', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  // As the store was written before the record existed: the pass, and nothing beside it.
  for (const key of Object.keys(w.store)) if (key.startsWith('claimed:')) delete w.store[key]
  expect((await result($, ONE_TEN)).deny).toBeUndefined()
  delete w.store['result:o1']
  await built($, w, HUNDRED, 'o2')
  expect(jobsKept(w).find(j => j.offer === 'o1')).toMatchObject({ v: 1, offer: 'o1', jobs: [{ subject: SUBJECT, picked: 'bigger', over: { kind: 'claimed', offer: 'o2' } }] })
  expect((await result($, ONE_TEN)).deny).toBeUndefined()
  expect(kept(w)).toMatchObject([{ offer: 'o1', subject: SUBJECT, verdict: 'met' }])
})

// ---- A merge waits for a result of every bigger pick its branch was claimed under ----

const EARLIER = (offer: string, by: string) =>
  `holding this merge of pull request #34 (${SHOWN}), a job claimed under Dan's pick of the bigger version (offer ${offer}) before its branch was claimed under offer ${by}. A result is owed for every bigger pick a branch was claimed under. `

test('a merge of a branch claimed under offer o1 and then under offer o2 is held for o1 while a result is recorded for o2 only, and runs once each has one', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await built($, w, HUNDRED, 'o2')
  w.tctl.prs['34'] = pr()
  const both = await merge($, w)
  expect(both.deny).toContain(`${EARLIER('o1', 'o2')}No result is recorded for it.`)
  expect(both.deny).toContain(`holding this merge of pull request #34 (${SHOWN}), a job built under Dan's pick of the bigger version (offer o2). No result is recorded for it.`)
  expect((await result($, { ...ONE_TEN, offer: 'o2' }, 't2')).deny).toBeUndefined()
  const held = await merge($, w)
  expect(held.deny).toContain(`${EARLIER('o1', 'o2')}No result is recorded for it.`)
  expect(held.deny).not.toContain('(offer o2).')
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: 34, offers: ['o1'], why: ['no-result'] })
  expect(w.drawn.at(-1)).toMatchObject({ reason: `This merge of pull request #34 is held: no result is recorded for ${SHOWN}, built under your pick of the bigger version.` })
  expect((await result($, ONE_TEN, 't3')).deny).toBeUndefined()
  expect(await merge($, w)).toEqual(RAN)
  expect(of(w.events(), 'merge-passed').at(-1)).toMatchObject({ pr: 34, offers: ['o2', 'o1'] })
})

test('a branch claimed under a bigger pick and then under a pick of the version asked for is still held for the bigger pick, and its merge is sized against the pick it is built under now', KIT, async ($, on) => {
  const w = await app($, on)
  w.tctl.mergesLand = true
  await built($, w)
  await built($, w, HUNDRED, 'o2', 'As asked')
  w.tctl.prs['34'] = pr()
  expect((await merge($, w)).deny).toContain(`${EARLIER('o1', 'o2')}No result is recorded for it.`)
  expect(w.tctl.prs['34']).toMatchObject({ state: 'OPEN' })
  expect((await result($, ONE_TEN)).deny).toBeUndefined()
  expect(await merge($, w)).toEqual(RAN)
  await w.clock.settle()
  expect(of(w.events(), 'merge-size').map(e => e.offer)).toEqual(['o2'])
})

test('a short result for a bigger pick whose branch another offer has claimed holds the merge until Dan answers, and the result tool says so', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await built($, w, HUNDRED, 'o2')
  w.tctl.prs['34'] = pr()
  expect((await result($, { ...ONE_TEN, offer: 'o2' }, 't2')).deny).toBeUndefined()
  const r = await result($, FORTY, 't3')
  expect(r.deny).toBeUndefined()
  expect(said(r)).toContain('The guard holds its merge until he answers.')
  const held = await merge($, w)
  expect(held.deny).toContain(`${EARLIER('o1', 'o2')}Its result came in short of what was promised and Dan has not answered.`)
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ offers: ['o1'], why: ['short-unanswered'] })
})

test('a file the pull request deletes is asked about under the pick its branch is built under now, never under one it was claimed under before', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await built($, w, HUNDRED, 'o2')
  for (const id of ['o1', 'o2']) expect((await result($, { ...ONE_TEN, offer: id }, `t-${id}`)).deny).toBeUndefined()
  w.tctl.prs['34'] = pr({ changedFiles: 2, files: [...pr().files, { path: 'src/old.ts', additions: 0, deletions: 9, changeType: 'DELETED' }] })
  const held = await merge($, w)
  expect(held.deny).toContain('(offer o2). It deletes 1 file')
  expect(held.deny).not.toContain('(offer o1)')
  expect(of(w.decisions(), 'removed').map(l => l.offer)).toEqual(['o2'])
})

test('a short result for a job whose branch holds no pass any more says the guard holds no merge for its answer', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await built($, w, HUNDRED, 'o2')
  // As a clearing out leaves it: the branch's pass gone, and what is kept of offer o1's jobs still there.
  for (const key of Object.keys(w.store)) if (key.startsWith('pass:')) delete w.store[key]
  const r = await result($, FORTY, 't2')
  expect(r.deny).toBeUndefined()
  expect(said(r)).toContain(`${SHOWN} holds no pass the guard keeps any more, so the guard holds no merge for his answer.`)
  expect(said(r)).not.toContain('The guard holds its merge')
})

test('a short result for a job found only through its earlier result says the guard holds no merge for its answer: its branch holds no pass, or a pass of another offer', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  expect((await result($, ONE_TEN)).deny).toBeUndefined()
  // As a store written before the jobs claimed under an offer were kept holds it once another offer claimed the branch.
  await built($, w, HUNDRED, 'o2')
  for (const key of Object.keys(w.store)) if (key.startsWith('claimed:')) delete w.store[key]
  const other = await result($, FORTY, 't2')
  expect(other.deny).toBeUndefined()
  expect(said(other)).toContain(`it came in short of what was promised, and Dan was shown a line. ${SHOWN} is no longer built under this offer, so the guard holds no merge for his answer.`)
  expect(said(other)).not.toContain('The guard holds its merge')
  w.tctl.prs['34'] = pr()
  expect((await result($, { ...ONE_TEN, offer: 'o2' }, 't3')).deny).toBeUndefined()
  expect(await merge($, w)).toEqual(RAN)
  // As a clearing out leaves it: the branch's pass gone too.
  for (const key of Object.keys(w.store)) if (key.startsWith('pass:')) delete w.store[key]
  const none = await result($, FORTY, 't4')
  expect(none.deny).toBeUndefined()
  expect(said(none)).toContain(`${SHOWN} holds no pass the guard keeps any more, so the guard holds no merge for his answer.`)
  expect(said(none)).not.toContain('The guard holds its merge')
})

test('a result for an offer whose jobs were all claimed over goes to one that has not merged before one that has', KIT, async ($, on) => {
  const w = await app($, on)
  const root = `${APP}/.claude/worktrees/13-faster-import`
  const file = `${root}/src/import.ts`
  w.trees[root] = onBranch('13-faster-import', [13], { gitdir: `${APP}/.git/worktrees/13-faster-import` })
  await built($, w)
  expect((await tool($, CLAIM, { offer: 'o1', path: file })).deny).toBeUndefined()
  await built($, w, HUNDRED, 'o2')
  expect((await tool($, CLAIM, { offer: 'o2', path: file })).deny).toBeUndefined()
  expect(jobsKept(w).find(j => j.offer === 'o1')).toMatchObject({ jobs: [{ subject: SUBJECT }, { subject: `${APP}@13-faster-import` }] })
  // Merged on GitHub's page: the session's merge command finds it done, and the guard sees the merge.
  w.tctl.prs['34'] = pr({ state: 'MERGED' })
  expect(await merge($, w)).toEqual(RAN)
  expect(w.kept('pass:').map(p => [p.subject, p.offer, p.ended !== undefined])).toEqual([
    [SUBJECT, 'o2', true],
    [`${APP}@13-faster-import`, 'o2', false],
  ])
  const r = await result($, ONE_TEN, 't2')
  expect(r.deny).toBeUndefined()
  expect(said(r)).toContain('Recorded for 13-faster-import in app (offer o1)')
  expect(kept(w)).toMatchObject([{ offer: 'o1', subject: `${APP}@13-faster-import` }])
})

test('each bigger pick a branch was claimed under is listed at a session start once its pull request merged with no result', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await built($, w, HUNDRED, 'o2')
  // Merged on GitHub's page: the session's merge command finds it done, and the guard sees the merge.
  w.tctl.prs['34'] = pr({ state: 'MERGED' })
  expect(await merge($, w)).toEqual(RAN)
  await again($, w, 's2')
  const line = w.logs.filter(l => l.includes('with no result recorded')).at(-1) ?? ''
  expect(line).toContain('found 2 bigger picks in app whose pull request merged with no result recorded')
  expect(line).toContain(`${SHOWN} (offer o1, pull request #34, promised the export writes 100 rows a second)`)
  expect(line).toContain(`${SHOWN} (offer o2, pull request #34, promised the export writes 100 rows a second)`)
  expect(kept(w).map(r => [r.offer, r.label, r.subject]).sort()).toEqual([
    ['o1', 'unrecorded', SUBJECT],
    ['o2', 'unrecorded', SUBJECT],
  ])
  expect(
    of(w.events(), 'result-missing')
      .map(e => [e.offer, e.by, e.pr])
      .sort(),
  ).toEqual([
    ['o1', 'pass-ended', 34],
    ['o2', 'pass-ended', 34],
  ])
})

test('a session start asks GitHub about three branches, each once, when one of them was claimed under two bigger picks, and both picks of that branch are listed from its one answer', KIT, async ($, on) => {
  const w = await app($, on)
  const worktree = (branch: string, issue: number) => {
    const root = `${APP}/.claude/worktrees/${branch}`
    w.trees[root] = onBranch(branch, [issue], { gitdir: `${APP}/.git/worktrees/${branch}` })
    return `${root}/src/export.ts`
  }
  // Claimed oldest first, so the branch claimed under two picks holds the two most recent.
  await built($, w, HUNDRED, 'o3', 'Bigger (Recommended)', worktree('13-faster-import', 13))
  await w.clock.advance(HOUR)
  await built($, w, HUNDRED, 'o4', 'Bigger (Recommended)', worktree('14-faster-print', 14))
  await w.clock.advance(HOUR)
  await built($, w)
  await w.clock.advance(HOUR)
  await built($, w, HUNDRED, 'o2')
  await w.clock.advance(HOUR)
  w.tctl.lists[BRANCH] = [{ number: 34, mergedAt: iso(T0 + 3 * HOUR + 30 * 60 * 1000) }]
  await w.clock.advance(HOUR)
  await again($, w, 's2')
  const heads = w.counts.gh.filter(a => a[1] === 'pr' && a[2] === 'list').map(a => a[a.indexOf('--head') + 1])
  expect(heads.sort()).toEqual([BRANCH, '13-faster-import', '14-faster-print'].sort())
  expect(
    of(w.events(), 'result-missing')
      .map(e => [e.offer, e.by, e.pr])
      .sort(),
  ).toEqual([
    ['o1', 'github', 34],
    ['o2', 'github', 34],
  ])
})

test('a bigger pick that shipped with its branch is listed with no result and never held again, though the branch is claimed anew for a later pull request', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await built($, w, HUNDRED, 'o2')
  w.tctl.prs['34'] = pr({ state: 'MERGED' })
  expect(await merge($, w)).toEqual(RAN)
  await again($, w, 's2')
  expect(kept(w).map(r => [r.offer, r.label]).sort()).toEqual([
    ['o1', 'unrecorded'],
    ['o2', 'unrecorded'],
  ])
  await w.clock.advance(HOUR)
  await built($, w, HUNDRED, 'o3')
  expect(w.kept('pass:').map(p => [p.offer, p.ended])).toEqual([['o3', undefined]])
  expect((await result($, { ...ONE_TEN, offer: 'o3' }, 't3')).deny).toBeUndefined()
  w.tctl.prs['35'] = pr({ number: 35 })
  expect(await merge($, w, 'gh pr merge 35 --squash')).toEqual(RAN)
  expect(of(w.events(), 'merge-passed').at(-1)).toMatchObject({ pr: 35, offers: ['o3'] })
})

test('a bigger pick a branch was claimed under before, merged where the session ran no merge, is found from GitHub at a session start', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await built($, w, HUNDRED, 'o2')
  expect((await result($, { ...ONE_TEN, offer: 'o2' }, 't2')).deny).toBeUndefined()
  await w.clock.advance(2 * HOUR)
  w.tctl.lists[BRANCH] = [{ number: 34, mergedAt: iso(T0 + HOUR) }]
  await again($, w, 's2')
  expect(of(w.events(), 'result-missing')).toMatchObject([{ offer: 'o1', pr: 34, by: 'github', subject: SUBJECT }])
  expect(w.logs.at(-1)).toContain(`${SHOWN} (offer o1, pull request #34, promised the export writes 100 rows a second)`)
})

test('a settled result of a bigger pick a branch was claimed under before is kept while the branch still has a pass, so its merge is not held for it again', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await built($, w, HUNDRED, 'o2')
  for (const id of ['o1', 'o2']) expect((await result($, { ...ONE_TEN, offer: id }, `t-${id}`)).deny).toBeUndefined()
  await w.clock.advance((KEEP_DAYS + 1) * DAY)
  await again($, w, 's2')
  expect(w.archive().filter(l => String(l.key).startsWith('result:'))).toEqual([])
  expect(kept(w).map(r => r.offer).sort()).toEqual(['o1', 'o2'])
  w.tctl.prs['34'] = pr()
  expect(await merge($, w)).toEqual(RAN)
})

test('R13: a record of the jobs claimed under an offer that cannot be read before a merge is said in a line, and the merge is still held for what reads', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await built($, w, HUNDRED, 'o2')
  expect((await result($, { ...ONE_TEN, offer: 'o2' }, 't2')).deny).toBeUndefined()
  w.store['claimed:o7'] = { v: 9, offer: 'o7', jobs: [] }
  w.tctl.prs['34'] = pr()
  w.logs.length = 0
  expect((await merge($, w)).deny).toContain(`${EARLIER('o1', 'o2')}No result is recorded for it.`)
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([
    `${FAILED}read 1 of the records it keeps of the jobs claimed under an offer before a merge (it was written under format 9, and this version of the guard reads only format 1), so a merge for a job claimed under one of them was not held; the error is kept in ~/.claude-bigger-is-better/errors.jsonl.`,
  ])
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

test('promised 100 and measured 40 is recorded short: the question is kept, Dan is shown a line, and the session is sent to recommend an answer and then handed the call that asks him', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  const before = w.logs.length
  const r = await result($, FORTY)
  expect(r.deny).toBeUndefined()
  expect(said(r)).toContain(`The guard holds its merge until he answers. ${NEEDS}`)
  expect(said(r)).toContain('"keep-going" for Keep building until it meets it, "ship" for Ship it as it is, "fall-back" for Ship what I asked for instead')
  const call = await recommended($, said(r), 'keep-going')
  expect(call).toEqual({
    questions: [{ question: SHORT_TEXT, header: 'Result', options: [`${HELD_LABELS[0]} (Recommended)`, HELD_LABELS[1], HELD_LABELS[2]].map(label => ({ label, description: '' })), multiSelect: false }],
    metadata: { source: `${OWED_SOURCE}:t1` },
  })
  expect(kept(w)[0]).toMatchObject({ verdict: 'short', shipped: false, question: 't1', measured: { number: 40 } })
  expect(w.kept('owed:')).toHaveLength(1)
  expect(w.kept('owed:')[0]).toMatchObject({ v: 4, id: 't1', kind: 'worded', subject: SUBJECT, main: APP, offer: 'o1', due: { by: 'asked' }, called: `the short result for ${SHOWN}` })
  expect(w.kept('resultAsked:')).toEqual([])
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
  const call = await recommended($, said(over), 'ship', 'Half a second over.')
  expect(textOf(call)).toContain('Promised: the page loads in 0.4 seconds (target 0.4 seconds, lower is')
})

const WORDY = { label: 'measured', measured: 'the report opened in under a second on each of 10 loads', basis: 'watched on the staging copy with the cache cold' }
// The promise of WORDS_ONLY split into its two parts, as a session marks them.
const OPENS = { quote: 'the report opens', mark: 'met', evidence: 'tests/report.test.ts passes on the cold cache, seen to fail first' }
const NO_WAIT = { quote: 'without a visible wait', mark: 'met', evidence: 'no spinner drew on 10 recorded loads of the staging copy' }
const WAITED = { ...NO_WAIT, mark: 'short', evidence: 'the spinner drew on 2 of 10 recorded loads' }

/**
 * A result as a guard before #4552 stored it where it could not judge: a promise in words recorded
 * with no parts, or a promise with a number recorded with none. This guard refuses both calls, and
 * still asks Dan about such a result where a store holds one.
 */
const earlier = (w: TW, over: { promised?: object; measured?: string; basis?: string; at?: number } = {}) => {
  w.store['result:o1'] = {
    v: 1,
    offer: 'o1',
    subject: SUBJECT,
    main: APP,
    shown: SHOWN,
    at: iso(over.at ?? T0),
    session: 's1',
    headless: false,
    kindOfWork: 'number goal',
    whatItIsFor: 'internal tool screen',
    promised: over.promised ?? WORDS_ONLY.bigger.promises,
    label: 'measured',
    verdict: 'unjudged',
    shipped: false,
    basis: over.basis ?? WORDY.basis,
    measured: { text: over.measured ?? WORDY.measured },
  }
}
/** That result asked about at a merge sent under `id`, where the guard owes its judge step: what the held merge said. */
const unjudged = async ($: T$, w: TW, over: Parameters<typeof earlier>[1] = {}, id = 't1') => {
  earlier(w, over)
  w.tctl.prs['34'] ??= pr()
  const held = await w.call($, 'Bash', { command: MERGE }, { tool_use_id: id })
  expect(held.deny).toContain('The guard could not judge its result against what was promised, and Dan has not answered.')
  return held.deny
}
/** The same for a promise with a number, recorded with none. */
const BY_EYE = { promised: HUNDRED.bigger.promises, measured: 'the export is plainly quicker', basis: 'one run by eye' }

test('#4552: a promise with a number and a result that leaves the number out is refused, naming the target and its unit, and nothing is recorded or asked', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  const r = await result($, { label: 'measured', measured: 'the export is plainly quicker', basis: 'one run by eye' })
  expect(r.deny).toBe(
    'The bigger is better guard refused this result: "number" is left out, and the promise has one (target 100 rows a second, higher is better): send the number you measured or estimated, in that unit. Nothing was recorded.',
  )
  expect(of(w.events(), 'result-refused').at(-1)).toMatchObject({ why: 'no-number', offer: 'o1' })
  // Parts do not stand in for the number, and are not taken beside it.
  const split = [{ quote: 'the export writes 100 rows a second', mark: 'met', evidence: 'one run by eye' }]
  expect((await result($, { label: 'measured', measured: 'the export is plainly quicker', basis: 'one run by eye', parts: split })).deny).toContain('"number" is left out')
  expect((await result($, { ...ONE_TEN, parts: split })).deny).toContain('"parts" is for a promise in words alone, and this one is judged by its number: leave "parts" out')
  expect(of(w.events(), 'result-refused').map(l => l.why)).toEqual(['no-number', 'no-number', 'parts'])
  expect(kept(w)).toEqual([])
  expect(w.kept('owed:')).toEqual([])
  expect(of(w.decisions(), 'result')).toEqual([])
  // With its number it is judged as it always was.
  expect(said(await result($, ONE_TEN))).toContain('met what was promised')
})

test('#4552: a promise in words whose parts quote all of it, each marked met with its evidence, is recorded as met: nothing is asked, Dan is shown one line with each part, and the merge is not held', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, WORDS_ONLY)
  w.tctl.prs['34'] = pr()
  const before = w.logs.length
  const r = await result($, { ...WORDY, parts: [OPENS, NO_WAIT] })
  expect(r.deny).toBeUndefined()
  expect(said(r)).toContain(
    `Recorded for ${SHOWN} (offer o1): it met what was promised, by the parts you marked, and Dan was shown a line with each part and its evidence. Nothing is asked, and the guard does not hold its merge for a result.`,
  )
  expect(kept(w)).toEqual([
    {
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
      promised: { text: 'the report opens without a visible wait' },
      label: 'measured',
      verdict: 'met',
      shipped: false,
      basis: WORDY.basis,
      measured: { text: WORDY.measured },
      parts: [OPENS, NO_WAIT],
    },
  ])
  expect(readResult('o1', kept(w)[0])).toEqual({ result: kept(w)[0] })
  expect(w.logs.slice(before)).toEqual([
    `Result for ${SHOWN} (offer o1), measured: the report opened in under a second on each of 10 loads. Promised: the report opens without a visible wait. Met, as the session marked each part: "the report opens" met (${OPENS.evidence}); "without a visible wait" met (${NO_WAIT.evidence}).`,
  ])
  expect(w.decisions().at(-1)).toMatchObject({ kind: 'result', offer: 'o1', verdict: 'met', promised: { text: 'the report opens without a visible wait' }, parts: [OPENS, NO_WAIT] })
  expect(w.kept('owed:')).toEqual([])
  expect(w.kept('resultAsked:')).toEqual([])
  expect(await merge($, w)).toEqual(RAN)
  expect(of(w.events(), 'merge-held')).toEqual([])
})

test('#4552: a part marked short makes the result short: Dan is asked the one question of a short result, which names that part and its evidence, and the merge is held until he answers', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, WORDS_ONLY)
  w.tctl.prs['34'] = pr()
  const r = await result($, { ...WORDY, parts: [OPENS, WAITED] })
  expect(r.deny).toBeUndefined()
  expect(said(r)).toContain(`Recorded for ${SHOWN} (offer o1): it came in short of what was promised, and Dan was shown a line. The guard holds its merge until he answers. ${NEEDS}`)
  expect(kept(w)).toMatchObject([{ v: 1, verdict: 'short', question: 't1', parts: [OPENS, WAITED] }])
  expect(w.logs.at(-1)).toBe(
    `Result for ${SHOWN} (offer o1), measured: the report opened in under a second on each of 10 loads. Promised: the report opens without a visible wait. Short of what was promised, as the session marked 1 of 2 parts: "without a visible wait" short (${WAITED.evidence}). The session asks you before it ships.`,
  )
  expect(kinds(w.decisions()).slice(-3)).toEqual(['owed', 'result', 'shortfall'])
  expect(w.kept('resultAsked:')).toEqual([])
  expect(w.kept('owed:')).toMatchObject([{ v: 4, id: 't1', called: `the short result for ${SHOWN}`, parts: { step: 'decide' } }])
  const held = await merge($, w)
  expect(held.deny).toContain(`Its result came in short of what was promised and Dan has not answered. ${NEEDS}`)
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ why: ['short-unanswered'] })
  expect(w.reached.filter(t => t === 'Bash')).toEqual([])
  const call = await recommended($, said(r), 'keep-going', 'Two loads still wait.')
  expect(textOf(call).split('\n')).toEqual([
    `${NAME} is not live yet and short of its promise: what now?`,
    '',
    PICKED_ON,
    '',
    'Promised: the report opens without a visible wait',
    '',
    'Short on 1 of 2 parts, as the session marked them',
    `"without a visible wait": ${WAITED.evidence}`,
    '',
    'Recommended: Keep building until it meets it. Two loads still wait.',
  ])
  expect(labelsOf(call)).toEqual([`${HELD_LABELS[0]} (Recommended)`, HELD_LABELS[1], HELD_LABELS[2]])
  await chose($, w, call, 'Ship it as it is')
  expect(kept(w)[0]).toMatchObject({ verdict: 'short', answer: { chose: 'ship' } })
  expect(await merge($, w)).toEqual(RAN)
})

test('#4552: a result for a promise in words is refused with no parts, with parts that leave words of the promise out, and with a quote the promise does not hold, each naming the words, and nothing is recorded or asked', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, WORDS_ONLY)
  w.tctl.prs['34'] = pr()
  expect((await result($, WORDY)).deny).toBe(
    'The bigger is better guard refused this result: the promise is in words alone ("the report opens without a visible wait"), so the guard judges it from "parts": split it into parts, each quoting words of the promise, marked met or short, with its evidence. No part quotes: "report", "opens", "without", "visible", "wait". Nothing was recorded.',
  )
  expect((await result($, { ...WORDY, parts: [OPENS] })).deny).toBe(
    'The bigger is better guard refused this result: "parts" leaves words of the promise out: "without", "visible", "wait". Quote them in a part, and mark that part met or short. The promise: "the report opens without a visible wait". Nothing was recorded.',
  )
  expect((await result($, { ...WORDY, parts: [OPENS, { ...NO_WAIT, quote: 'with no wait at all' }] })).deny).toContain('"quote" of part 2 is not words of the promise as it wrote them: "with no wait at all"')
  expect((await result($, { ...WORDY, parts: [OPENS, { ...NO_WAIT, evidence: ' ' }] })).deny).toContain('"evidence" of part 2 must say what was measured or read, and where')
  expect(of(w.events(), 'result-refused').map(l => l.why)).toEqual(['parts', 'parts', 'parts', 'input'])
  expect(kept(w)).toEqual([])
  expect(w.kept('owed:')).toEqual([])
  expect(w.kept('resultAsked:')).toEqual([])
  expect(of(w.decisions(), 'result')).toEqual([])
  // Nothing was judged, so the merge is still held for want of a result.
  expect((await merge($, w)).deny).toContain('No result is recorded for it.')
})

test('#4552: a promise in words that holds no word a part could quote is still asked of Dan at its judge step, so it is never refused for good', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, withPath(WORDS_ONLY, 'bigger.promises', { text: '?!' }))
  expect((await result($, { ...WORDY, parts: [OPENS] })).deny).toContain('the promise holds no word a part could quote, so leave "parts" out: Dan is asked whether it was met')
  const r = await result($, WORDY)
  expect(said(r)).toContain(`the guard cannot compare what was measured with what was promised, and Dan was shown a line. The guard holds its merge until he answers. ${NEEDS}`)
  expect(kept(w)).toMatchObject([{ v: 1, verdict: 'unjudged' }])
  expect(w.logs.at(-1)).toContain('The guard cannot compare the two, so the session asks you.')
  expect(w.kept('resultAsked:')).toMatchObject([{ judge: { question: 't1' } }])
  expect(w.kept('owed:')).toMatchObject([{ id: 't1', parts: { step: 'judge' } }])
  expect(kinds(w.decisions()).slice(-3)).toEqual(['owed', 'result', 'side-by-side'])
})

test('a result reads with the parts it was judged from, one stored before parts reads as it did, under the one format both are stored in, and parts that do not go with the verdict do not read', KIT, async () => {
  const before = {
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
    promised: { text: 'the report opens without a visible wait' },
    label: 'measured',
    verdict: 'unjudged',
    shipped: false,
    basis: WORDY.basis,
    measured: { text: WORDY.measured },
  }
  expect(readResult('o1', before)).toEqual({ result: before })
  // A session still running the guard as it was before parts reads format 1 and no other, so a result with parts is stored under it.
  expect(RESULT_FORMAT).toBe(1)
  const two = { ...before, verdict: 'met', parts: [OPENS, NO_WAIT] }
  expect(readResult('o1', two)).toEqual({ result: two })
  expect(readResult('o1', { ...two, verdict: 'short', parts: [OPENS, WAITED] })).toEqual({ result: { ...two, verdict: 'short', parts: [OPENS, WAITED] } })
  for (const [change, why] of [
    [{ parts: [] }, 'its parts of the promise do not read'],
    [{ parts: [{ quote: 'the report opens', mark: 'met' }] }, 'its parts of the promise do not read'],
    [{ verdict: 'short' }, 'its verdict does not go with its parts'],
    [{ parts: [OPENS, WAITED] }, 'its verdict does not go with its parts'],
    [{ verdict: 'unjudged' }, 'it holds parts, which only a result judged from them has'],
    [{ offer: 'o2' }, 'it is the result of another offer'],
  ] as const)
    expect(readResult('o1', { ...two, ...change })).toEqual({ unread: why })
})

test('R5: a result an earlier guard could not judge asks first only whether it met what it promised, the question kept beside the result and never on it, and Yes settles it with nothing more asked', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, WORDS_ONLY)
  const held = await unjudged($, w)
  expect(held).toContain(`The guard could not judge its result against what was promised, and Dan has not answered. ${NEEDS}`)
  const call = await recommended($, held, 'met', 'Each load was under a second.')
  expect(textOf(call).split('\n')[0]).toBe(`${NAME} is not live yet: did it meet what it promised?`)
  expect(textOf(call).split('\n')[1]).toBe('')
  expect(textOf(call)).toContain('Promised: the report opens without a visible wait')
  expect(textOf(call)).toContain('Measured: the report opened in under a second on each of 10 loads;')
  expect(labelsOf(call)).toEqual(['Yes, it met it, let it ship (Recommended)', 'Partly or no, ask me what next'])
  expect(kept(w)[0]).toMatchObject({ verdict: 'unjudged' })
  expect(kept(w)[0]?.question).toBeUndefined()
  expect(w.kept('resultAsked:')).toEqual([{ v: 1, offer: 'o1', about: { kind: 'happened', what: NAME, day: '2026-12-02' }, judge: { question: 't1' }, typed: [] }])
  expect(w.kept('owed:')[0]).toMatchObject({ v: 4, id: 't1', called: `the result for ${SHOWN} the guard cannot judge`, parts: { step: 'judge' } })
  const told = await chose($, w, call, 'Yes, it met it, let it ship (Recommended)')
  expect(said(told)).toContain(`Dan chose Yes, it met it, let it ship: it is recorded as met. ${LETS_GO} Recorded on t1.`)
  expect(said(told)).not.toContain('the next step')
  expect(kept(w)[0]).toMatchObject({ verdict: 'unjudged', answer: { chose: 'met' } })
  expect(w.kept('resultAsked:')[0]).toMatchObject({ judge: { question: 't1', answer: { chose: 'met', session: 's1', wording: 1, recommended: 'met' } } })
  expect(w.kept('owed:')).toHaveLength(1)
  w.tctl.prs['34'] = pr()
  w.logs.length = 0
  expect(await merge($, w)).toEqual(RAN)
  // The result reads with his answer on it, so the merge is passed as judged and never as a failure of the guard's.
  expect(readResult('o1', w.store['result:o1'])).toMatchObject({ result: { verdict: 'unjudged', answer: { chose: 'met' } } })
  expect(of(w.events(), 'merge-passed').at(-1)).toMatchObject({ pr: 34, offers: ['o1'] })
  expect(of(w.events(), 'merge-hold-unread')).toEqual([])
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
  await again($, w, 's2')
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
})

test('#4600: a result Dan judged at its judge step reads with his answer and no question on it, since that question is kept beside the result, and an answer on any other result still needs its question', KIT, async () => {
  const judged = {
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
    promised: WORDS_ONLY.bigger.promises,
    label: 'measured',
    verdict: 'unjudged',
    shipped: false,
    basis: 'one run by eye',
    measured: { text: 'the report is plainly quicker' },
    answer: { at: iso(T0 + HOUR), chose: 'met' },
  }
  expect(readResult('o1', judged)).toEqual({ result: judged })
  expect(readResult('o1', { ...judged, answer: { at: iso(T0 + HOUR), chose: 7 } })).toEqual({ unread: 'it holds an answer and its record of that does not read' })
  expect(readResult('o1', { ...judged, verdict: 'short' })).toEqual({ unread: 'it holds an answer and no question' })
  expect(readResult('o1', { ...judged, verdict: 'met' })).toEqual({ unread: 'it holds an answer and no question' })
})

test('#4600: a result the guard could not judge that holds an answer of his and no question is judged by that answer: keep building holds its merge, and ship it as it is lets it through', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, WORDS_ONLY)
  earlier(w)
  w.tctl.prs['34'] = pr()
  const stored = w.store['result:o1'] as Record<string, unknown>
  w.store['result:o1'] = { ...stored, answer: { at: iso(T0 + HOUR), chose: 'keep-going' } }
  const held = await merge($, w)
  expect(held.deny).toContain('Dan chose Keep building until it meets it on its result, so it is held until a new result is recorded')
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: 34, offers: ['o1'], why: ['keep-going'] })
  w.store['result:o1'] = { ...stored, answer: { at: iso(T0 + HOUR), chose: 'ship' } }
  expect(await merge($, w)).toEqual(RAN)
  expect(of(w.events(), 'merge-passed').at(-1)).toMatchObject({ pr: 34, offers: ['o1'] })
  expect(of(w.events(), 'merge-hold-unread')).toEqual([])
})

test('R5, R10: Partly or no records his judgment, owes the decide step at once with the day he judged, and the merge is held until he answers that', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, WORDS_ONLY)
  const judge = await recommended($, await unjudged($, w), 'not-met', 'One load showed a wait.')
  const held = await merge($, w)
  expect(held.deny).toContain('The guard could not judge its result against what was promised, and Dan has not answered. Ask him now with AskUserQuestion and exactly this input: ')
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ why: ['unjudged-unanswered'] })
  const told = await chose($, w, judge, 'Partly or no, ask me what next (Recommended)')
  expect(said(told)).toContain('Dan chose Partly or no, ask me what next: he judged it partly or not met, and the guard asks him what happens next. Recorded on t1.')
  expect(said(told)).toContain(`His judgment is recorded, and the guard now owes him the next step: what happens to it. ${NEEDS}`)
  expect(w.kept('resultAsked:')[0]).toMatchObject({ judge: { question: 't1', answer: { chose: 'not-met', recommended: 'not-met' } } })
  const decideId = String(kept(w)[0]?.question)
  expect(decideId).not.toBe('t1')
  expect(kept(w)[0]?.answer).toBeUndefined()
  const waiting = await merge($, w)
  expect(waiting.deny).toContain('Dan judged its result partly or not met, and what happens next is not settled.')
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ why: ['decide-unanswered'] })
  expect(w.drawn.at(-1)).toMatchObject({ reason: `This merge of pull request #34 is held: you judged the result for ${SHOWN} partly or not met, and what happens next is not settled.` })
  const decide = await recommended($, waiting.deny, 'ship', 'One slow load in ten.')
  expect(textOf(decide).split('\n').slice(0, 3)).toEqual([`${NAME} is not live yet and short of its promise: what now?`, '', 'You judged it partly or not met on 2026-12-02.'])
  expect(textOf(decide)).not.toContain('Promised')
  expect(labelsOf(decide)).toEqual(['Ship it as it is (Recommended)', 'Keep building until it meets it', 'Ship what I asked for instead'])
  expect(w.kept('owed:').find(o => o.id === decideId)).toMatchObject({ v: 4, parts: { step: 'decide' }, called: `what happens to the result for ${SHOWN}, judged partly or not met` })
  await chose($, w, decide, 'Ship it as it is (Recommended)')
  expect(kept(w)[0]).toMatchObject({ answer: { chose: 'ship' } })
  expect(await merge($, w)).toEqual(RAN)
  // His judgment is his own answer in the dialog: each step's decisions line says which step it was.
  expect(of(w.decisions(), 'owed-answered').map(l => [l.step, l.chose, l.recommended])).toEqual([['judge', 'not-met', 'not-met'], ['decide', 'ship', 'ship']])
})

test('a judgment his standing answer made is never worded as his: the next step is owed at once, and the hold, the question and the kept record all name the standing answer', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, WORDS_ONLY)
  const deny = await unjudged($, w)
  const asking = /"question": "([^"]+)"/.exec(deny ?? '')?.[1] as string
  w.tctl.standing = JSON.stringify({ choices: { results: { said: 'take what you recommend', on: '2026-12-01' } } })
  const settle = async (question: string, recommend: string) => (await $.tool.call({ tool: RECOMMEND, tool_use_id: `rec-${question}`, question, why: 'One load showed a wait.', recommend } as never)) as R
  const told = said(await settle(asking, 'not-met'))
  expect(told).toContain('The judgment is recorded, and the guard now owes him the next step')
  expect(told).not.toContain('His judgment')
  expect(w.kept('resultAsked:')[0]).toMatchObject({ judge: { answer: { chose: 'not-met', by: 'standing', on: '2026-12-01' } } })
  const decideId = String(kept(w)[0]?.question)
  expect(w.kept('owed:').find(o => o.id === decideId)).toMatchObject({ parts: { facts: ['Your standing answer of 2026-12-01 judged it partly or not met on 2026-12-02.'] } })
  const waiting = await merge($, w)
  expect(waiting.deny).toContain("Dan's standing answer of 2026-12-01 judged its result partly or not met")
  expect(waiting.deny).not.toContain('Dan judged')
  await settle(decideId, 'keep-going')
  expect(kept(w)[0]).toMatchObject({ answer: { chose: 'keep-going', by: 'standing', on: '2026-12-01' } })
  const held = await merge($, w)
  expect(held.deny).toContain("Dan's standing answer of 2026-12-01 chose Keep building until it meets it on its result")
  expect(held.deny).not.toContain('Dan chose')
})

test('R5: where the session ended after Dan judged partly or no and before the next step was owed, the next session start owes the decide step, and a merge sent before he answers it is held', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, WORDS_ONLY)
  await recommended($, await unjudged($, w), 'not-met', 'One load showed a wait.')
  // His judgment as the dialog's hook stores it, with nothing run after it.
  const judged = w.store['owed:t1'] as { parts: { wording: number } }
  w.store['owed:t1'] = { ...judged, answer: { at: iso(T0), session: 's1', chose: 'not-met', wording: judged.parts.wording, recommended: 'not-met' } }
  expect(kept(w)[0]?.question).toBeUndefined()
  expect(w.kept('owed:')).toHaveLength(1)
  await again($, w, 's2')
  expect(w.kept('resultAsked:')[0]).toMatchObject({ judge: { question: 't1', answer: { chose: 'not-met' } } })
  const decideId = String(kept(w)[0]?.question)
  expect(decideId).not.toBe('t1')
  expect(w.kept('owed:').find(o => o.id === decideId)).toMatchObject({ v: 4, parts: { step: 'decide', facts: ['You judged it partly or not met on 2026-12-02.'] } })
  expect(kept(w)[0]?.answer).toBeUndefined()
  const waiting = await merge($, w)
  expect(waiting.deny).toContain('Dan judged its result partly or not met, and what happens next is not settled.')
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ why: ['decide-unanswered'] })
  expect(w.reached.filter(t => t === 'Bash')).toEqual([])
})

test('every answer of the four result pickers keeps its label and what it does in one row, which a session on the version before needs to read the question at all', KIT, async () => {
  const base = { promised: { text: 'the report opens without a visible wait' }, measured: { text: 'it opened in under a second' }, basis: 'watched on the staging copy', label: 'measured' } as unknown as Result
  const opening = { name: NAME, fact: 'You picked its bigger version on 2026-12-02.', day: '2026-12-02' }
  const lines: string[] = []
  for (const shipped of [false, true])
    for (const step of ['judge', 'decide'] as const) {
      const parts = resultParts({ ...base, shipped }, step, opening, undefined)
      expect('fault' in asked(parts)).toBe(false)
      lines.push(...parts.answers.map(a => `${a.label}: ${a.does}`))
    }
  expect(lines).toHaveLength(10)
  expect(lines.filter(line => columnsIn(line) > QUESTION_COLUMNS)).toEqual([])
})

/** Words Dan types in the dialog in place of choosing, and what the session is told then. */
const typedAt = async ($: T$, w: TW, call: object, words: string) => {
  w.ctl.answer = words
  const r = await ask($, call)
  expect(r.deny).toBeUndefined()
  return said(r)
}
/** Everything the guard wrote to a record file. */
const files = (w: TW) => JSON.stringify([w.decisions(), w.events(), w.errors()])

test('R6: what Dan typed at each step of a result is copied beside the result once he answers that step, with the reply he was given, and reaches no record file', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, WORDS_ONLY)
  const judge = await recommended($, await unjudged($, w), 'not-met', 'One load showed a wait.')
  const first = await typedAt($, w, judge, 'which load was slow')
  expect(w.kept('resultAsked:')[0]?.typed).toEqual([])
  const judgeAgain = await recommended($, first, 'not-met', 'One load showed a wait.', 'The third, right after a deploy.')
  expect(textOf(judgeAgain).split('\n').slice(0, 2)).toEqual(['You typed on 2026-12-02: "which load was slow"', 'Reply: The third, right after a deploy.'])
  const told = await chose($, w, judgeAgain, 'Partly or no, ask me what next (Recommended)')
  const JUDGE_TYPED = { at: expect.any(String), day: '2026-12-02', words: 'which load was slow', wording: 1, reply: { at: expect.any(String), text: 'The third, right after a deploy.' }, step: 'judge' }
  expect(w.kept('resultAsked:')[0]?.typed).toEqual([JUDGE_TYPED])
  const decide = await recommended($, said(told), 'ship', 'One slow load in ten.')
  const second = await typedAt($, w, decide, 'can it ship behind a switch')
  const decideAgain = await recommended($, second, 'ship', 'One slow load in ten.', 'Yes, off until you turn it on.')
  await chose($, w, decideAgain, 'Ship it as it is (Recommended)')
  expect(kept(w)[0]).toMatchObject({ answer: { chose: 'ship' } })
  expect(w.kept('resultAsked:')[0]?.typed).toEqual([
    JUDGE_TYPED,
    { at: expect.any(String), day: '2026-12-02', words: 'can it ship behind a switch', wording: 1, reply: { at: expect.any(String), text: 'Yes, off until you turn it on.' }, step: 'decide' },
  ])
  // Read again, as a merge and a later session start do, his words are not copied twice.
  w.tctl.prs['34'] = pr()
  expect(await merge($, w)).toEqual(RAN)
  await again($, w, 's2')
  expect(w.kept('resultAsked:')[0]?.typed).toHaveLength(2)
  for (const words of ['which load was slow', 'right after a deploy', 'behind a switch', 'off until you turn it on']) expect(files(w)).not.toContain(words)
  expect(of(w.decisions(), 'owed-typed').map(l => l.step)).toEqual(['judge', 'decide'])
  expect(of(w.decisions(), 'owed-answered').map(l => [l.step, l.typed])).toEqual([['judge', 1], ['decide', 1]])
})

test('R6: what Dan typed at the one question of a result short by its number is kept beside that result, in a record that names no judge step', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  const r = await result($, FORTY)
  const call = await recommended($, said(r), 'keep-going')
  expect(w.kept('resultAsked:')).toEqual([])
  const typed = await typedAt($, w, call, 'how far off is it')
  await chose($, w, await recommended($, typed, 'keep-going', WHY, 'It writes 40 of the 100 rows.'), 'Keep building until it meets it (Recommended)')
  expect(w.kept('resultAsked:')).toEqual([
    {
      v: 1,
      offer: 'o1',
      about: { kind: 'happened', what: NAME, day: '2026-12-02' },
      typed: [{ at: expect.any(String), day: '2026-12-02', words: 'how far off is it', wording: 1, reply: { at: expect.any(String), text: 'It writes 40 of the 100 rows.' }, step: 'decide' }],
    },
  ])
  // A question he answered with nothing typed leaves no record beside its result.
  await built($, w, HUNDRED, 'o2', 'Bigger (Recommended)')
  const other = await tool($, RESULT, { offer: 'o2', path: FILE, ...FORTY }, { tool_use_id: 't2' })
  await chose($, w, await recommended($, said(other), 'ship'), 'Ship it as it is (Recommended)')
  expect(w.kept('resultAsked:')).toHaveLength(1)
})

test('R7: typed, replied, asked again and answered, with the job naming one issue and his words another, his words and the reply reach no record file and no note for the morning report', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  await built($, w, { ...HUNDRED, subject: 'the export of issue #12' })
  const r = await result($, FORTY)
  const call = await recommended($, said(r), 'keep-going')
  expect(call.metadata.source).toBe(`${OWED_SOURCE}:t1`)
  expect(textOf(call).split('\n')[0]).toContain('The bigger version of the export of issue #12')
  const TYPED = 'is this the same shortfall as issue #77'
  const REPLY = 'No, #77 is the import, and it is fixed.'
  const typed = await typedAt($, w, call, TYPED)
  const next = await recommended($, typed, 'ship', 'It is close to the promise.', REPLY)
  expect(textOf(next).split('\n').slice(0, 2)).toEqual([`You typed on 2026-12-02: "${TYPED}"`, `Reply: ${REPLY}`])
  // Asleep, the question is noted for the morning by what a record keeps of it.
  w.tctl.asleep = true
  expect((await end($, w)).block).toBeUndefined()
  w.tctl.asleep = false
  expect(w.tctl.notes).toHaveLength(1)
  expect(String(w.tctl.notes[0]?.text)).toContain('The bigger version of the export of issue #12 is not live yet and short of its promise: what now?')
  await chose($, w, next, 'Ship it as it is (Recommended)')
  expect(kept(w)[0]).toMatchObject({ answer: { chose: 'ship' } })
  const records = `${files(w)}${JSON.stringify(w.tctl.notes)}`
  for (const words of [TYPED, '#77', REPLY, 'It is close to the promise.', WHY]) expect(records).not.toContain(words)
  // The control: the record files do hold the question, so they were read.
  expect(records).toContain('issue #12')
  expect(of(w.decisions(), 'owed-answered')).toMatchObject([{ owed: 't1', chose: 'ship', recommended: 'ship', wording: 2, typed: 1 }])
  // His words stand in the store alone, with the question and beside the result.
  expect(JSON.stringify(w.store['owed:t1'])).toContain(TYPED)
  expect(JSON.stringify(w.store['resultAsked:o1'])).toContain(TYPED)
})

// What the weekly reader says first, written out here and never taken from the code under test.
const READER_SAID = 'The bigger is better guard shows what you typed at '
const READER_KEPT = 'once a week. Your words stay on this Mac.'
/** The lines the weekly reader said, from its opening line on. */
const readerLines = (w: TW) => {
  const from = w.logs.findIndex(l => l.startsWith(READER_SAID))
  return from < 0 ? [] : w.logs.slice(from)
}
/** A result whose judge step and decide step Dan each typed at before he answered, as the R6 test walks it. */
const typedAtBoth = async ($: T$, w: TW, judgeWords = 'which load was slow') => {
  await built($, w, WORDS_ONLY)
  const judge = await recommended($, await unjudged($, w), 'not-met', 'One load showed a wait.')
  const first = await typedAt($, w, judge, judgeWords)
  const told = await chose($, w, await recommended($, first, 'not-met', 'One load showed a wait.', 'The third, right after a deploy.'), 'Partly or no, ask me what next (Recommended)')
  const decide = await recommended($, said(told), 'ship', 'One slow load in ten.')
  const second = await typedAt($, w, decide, 'can it ship behind a switch')
  await chose($, w, await recommended($, second, 'ship', 'One slow load in ten.', 'Yes, off until you turn it on.'), 'Ship it as it is (Recommended)')
}
/** Everything the guard wrote anywhere but the store and the lines Dan reads: its files, its debug log, its notes, its pages and every command it ran. */
const elsewhere = (w: TW) => JSON.stringify([w.appended, w.debug, w.tctl.notes, w.pages, w.ran, w.counts.gh])

test('R7 reader: a session start shows Dan what he typed at each question of a result, with the reply he was given and the answer he chose, and long words cut with the mark', KIT, async ($, on) => {
  const w = await app($, on)
  const LONG = `which load was slow ${'and was it the one after the deploy '.repeat(8)}`.trim()
  await typedAtBoth($, w, LONG)
  expect(readerLines(w)).toEqual([])
  w.logs.length = 0
  await again($, w, 's2')
  const lines = readerLines(w)
  expect(lines[0]).toBe(`${READER_SAID}2 result questions, ${READER_KEPT}`)
  expect(lines[1]).toBe(`${NAME}: did it meet what it promised?`)
  expect(lines[2]?.startsWith('  You typed on 2026-12-02: "which load was slow and was it the one after the deploy')).toBe(true)
  expect(lines[2]?.endsWith(' (cut)"')).toBe(true)
  expect(lines[2]).not.toContain(LONG)
  expect(lines.slice(3)).toEqual([
    '  Reply: The third, right after a deploy.',
    '  You judged it partly or not met on 2026-12-02.',
    `${NAME}: what now?`,
    '  You typed on 2026-12-02: "can it ship behind a switch"',
    '  Reply: Yes, off until you turn it on.',
    '  You chose "Ship it as it is" on 2026-12-02.',
  ])
  for (const line of lines) expect(line.split('\n')).toHaveLength(1)
  expect(of(w.events(), 'typed-shown')).toMatchObject([{ questions: 2, entries: 2, later: 0 }])
})

test('R7 reader: nothing of the words it shows, or of the replies, reaches a record file, the debug log, a note, a page or a command the guard runs', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  await typedAtBoth($, w)
  await again($, w, 's2')
  const WORDS = ['which load was slow', 'right after a deploy', 'behind a switch', 'off until you turn it on']
  // The control: the reader ran, Dan was shown each of them, and the files were read.
  for (const words of WORDS) expect(readerLines(w).join('\n')).toContain(words)
  expect(elsewhere(w)).toContain('typed-shown')
  for (const words of WORDS) expect(elsewhere(w)).not.toContain(words)
  // What it keeps of a showing names each entry by its offer, its step and its moment, and holds none of his words.
  expect(JSON.stringify(w.store.typedShown)).toContain('o1:judge:')
  for (const words of WORDS) expect(JSON.stringify(w.store.typedShown)).not.toContain(words)
  // A record beside a result that does not read is said without a word of it.
  w.store['resultAsked:o1'] = { v: 7, typed: [{ words: 'a secret thing he typed' }] }
  delete w.store.typedShown
  w.logs.length = 0
  await again($, w, 's3')
  expect(w.logs.some(l => l.startsWith(`${FAILED}read what Dan typed at the questions of 1 result (it was written under format 7, and this version of the guard reads only format 1), so those words are not shown at this start`))).toBe(true)
  expect(`${elsewhere(w)}${w.logs.join('\n')}`).not.toContain('a secret thing he typed')
  expect(readerLines(w)).toEqual([])
})

test('R7 reader: his words are shown no more than once a week, each entry once, and only at a start with Dan at the prompt', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  await typedAtBoth($, w)
  // Nobody at the prompt, away, or asleep: nothing is shown, and the week is not used up.
  for (const absent of [() => again($, w, 'h1', false), () => ((w.tctl.place = 'away'), again($, w, 'a1')), () => ((w.tctl.asleep = true), again($, w, 'z1'))]) {
    w.logs.length = 0
    await absent()
    w.tctl.place = undefined
    w.tctl.asleep = false
    expect(readerLines(w)).toEqual([])
    expect(w.store.typedShown).toBeUndefined()
  }
  expect(JSON.stringify(w.tctl.notes)).not.toContain('which load was slow')
  await again($, w, 's2')
  // The opening line, then four for each of the two questions.
  expect(readerLines(w)).toHaveLength(9)
  const first = w.store.typedShown
  // A second start the same hour, and one a day short of the week, show nothing.
  for (const wait of [HOUR, 6 * DAY - 2 * HOUR]) {
    await w.clock.advance(wait)
    w.logs.length = 0
    await again($, w, `s-${wait}`)
    expect(readerLines(w)).toEqual([])
    expect(w.store.typedShown).toEqual(first)
  }
  // A week on, what was shown already is not shown again, so with nothing new nothing is said.
  await w.clock.advance(DAY + 2 * HOUR)
  w.logs.length = 0
  await again($, w, 's4')
  expect(readerLines(w)).toEqual([])
  expect(of(w.events(), 'typed-shown')).toHaveLength(1)
})

test('R7 reader: with more questions typed at than one showing lists, the ones that waited longest are shown, the rest are said to wait, and the next showing a week on lists only those', KIT, async ($, on) => {
  const w = await app($, on)
  // Eight results whose judge step he typed at, an hour apart, o1 the first.
  for (let i = 1; i <= 8; i++) {
    const at = iso(T0 + i * HOUR)
    w.store[`resultAsked:o${i}`] = {
      v: 1, offer: `o${i}`, about: { kind: 'happened', what: `The bigger version of job ${i}`, day: '2026-12-02' },
      judge: { question: `q${i}`, answer: { at, session: 's1', chose: i % 2 ? 'met' : 'not-met', wording: 1 } },
      typed: [{ at, day: '2026-12-02', words: `what I typed at job ${i}`, step: 'judge' }],
    }
  }
  await w.clock.advance(DAY)
  w.logs.length = 0
  await again($, w, 's2')
  const first = readerLines(w)
  expect(first[0]).toBe(`${READER_SAID}6 result questions, ${READER_KEPT} 2 more questions are shown next time.`)
  expect(first.filter(l => l.includes('what I typed at job')).map(l => l.trim())).toEqual([1, 2, 3, 4, 5, 6].map(i => `You typed on 2026-12-02: "what I typed at job ${i}"`))
  expect(first.slice(1, 4)).toEqual(['The bigger version of job 1: did it meet what it promised?', '  You typed on 2026-12-02: "what I typed at job 1"', '  You judged it met on 2026-12-02.'])
  expect(of(w.events(), 'typed-shown')).toMatchObject([{ questions: 6, entries: 6, later: 2 }])
  // The two that wait are not shown at a start inside the week, an hour short of it included.
  for (const wait of [HOUR, 7 * DAY - 2 * HOUR]) {
    await w.clock.advance(wait)
    w.logs.length = 0
    await again($, w, `early-${wait}`)
    expect(readerLines(w)).toEqual([])
  }
  await w.clock.advance(2 * HOUR)
  w.logs.length = 0
  await again($, w, 's3')
  const second = readerLines(w)
  expect(second[0]).toBe(`${READER_SAID}2 result questions, ${READER_KEPT}`)
  expect(second.filter(l => l.includes('what I typed at job')).map(l => l.trim())).toEqual([7, 8].map(i => `You typed on 2026-12-02: "what I typed at job ${i}"`))
})

test('R7 reader: of two sessions starting at once only the one whose record of the showing is kept shows his words, and a store that refuses that record shows nothing', KIT, async ($, on) => {
  const w = await app($, on)
  await typedAtBoth($, w)
  // Another session keeps its record of a showing between this one's read and its write.
  w.tctl.race = { key: 'typedShown', value: { v: 1, at: iso(T0), shown: [] } }
  w.logs.length = 0
  await again($, w, 's2')
  expect(readerLines(w)).toEqual([])
  expect(w.logs.join('\n')).not.toContain('which load was slow')
  expect(of(w.events(), 'typed-shown')).toEqual([])
  // A week on from that session's showing the store refuses the record, so nothing is shown and the failure is said.
  await w.clock.advance(7 * DAY + HOUR)
  w.tctl.writesLeft = 0
  w.logs.length = 0
  await again($, w, 's3')
  expect(readerLines(w)).toEqual([])
  expect(w.logs.some(l => l.startsWith(`${FAILED}keep that it is showing Dan what he typed at result questions (the store could not be written), so his words are not shown at this start`))).toBe(true)
  // Once the store keeps it, they are shown.
  w.tctl.writesLeft = undefined
  w.logs.length = 0
  await again($, w, 's4')
  // The opening line, then four for each of the two questions.
  expect(readerLines(w)).toHaveLength(9)
})

test('R11: an answer to a wording another session replaced while the dialog was open is not recorded, and the session is handed the question as it now stands', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  const r = await result($, FORTY)
  const call = await recommended($, said(r), 'keep-going')
  w.ctl.whileOpen = () => {
    const q = w.store['owed:t1'] as { parts: { wording: number; recommend: object } }
    w.store['owed:t1'] = { ...q, parts: { ...q.parts, wording: q.parts.wording + 1, recommend: { ...q.parts.recommend, chose: 'ship', why: 'It is close enough.' } } }
    w.ctl.whileOpen = undefined
  }
  const told = await chose($, w, call, 'Keep building until it meets it (Recommended)')
  expect(said(told)).toContain('the question was worded again while this dialog was open')
  expect(said(told)).toContain('Dan chose Keep building until it meets it (Recommended), and it is not recorded.')
  expect((w.store['owed:t1'] as { answer?: unknown }).answer).toBeUndefined()
  expect(kept(w)[0]?.answer).toBeUndefined()
  expect(of(w.decisions(), 'owed-answered')).toEqual([])
  const now = callIn(said(told).replace('exactly this input: ', 'exactly this input:\n'))
  expect(labelsOf(now)[0]).toBe('Ship it as it is (Recommended)')
  expect(textOf(now)).toContain('Recommended: Ship it as it is. It is close enough.')
  await chose($, w, now, 'Ship it as it is (Recommended)')
  expect(kept(w)[0]).toMatchObject({ answer: { chose: 'ship' } })
  expect(of(w.decisions(), 'owed-answered')).toMatchObject([{ wording: 2, recommended: 'ship' }])
})

for (const [held, same] of [['ship', true], ['keep-going', false]] as const)
  test(`#4553 ${same ? 'R1' : 'R2'} R3: Ship it as it is on a short result whose question another session's dialog answered ${same ? 'the same' : 'otherwise'} while this one was open ${same ? 'is said as recorded, and the merge is no longer held' : 'is never written over that answer, and is said as not recorded'}`, KIT, async ($, on) => {
    const w = await app($, on)
    await built($, w)
    const r = await result($, FORTY)
    const call = await recommended($, said(r), 'keep-going')
    let after: unknown
    w.ctl.whileOpen = () => {
      const q = w.store['owed:t1'] as { parts: { wording: number } }
      // The write of his answer there takes the record of an open dialog off with it.
      after = { ...atRest(q), answer: { at: iso(T0), session: 's2', chose: held, wording: q.parts.wording, recommended: 'keep-going' } }
      w.store['owed:t1'] = after
      w.ctl.whileOpen = undefined
    }
    const told = await chose($, w, call, 'Ship it as it is')
    expect(w.store['owed:t1']).toEqual(after)
    expect(of(w.decisions(), 'owed-answered')).toEqual([])
    if (same) {
      expect(said(told)).toContain('Recorded on t1. The question already held this answer of his when this dialog was answered, so nothing was written to it and it is not asked again.')
      expect(said(told)).toContain('Dan chose Ship it as it is: ')
      expect(said(told)).not.toMatch(/is not recorded|ask him again/)
      expect(await merge($, w)).toEqual(RAN)
      expect(kept(w)[0]).toMatchObject({ question: 't1', answer: { chose: 'ship' } })
    } else {
      expect(said(told)).toContain('the question was answered while this dialog was open (Dan chose Keep building until it meets it (Recommended). The answer refused here is Ship it as it is.)')
      expect(said(told)).toContain('Dan chose Ship it as it is, and it is not recorded.')
      expect(said(told)).not.toMatch(/Recorded on t1|already held this answer/)
      expect(kept(w)[0]).not.toMatchObject({ answer: { chose: 'ship' } })
    }
  })

/** The weekly review's counts over the record files this world's guard wrote, read at `now`. */
const reviewed = (w: TW, now: number) => {
  const read = (lines: Record<string, unknown>[]) => ({ state: 'read' as const, texts: [`${lines.map(l => JSON.stringify(l)).join('\n')}\n`] })
  return tally({ decisions: read(w.decisions()), events: read(w.events()), errors: read(w.errors()) }, { pairings: [] }, { now })
}

test('R12, R14: the weekly review counts from the lines the guard itself wrote: a judge step left a day is unanswered for over a day, and once both steps are answered each recommendation and each time he typed is counted', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, WORDS_ONLY)
  const judge = await recommended($, await unjudged($, w), 'met', 'Each load was under a second.')
  expect(reviewed(w, T0 + HOUR).owed).toEqual({ unanswered: 1, overdue: 0, notDue: 0 })
  expect(reviewed(w, T0 + DAY + HOUR).owed).toEqual({ unanswered: 1, overdue: 1, notDue: 0 })
  const typed = await typedAt($, w, judge, 'was the cache warm')
  expect(reviewed(w, T0 + DAY + HOUR).owed).toEqual({ unanswered: 1, overdue: 1, notDue: 0 })
  const again = await recommended($, typed, 'met', 'Each load was under a second.', 'No, it was cold on every load.')
  const told = await chose($, w, again, 'Partly or no, ask me what next')
  const decide = await recommended($, said(told), 'ship', 'He judged it close.')
  expect(reviewed(w, T0 + DAY + HOUR).owed).toEqual({ unanswered: 1, overdue: 1, notDue: 0 })
  await chose($, w, decide, 'Ship it as it is (Recommended)')
  const t = reviewed(w, T0 + DAY + HOUR)
  expect(t.owed).toEqual({ unanswered: 0, overdue: 0, notDue: 0 })
  expect(t.recommended).toEqual({ answered: 2, followed: 1, judge: { met: 1, metFollowed: 0, notMet: 0, notMetFollowed: 0 } })
  expect(t.typed).toEqual({ times: 1, questions: 1 })
  expect(t.files.decisions.unread).toBe(0)
})

/** A result's question as the format before parts kept it: worded whole, under the same id, written and due when `fresh` was. */
const asFormat2 = (fresh: unknown, options: readonly (readonly [string, string])[]) => {
  const { v: _v, called: _called, parts: _parts, ...rest } = fresh as Record<string, unknown>
  return {
    ...rest,
    v: 2,
    worded: {
      about: `the result for ${SHOWN}`,
      lines: ['The export wrote 40 rows a second, and 100 were promised.', 'What now?'],
      header: 'Result',
      options: options.map(([chose, label]) => ({ chose, label, description: 'What it did, as it was worded then.', tells: 'what the session was told then.' })),
    },
  }
}
const readOwedOf = (id: string, kept: unknown) => {
  const r = readOwed(id, kept)
  if ('unread' in r) throw new Error(`the question did not read: ${r.unread}`)
  return r.owed
}
const OLDER_SHORT = [['keep-going', 'Keep going'], ['ship', 'Ship as is'], ['fall-back', 'Fall back']] as const
const OLDER_UNJUDGED = [['met', 'It met it'], ['keep-going', 'Keep going'], ['ship', 'Ship as is']] as const

test('R9: the question of a short result kept under the older format is rewritten in place at the next session start, under the same id and as it would be owed today, and is then asked and answered under that id', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, FORTY)
  const fresh = w.store['owed:t1']
  w.store['owed:t1'] = asFormat2(fresh, OLDER_SHORT)
  expect(readOwed('t1', w.store['owed:t1'])).toMatchObject({ owed: { v: 2, id: 't1' } })
  await again($, w, 's2')
  expect(w.store['owed:t1']).toEqual(fresh)
  expect(Object.keys(w.store).filter(k => k.startsWith('owed:'))).toEqual(['owed:t1'])
  expect(of(w.events(), 'owed-converted')).toMatchObject([{ owed: 't1', from: 2, to: 4 }])
  expect(kept(w)[0]).toMatchObject({ question: 't1' })
  const call = await recommended($, '"question": "t1"', 'ship')
  expect(textOf(call)).toBe(SHORT_TEXT.replace('Keep building until it meets it', 'Ship it as it is'))
  await chose($, w, call, 'Ship it as it is (Recommended)')
  expect(kept(w)[0]).toMatchObject({ question: 't1', answer: { chose: 'ship' } })
  // A second start converts nothing more.
  await again($, w, 's3')
  expect(of(w.events(), 'owed-converted')).toHaveLength(1)
})

test('R9: the older question of a result the guard could not judge becomes its judge step before the dialog opens: the record beside the result names it, the result lets go of it, and the older words are never asked', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, WORDS_ONLY)
  await unjudged($, w)
  const fresh = w.store['owed:t1']
  const beside = w.store['resultAsked:o1']
  const older = asFormat2(fresh, OLDER_UNJUDGED)
  w.store['owed:t1'] = older
  delete w.store['resultAsked:o1']
  w.store['result:o1'] = { ...(w.store['result:o1'] as object), question: 't1' }
  const olderCall = JSON.parse(callFor(readOwedOf('t1', older)))
  expect(olderCall.questions[0].options.map((o: { label: string }) => o.label)).toEqual(['It met it', 'Keep going', 'Ship as is'])
  w.ctl.answer = 'Ship as is'
  const dialogs = w.asked.length
  const r = await ask($, olderCall)
  expect(r.deny).toContain(`Nothing was asked and nothing is recorded. ${NEEDS}`)
  expect(w.asked).toHaveLength(dialogs)
  expect(w.store['owed:t1']).toEqual(fresh)
  expect(w.store['resultAsked:o1']).toEqual(beside)
  expect(kept(w)[0]?.question).toBeUndefined()
  expect(kept(w)[0]?.answer).toBeUndefined()
  expect(of(w.events(), 'owed-converted')).toMatchObject([{ owed: 't1', from: 2, to: 4 }])
  const call = await recommended($, r.deny, 'met', 'Each load was under a second.')
  await chose($, w, call, 'Yes, it met it, let it ship (Recommended)')
  expect(kept(w)[0]).toMatchObject({ answer: { chose: 'met' } })
})

test('R9, R13: an older question that cannot be rewritten holds the merge and stays as it was stored, and is rewritten at the next merge; one Dan already answered in its older words settles its result as it did then', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  await result($, FORTY)
  const fresh = w.store['owed:t1']
  const older = asFormat2(fresh, OLDER_SHORT)
  w.store['owed:t1'] = older
  w.tctl.writesLeft = 0
  const held = await merge($, w)
  expect(held.deny).toContain('Its result waits on an answer from Dan. The bigger is better guard could not read or word the question the result of offer o1 owes Dan')
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ why: ['question-unread'] })
  expect(w.store['owed:t1']).toEqual(older)
  expect(w.reached.filter(t => t === 'Bash')).toEqual([])
  w.tctl.writesLeft = undefined
  expect((await merge($, w)).deny).toContain(`Its result came in short of what was promised and Dan has not answered. ${NEEDS}`)
  expect(w.store['owed:t1']).toEqual(fresh)
  // Answered in its older words before this version read it: the answer stands, and nothing is rewritten.
  const answer = { at: iso(T0), session: 's1', chose: 'ship' }
  w.store['owed:t1'] = { ...older, answer }
  expect(await merge($, w)).toEqual(RAN)
  expect(w.store['owed:t1']).toEqual({ ...older, answer })
  expect(kept(w)[0]).toMatchObject({ question: 't1', answer: { chose: 'ship' } })
  expect(of(w.events(), 'owed-converted')).toHaveLength(1)
})

test("Dan's choice on a short result is read from the dialog, kept on the question, and the session is told what it means", KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  const r = await result($, FORTY)
  const call = await recommended($, said(r), 'keep-going')
  const told = await chose($, w, call, 'Ship what I asked for instead')
  expect(said(told)).toContain(`Dan chose Ship what I asked for instead: take the bigger version out and ship the version he asked for (Cache the report query for ten minutes). ${LETS_GO} Recorded on t1.`)
  expect(w.kept('owed:')[0]).toMatchObject({ answer: { chose: 'fall-back', session: 's1', wording: 1, recommended: 'keep-going' } })
  expect(w.decisions().at(-1)).toMatchObject({ kind: 'owed-answered', owed: 't1', owedKind: 'worded', chose: 'fall-back', label: 'Ship what I asked for instead', question: SHORT_RECORD, offer: 'o1', recommended: 'keep-going' })
  const twice = await ask($, call)
  expect(twice.deny).toContain('was already answered: Dan chose Ship what I asked for instead')
})

test('#6092: shipping a short result tells the session to take its own hold off the pull request and merge', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  const shipped = await chose($, w, await recommended($, said(await result($, FORTY)), 'ship'), 'Ship it as it is (Recommended)')
  expect(said(shipped)).toContain(`it ships as it is. ${LETS_GO} Recorded on t1.`)
})

test('#6092: keeping on building a short result leaves the hold on its pull request', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  const going = await chose($, w, await recommended($, said(await result($, FORTY)), 'keep-going'), 'Keep building until it meets it (Recommended)')
  expect(said(going)).toContain('The guard holds the merge until then.')
  expect(said(going)).not.toContain('take that out')
})

test('a short result holds the turn end once, as every question the guard owes does, with what sends the session to recommend an answer first', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, FORTY)
  const held = await end($, w)
  expect(held.block).toContain('The bigger is better guard owes Dan 1 question before this turn ends.')
  expect(held.block).toContain(`1. the short result for ${SHOWN} (made just now):\n${NEEDS}`)
  expect(textOf(await recommended($, held.block, 'keep-going'))).toBe(SHORT_TEXT)
})

test('a new result for the same offer replaces the old one and takes back its open question', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  const first = await recommended($, said(await result($, FORTY)), 'keep-going')
  const second = await result($, { ...FORTY, measured: 'the export wrote 70 rows a second', number: 70 }, 't2')
  expect(kept(w)).toHaveLength(1)
  expect(kept(w)[0]).toMatchObject({ verdict: 'short', question: 't2', measured: { number: 70 } })
  expect(w.kept('owed:').map(o => o.id)).toEqual(['t2'])
  expect(of(w.events(), 'owed-withdrawn')).toMatchObject([{ owed: 't1' }])
  expect((await ask($, first)).deny).toContain('This source names no question the bigger is better guard owes Dan.')
  expect(said(second)).toContain('"question": "t2"')
  await result($, ONE_TEN, 't3')
  expect(kept(w)[0]).toMatchObject({ verdict: 'met' })
  expect(kept(w)[0]?.question).toBeUndefined()
  expect(w.kept('owed:')).toEqual([])
})

test('a result judged by its number that replaces one an earlier guard left waiting at its judge step takes back that step, and leaves no record beside it', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await unjudged($, w, BY_EYE)
  expect(w.kept('owed:').map(o => o.id)).toEqual(['t1'])
  expect(w.kept('resultAsked:')).toMatchObject([{ judge: { question: 't1' } }])
  await result($, ONE_TEN, 't3')
  expect(of(w.events(), 'owed-withdrawn')).toMatchObject([{ owed: 't1' }])
  expect(w.kept('owed:')).toEqual([])
  expect(w.kept('resultAsked:')).toEqual([])
})

test('a result that is stored while the record beside the one it replaces cannot be removed is said to be recorded, with that record said to be still there, and the next result of the offer removes it', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await unjudged($, w, BY_EYE)
  const beside = w.store['resultAsked:o1']
  w.tctl.deleteFails = true
  const r = await result($, ONE_TEN, 't2')
  const LEFT = `${FAILED}remove the record kept beside the result this one replaces (the store could not remove the entry), so this result is recorded and that record is still in the store; the error is kept in ~/.claude-bigger-is-better/errors.jsonl.`
  expect(r.deny).toBeUndefined()
  expect(r.result).toContain(`Recorded for ${SHOWN} (offer o1): it met what was promised`)
  expect(r.result).toContain(`${LEFT} Do not send this result again for that.`)
  expect(w.logs).toContain(LEFT)
  expect(kept(w)).toMatchObject([{ verdict: 'met', measured: { number: 110 } }])
  expect(w.store['resultAsked:o1']).toEqual(beside)
  expect(of(w.decisions(), 'result').map(l => [l.verdict, l.replaced])).toEqual([['met', [{ what: 'result', label: 'measured' }]]])
  w.tctl.deleteFails = undefined
  expect((await result($, { ...ONE_TEN, measured: 'the export wrote 120 rows a second', number: 120 }, 't3')).result).not.toContain(FAILED)
  expect(w.kept('resultAsked:')).toEqual([])
  expect(w.kept('owed:')).toEqual([])
  expect(of(w.decisions(), 'result')).toHaveLength(2)
})

test('a record beside the replaced result that another write changed first is left as that write made it and said to be still there, before the question a short result asks', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await unjudged($, w, BY_EYE)
  const theirs = { ...(w.store['resultAsked:o1'] as object), typed: [{ at: iso(T0), session: 's2', text: 'it looked quicker to me too', step: 'judge' }] }
  w.tctl.raceAtDelete = { key: 'resultAsked:o1', value: theirs }
  const r = await result($, FORTY, 't2')
  const LEFT = `${FAILED}remove the record kept beside the result this one replaces (another write got there first), so this result is recorded and that record is still in the store; the error is kept in ~/.claude-bigger-is-better/errors.jsonl. Do not send this result again for that.`
  expect(r.deny).toBeUndefined()
  expect(r.result).toContain(`Recorded for ${SHOWN} (offer o1): it came in short of what was promised, and Dan was shown a line. The guard holds its merge until he answers. ${LEFT} `)
  expect(said(r)).toContain('"question": "t2"')
  expect(w.store['resultAsked:o1']).toEqual(theirs)
  expect(kept(w)).toMatchObject([{ verdict: 'short', question: 't2' }])
  expect(w.kept('owed:').map(o => o.id)).toEqual(['t2'])
})

test('a result short by a part that replaces one Dan judged partly or no, and whose own question could not be kept, is asked about at the next merge by its own part and never as the judgment he gave of the result it replaced', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, WORDS_ONLY)
  const judge = await recommended($, await unjudged($, w), 'not-met', 'One load showed a wait.')
  await chose($, w, judge, 'Partly or no, ask me what next (Recommended)')
  expect(w.kept('resultAsked:')[0]).toMatchObject({ judge: { answer: { chose: 'not-met' } } })
  // The store keeps the new result and refuses the write after it, which is its question's.
  w.tctl.writeFailsAt = 2
  const r = await result($, { ...WORDY, measured: 'the report opened in under a second on each of 30 loads', parts: [OPENS, WAITED] }, 't5')
  expect(r.deny).toBeUndefined()
  expect(r.result).toContain('the result is recorded and its question is not asked yet')
  expect(kept(w)).toMatchObject([{ verdict: 'short', measured: { text: 'the report opened in under a second on each of 30 loads' }, parts: [OPENS, WAITED] }])
  expect(kept(w)[0]?.question).toBeUndefined()
  const open = () => w.kept('owed:').filter(o => o.answer === undefined)
  expect(open()).toEqual([])
  // His judgment was of the result this one replaced, so its record goes with that result.
  expect(w.kept('resultAsked:')).toEqual([])
  const held = await merge($, w)
  expect(held.deny).toContain('Its result came in short of what was promised and Dan has not answered.')
  expect(held.deny).not.toContain('Dan judged its result partly or not met')
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ why: ['short-unanswered'] })
  expect(open().map(o => (o.parts as { step?: string }).step)).toEqual(['decide'])
  expect(JSON.stringify(open()[0])).toContain(WAITED.evidence)
  expect(JSON.stringify(open()[0])).not.toContain('You judged it')
  expect(w.kept('resultAsked:')).toEqual([])
})

test('a judgment Dan gave of a result counts for that result alone: where the store of an earlier guard kept the result that replaced it and refused both the removal of its record and the new question, the next merge asks the judge step of the new result and owes no decide step', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, WORDS_ONLY)
  const judge = await recommended($, await unjudged($, w), 'not-met', 'One load showed a wait.')
  await chose($, w, judge, 'Partly or no, ask me what next (Recommended)')
  const decide = w.kept('owed:').filter(o => o.answer === undefined).map(o => o.id)
  expect(decide).toHaveLength(1)
  await w.clock.advance(HOUR)
  // The store kept the new result, then refused the removal of the record beside the old one and the write of the new question.
  earlier(w, { measured: 'the report opened in under a second on each of 30 loads', at: T0 + HOUR })
  expect(kept(w)).toMatchObject([{ verdict: 'unjudged', measured: { text: 'the report opened in under a second on each of 30 loads' } }])
  // His judgment of the replaced result is still in the store.
  expect(w.kept('resultAsked:')[0]).toMatchObject({ judge: { answer: { chose: 'not-met' } } })
  const held = await merge($, w)
  expect(held.deny).toContain('The guard could not judge its result against what was promised, and Dan has not answered.')
  expect(held.deny).not.toContain('Dan judged its result partly or not met')
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ why: ['unjudged-unanswered'] })
  const open = w.kept('owed:').filter(o => o.answer === undefined && !decide.includes(o.id))
  expect(open.map(o => (o.parts as { step?: string }).step)).toEqual(['judge'])
  expect((w.kept('resultAsked:')[0] as { judge?: { question?: string; answer?: unknown } }).judge).toEqual({ question: open[0]?.id })
  // Still possible: a judgment of the result that stands is carried on to its decide step.
  const told = await chose($, w, await recommended($, held.deny, 'not-met', 'Two loads showed a wait.'), 'Partly or no, ask me what next (Recommended)')
  expect(said(told)).toContain('the guard now owes him the next step')
  expect((await merge($, w)).deny).toContain('Dan judged its result partly or not met, and what happens next is not settled.')
})

test('a judge step still waiting from a replaced result, which the store would not remove, is never asked of the result that replaces it: the next merge asks the new result its own question, an answer to the old one settles nothing, and the old one is taken back once the store removes it', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, WORDS_ONLY)
  const old = await recommended($, await unjudged($, w), 'met', 'Each load was under a second.')
  let hours = 0
  const replaced = async (measured: string) => {
    await w.clock.advance(HOUR)
    hours++
    // As an earlier guard left it: the store kept the new result, then refused the removal of the old question and of the record beside it, and the write of the new question.
    w.tctl.deleteFails = true
    earlier(w, { measured, at: T0 + hours * HOUR })
  }
  const open = () => w.kept('owed:').filter(o => o.answer === undefined).map(o => o.id)
  await replaced('the report opened in under a second on each of 30 loads')
  expect(open()).toEqual(['t1'])
  expect(w.kept('resultAsked:')[0]).toMatchObject({ judge: { question: 't1' } })
  // The store still refuses the removal: the old question is said to still stand, and the new result is asked its own.
  const held = await merge($, w)
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ why: ['unjudged-unanswered'] })
  expect(held.deny).not.toContain(`${OWED_SOURCE}:t1`)
  expect(held.deny).toContain(NEEDS)
  const id = questionIn(held.deny)
  expect(id).not.toBe('t1')
  expect(standing(held.deny).join('\n')).toContain('on each of 30 loads')
  expect(standing(held.deny).join('\n')).not.toContain('on each of 10 loads')
  expect(w.logs).toContain(`${FAILED}take back question t1, asked of the result this one replaced (the store could not remove the entry), so that question still stands, and its answer changes nothing; the error is kept in ~/.claude-bigger-is-better/errors.jsonl.`)
  expect((w.kept('resultAsked:')[0] as { judge?: unknown }).judge).toEqual({ question: id })
  // His answer to the old question is no judgment of the new result.
  await chose($, w, old, 'Yes, it met it, let it ship (Recommended)')
  expect(kept(w)[0]?.answer).toBeUndefined()
  expect(questionIn((await merge($, w)).deny)).toBe(id)
  // Once the store removes entries again, the question left from a replaced result is taken back at the merge.
  await replaced('the report opened in under a second on each of 50 loads')
  expect(open()).toEqual([id])
  w.tctl.deleteFails = undefined
  const next = await merge($, w)
  expect(standing(next.deny).join('\n')).toContain('on each of 50 loads')
  // One question is left, the new result's own, kept under the id the taken back one freed.
  expect(open()).toEqual([questionIn(next.deny)])
  expect(of(w.events(), 'owed-withdrawn').map(l => l.owed)).toContain(id)
})

test('a question another write changed while it was being taken back is read again and taken back, and one the store will not remove is said to still stand', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, FORTY)
  // Another write lands on the question between its read and its removal.
  w.tctl.raceAtDelete = { key: 'owed:t1', value: { ...(w.store['owed:t1'] as object), session: 's2' } }
  await result($, { ...FORTY, measured: 'the export wrote 70 rows a second', number: 70 }, 't2')
  expect(w.kept('owed:').map(o => o.id)).toEqual(['t2'])
  expect(of(w.events(), 'owed-withdrawn')).toMatchObject([{ owed: 't1' }])
  // A deleted file question about files the pull request no longer deletes, which the store will not remove.
  await result($, ONE_TEN, 't3')
  w.tctl.prs['34'] = DELETES
  const id = questionIn((await merge($, w)).deny)
  w.tctl.prs['34'] = pr()
  w.tctl.deleteFails = true
  expect(await merge($, w)).toEqual(RAN)
  expect(w.logs.at(-1)).toBe(
    `${FAILED}take back question ${id}, about files the pull request no longer deletes (the store could not remove the entry), so that question still stands, and its answer changes nothing; the error is kept in ~/.claude-bigger-is-better/errors.jsonl.`,
  )
  expect(kept(w)[0]?.removal).toBeUndefined()
  expect(of(w.events(), 'merge-passed')).toHaveLength(1)
})

test('the one question of a result short by its number is its decide step: in its parts, in the line written when the session recommends, and in the line of his answer', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  const call = await recommended($, said(await result($, FORTY)), 'ship')
  expect(w.kept('owed:')[0]).toMatchObject({ id: 't1', parts: { step: 'decide' } })
  expect(of(w.events(), 'owed-recommended').at(-1)).toMatchObject({ owed: 't1', step: 'decide' })
  await chose($, w, call, 'Ship it as it is (Recommended)')
  expect(of(w.decisions(), 'owed-answered').map(l => [l.step, l.chose])).toEqual([['decide', 'ship']])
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
  await result($, FORTY)
  const unasked = await merge($, w)
  expect(unasked.deny).toContain(`The bigger is better guard is holding this merge of pull request #34 (${SHOWN}), a job built under Dan's pick of the bigger version (offer o1).`)
  expect(unasked.deny).toContain(`Its result came in short of what was promised and Dan has not answered. ${NEEDS}`)
  const short = await recommended($, unasked.deny, 'ship')
  const held = await merge($, w)
  expect(callIn(held.deny?.replace('exactly this input: ', 'exactly this input:\n'))).toEqual(short)
  expect(w.drawn).toEqual([
    { toolUseId: 'c1', guard: 'Bigger is better guard', reason: `This merge of pull request #34 is held: the result for ${SHOWN} came in short of what was promised and you have not answered.`, safeWay: 'The session asks you the question, then sends the same merge again.' },
    { toolUseId: 'c1', guard: 'Bigger is better guard', reason: `This merge of pull request #34 is held: the result for ${SHOWN} came in short of what was promised and you have not answered.`, safeWay: 'The session asks you the question, then sends the same merge again.' },
  ])
  expect(of(w.events(), 'merge-held')).toMatchObject([
    { pr: 34, offers: ['o1'], why: ['short-unanswered'] },
    { pr: 34, offers: ['o1'], why: ['short-unanswered'] },
  ])
  // One read of the pull request for each of the two merges sent.
  expect(lookups(w)).toHaveLength(2)
  expect((await merge($, w)).deny).toContain('Dan has not answered')
  await chose($, w, short, 'Ship it as it is (Recommended)')
  expect(await merge($, w)).toEqual(RAN)
  expect(w.drawn).toHaveLength(3)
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

// ---- A bigger pick of this session that no claim, cover or dispatch names (#4700) ----

const PICK_O1 = "Dan's pick of the bigger version of making the report page faster (offer o1, picked just now)"
const NO_PASS = 'no pass is on record for its branch or for an issue it closes'
const CLAIM_IT = (offer: string) =>
  `claim it: ${CLAIM} with ${offer} and the path of a file in that branch's checkout, or, where the checkout is gone, ${COVER} with ${offer} and the issue it closes. The merge is then held for its result. If it is another job, put that job's own pass on record the same way, under the offer Dan picked for it or as an exemption.`
const HELD_UNCLAIMED = `The bigger is better guard is holding this merge of pull request #34 (${SHOWN}): ${NO_PASS}, and this session holds ${PICK_O1} with no claim and no dispatch under it, so a result for it would be refused. If this pull request is that job, ${CLAIM_IT('offer o1')} Then send the same merge again.`
const UNCLAIMED_SAFE = 'The session claims the job under your pick, or records what this pull request is built under, then sends the same merge again.'

test('#4700: a merge of a pull request under no pass is held while this session holds a bigger pick nothing names, names the offer, and runs once the offer is claimed on its branch and its result recorded', KIT, async ($, on) => {
  const w = await app($, on)
  // Dan picks Bigger, and nothing is claimed.
  await answered($, w, 'o1', HUNDRED)
  w.tctl.prs['34'] = pr()
  const held = await merge($, w)
  expect(held.deny).toBe(HELD_UNCLAIMED)
  expect(w.drawn).toMatchObject([
    {
      toolUseId: 'c1',
      guard: 'Bigger is better guard',
      reason: `This merge of pull request #34 is held: nothing on record says which version ${SHOWN} builds, and your pick of the bigger version of making the report page faster (offer o1) has no job claimed under it.`,
      safeWay: UNCLAIMED_SAFE,
    },
  ])
  expect(of(w.events(), 'merge-held')).toMatchObject([{ pr: 34, offers: ['o1'], why: ['unclaimed-pick'] }])
  expect(of(w.events(), 'merge-passed')).toEqual([])
  // Held ahead of the call: the command reached nothing beneath the guard.
  expect(w.reached.filter(t => t === 'Bash')).toEqual([])
  // Sent again with nothing changed, it is held again in the same words.
  expect((await merge($, w)).deny).toBe(HELD_UNCLAIMED)
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  expect((await merge($, w)).deny).toContain('No result is recorded for it.')
  await result($, ONE_TEN)
  expect(await merge($, w)).toEqual(RAN)
})

test('#4744: a merge is held for a pick whose job was offered again only until Dan answers the second offer, and a second offer still waiting, a record that does not read or one another session wrote retires nothing', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED)
  w.tctl.prs['34'] = pr()
  const second = await offer($, { ...HUNDRED, replaces: 'o1' }, 'o2')
  expect(second.deny).toBeUndefined()
  // The second offer waits on Dan, so the first pick is still one nothing was built under.
  expect((await merge($, w)).deny).toBe(HELD_UNCLAIMED)
  w.ctl.answer = 'As asked'
  expect((await ask($, handed(second))).deny).toBeUndefined()
  const kept = w.store['replaced:o1']
  const record = { v: 1, offer: 'o1', by: 'o2', at: '2026-12-02T15:00:00.000Z', session: 's1' }
  expect(kept).toMatchObject({ v: 1, offer: 'o1', by: 'o2', session: 's1' })
  // A record that does not read, and one written in another session, each retire nothing.
  w.store['replaced:o1'] = { v: 1, offer: 'o1', by: 'o2' }
  expect((await merge($, w)).deny).toBe(HELD_UNCLAIMED)
  w.store['replaced:o1'] = { ...record, session: 's0' }
  expect((await merge($, w)).deny).toBe(HELD_UNCLAIMED)
  // One naming an offer the store no longer holds retires nothing either.
  w.store['replaced:o1'] = { ...record, by: 'o9' }
  expect((await merge($, w)).deny).toBe(HELD_UNCLAIMED)
  w.store['replaced:o1'] = kept
  // Dan picked the version he asked for under the second offer: nothing is owed under either.
  expect(await merge($, w)).toEqual(RAN)
  expect(of(w.events(), 'merge-held').map(l => l.offers)).toEqual([['o1'], ['o1'], ['o1'], ['o1']])
})

test('#4744: once Dan picks Bigger under the second offer, a merge is held for that pick alone, and a result for the first is refused saying which offer replaced it', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED)
  w.tctl.prs['34'] = pr()
  const second = await offer($, { ...HUNDRED, replaces: 'o1' }, 'o2')
  expect((await result($, FORTY)).deny).toContain('What the guard found: offer o1 is stored and Dan picked the bigger version; no dispatch it keeps names that offer; no claim under it is recorded.')
  w.ctl.answer = 'Bigger (Recommended)'
  expect((await ask($, handed(second))).deny).toBeUndefined()
  const held = await merge($, w)
  expect(held.deny).toContain('(offer o2, picked just now) with no claim and no dispatch under it')
  expect(held.deny).not.toContain('offer o1')
  expect(of(w.events(), 'merge-held').map(l => l.offers)).toEqual([['o2']])
  expect((await result($, FORTY)).deny).toContain(
    'What the guard found: offer o1 is stored and Dan picked the bigger version, and offer o2, which was offered in place of that pick and which he has answered, replaced it; no dispatch it keeps names that offer; no claim under it is recorded.',
  )
  expect(of(w.events(), 'result-refused').at(-1)).toMatchObject({ replacedBy: 'o2' })
})

test('#4700: no merge is held, and GitHub is not asked, for a pick of the version asked for, an offer still waiting, one closed with no pick, one with no bigger version, a bigger pick given in another session, or one a dispatch names; and a bigger pick an agent claimed on another branch holds nothing', KIT, async ($, on) => {
  const w = await app($, on)
  w.tctl.prs['34'] = pr()
  await answered($, w, 'o2', HUNDRED, 'As asked')
  expect(await merge($, w)).toEqual(RAN)
  await answered($, w, 'o4', NONE, 'Look for a bigger version')
  await answered($, w, 'o5', NONE, 'Go ahead as asked')
  expect(await merge($, w)).toEqual(RAN)
  await answered($, w, 'o6', HUNDRED)
  await again($, w, 'a-later-session')
  // Only the session Dan answered in can claim his pick, so no other is held for it.
  expect(await merge($, w)).toEqual(RAN)
  await offer($, HUNDRED, 'o3')
  expect(await merge($, w)).toEqual(RAN)
  await answered($, w, 'o7', HUNDRED)
  expect((await tool($, DISPATCH, { issue: 13, offer: 'o7', path: APP })).deny).toBeUndefined()
  expect(await merge($, w)).toEqual(RAN)
  expect(lookups(w)).toEqual([])
  expect(of(w.events(), 'merge-held')).toEqual([])
  expect(w.drawn).toEqual([])
  // An agent's claim names its offer from another branch: the pull request of a branch under no pass is then read, and not held.
  await agentBuilt($, w, 'o8')
  w.tctl.prs['35'] = pr({ number: 35, headRefName: '15-other-work' })
  expect(await merge($, w, 'gh pr merge 35 --squash')).toEqual(RAN)
  expect(of(w.events(), 'merge-held')).toEqual([])
  // The same pull request is held once this session holds a bigger pick nothing names, and for that pick alone.
  await answered($, w, 'o9', HUNDRED)
  const held = await merge($, w, 'gh pr merge 35 --squash')
  expect(held.deny).toContain('(offer o9, picked just now) with no claim and no dispatch under it')
  for (const other of ['o2', 'o3', 'o4', 'o5', 'o6', 'o7', 'o8']) expect([other, held.deny?.includes(`offer ${other}`)]).toEqual([other, false])
  expect(of(w.events(), 'merge-held')).toMatchObject([{ pr: 35, offers: ['o9'], why: ['unclaimed-pick'] }])
})

test("#4700: a pass that lasts for one session is a pass of that session's pull request alone: its merge runs there, and is held in a later session that holds a bigger pick nothing names", KIT, async ($, on) => {
  const w = treeWorld($, on)
  // A branch that names no issue: its pass lasts for the session that wrote it.
  w.trees[APP] = onBranch('quick-fix')
  await start($, w)
  await answered($, w, 'o1', HUNDRED)
  w.tctl.prs['34'] = pr({ headRefName: 'quick-fix' })
  expect((await merge($, w)).deny).toContain('offer o1, picked just now')
  expect((await tool($, EXEMPT, { reason: 'small mechanical edit', why: 'renaming one helper in two files', kindOfWork: 'upkeep', whatItIsFor: 'config and tooling', path: FILE })).deny).toBeUndefined()
  expect(await merge($, w)).toEqual(RAN)
  await again($, w, 'a-later-session')
  expect(await merge($, w)).toEqual(RAN)
  await answered($, w, 'o2', HUNDRED)
  const held = await merge($, w)
  expect(held.deny).toContain('(offer o2, picked just now) with no claim and no dispatch under it')
  expect(held.deny).not.toContain('offer o1')
})

test('#4700: a pull request with a pass of its own is never held for a bigger pick nothing names: its branch exempted, claimed under another offer Dan picked as asked, or an issue it closes covered', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED)
  w.tctl.prs['34'] = pr()
  expect((await merge($, w)).deny).toBe(HELD_UNCLAIMED)
  // The other way out: what the pull request is built under is put on record, and offer o1 stays unclaimed.
  expect((await tool($, EXEMPT, { reason: 'small mechanical edit', why: 'renaming one helper in two files', kindOfWork: 'upkeep', whatItIsFor: 'config and tooling', path: FILE })).deny).toBeUndefined()
  expect(await merge($, w)).toEqual(RAN)
  // The job was offered again and built under the second offer, as asked.
  await built($, w, HUNDRED, 'o2', 'As asked')
  expect(await merge($, w)).toEqual(RAN)
  // A pull request of another branch that closes an issue an offer covers has that issue's pass.
  w.tctl.prs['35'] = pr({ number: 35, headRefName: '15-other-work', closingIssuesReferences: [{ number: 13 }] })
  expect((await merge($, w, 'gh pr merge 35 --squash')).deny).toContain('offer o1, picked just now')
  expect((await tool($, COVER, { offer: 'o2', issues: [13], path: APP })).deny).toBeUndefined()
  expect(await merge($, w, 'gh pr merge 35 --squash')).toEqual(RAN)
  expect(of(w.events(), 'merge-held').map(l => [l.pr, l.why])).toEqual([
    [34, ['unclaimed-pick']],
    [35, ['unclaimed-pick']],
  ])
})

test('#4700: two bigger picks nothing names are said in one block, the newest first with how long ago each was picked, and on one card that counts them', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED)
  await w.clock.advance(HOUR)
  await answered($, w, 'o2', { ...HUNDRED, subject: 'keeping the export from timing out' })
  w.tctl.prs['34'] = pr()
  const held = await merge($, w)
  expect(held.deny).toBe(
    `The bigger is better guard is holding this merge of pull request #34 (${SHOWN}): ${NO_PASS}, and this session holds Dan's picks of the bigger version of keeping the export from timing out (offer o2, picked just now), and of the bigger version of making the report page faster (offer o1, picked 1 hour ago), with no claim and no dispatch under any of them, so a result for any of them would be refused. If this pull request is one of those jobs, ${CLAIM_IT('its offer')} Then send the same merge again.`,
  )
  expect(w.drawn).toMatchObject([
    {
      reason: `This merge of pull request #34 is held: nothing on record says which version ${SHOWN} builds, and 2 of your picks of a bigger version have no job claimed under them, the newest of keeping the export from timing out (offer o2).`,
      safeWay: UNCLAIMED_SAFE,
    },
  ])
  expect(w.drawn[0]?.note).toBeUndefined()
  expect(of(w.events(), 'merge-held')).toMatchObject([{ pr: 34, offers: ['o2', 'o1'], why: ['unclaimed-pick'] }])
  // Claiming one of them on the branch gives the pull request a pass: the other holds nothing by itself.
  expect((await tool($, CLAIM, { offer: 'o2', path: FILE })).deny).toBeUndefined()
  const forResult = await merge($, w)
  expect(forResult.deny).toContain('(offer o2). No result is recorded for it.')
  expect(forResult.deny).not.toContain('offer o1')
})

test("#4700: an agent's merge of a pull request under no pass is held for the session's bigger pick nothing names, and is told to hand back, never to claim", KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED)
  w.tctl.prs['34'] = pr()
  const held = await w.call($, 'Bash', { command: MERGE }, { agentId: 'a1' })
  expect(held.deny).toBe(
    `The bigger is better guard is holding this merge of pull request #34 (${SHOWN}): ${NO_PASS}, and this session holds ${PICK_O1} with no claim and no dispatch under it, so a result for it would be refused. Only the main session claims an offer for a job. Stop, and hand what you have back to the main session in your report.`,
  )
  expect(of(w.events(), 'merge-held')).toMatchObject([{ pr: 34, offers: ['o1'], why: ['unclaimed-pick'] }])
})

test('#4700: a pull request already merged or closed is not held for a bigger pick nothing names', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED)
  w.tctl.prs['34'] = pr({ state: 'MERGED' })
  expect(await merge($, w)).toEqual(RAN)
  w.tctl.prs['34'] = pr({ state: 'CLOSED' })
  expect(await merge($, w)).toEqual(RAN)
  expect(of(w.events(), 'merge-held')).toEqual([])
  w.tctl.prs['34'] = pr()
  expect((await merge($, w)).deny).toBe(HELD_UNCLAIMED)
})

test('#4811: each merge judged logs how long its read of the stored offers took and how many it read', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED)
  // Another session's pick is read, and nothing more is looked up for it.
  w.tctl.session = 's2'
  await answered($, w, 'o2', HUNDRED)
  w.tctl.session = undefined
  w.tctl.prs['34'] = pr()
  w.ctl.offerReadMs = 40
  expect((await merge($, w)).deny).toBe(HELD_UNCLAIMED)
  expect(of(w.events(), 'offers-read')).toMatchObject([{ ms: 80, offers: 2, looked: 1 }])
  // A command that is no merge reads no offer and logs no read.
  await w.call($, 'Bash', { command: 'ls' })
  expect(of(w.events(), 'offers-read')).toHaveLength(1)
})

test("#4811: one merge judged on a store ten times today's size reads every offer and every dispatch once", KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED)
  const made = w.store['offer:o1'] as Record<string, unknown> & { picked: Record<string, unknown> }
  // Ten times the live store on the work MacBook at 9:14 PM ET on 2026-12-10 (318 offers, 335
  // dispatches), with this session holding 53 bigger picks nothing names, the most any session held there.
  const OFFERS = 3180
  const DISPATCHES = 3350
  const MINE = 53
  for (let k = 2; k <= OFFERS; k++) {
    const session = k <= MINE ? 's1' : `s${k}`
    w.store[`offer:o${k}`] = { ...made, id: `o${k}`, session, picked: { ...made.picked, session } }
  }
  for (let k = 1; k <= DISPATCHES; k++)
    w.store[`dispatch:d${k}`] = { v: 2, subject: `issue:/w/other#${k}`, issue: k, at: iso(T0), session: 's9', headless: false, kindOfWork: 'number goal', whatItIsFor: 'internal tool screen', offer: `o${OFFERS + k}` }
  w.tctl.prs['34'] = pr()
  w.storeAsks.gets = {}
  expect((await merge($, w)).deny).toContain('is holding this merge of pull request #34')
  const reads = (prefix: string) => Object.entries(w.storeAsks.gets).filter(([k]) => k.startsWith(prefix))
  const total = Object.values(w.storeAsks.gets).reduce((a, n) => a + n, 0)
  // Counted, never timed, so a busy Mac cannot fail it: each offer once whichever session picked
  // it, each dispatch once however many picks are looked up, and a few reads more for each pick.
  expect({
    offersRead: reads('offer:').length,
    offersReadAgain: reads('offer:').filter(([, n]) => n !== 1).length,
    dispatchesReadAgain: reads('dispatch:').filter(([, n]) => n !== 1).length,
    readsOverBound: Math.max(0, total - (Object.keys(w.store).length + 4 * MINE)),
  }).toEqual({ offersRead: OFFERS, offersReadAgain: 0, dispatchesReadAgain: 0, readsOverBound: 0 })
  expect((of(w.events(), 'merge-held')[0]?.offers as string[]).length).toBe(MINE)
  expect(of(w.events(), 'offers-read')).toMatchObject([{ offers: OFFERS, looked: MINE }])
})

test('Dan choosing Keep building until it meets it holds the merge until a new result is recorded, and Ship what I asked for instead lets it through', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  const short = await recommended($, said(await result($, FORTY)), 'keep-going')
  expect(labelsOf(short)).toEqual([`${HELD_LABELS[0]} (Recommended)`, HELD_LABELS[1], HELD_LABELS[2]])
  const told = await chose($, w, short, 'Keep building until it meets it (Recommended)')
  expect(said(told)).toContain(`Dan chose Keep building until it meets it: keep building toward what was promised, then record the new result with ${RESULT}. The guard holds the merge until then.`)
  const held = await merge($, w)
  expect(held.deny).toContain('Dan chose Keep building until it meets it on its short result, so it is held until a new result is recorded')
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ why: ['keep-going'] })
  const next = await result($, { ...FORTY, measured: 'the export wrote 80 rows a second', number: 80 }, 't2')
  expect((await merge($, w)).deny).toContain('Dan has not answered')
  await chose($, w, await recommended($, said(next), 'fall-back', 'Still a fifth short.'), 'Ship what I asked for instead (Recommended)')
  expect(await merge($, w)).toEqual(RAN)
})

test('R13: a merge is held, never let through, when the question its result owes cannot be read, and is asked again once it can', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  await result($, FORTY)
  const good = w.store['owed:t1']
  w.store['owed:t1'] = { ...(good as object), v: 99 }
  const held = await merge($, w)
  expect(held.deny).toContain('Its result waits on an answer from Dan. The bigger is better guard could not read or word the question the result of offer o1 owes Dan')
  expect(held.deny).toContain('so its merge is held, and the question is worded again at the next merge')
  expect(w.reached.filter(t => t === 'Bash')).toEqual([])
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ why: ['question-unread'] })
  expect(of(w.events(), 'merge-hold-unasked')).toMatchObject([{ offer: 'o1' }])
  expect(w.drawn.at(-1)).toMatchObject({ reason: `This merge of pull request #34 is held: the result for ${SHOWN} waits on your answer, and the guard could not read or word its question.` })
  // The same for the record beside a result the guard could not judge.
  w.store['owed:t1'] = good
  earlier(w, BY_EYE)
  w.store['resultAsked:o1'] = { v: 7 }
  expect((await merge($, w)).deny).toContain('Its result waits on an answer from Dan.')
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ why: ['question-unread'] })
  expect(w.reached.filter(t => t === 'Bash')).toEqual([])
})

test('R13: a merge stays held when the offer of a short result no longer reads, and a question owed again then names the job by its branch and project and opens with the day its result was recorded', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  await result($, FORTY)
  ;(w.store['offer:o1'] as Record<string, unknown>).v = 9
  // The question as it was owed still stands, and holds.
  expect((await merge($, w)).deny).toContain(`Its result came in short of what was promised and Dan has not answered. ${NEEDS}`)
  expect(w.reached.filter(t => t === 'Bash')).toEqual([])
  // Lost as well, it is owed again from what the result itself holds.
  delete w.store['owed:t1']
  expect((await merge($, w)).deny).toContain(`Its result came in short of what was promised and Dan has not answered. ${NEEDS}`)
  expect(w.reached.filter(t => t === 'Bash')).toEqual([])
  const again = w.kept('owed:')
  expect(again).toHaveLength(1)
  const parts = (again[0] as { parts: { about: { what: string }; facts: string[] } }).parts
  expect(parts.about.what).toBe(`The bigger version for ${SHOWN} is not live yet and short of its promise`)
  expect(parts.facts[0]).toBe('Its result was recorded on 2026-12-02.')
})

type KeptParts = { parts: { about: { what: string }; facts: string[] } }
const OFFER_NAMED = `${NAME} is not live yet and short of its promise`
const BRANCH_NAMED = `The bigger version for ${SHOWN} is not live yet and short of its promise`
const PICKED_DAY = 'You picked its bigger version on 2026-12-02.'

test("R9: an older question of a short result is left as it was stored while the store fails to hand over its offer, at a session start and before the dialog opens, each said as the guard's own failure, and is rewritten in the offer's own words once the offer reads", KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, FORTY)
  const fresh = w.store['owed:t1']
  const older = asFormat2(fresh, OLDER_SHORT)
  w.store['owed:t1'] = older
  w.tctl.plainUnread = ['offer:o1']
  await again($, w, 's2')
  expect(w.store['owed:t1']).toEqual(older)
  expect(w.logs.some(l => l.startsWith(`${FAILED}read what Dan chose on the result of offer o1 (the store could not be read), so that result is listed as it was`))).toBe(true)
  const dialogs = w.asked.length
  const r = await ask($, JSON.parse(callFor(readOwedOf('t1', older))))
  expect(r.deny).toContain(`${FAILED}read the question on t1 (the store could not be read), so nothing was asked and nothing is recorded`)
  expect(w.asked).toHaveLength(dialogs)
  expect(w.store['owed:t1']).toEqual(older)
  expect(of(w.events(), 'owed-converted')).toEqual([])
  w.tctl.plainUnread = []
  await again($, w, 's3')
  expect(w.store['owed:t1']).toEqual(fresh)
  expect((w.store['owed:t1'] as KeptParts).parts).toMatchObject({ about: { what: OFFER_NAMED } })
  expect((w.store['owed:t1'] as KeptParts).parts.facts[0]).toBe(PICKED_DAY)
})

test("R13: a merge is held and no question is kept while the store fails to hand over the offer of a short result whose question is lost, and the question owed once the offer reads is in the offer's own words", KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  await result($, FORTY)
  delete w.store['owed:t1']
  w.tctl.plainUnread = ['offer:o1']
  const held = await merge($, w)
  expect(held.deny).toContain('Its result waits on an answer from Dan. The bigger is better guard could not read or word the question the result of offer o1 owes Dan (the store could not be read)')
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ why: ['question-unread'] })
  expect(w.reached.filter(t => t === 'Bash')).toEqual([])
  expect(w.kept('owed:')).toEqual([])
  w.tctl.plainUnread = []
  expect((await merge($, w)).deny).toContain(`Its result came in short of what was promised and Dan has not answered. ${NEEDS}`)
  expect(w.reached.filter(t => t === 'Bash')).toEqual([])
  const owedAgain = w.kept('owed:')
  expect(owedAgain).toHaveLength(1)
  const parts = (owedAgain[0] as KeptParts).parts
  expect(parts.about.what).toBe(OFFER_NAMED)
  expect(parts.facts[0]).toBe(PICKED_DAY)
})

test('R13: a short result whose question still stands is asked about at its merge, which stays held, while the store fails to hand over its offer', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  await result($, FORTY)
  const stands = w.store['owed:t1']
  w.tctl.plainUnread = ['offer:o1']
  expect((await merge($, w)).deny).toContain(`Its result came in short of what was promised and Dan has not answered. ${NEEDS}`)
  expect(w.reached.filter(t => t === 'Bash')).toEqual([])
  expect(w.store['owed:t1']).toEqual(stands)
})

test("R5: where the store fails to hand over the offer as Dan judges partly or no, his judgment is kept, the failure is said and no decide step is kept, and the next session start owes the decide step in the offer's own words", KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, WORDS_ONLY)
  const judge = await recommended($, await unjudged($, w), 'not-met', 'One load showed a wait.')
  w.tctl.plainUnread = ['offer:o1']
  const told = await chose($, w, judge, 'Partly or no, ask me what next (Recommended)')
  expect(said(told)).not.toContain('the guard now owes him the next step')
  expect(w.logs.some(l => l.startsWith(`${FAILED}carry on from Dan's answer on t1 (the store could not be read), so what follows it is asked at the next session start or merge`))).toBe(true)
  expect(w.kept('resultAsked:')[0]).toMatchObject({ judge: { question: 't1', answer: { chose: 'not-met' } } })
  expect(w.kept('owed:')).toHaveLength(1)
  expect(kept(w)[0]?.question).toBeUndefined()
  w.tctl.plainUnread = []
  await again($, w, 's2')
  const decideId = String(kept(w)[0]?.question)
  expect(decideId).not.toBe('undefined')
  expect(w.kept('owed:').find(o => o.id === decideId)).toMatchObject({ v: 4, parts: { step: 'decide', about: { what: OFFER_NAMED }, facts: ['You judged it partly or not met on 2026-12-02.'] } })
})

test("R6: where the store fails to hand over the offer as Dan answers a question he typed at, his words are copied beside the result under no other name, the failure is said, and the next session start copies them under the offer's own name", KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  const r = await result($, FORTY)
  const typed = await typedAt($, w, await recommended($, said(r), 'keep-going'), 'how far off is it')
  const asksAgain = await recommended($, typed, 'keep-going', WHY, 'It writes 40 of the 100 rows.')
  w.tctl.plainUnread = ['offer:o1']
  await chose($, w, asksAgain, 'Keep building until it meets it (Recommended)')
  expect(w.kept('resultAsked:')).toEqual([])
  expect(w.logs.some(l => l.startsWith(`${FAILED}carry on from Dan's answer on t1 (the store could not be read), so what follows it is asked at the next session start or merge`))).toBe(true)
  w.tctl.plainUnread = []
  await again($, w, 's2')
  expect(w.kept('resultAsked:')).toMatchObject([{ offer: 'o1', about: { kind: 'happened', what: NAME, day: '2026-12-02' }, typed: [{ words: 'how far off is it', step: 'decide' }] }])
  expect(kept(w)[0]).toMatchObject({ answer: { chose: 'keep-going' } })
})

test('R6: what Dan typed at the decide step of a result he judged is copied beside the result, whose record already holds its name, while the store fails to hand over the offer, and nothing is said to have failed', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, WORDS_ONLY)
  const told = await chose($, w, await recommended($, await unjudged($, w), 'not-met', 'One load showed a wait.'), 'Partly or no, ask me what next (Recommended)')
  const typed = await typedAt($, w, await recommended($, said(told), 'ship', 'One slow load in ten.'), 'can it ship behind a switch')
  const asksAgain = await recommended($, typed, 'ship', 'One slow load in ten.', 'Yes, off until you turn it on.')
  w.tctl.plainUnread = ['offer:o1']
  await chose($, w, asksAgain, 'Ship it as it is (Recommended)')
  expect(w.kept('resultAsked:')[0]).toMatchObject({ about: { what: NAME }, typed: [{ words: 'can it ship behind a switch', step: 'decide' }] })
  expect(kept(w)[0]).toMatchObject({ answer: { chose: 'ship' } })
  expect(w.logs.filter(l => l.startsWith(`${FAILED}carry on from Dan's answer`))).toEqual([])
})

test('a result whose offer is gone from the store is asked about in what the result itself holds, with no failure said: an older question is rewritten in place and one lost is owed again, each naming the job by its branch and project with the day its result was recorded', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  await result($, FORTY)
  w.store['owed:t1'] = asFormat2(w.store['owed:t1'], OLDER_SHORT)
  delete w.store['offer:o1']
  const before = w.logs.length
  await again($, w, 's2')
  expect(w.logs.slice(before).filter(l => l.includes('offer o1') && l.startsWith(FAILED))).toEqual([])
  expect(of(w.events(), 'owed-converted')).toMatchObject([{ owed: 't1', from: 2, to: 4 }])
  const rewritten = (w.store['owed:t1'] as KeptParts).parts
  expect(rewritten.about.what).toBe(BRANCH_NAMED)
  expect(rewritten.facts[0]).toBe('Its result was recorded on 2026-12-02.')
  delete w.store['owed:t1']
  expect((await merge($, w)).deny).toContain(`Its result came in short of what was promised and Dan has not answered. ${NEEDS}`)
  expect(w.reached.filter(t => t === 'Bash')).toEqual([])
  const owedAgain = w.kept('owed:')
  expect(owedAgain).toHaveLength(1)
  const parts = (owedAgain[0] as KeptParts).parts
  expect(parts.about.what).toBe(BRANCH_NAMED)
  expect(parts.facts[0]).toBe('Its result was recorded on 2026-12-02.')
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

test('R1, R2, R3, R4: a pull request deleting a file the picked version did not list is held, its question built from parts and asked only once the session recommends, and it passes once Dan lets the file be deleted', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = DELETES
  const held = await merge($, w)
  expect(held.deny).toContain(`It deletes 1 file the picked version did not list among the files it deletes (src/legacy/query.ts), and Dan has not answered. ${NEEDS}`)
  expect(standing(held.deny)).toEqual([`${NAME}: let it delete 1 file it never said it would remove?`, '', PICKED_ON, '', 'src/legacy/query.ts'])
  const id = questionIn(held.deny)
  expect(w.store[`owed:${id}`]).toMatchObject({ v: 4, kind: 'worded', offer: 'o1', called: `what pull request #34 deletes for ${SHOWN}`, parts: { header: 'Removal', about: { kind: 'happened', what: NAME, day: '2026-12-02' } } })
  // R4: with no recommendation the dialog does not open.
  const dialogs = w.asked.length
  const early = await ask($, { questions: [{ question: 'Delete it?', header: 'Removal', options: [{ label: 'Delete it', description: '' }, { label: 'Put it back', description: '' }], multiSelect: false }], metadata: { source: `${OWED_SOURCE}:${id}` } })
  expect(early.deny).toContain(NEEDS)
  expect(w.asked).toHaveLength(dialogs)
  const call = await recommended($, held.deny, 'delete', 'Nothing imports it.')
  // R1, R2, R3: it opens with what it is about and the day, asks one question, and each answer's label says what it does.
  expect(call.questions[0]).toEqual({
    question: removalText(`${NAME}: let it delete 1 file it never said it would remove?`, ['src/legacy/query.ts'], 'Delete it', 'Nothing imports it.'),
    header: 'Removal',
    options: [
      { label: 'Delete it (Recommended)', description: '' },
      { label: 'Put it back', description: '' },
    ],
    multiSelect: false,
  })
  expect(textOf(call).split('?')).toHaveLength(2)
  expect(w.drawn).toMatchObject([{ toolUseId: 'c1', reason: `This merge of pull request #34 is held: it deletes 1 file the bigger version for ${SHOWN} did not list among the files it deletes, and you have not answered.` }])
  expect(of(w.decisions(), 'removed')).toMatchObject([{ offer: 'o1', pr: 34, count: 1, files: ['src/legacy/query.ts'], listed: [], offerFormat: 4, subject: SUBJECT, owed: id }])
  expect(of(w.events(), 'merge-held')).toMatchObject([{ why: ['removal-unanswered'] }])
  // Held again, the same question and no second decisions line.
  expect(heldCall((await merge($, w)).deny)).toEqual(call)
  expect(of(w.decisions(), 'removed')).toHaveLength(1)
  expect(w.kept('owed:')).toHaveLength(1)
  const told = await chose($, w, call, 'Delete it (Recommended)')
  expect(said(told)).toContain('the guard no longer holds the merge for this file.')
  expect(of(w.decisions(), 'owed-answered')).toMatchObject([{ owed: id, chose: 'delete', recommended: 'delete' }])
  expect(await merge($, w)).toEqual(RAN)
  // Another file deleted later is another question.
  w.tctl.prs['34'] = pr({ files: [...DELETES.files, { path: 'src/legacy/range.ts', additions: 0, deletions: 30, changeType: 'DELETED' }] })
  const next = await merge($, w)
  expect(next.deny).toContain('It deletes 1 file the picked version did not list among the files it deletes (src/legacy/range.ts)')
  expect(standing(next.deny).at(-1)).toBe('src/legacy/range.ts')
})

test('R6, R11: words typed at the deleted file question are no choice, the next asking opens with them and a reply, and an answer to a wording replaced while the dialog was open is not recorded', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = DELETES
  const held = await merge($, w)
  const id = questionIn(held.deny)
  const call = await recommended($, held.deny, 'delete', 'Nothing imports it.')
  const typed = await typedAt($, w, call, 'does the nightly job read it')
  expect((w.store[`owed:${id}`] as { answer?: unknown }).answer).toBeUndefined()
  expect(kept(w)[0]?.removal).toMatchObject({ question: id })
  expect((kept(w)[0]?.removal as { answer?: unknown }).answer).toBeUndefined()
  // Still held, and the same merge sends the session back to reply and recommend.
  expect((await merge($, w)).deny).toContain('Dan typed in place of choosing, so it needs your reply and your recommendation')
  const again = await recommended($, typed, 'keep-files', 'The nightly job still reads it.', 'Yes, until the new table ships.')
  expect(textOf(again).split('\n').slice(0, 2)).toEqual(['You typed on 2026-12-02: "does the nightly job read it"', 'Reply: Yes, until the new table ships.'])
  expect(labelsOf(again)).toEqual(['Put it back (Recommended)', 'Delete it'])
  for (const words of ['does the nightly job read it', 'until the new table ships', 'The nightly job still reads it.']) expect(files(w)).not.toContain(words)
  // R11: the wording he was shown is the only one an answer is recorded against.
  w.ctl.whileOpen = () => {
    const q = w.store[`owed:${id}`] as { parts: { wording: number; recommend: object } }
    w.store[`owed:${id}`] = { ...q, parts: { ...q.parts, wording: q.parts.wording + 1, recommend: { ...q.parts.recommend, chose: 'delete', why: 'The table shipped.' } } }
    w.ctl.whileOpen = undefined
  }
  const told = await chose($, w, again, 'Put it back (Recommended)')
  expect(said(told)).toContain('the question was worded again while this dialog was open')
  expect((w.store[`owed:${id}`] as { answer?: unknown }).answer).toBeUndefined()
  const now = heldCall(said(told))
  expect(labelsOf(now)[0]).toBe('Delete it (Recommended)')
  await chose($, w, now, 'Delete it (Recommended)')
  expect(await merge($, w)).toEqual(RAN)
})

test('R14: a deleted file question left a day shows in the weekly review as unanswered for over a day, and no longer once he answers it', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = DELETES
  expect(reviewed(w, T0 + DAY + HOUR).owed).toEqual({ unanswered: 0, overdue: 0, notDue: 0 })
  const held = await merge($, w)
  expect(reviewed(w, T0 + HOUR).owed).toEqual({ unanswered: 1, overdue: 0, notDue: 0 })
  expect(reviewed(w, T0 + DAY + HOUR).owed).toEqual({ unanswered: 1, overdue: 1, notDue: 0 })
  await chose($, w, await recommended($, held.deny, 'delete', 'Nothing imports it.'), 'Delete it (Recommended)')
  expect(reviewed(w, T0 + DAY + HOUR).owed).toEqual({ unanswered: 0, overdue: 0, notDue: 0 })
})

/** A question built from parts put back as the older format stored it: the same id and place, its words a list of lines and its answers each with a description. */
const asOlderRemoval =(fresh: unknown) => {
  const { v: _v, called: _called, parts: _parts, ...rest } = fresh as Record<string, unknown>
  return {
    ...rest,
    v: 2,
    worded: {
      about: `what pull request #34 deletes for ${SHOWN}`,
      lines: [`Pull request #34 for ${SHOWN} deletes 1 file the bigger version did not list among the files it deletes:`, 'src/legacy/query.ts', 'It lists no file.', 'Allow the deletion, or keep the file?'],
      header: 'Removal',
      options: [
        { chose: 'delete', label: 'Allow the deletion', description: 'The file goes as the pull request has it. The merge is no longer held for it.', tells: 'the guard no longer holds the merge for this file.' },
        { chose: 'keep-files', label: 'Keep the file', description: 'The session restores it on the branch before the merge.', tells: 'restore src/legacy/query.ts on the branch before merging.' },
      ],
    },
  }
}

test('R9: a deleted file question waiting in the older format is rewritten in place under the same id, at the next merge and before the dialog opens, and one answered in its older words still settles the deletion', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = DELETES
  const id = questionIn((await merge($, w)).deny)
  const fresh = w.store[`owed:${id}`]
  const older = asOlderRemoval(fresh)
  // At the next merge.
  w.store[`owed:${id}`] = older
  expect(readOwed(id, older)).toMatchObject({ owed: { v: 2, id } })
  const held = await merge($, w)
  expect(held.deny).toContain(NEEDS)
  expect(questionIn(held.deny)).toBe(id)
  expect(w.store[`owed:${id}`]).toEqual(fresh)
  expect(Object.keys(w.store).filter(k => k.startsWith('owed:'))).toEqual([`owed:${id}`])
  expect(of(w.events(), 'owed-converted')).toMatchObject([{ owed: id, from: 2, to: 4 }])
  expect(of(w.decisions(), 'removed')).toHaveLength(1)
  // Before the dialog opens: the older words are never asked.
  w.store[`owed:${id}`] = older
  const olderCall = JSON.parse(callFor(readOwedOf(id, older)))
  w.ctl.answer = 'Allow the deletion'
  const dialogs = w.asked.length
  const r = await ask($, olderCall)
  expect(r.deny).toContain(`Nothing was asked and nothing is recorded. ${NEEDS}`)
  expect(w.asked).toHaveLength(dialogs)
  expect(w.store[`owed:${id}`]).toEqual(fresh)
  expect(of(w.events(), 'owed-converted')).toHaveLength(2)
  await chose($, w, await recommended($, r.deny, 'delete', 'Nothing imports it.'), 'Delete it (Recommended)')
  expect(await merge($, w)).toEqual(RAN)
  // Answered in its older words before this version read it: the answer stands, and nothing is rewritten.
  w.tctl.prs['34'] = pr({ files: [...DELETES.files, deleted('src/legacy/range.ts')] })
  const second = questionIn((await merge($, w)).deny)
  const answered = { ...asOlderRemoval(w.store[`owed:${second}`]), answer: { at: iso(T0), session: 's1', chose: 'delete' } }
  w.store[`owed:${second}`] = answered
  expect(await merge($, w)).toEqual(RAN)
  expect(w.store[`owed:${second}`]).toEqual(answered)
  expect(of(w.events(), 'owed-converted')).toHaveLength(2)
})

test('R13: a merge that deletes an unlisted file is held, never let through, when its question cannot be kept, read or worded, with the other hold of its job still standing, and one that deletes no such file is not held', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await recommended($, said(await result($, FORTY)), 'keep-going')
  w.tctl.prs['34'] = DELETES
  // The store refuses the write of the question.
  w.tctl.writesLeft = 0
  const unkept = await merge($, w)
  expect(unkept.deny).toContain('Its result came in short of what was promised and Dan has not answered.')
  expect(unkept.deny).toContain('It deletes 1 file the picked version did not list among the files it deletes (src/legacy/query.ts). The bigger is better guard could not keep, read or word the question about it for offer o1 (the store could not be written), so its merge is held, and the question is worded again at the next merge')
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ why: ['short-unanswered', 'question-unread'] })
  expect(of(w.events(), 'merge-hold-unasked')).toMatchObject([{ offer: 'o1' }])
  expect(w.drawn.at(-1)).toMatchObject({ reason: expect.stringContaining('This merge of pull request #34 is held') })
  expect(w.reached.filter(t => t === 'Bash')).toEqual([])
  expect(w.kept('owed:').map(o => o.id)).toEqual(['t1'])
  // Once the store writes, the question is kept and the merge stays held for both.
  w.tctl.writesLeft = undefined
  const held = await merge($, w)
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ why: ['short-unanswered', 'removal-unanswered'] })
  const id = questionIn((held.deny ?? '').split('It deletes 1 file')[1])
  const good = w.store[`owed:${id}`] as { parts: object }
  // What the store holds as the question no longer reads.
  w.store[`owed:${id}`] = { ...good, v: 99 }
  expect((await merge($, w)).deny).toContain('The bigger is better guard could not keep, read or word the question about it for offer o1')
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ why: ['short-unanswered', 'question-unread'] })
  // Its parts are no question the constructor of this version words.
  w.store[`owed:${id}`] = { ...good, parts: { ...good.parts, header: 'Removal of files' } }
  const unworded = await merge($, w)
  expect(unworded.deny).toContain('The question cannot be worded')
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ why: ['short-unanswered', 'question-unread'] })
  expect(w.reached.filter(t => t === 'Bash')).toEqual([])
  // A result that is met is held for the deletion alone.
  w.store[`owed:${id}`] = good
  await result($, ONE_TEN, 't7')
  const met = await merge($, w)
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ why: ['removal-unanswered'] })
  const alone = questionIn(met.deny)
  w.store[`owed:${alone}`] = { ...(w.store[`owed:${alone}`] as object), v: 99 }
  expect((await merge($, w)).deny).toContain('The bigger is better guard could not keep, read or word the question about it for offer o1')
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ why: ['question-unread'] })
  expect(w.drawn.at(-1)).toMatchObject({
    reason: `This merge of pull request #34 is held: it deletes 1 file you have not allowed, for ${SHOWN}, and the guard could not keep, read or word the question about it.`,
    safeWay: 'The session tells you what failed, then sends the same merge again.',
  })
  expect(w.reached.filter(t => t === 'Bash')).toEqual([])
  // Still possible: once the pull request deletes no unlisted file, a question that does not read holds nothing, and the failure is said.
  w.tctl.prs['34'] = pr()
  expect(await merge($, w)).toEqual(RAN)
  expect(w.logs.at(-1)).toContain(`${FAILED}read the question about files the pull request for offer o1 no longer deletes`)
  expect(w.logs.at(-1)).toContain('so that question may still stand, and its answer changes nothing')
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
  expect(standing(held.deny)).toEqual([`${NAME}: let it delete 3 files it never said it would remove?`, '', PICKED_ON, '', 'src/report/query.ts', 'src/legacy/Range.ts', 'legacy/range.ts'])
  expect(of(w.decisions(), 'removed')).toMatchObject([{ count: 3, files: ['src/report/query.ts', 'src/legacy/Range.ts', 'legacy/range.ts'], listed: ['src/legacy/query.ts', 'src/legacy/range.ts'], offerFormat: 4 }])
})

test('R25: a sentence under removes that names a file, by its path or by its name, lists no file: its deletion is asked about', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, withPath(SHORT_HUNDRED, 'bigger.removes', ['the old live query in src/legacy/query.ts', 'Range.ts, the date range filter', 'drop the old data.ts loader']))
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr({ files: [deleted('src/legacy/query.ts'), deleted('src/legacy/range.ts'), deleted('src/a.ts')] })
  const held = await merge($, w)
  expect(held.deny).toContain('It deletes 3 files the picked version did not list among the files it deletes (src/legacy/query.ts, src/legacy/range.ts, src/a.ts), and Dan has not answered.')
  expect(standing(held.deny).slice(4)).toEqual(['src/legacy/query.ts', 'src/legacy/range.ts', 'src/a.ts'])
  expect(of(w.decisions(), 'removed')).toMatchObject([{ count: 3, listed: [], offerFormat: 4 }])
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
  const call = await recommended($, held.deny, 'delete', 'Both are replaced.')
  // An offer of that format keeps no subject, so the job is named by its branch and project.
  expect(textOf(call)).toBe(
    removalText(`The bigger version for ${SHOWN}: let it delete 2 files?`, ['src/legacy/query.ts', 'src/legacy/range.ts'], 'Delete them', 'Both are replaced.', [
      'Its offer listed no file by path. It said it removes: the old live query in src/legacy/query.ts; Range.ts, the date range filter.',
    ]),
  )
  expect(labelsOf(call)).toEqual(['Delete them (Recommended)', 'Put them back'])
  expect(w.drawn).toMatchObject([{ reason: `This merge of pull request #34 is held: it deletes 2 files for ${SHOWN}. The bigger version was offered before an offer listed the files it deletes by path, so each is asked about, and you have not answered.` }])
  expect(of(w.decisions(), 'removed')).toMatchObject([{ count: 2, files: ['src/legacy/query.ts', 'src/legacy/range.ts'], listed: [], offerFormat: 1 }])
  // The stored offer is judged as it lies, and never written again under another format.
  expect(JSON.stringify(w.store['offer:o1'])).toBe(before)
  await chose($, w, call, 'Delete them (Recommended)')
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
  expect(standing(held.deny).at(-3)).toBe('Its offer listed no file by path. It said it removes: the live query path; the date range filter beyond 90 days.')
  expect(standing(held.deny).at(-1)).toBe('src/legacy/query.ts')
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

test('Dan choosing Put it back holds the merge while the pull request still deletes the file', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = DELETES
  const told = await chose($, w, await recommended($, (await merge($, w)).deny, 'delete', 'Nothing imports it.'), 'Put it back')
  expect(said(told)).toContain('Dan chose Put it back: restore src/legacy/query.ts on the branch before merging. The guard holds the merge while the pull request still deletes it.')
  const held = await merge($, w)
  expect(held.deny).toContain('Dan chose Put it back, and the pull request still deletes src/legacy/query.ts. Restore it on the branch.')
  expect(w.drawn.at(-1)).toMatchObject({ reason: `This merge of pull request #34 is held: it still deletes 1 file you chose to put back, for ${SHOWN}.`, safeWay: 'The session restores the file on the branch, then sends the same merge again.' })
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ why: ['removal-kept'] })
  w.tctl.prs['34'] = pr()
  expect(await merge($, w)).toEqual(RAN)
})

test('the question about deleted files is worded for several files where the pull request deletes several', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr({ files: [...DELETES.files, { path: 'src/legacy/range.ts', additions: 0, deletions: 30, changeType: 'DELETED' }] })
  const call = await recommended($, (await merge($, w)).deny, 'keep-files', 'The range filter is still imported.')
  expect(textOf(call)).toBe(removalText(`${NAME}: let it delete 2 files it never said it would remove?`, ['src/legacy/query.ts', 'src/legacy/range.ts'], 'Put them back', 'The range filter is still imported.'))
  expect(call.questions[0]?.options).toEqual([
    { label: 'Put them back (Recommended)', description: '' },
    { label: 'Delete them', description: '' },
  ])
  const told = await chose($, w, call, 'Put them back (Recommended)')
  expect(said(told)).toContain('restore src/legacy/query.ts, src/legacy/range.ts on the branch before merging. The guard holds the merge while the pull request still deletes them.')
  expect((await merge($, w)).deny).toContain('Dan chose Put them back, and the pull request still deletes src/legacy/query.ts, src/legacy/range.ts. Restore them on the branch.')
  expect(w.drawn.at(-1)).toMatchObject({ reason: `This merge of pull request #34 is held: it still deletes 2 files you chose to put back, for ${SHOWN}.`, safeWay: 'The session restores the files on the branch, then sends the same merge again.' })
})

test('the deleted file question of the settled design is what the guard draws for its sample, to the character', KIT, async ($, on) => {
  const sample = settledQuestions.questions.removal
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  const files = sample.facts.at(-1) ?? []
  w.tctl.prs['34'] = pr({ changedFiles: files.length, files: files.map(deleted) })
  const call = await recommended($, (await merge($, w)).deny, 'delete', sample.reason)
  expect(textOf(call)).toBe(sample.question)
  expect(sample.question.split('\n\n')).toEqual([sample.sentence, ...sample.facts.map(f => f.join('\n')), `Recommended: ${sample.recommended}. ${sample.reason}`])
  expect(call.questions[0]?.header).toBe(sample.header)
  expect(labelsOf(call)).toEqual([`${sample.recommended} (Recommended)`, ...sample.answers.filter(l => l !== sample.recommended)])
})

test('R8: a pull request deleting fifty unlisted files with long paths asks one question whose every row is in a window 24 rows tall, the list cut and marked, and the settled answers of the design stand', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  const paths = Array.from({ length: 60 }, (_, k) => `src/legacy/reports/quarterly/${'nested-folder/'.repeat(k === 0 ? 6 : 2)}query-loader-${k}.ts`)
  w.tctl.prs['34'] = pr({ changedFiles: 60, files: paths.map(deleted) })
  const held = await merge($, w)
  const call = await recommended($, held.deny, 'keep-files', 'The nightly job still imports three.')
  expect(askFault(call)).toBeUndefined()
  expect(pickerRows(call.questions[0] as never).hidden).toBeLessThanOrEqual(ROWS_ABOVE_QUESTION)
  const lines = textOf(call).split('\n')
  expect(lines[0]).toBe(`${NAME}: let it delete 50 files it never said it would remove?`)
  const list = lines.filter(l => l.startsWith('src/legacy/'))
  expect(list.length).toBeGreaterThan(3)
  expect(lines[lines.indexOf(list.at(-1) ?? '') + 1]).toBe(`(${50 - list.length} more cut)`)
  // The answers are the settled design's, to the character.
  expect(labelsOf(call).map(l => l.replace(' (Recommended)', '')).sort()).toEqual([...settledQuestions.questions.removal.answers].sort())
  expect(of(w.decisions(), 'removed')).toMatchObject([{ count: 50 }])
})

test('a pull request of more files than gh lists is said to be read short, and is not held for what was not read', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr({ changedFiles: 140 })
  expect(await merge($, w)).toEqual(RAN)
  expect(w.logs.at(-1)).toBe(`${FAILED}read every file of pull request 34 before its merge (gh listed 1 of its 140 files), so a deletion among the rest was not checked against the files the picked version lists as deleted; the error is kept in ~/.claude-bigger-is-better/errors.jsonl.`)
})

test('R13: a store that cannot be read passes the merge with a visible line', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  w.ctl.getFails = true
  expect(await merge($, w)).toEqual(RAN)
  w.ctl.getFails = false
  expect(w.logs.some(l => l.startsWith(`${FAILED}judge a merge before it ran (the store could not be read), so the merge was not held`))).toBe(true)
  expect(w.drawn).toEqual([])
  expect((await merge($, w)).deny).toContain('No result is recorded for it.')
})

// ---- A merge the guard cannot place: its command, its pull request or its folder (#4638) ----

/** What mod-kit reads a command as where it may run a merge and its words say nothing of which. */
const UNSURE = { sub: 'pr', act: 'merge', flags: [], positionals: [], named: null, unreadable: true }
const BY_VARIABLE = 'H=~/.claude/hooks/lib/merge-when-ready.sh; bash "$H" 34 --squash'
const NAMING_NONE = 'gh pr merge --squash'
const OPEN_34 = { number: 34, headRefName: BRANCH, closingIssuesReferences: [] }
const OPEN_OTHER = { number: 35, headRefName: '15-other-work', closingIssuesReferences: [] }
const GUARD_HOLDS = 'The bigger is better guard is holding this'
const PLAIN_WORDS =
  "Send it again with what it runs written out in plain words, and with the pull request's number where it merges one (gh pr merge <number>, or the merge helper with the number): the guard then judges that pull request, and a command that merges nothing is not held."
const OPEN_FOR_JOB = `Pull request #34 (${SHOWN}, built under Dan's pick of the bigger version) is open, and its merge is judged before it runs.`
/** Each time the guard looked for a merge's pull request another way, and how that ended. */
const placed = (w: TW) => of(w.events(), 'merge-placed').map(e => Object.fromEntries(['why', 'outcome', 'by', 'pr'].flatMap(k => (e[k] === undefined ? [] : [[k, e[k]]]))))
/** The lists of pull requests the hold asked gh for. The look after a command, which asks for the merged ones of a branch, is not the hold's. */
const lists = (w: TW) => w.counts.gh.filter(a => a[1] === 'pr' && a[2] === 'list' && !a.includes('merged'))
/** The lines that say a merge was let through because the guard could not read which pull request it is of. */
const letThrough = (w: TW) => w.logs.filter(l => l.includes('which pull request a merge command is for') || l.includes('before its merge'))

test('#4638: a merge naming no pull request, where gh reads none from the folder, is judged as the one open pull request gh lists for the branch, exactly as a merge naming it is', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  w.tctl.lists[BRANCH] = [{ number: 34, headRefName: BRANCH }]
  const named = await merge($, w)
  expect(named.deny).toContain('No result is recorded for it.')
  expect((await merge($, w, NAMING_NONE)).deny).toBe(named.deny)
  expect(lists(w).at(-1)).toEqual(['gh', 'pr', 'list', '--head', BRANCH, '--state', 'open', '--json', 'number,headRefName', '--limit', '5'])
  expect(placed(w)).toEqual([{ why: 'pull-unfound', outcome: 'judged', by: 'branch', pr: 34 }])
  expect(of(w.events(), 'merge-hold-unread')).toEqual([])
  await result($, ONE_TEN)
  expect(await merge($, w, NAMING_NONE)).toEqual(RAN)
  expect(of(w.events(), 'merge-passed').at(-1)).toMatchObject({ pr: 34, offers: ['o1'] })
})

test('#4638: a merge naming no pull request is held where gh finds none for the branch of a job under a bigger pick, the hold says what was not found and to name the pull request, and the merge naming it is judged', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr()
  const held = await merge($, w, NAMING_NONE)
  expect(held.deny).toBe(
    `${GUARD_HOLDS} merge. It names no pull request, and gh finds none for the branch ${BRANCH} (no pull requests found; listing the branch's open pull requests: gh lists no open pull request for the branch). ${SHOWN} is a job built under Dan's pick of the bigger version (offer o1), and its merge is judged before it runs. Send the merge again naming the pull request by its number, once it is open: the guard then judges that pull request.`,
  )
  expect(w.drawn.at(-1)).toMatchObject({
    reason: `This merge is held: it names no pull request, and gh finds none for the branch ${BRANCH}, while ${SHOWN} is built under your pick of the bigger version.`,
    safeWay: 'The session sends the merge again naming the pull request by its number.',
  })
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: null, offers: ['o1'], why: ['pull-unfound'] })
  expect(placed(w)).toEqual([{ why: 'pull-unfound', outcome: 'unplaced' }])
  expect(letThrough(w)).toEqual([])
  // The step the hold names gets past it: the result is on record, so the merge naming it runs.
  expect(await merge($, w)).toEqual(RAN)
})

test('#4638: the pull request gh lists for a branch is judged only once it is read as that branch\'s, and the merge is held where it is another branch\'s or more than one is listed', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.lists[BRANCH] = [{ number: 34, headRefName: BRANCH }]
  w.tctl.prs['34'] = pr({ headRefName: '15-other-work' })
  expect((await merge($, w, NAMING_NONE)).deny).toContain(`gh finds none for the branch ${BRANCH} (no pull requests found; reading pull request 34, which gh lists for the branch: it is from the branch 15-other-work).`)
  w.tctl.prs['34'] = pr()
  w.tctl.lists[BRANCH] = [
    { number: 34, headRefName: BRANCH },
    { number: 36, headRefName: BRANCH },
  ]
  expect((await merge($, w, NAMING_NONE)).deny).toContain("(no pull requests found; listing the branch's open pull requests: gh lists 2 open pull requests for the branch).")
  w.tctl.lists[BRANCH] = 'HTTP 502: bad gateway'
  expect((await merge($, w, NAMING_NONE)).deny).toContain("(no pull requests found; listing the branch's open pull requests: HTTP 502: bad gateway).")
  expect(placed(w)).toEqual(Array.from({ length: 3 }, () => ({ why: 'pull-unfound', outcome: 'unplaced' })))
  w.tctl.lists[BRANCH] = [{ number: 34, headRefName: BRANCH }]
  expect(await merge($, w, NAMING_NONE)).toEqual(RAN)
})

test('#4638: a merge naming no pull request, from a branch no job under a bigger pick is kept for, runs where gh finds no pull request for it, unless a job kept for an issue may be what it closes', KIT, async ($, on) => {
  const w = await app($, on)
  w.trees[WT] = onBranch('15-other-work', [15], { gitdir: `${APP}/.git/worktrees/app-wt` })
  await built($, w)
  const there = `( cd ${WT} && exec gh pr merge --squash )`
  w.tctl.pipeline[there] = [{ words: ['gh', 'pr', 'merge', '--squash'], folder: WT }]
  expect(await merge($, w, there)).toEqual(RAN)
  expect(of(w.events(), 'merge-held')).toEqual([])
  expect(placed(w)).toEqual([{ why: 'pull-unfound', outcome: 'cleared' }])
  expect(letThrough(w)).toEqual([])
  // With no pull request to read, the issues it closes are not known.
  expect((await tool($, COVER, { offer: 'o1', issues: [13], path: APP })).deny).toBeUndefined()
  expect((await merge($, w, there)).deny).toContain(
    `gh finds none for the branch 15-other-work (no pull requests found; listing the branch's open pull requests: gh lists no open pull request for the branch). issue 13 in app is a job built under Dan's pick of the bigger version (offer o1), which its pull request may close, and its merge is judged before it runs.`,
  )
})

test('#4638: a command that may run a merge and cannot be read is held where an open pull request is the work of a job under a bigger pick, the hold names it and the plain words that get it judged, and the merge written out is judged', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr()
  w.tctl.helper[BY_VARIABLE] = UNSURE
  w.tctl.lists['*'] = [OPEN_OTHER, OPEN_34]
  const held = await merge($, w, BY_VARIABLE)
  expect(held.deny).toBe(
    `${GUARD_HOLDS} command. It may run a merge, and the guard cannot read which pull request it would merge: what it runs is not in its words (a program or a script named by a variable or a substitution, a shell fed its script, xargs, eval, ssh or an alias). ${OPEN_FOR_JOB} ${PLAIN_WORDS}`,
  )
  expect(w.drawn.at(-1)).toMatchObject({
    reason: `This command is held: the guard cannot read which pull request it may merge, and pull request #34 is open for ${SHOWN}, built under your pick of the bigger version.`,
    safeWay: "The session sends it again with what it runs and the pull request's number written out.",
  })
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: null, offers: ['o1'], why: ['unreadable-command'], pulls: [34] })
  expect(placed(w)).toEqual([{ why: 'unreadable-command', outcome: 'unplaced' }])
  expect(lists(w).at(-1)).toEqual(['gh', 'pr', 'list', '--state', 'open', '--json', 'number,headRefName,closingIssuesReferences', '--limit', '100'])
  expect(letThrough(w)).toEqual([])
  // Written out, the same merge is read and judged: its result is on record, so it runs.
  expect(await merge($, w)).toEqual(RAN)
})

test("#4638: a command that may run a merge and cannot be read runs where no open pull request is a job's, and is held where the open pull requests cannot be listed or one closes an issue a job is kept for", KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.helper[BY_VARIABLE] = UNSURE
  w.tctl.lists['*'] = [OPEN_OTHER]
  expect(await merge($, w, BY_VARIABLE)).toEqual(RAN)
  expect(placed(w)).toEqual([{ why: 'unreadable-command', outcome: 'cleared' }])
  expect(of(w.events(), 'merge-held')).toEqual([])
  expect(letThrough(w)).toEqual([])
  w.tctl.lists['*'] = 'HTTP 502: bad gateway'
  const unlisted = await merge($, w, BY_VARIABLE)
  expect(unlisted.deny).toContain(`It could not list the open pull requests of app to see whether one is a job's (HTTP 502: bad gateway), and ${SHOWN} is a job built under Dan's pick of the bigger version there. ${PLAIN_WORDS}`)
  expect(w.drawn.at(-1)).toMatchObject({ reason: 'This command is held: the guard cannot read which pull request it may merge, and it could not list the open pull requests of app.' })
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: null, offers: ['o1'], why: ['unreadable-command'] })
  // A pull request from another branch that closes an issue the offer covers is the job's too.
  expect((await tool($, COVER, { offer: 'o1', issues: [13], path: APP })).deny).toBeUndefined()
  w.tctl.lists['*'] = [{ ...OPEN_OTHER, closingIssuesReferences: [{ number: 13 }] }]
  expect((await merge($, w, BY_VARIABLE)).deny).toContain("Pull request #35 (issue 13 in app, built under Dan's pick of the bigger version) is open, and its merge is judged before it runs.")
})

/** Commands mod-kit cannot read whose only word merge is inside a file's name, or is git's own merge: nothing in them names a merge of a pull request. */
const NAMING_NO_MERGE = [
  'for t in tests/test-merge-target.sh tests/test-merge-read.sh; do bash "$t"; done',
  'for t in tests/test-merge-when-ready*.sh; do bash "$t"; done',
  'bash "$S" docs/merge-notes.md',
  'cat tests/merge/cases.txt | xargs $TOOL',
  'git merge-base main HEAD; bash "$S"',
  'git merge origin/main && bash "$S"',
]
/** Commands mod-kit cannot read whose words name a merge they could run: gh with pr merge, pr merge behind a program the shell fills in, or the merge helper's file. */
const NAMING_A_MERGE = [
  'G=gh; $G pr merge 34 --squash',
  '$TOOL pr merge 34 --squash',
  'ssh build "gh pr merge 34 --squash"',
  'ACT=merge; gh pr $ACT 34',
  'gh $SUB merge 34',
  '/opt/homebrew/bin/gh pr $ACT 34 --merge',
  'S=merge-when-ready.sh; bash ~/.claude/hooks/lib/$S 34',
  BY_VARIABLE,
]

test("#4638: a command that cannot be read and names no merge it could run, the word being only in a file's name or git's own, is never held: not with a pull request of a job under a bigger pick open, not where the open ones cannot be listed, and not from a folder the guard cannot follow", KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  w.tctl.lists['*'] = [OPEN_OTHER, OPEN_34]
  for (const command of NAMING_NO_MERGE) {
    w.tctl.helper[command] = UNSURE
    expect([command, await merge($, w, command)]).toEqual([command, RAN])
  }
  w.tctl.lists['*'] = 'HTTP 502: bad gateway'
  const loop = NAMING_NO_MERGE[0] ?? ''
  expect(await merge($, w, loop)).toEqual(RAN)
  const elsewhere = `cd "$SOMEWHERE" && ${loop}`
  w.tctl.pipeline[elsewhere] = [{ words: loop.split(' '), folder: null }]
  expect(await merge($, w, elsewhere)).toEqual(RAN)
  // Nothing was held, drawn or looked up for any of them, and each is counted as a command naming no merge.
  expect(of(w.events(), 'merge-held')).toEqual([])
  expect(w.drawn).toEqual([])
  expect(lists(w)).toEqual([])
  expect(placed(w)).toEqual(Array.from({ length: NAMING_NO_MERGE.length + 2 }, () => ({ why: 'unreadable-command', outcome: 'unnamed' })))
  expect(letThrough(w)).toEqual([])
  // The job's own merge, written out, is still judged: no result is recorded for it.
  expect((await merge($, w)).deny).toContain('No result is recorded for it.')
})

test('#4638: a command that cannot be read is still held where its words name a merge it could run: gh with pr or merge beside it, pr merge behind a program the shell fills in, or the merge helper by its file', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  w.tctl.lists['*'] = [OPEN_OTHER, OPEN_34]
  const said = `${GUARD_HOLDS} command. It may run a merge, and the guard cannot read which pull request it would merge: what it runs is not in its words (a program or a script named by a variable or a substitution, a shell fed its script, xargs, eval, ssh or an alias). ${OPEN_FOR_JOB} ${PLAIN_WORDS}`
  for (const command of NAMING_A_MERGE) {
    w.tctl.helper[command] = UNSURE
    expect([command, (await merge($, w, command)).deny]).toEqual([command, said])
  }
  expect(placed(w)).toEqual(NAMING_A_MERGE.map(() => ({ why: 'unreadable-command', outcome: 'unplaced' })))
  // From a folder the guard cannot follow, one that names a merge is held as before.
  const named = NAMING_A_MERGE[0] ?? ''
  const elsewhere = `cd "$SOMEWHERE" && ${named}`
  w.tctl.pipeline[elsewhere] = [{ words: named.split(' '), folder: null }]
  expect((await merge($, w, elsewhere)).deny).toContain('It may run a merge, and the guard cannot read which pull request it would merge')
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: null, why: ['unfollowed-folder'], pulls: [34] })
})

/**
 * A line as mod-kit's pipeline gives it where the commands that only set a value are asked for: one
 * command for each the line runs, each value it sets a command of its own. `unread` is the command
 * of the line mod-kit cannot read.
 */
type Line = { command: string; reads: { words: string[]; env?: string[]; behind?: string[] }[]; unread: string }
const SCRIPT = ['bash', '$S']
/** Lines whose command that cannot be read names no merge itself: another command of the line names one, or the value the line sets names none. */
const BESIDE_A_MERGE: Line[] = [
  { command: 'gh pr merge 34 && bash "$S"', reads: [{ words: ['gh', 'pr', 'merge', '34'] }, { words: SCRIPT }], unread: 'bash $S' },
  { command: 'cat ~/.claude/hooks/lib/merge-when-ready.sh; bash "$S"', reads: [{ words: ['cat', '~/.claude/hooks/lib/merge-when-ready.sh'] }, { words: SCRIPT }], unread: 'bash $S' },
  { command: 'gh pr list; git merge origin/main && bash "$S"', reads: [{ words: ['gh', 'pr', 'list'] }, { words: ['git', 'merge', 'origin/main'] }, { words: SCRIPT }], unread: 'bash $S' },
  { command: 'T=tests/test-merge-target.sh; bash "$T"', reads: [{ words: ['T=tests/test-merge-target.sh'] }, { words: ['bash', '$T'] }], unread: 'bash $T' },
  {
    command: 'for t in tests/test-merge-target.sh tests/test-merge-read.sh; do bash "$t"; done',
    reads: [{ words: ['for', 't', 'in', 'tests/test-merge-target.sh', 'tests/test-merge-read.sh'] }, { words: ['bash', '$t'] }, { words: ['done'] }],
    unread: 'bash $t',
  },
]
/** Lines whose command that cannot be read is filled in from a value the line itself sets (by a setting, a declaration or a loop's list), or a setting it is run with, that names a merge it could run. */
const SET_BY_THE_LINE: Line[] = [
  { command: BY_VARIABLE, reads: [{ words: ['H=~/.claude/hooks/lib/merge-when-ready.sh'] }, { words: ['bash', '$H', '34', '--squash'] }], unread: 'bash $H 34 --squash' },
  { command: 'S=merge-when-ready.sh; bash ~/.claude/hooks/lib/$S 34', reads: [{ words: ['S=merge-when-ready.sh'] }, { words: ['bash', '~/.claude/hooks/lib/$S', '34'] }], unread: 'bash ~/.claude/hooks/lib/$S 34' },
  { command: 'G=gh; $G pr merge 34 --squash', reads: [{ words: ['G=gh'] }, { words: ['$G', 'pr', 'merge', '34', '--squash'] }], unread: '$G pr merge 34 --squash' },
  { command: 'ACT=merge; $TOOL pr $ACT 34', reads: [{ words: ['ACT=merge'] }, { words: ['$TOOL', 'pr', '$ACT', '34'] }], unread: '$TOOL pr $ACT 34' },
  {
    command: `H=~/.claude/hooks/lib/merge-when-ready.sh bash -c 'bash "$H" 34'`,
    reads: [{ words: ['bash', '$H', '34'], env: ['H=~/.claude/hooks/lib/merge-when-ready.sh'], behind: ['bash'] }],
    unread: 'bash $H 34',
  },
  { command: 'export H=~/.claude/hooks/lib/merge-when-ready.sh; bash "$H" 34', reads: [{ words: ['export', 'H=~/.claude/hooks/lib/merge-when-ready.sh'] }, { words: ['bash', '$H', '34'] }], unread: 'bash $H 34' },
  { command: 'for c in "gh pr merge 34" "gh pr merge 35"; do $c; done', reads: [{ words: ['for', 'c', 'in', 'gh pr merge 34', 'gh pr merge 35'] }, { words: ['$c'] }, { words: ['done'] }], unread: '$c' },
]
const lineRead = (w: TW, line: Line) => {
  w.tctl.pipeline[line.command] = line.reads
  w.tctl.helper[line.unread] = UNSURE
}

test('#4784: a command that cannot be read is judged by its own words, never by those of another command of the line: beside a merge the guard reads, a command reading the merge helper, or git\'s own merge, it is not held, and the merge beside it is judged', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr()
  w.tctl.lists['*'] = [OPEN_OTHER, OPEN_34]
  for (const line of BESIDE_A_MERGE) {
    lineRead(w, line)
    expect([line.command, await merge($, w, line.command)]).toEqual([line.command, RAN])
  }
  expect(of(w.events(), 'merge-held')).toEqual([])
  expect(w.drawn).toEqual([])
  expect(lists(w)).toEqual([])
  expect(placed(w)).toEqual(BESIDE_A_MERGE.map(() => ({ why: 'unreadable-command', outcome: 'unnamed' })))
  expect(letThrough(w)).toEqual([])
})

test('#4784: the merge beside a command that cannot be read is still judged: with no result on record it is held as the merge of its pull request, and nothing is said of the command beside it', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  w.tctl.lists['*'] = [OPEN_OTHER, OPEN_34]
  const [beside] = BESIDE_A_MERGE as [Line]
  lineRead(w, beside)
  const held = await merge($, w, beside.command)
  expect(held.deny).toBe((await merge($, w)).deny)
  expect(held.deny).toContain('No result is recorded for it.')
  expect(placed(w)).toEqual([{ why: 'unreadable-command', outcome: 'unnamed' }])
})

test('#4784: a command that cannot be read is still held where a value the line itself sets, or a setting it is run with, names the merge it could run, and a command that only sets a value is read as no merge of its own', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr()
  w.tctl.lists['*'] = [OPEN_OTHER, OPEN_34]
  const said = `${GUARD_HOLDS} command. It may run a merge, and the guard cannot read which pull request it would merge: what it runs is not in its words (a program or a script named by a variable or a substitution, a shell fed its script, xargs, eval, ssh or an alias). ${OPEN_FOR_JOB} ${PLAIN_WORDS}`
  for (const line of SET_BY_THE_LINE) {
    lineRead(w, line)
    expect([line.command, (await merge($, w, line.command)).deny]).toEqual([line.command, said])
  }
  expect(placed(w)).toEqual(SET_BY_THE_LINE.map(() => ({ why: 'unreadable-command', outcome: 'unplaced' })))
})

test('#4784: with a copy of mod-kit that leaves out the commands that only set a value and says nothing, a command that cannot be read is judged by the whole line as before, so it errs toward holding', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr()
  w.tctl.lists['*'] = [OPEN_OTHER, OPEN_34]
  w.tctl.setsLeftOut = true
  const [byVariable] = SET_BY_THE_LINE as [Line]
  const [beside] = BESIDE_A_MERGE as [Line]
  for (const line of [byVariable, beside]) {
    lineRead(w, line)
    expect([line.command, (await merge($, w, line.command)).deny]).toEqual([line.command, expect.stringContaining('It may run a merge, and the guard cannot read which pull request it would merge')])
  }
  expect(placed(w)).toEqual([byVariable, beside].map(() => ({ why: 'unreadable-command', outcome: 'unplaced' })))
})

test('#4638: a merge whose pull request is a word the shell fills in is held as one the guard cannot read, and runs where no open pull request is a job\'s', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  w.tctl.lists['*'] = [OPEN_34]
  const filled = 'gh pr merge $PR --squash'
  expect((await merge($, w, filled)).deny).toBe(`${GUARD_HOLDS} merge. The guard cannot read which pull request it is of: the pull request it names, $PR, is filled in by the shell. ${OPEN_FOR_JOB} ${PLAIN_WORDS}`)
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: null, why: ['unreadable-command'], pulls: [34] })
  w.tctl.lists['*'] = []
  expect(await merge($, w, filled)).toEqual(RAN)
  expect(letThrough(w)).toEqual([])
})

test('#4638: a merge naming a repository the guard cannot read is judged as one of the repository it runs in, exactly as a merge naming none is', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  const named = await merge($, w)
  const elsewhere = 'gh pr merge 34 --squash --repo "$REPO"'
  w.tctl.helper[elsewhere] = { sub: 'pr', act: 'merge', flags: [], positionals: ['34'], named: null, unreadable: false }
  expect((await merge($, w, elsewhere)).deny).toBe(named.deny)
  expect(of(w.events(), 'merge-hold-unread')).toEqual([])
})

test("#4638: a merge in a folder the guard cannot follow is held where it names no pull request and one is open for a job under a bigger pick, runs where the one it names is no job's, and is held where that one cannot be read", KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr()
  const none = '( cd "$SOMEWHERE" && exec gh pr merge --squash )'
  w.tctl.pipeline[none] = [{ words: ['gh', 'pr', 'merge', '--squash'], folder: null }]
  w.tctl.lists['*'] = [OPEN_34]
  const held = await merge($, w, none)
  expect(held.deny).toBe(
    `${GUARD_HOLDS} merge. The guard cannot read which pull request it is of: the folder it runs in cannot be followed (a cd to a place only the shell knows), and it names no pull request. ${OPEN_FOR_JOB} Send it again from a folder written out in plain words, or naming the repository and the pull request (gh pr merge <number> --repo <owner>/<name>): the guard then judges that pull request.`,
  )
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: null, offers: ['o1'], why: ['unfollowed-folder'], pulls: [34] })
  w.tctl.lists['*'] = []
  expect(await merge($, w, none)).toEqual(RAN)
  // A pull request it names that is in no repository a job is kept for is not the guard's to hold.
  const other = '( cd "$SOMEWHERE" && exec gh pr merge 77 --squash )'
  w.tctl.pipeline[other] = [{ words: ['gh', 'pr', 'merge', '77', '--squash'], folder: null }]
  expect(await merge($, w, other)).toEqual(RAN)
  expect(placed(w).at(-1)).toEqual({ why: 'unfollowed-folder', outcome: 'cleared' })
  expect(letThrough(w)).toEqual([])
  // One gh cannot read there is not known to be another repository's.
  w.tctl.prs['77'] = 'HTTP 502: bad gateway'
  expect((await merge($, w, other)).deny).toBe(
    `${GUARD_HOLDS} merge. The guard cannot follow the folder it runs in (a cd to a place only the shell knows), so it cannot tell which repository pull request 77 is in, and it could not read that pull request in app (HTTP 502: bad gateway), where ${SHOWN} is a job built under Dan's pick of the bigger version. Send it again from a folder written out in plain words, or naming the repository and the pull request (gh pr merge <number> --repo <owner>/<name>): the guard then judges that pull request.`,
  )
  // From the session's own folder, written out, the job's merge is read and judged.
  expect(await merge($, w)).toEqual(RAN)
})

test('#4638: a merge naming a pull request GitHub does not give the guard is held, never let through with a line, the hold says what gh said and to send the same merge again, and the same merge is judged once GitHub answers', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = 'HTTP 502: bad gateway'
  const held = await merge($, w)
  expect(held.deny).toBe(
    `${GUARD_HOLDS} merge. It names pull request 34, and GitHub did not give the guard that pull request (HTTP 502: bad gateway), so the guard cannot judge the merge before it runs. ${SHOWN} is a job built under Dan's pick of the bigger version (offer o1) in the same repository. Send the same merge again: the guard reads the pull request again and judges it. Where the same reason comes back, tell Dan what GitHub said.`,
  )
  expect(w.drawn.at(-1)).toMatchObject({
    reason: `This merge is held: GitHub did not give the guard pull request 34 (HTTP 502: bad gateway), while ${SHOWN} is built under your pick of the bigger version in the same repository.`,
    safeWay: 'The session sends the same merge again.',
  })
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: null, named: '34', offers: ['o1'], why: ['pull-unread'], error: 'HTTP 502: bad gateway' })
  expect(of(w.events(), 'merge-hold-unread')).toEqual([])
  expect(letThrough(w)).toEqual([])
  // The step the hold names gets past it: once GitHub answers, the same merge is judged as any named one.
  w.tctl.prs['34'] = pr()
  expect((await merge($, w)).deny).toContain('No result is recorded for it.')
  await result($, ONE_TEN)
  expect(await merge($, w)).toEqual(RAN)
  expect(of(w.events(), 'merge-passed').at(-1)).toMatchObject({ pr: 34, offers: ['o1'] })
  // A number GitHub says is no pull request of the repository is an answer, and merges nothing there.
  w.tctl.prs['99'] = 'GraphQL: Could not resolve to a PullRequest with the number of 99. (repository.pullRequest)'
  expect(await merge($, w, 'gh pr merge 99 --squash')).toEqual(RAN)
  expect(of(w.events(), 'merge-hold-unread').at(-1)).toMatchObject({ why: 'gh-failed', pr: '99' })
  // Where all the guard keeps for the repository is a record it cannot read, the hold says that, and no line says a merge was let through.
  const key = passKeyOf(w, SUBJECT)
  w.store[key] = { ...(w.store[key] as Record<string, unknown>), v: 9 }
  w.tctl.prs['34'] = 'HTTP 502: bad gateway'
  w.logs.length = 0
  expect((await merge($, w)).deny).toBe(
    `${GUARD_HOLDS} merge. It names pull request 34, and GitHub did not give the guard that pull request (HTTP 502: bad gateway), so the guard cannot judge the merge before it runs. The guard keeps a record it cannot read in the same repository. Send the same merge again: the guard reads the pull request again and judges it. Where the same reason comes back, tell Dan what GitHub said.`,
  )
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: null, named: '34', offers: [], why: ['pull-unread'] })
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
})

// ---- A merge the guard cannot place, with only a bigger pick nothing names at stake (#4700) ----

const PICK_STAKED = "this session holds Dan's pick of the bigger version of making the report page faster (offer o1) with no claim and no dispatch under it"
const PICK_CARD = 'your pick of the bigger version of making the report page faster (offer o1) has no job claimed under it'
const NOT_IN_WORDS = 'what it runs is not in its words (a program or a script named by a variable or a substitution, a shell fed its script, xargs, eval, ssh or an alias)'
const FOLDER_ONLY = 'Send it again from a folder written out in plain words, naming the pull request by its number: the guard then judges that pull request.'

test('#4700: a merge naming a pull request GitHub does not give the guard is held where all that is at stake is a bigger pick nothing names, and one GitHub says is no pull request runs with a line', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED)
  w.tctl.prs['34'] = 'HTTP 502: bad gateway'
  expect((await merge($, w)).deny).toBe(
    `${GUARD_HOLDS} merge. It names pull request 34, and GitHub did not give the guard that pull request (HTTP 502: bad gateway), so the guard cannot judge the merge before it runs. It may be built under no pass, and ${PICK_STAKED}. Send the same merge again: the guard reads the pull request again and judges it. Where the same reason comes back, tell Dan what GitHub said.`,
  )
  expect(w.drawn.at(-1)).toMatchObject({ reason: `This merge is held: GitHub did not give the guard pull request 34 (HTTP 502: bad gateway), while ${PICK_CARD}.`, safeWay: 'The session sends the same merge again.' })
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: null, named: '34', offers: ['o1'], why: ['pull-unread'] })
  w.tctl.prs['99'] = 'GraphQL: Could not resolve to a PullRequest with the number of 99. (repository.pullRequest)'
  expect(await merge($, w, 'gh pr merge 99 --squash')).toEqual(RAN)
  expect(of(w.events(), 'merge-hold-unread').at(-1)).toMatchObject({ why: 'gh-failed', pr: '99' })
  // Once GitHub answers, the same merge is judged, and held for the pick.
  w.tctl.prs['34'] = pr()
  expect((await merge($, w)).deny).toBe(HELD_UNCLAIMED)
})

test('#4700: a merge naming no pull request, where gh finds none for a branch under no pass, is held while this session holds a bigger pick nothing names, and runs once the branch has a pass', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED)
  expect((await merge($, w, NAMING_NONE)).deny).toBe(
    `${GUARD_HOLDS} merge. It names no pull request, and gh finds none for the branch ${BRANCH} (no pull requests found; listing the branch's open pull requests: gh lists no open pull request for the branch). No pass is on record for that branch while ${PICK_STAKED}, and its merge is judged before it runs. Send the merge again naming the pull request by its number, once it is open: the guard then judges that pull request.`,
  )
  expect(w.drawn.at(-1)).toMatchObject({ reason: `This merge is held: it names no pull request, and gh finds none for the branch ${BRANCH}, while ${PICK_CARD}.` })
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: null, offers: ['o1'], why: ['pull-unfound'] })
  expect(placed(w)).toEqual([{ why: 'pull-unfound', outcome: 'unplaced' }])
  // The one open pull request gh lists for the branch is judged as a named one is.
  w.tctl.prs['34'] = pr()
  w.tctl.lists[BRANCH] = [OPEN_34]
  expect((await merge($, w, NAMING_NONE)).deny).toBe(HELD_UNCLAIMED)
  w.tctl.lists[BRANCH] = []
  expect((await tool($, EXEMPT, { reason: 'small mechanical edit', why: 'renaming one helper in two files', kindOfWork: 'upkeep', whatItIsFor: 'config and tooling', path: FILE })).deny).toBeUndefined()
  expect(await merge($, w, NAMING_NONE)).toEqual(RAN)
  expect(placed(w).at(-1)).toEqual({ why: 'pull-unfound', outcome: 'cleared' })
})

test('#4700: a command that may run a merge and cannot be read is held where an open pull request is under no pass while this session holds a bigger pick nothing names, and where the open ones cannot be listed, and runs where each open one has a pass', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED)
  w.tctl.helper[BY_VARIABLE] = UNSURE
  w.tctl.lists['*'] = [OPEN_OTHER, OPEN_34]
  expect((await merge($, w, BY_VARIABLE)).deny).toBe(
    `${GUARD_HOLDS} command. It may run a merge, and the guard cannot read which pull request it would merge: ${NOT_IN_WORDS}. Pull requests #35 (15-other-work in app, under no pass), #34 (${SHOWN}, under no pass) are open, and the merge of each is judged before it runs. A merge of one under no pass is held while ${PICK_STAKED}. ${PLAIN_WORDS}`,
  )
  expect(w.drawn.at(-1)).toMatchObject({ reason: `This command is held: the guard cannot read which pull request it may merge, and pull request #35 is open for 15-other-work in app, under no pass, while ${PICK_CARD}.` })
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: null, offers: ['o1'], why: ['unreadable-command'], pulls: [35, 34] })
  w.tctl.lists['*'] = 'HTTP 502: bad gateway'
  expect((await merge($, w, BY_VARIABLE)).deny).toContain(`It could not list the open pull requests of app to see whether one is a job's (HTTP 502: bad gateway), and ${PICK_STAKED}. ${PLAIN_WORDS}`)
  // One that names no merge it could run is still not held.
  const loop = NAMING_NO_MERGE[0] ?? ''
  w.tctl.helper[loop] = UNSURE
  expect(await merge($, w, loop)).toEqual(RAN)
  expect(placed(w).at(-1)).toEqual({ why: 'unreadable-command', outcome: 'unnamed' })
  // Each open pull request has a pass: nothing the command could merge is held for the pick.
  expect((await tool($, EXEMPT, { reason: 'small mechanical edit', why: 'renaming one helper in two files', kindOfWork: 'upkeep', whatItIsFor: 'config and tooling', path: FILE })).deny).toBeUndefined()
  w.tctl.lists['*'] = [OPEN_34]
  expect(await merge($, w, BY_VARIABLE)).toEqual(RAN)
  expect(placed(w).at(-1)).toEqual({ why: 'unreadable-command', outcome: 'cleared' })
})

test('#4700: a merge in a folder the guard cannot follow is held while this session holds a bigger pick nothing names, since the pick names no repository to look in, and the hold names the one step that gets it judged', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED)
  w.tctl.prs['34'] = pr()
  const none = '( cd "$SOMEWHERE" && exec gh pr merge --squash )'
  w.tctl.pipeline[none] = [{ words: ['gh', 'pr', 'merge', '--squash'], folder: null }]
  expect((await merge($, w, none)).deny).toBe(
    `${GUARD_HOLDS} merge. The guard cannot read which pull request it is of: the folder it runs in cannot be followed (a cd to a place only the shell knows), and it names no pull request. It may be of a pull request under no pass in any repository, and ${PICK_STAKED}. ${FOLDER_ONLY}`,
  )
  expect(w.drawn.at(-1)).toMatchObject({ reason: `This merge is held: the guard cannot read which pull request it is of, while ${PICK_CARD}.`, safeWay: 'The session sends it again from a folder written out, naming the pull request.' })
  const named = '( cd "$SOMEWHERE" && exec gh pr merge 34 --squash --repo acme/app )'
  w.tctl.pipeline[named] = [{ words: ['gh', 'pr', 'merge', '34', '--squash', '--repo', 'acme/app'], folder: null }]
  expect((await merge($, w, named)).deny).toBe(
    `${GUARD_HOLDS} merge. The guard cannot follow the folder it runs in (a cd to a place only the shell knows), so it cannot tell which repository pull request 34 is in or whether it is built under a pass, and ${PICK_STAKED}. ${FOLDER_ONLY}`,
  )
  expect(of(w.events(), 'merge-held').map(l => [l.pr, l.offers, l.why])).toEqual([
    [null, ['o1'], ['unfollowed-folder']],
    [null, ['o1'], ['unfollowed-folder']],
  ])
  expect(placed(w)).toEqual([
    { why: 'unfollowed-folder', outcome: 'unplaced' },
    { why: 'unfollowed-folder', outcome: 'unplaced' },
  ])
  // From the session's own folder, written out, the merge is read and judged.
  expect((await merge($, w)).deny).toBe(HELD_UNCLAIMED)
})

test('#4700: a merge in a folder the guard cannot follow is held for a bigger pick nothing names though a repository a job is kept for has a pull request of its number, merged or open under a pass, and a job that owes a result holds it alone, in its own words', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await answered($, w, 'o2', { ...HUNDRED, subject: 'keeping the export from timing out' })
  const other = '( cd "$SOMEWHERE" && exec gh pr merge 77 --squash )'
  w.tctl.pipeline[other] = [{ words: ['gh', 'pr', 'merge', '77', '--squash'], folder: null }]
  // Open in app on the branch of a job that owes its result: that job's hold stands, and the pick adds none.
  w.tctl.prs['77'] = pr({ number: 77 })
  const owed = await merge($, w, other)
  expect(owed.deny).toContain('(offer o1). No result is recorded for it.')
  expect(owed.deny).not.toContain('offer o2')
  await result($, ONE_TEN)
  const held = `${GUARD_HOLDS} merge. The guard cannot follow the folder it runs in (a cd to a place only the shell knows), so it cannot tell which repository pull request 77 is in or whether it is built under a pass, and this session holds Dan's pick of the bigger version of keeping the export from timing out (offer o2) with no claim and no dispatch under it. ${FOLDER_ONLY}`
  // Open there under a pass, its result recorded: pull request 77 of another repository may be under none.
  expect((await merge($, w, other)).deny).toBe(held)
  // Merged there long ago.
  w.tctl.prs['77'] = pr({ number: 77, state: 'MERGED', headRefName: 'old-work' })
  expect((await merge($, w, other)).deny).toBe(held)
  // No pull request 77 there.
  delete w.tctl.prs['77']
  expect((await merge($, w, other)).deny).toBe(held)
  expect(
    of(w.events(), 'merge-held')
      .slice(1)
      .map(l => [l.pr, l.offers, l.why]),
  ).toEqual([
    [null, ['o2'], ['unfollowed-folder']],
    [null, ['o2'], ['unfollowed-folder']],
    [null, ['o2'], ['unfollowed-folder']],
  ])
  expect(placed(w).slice(1)).toEqual([
    { why: 'unfollowed-folder', outcome: 'unplaced', pr: 77 },
    { why: 'unfollowed-folder', outcome: 'unplaced', pr: 77 },
    { why: 'unfollowed-folder', outcome: 'unplaced' },
  ])
  // Naming the repository the job is kept for places the merge: pull request 77 is judged there, for the pick as well.
  const inApp = '( cd "$SOMEWHERE" && exec gh pr merge 77 --squash --repo sam/app )'
  w.tctl.pipeline[inApp] = [{ words: ['gh', 'pr', 'merge', '77', '--squash', '--repo', 'sam/app'], folder: null }]
  w.tctl.prs['77'] = pr({ number: 77, headRefName: 'other-work' })
  expect((await merge($, w, inApp)).deny).toContain(`${NO_PASS}, and this session holds Dan's pick of the bigger version of keeping the export from timing out (offer o2, picked just now) with no claim and no dispatch under it`)
  w.tctl.prs['77'] = pr({ number: 77 })
  expect(await merge($, w, inApp)).toEqual(RAN)
  expect(placed(w).at(-1)).toEqual({ why: 'unfollowed-folder', outcome: 'judged', pr: 77 })
  // From the session's own folder, written out, pull request 77 is judged in app, where it is under a pass.
  expect(await merge($, w, 'gh pr merge 77 --squash')).toEqual(RAN)
})

test('#4700: six bigger picks nothing names are said as the newest five, each by its job, its offer and how long ago it was picked, then a count of the rest, and the event names all six', KIT, async ($, on) => {
  const w = await app($, on)
  for (const id of ['o1', 'o2', 'o3', 'o4', 'o5']) {
    await answered($, w, id, HUNDRED)
    await w.clock.advance(HOUR)
  }
  await answered($, w, 'o6', { ...HUNDRED, subject: 'keeping the export from timing out' })
  w.tctl.prs['34'] = pr()
  const faster = 'of the bigger version of making the report page faster'
  expect((await merge($, w)).deny).toBe(
    `The bigger is better guard is holding this merge of pull request #34 (${SHOWN}): ${NO_PASS}, and this session holds Dan's picks of the bigger version of keeping the export from timing out (offer o6, picked just now), and ${faster} (offer o5, picked 1 hour ago), and ${faster} (offer o4, picked 2 hours ago), and ${faster} (offer o3, picked 3 hours ago), and ${faster} (offer o2, picked 4 hours ago), and 1 more, with no claim and no dispatch under any of them, so a result for any of them would be refused. If this pull request is one of those jobs, ${CLAIM_IT('its offer')} Then send the same merge again.`,
  )
  expect(w.drawn.at(-1)).toMatchObject({
    reason: `This merge of pull request #34 is held: nothing on record says which version ${SHOWN} builds, and 6 of your picks of a bigger version have no job claimed under them, the newest of keeping the export from timing out (offer o6).`,
  })
  expect(of(w.events(), 'merge-held')).toMatchObject([{ pr: 34, offers: ['o6', 'o5', 'o4', 'o3', 'o2', 'o1'], why: ['unclaimed-pick'] }])
})

test("#4700: a stored offer that does not read is said as the guard's own failure where it may be this session's, the merge is still held for the pick that reads, and a store that cannot be read passes the merge with a line", KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED)
  await answered($, w, 'o2', HUNDRED)
  w.store['offer:o2'] = { ...(w.store['offer:o2'] as object), state: 'mislaid' }
  w.tctl.prs['34'] = pr()
  w.logs.length = 0
  expect((await merge($, w)).deny).toBe(HELD_UNCLAIMED)
  const unread = w.logs.filter(l => l.startsWith(`${FAILED}read 1 of the offers it keeps before a merge (`))
  expect(unread.length).toBe(1)
  expect(unread[0]).toContain('so a merge was not held for a bigger pick one of them may hold with no claim under it')
  // One another session's answer is kept in is not this session's to be held for, and is not said here.
  const o2 = w.store['offer:o2'] as { picked: object }
  w.store['offer:o2'] = { ...o2, picked: { ...o2.picked, session: 'another-session' } }
  w.logs.length = 0
  expect((await merge($, w)).deny).toBe(HELD_UNCLAIMED)
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
  w.ctl.getFails = true
  expect(await merge($, w)).toEqual(RAN)
  w.ctl.getFails = false
  expect(w.logs.some(l => l.startsWith(`${FAILED}judge a merge before it ran (the store could not be read), so the merge was not held`))).toBe(true)
})

// ---- A command held for a record that does not read (#4784) ----

test('#4784: a command that cannot be read, held for a pass the guard cannot read, is not also said to have gone unheld for it', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  const key = passKeyOf(w, SUBJECT)
  w.store[key] = { ...(w.store[key] as Record<string, unknown>), v: 9 }
  w.tctl.helper[BY_VARIABLE] = UNSURE
  w.tctl.lists['*'] = [OPEN_34]
  w.logs.length = 0
  expect((await merge($, w, BY_VARIABLE)).deny).toContain(`Pull request #34 (${SHOWN}, kept under a record the guard cannot read) is open`)
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
  // Where the open pull requests cannot be listed, the hold is for every record kept for the repository.
  w.tctl.lists['*'] = 'HTTP 502: bad gateway'
  expect((await merge($, w, BY_VARIABLE)).deny).toContain('it keeps a record there that it cannot read')
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
  // A record no open pull request is kept for is still said: the command is held for none of it.
  w.tctl.lists['*'] = [OPEN_OTHER]
  expect(await merge($, w, BY_VARIABLE)).toEqual(RAN)
  expect(w.logs.filter(l => l.startsWith(`${FAILED}read 1 of the passes it keeps before a merge`)).length).toBe(1)
})

// ---- A record of a job in the merge that cannot be read (#4600) ----

const ERRORS_FILE = '~/.claude-bigger-is-better/errors.jsonl'
// What a hold says where a newer guard wrote the record, and what the card says the safe way is.
const PULL_FIRST = "A newer version of the guard wrote it, which this session's guard cannot read. Pull the config (claude-sync pull) and start a new session: its guard reads it."
const PULL_SAFE = 'A new session, started once the config is pulled, sends the same merge.'
const CLAIM_SAFE = 'The session claims the work again under your pick, then sends the same merge again.'
const HELD_JOB = `The bigger is better guard is holding this merge of pull request #34 (${SHOWN}), a job built under Dan's pick of the bigger version (offer o1). `
const HELD_UNREAD = HELD_JOB.replace("Dan's pick", 'the pick on record')
const HELD_RECORD = `The bigger is better guard is holding this merge of pull request #34 (${SHOWN}): `
const unreadResult = (why: string) => `${FAILED}read the result of offer o1, kept in its store as result:o1 (${why}), so its merge is held; the error is kept in ${ERRORS_FILE}. `
/** The key the store keeps the pass of `subject` under. */
const passKeyOf = (w: TW, subject: string): string => {
  const key = Object.keys(w.store).find(k => k.startsWith('pass:') && (w.store[k] as Record<string, unknown>).subject === subject)
  if (key === undefined) throw new Error(`no pass is kept for ${subject}`)
  return key
}

test('#4600: a result of a job in the merge that no longer reads holds the merge, naming the stored record and why, and a new result is recorded over it once the shape of what the store held is kept in the errors file', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  expect((await result($, ONE_TEN)).deny).toBeUndefined()
  expect(await merge($, w)).toEqual(RAN)
  const broken = { ...(w.store['result:o1'] as object), label: 'garbage' }
  w.store['result:o1'] = broken
  const held = await merge($, w)
  expect(held.deny).toContain(
    `${HELD_JOB}${unreadResult('its label is none a result has')}Record the result again with ${RESULT}: it is written over what the store holds, whose shape is kept in the errors file first, with none of its text. Then send the same merge again.`,
  )
  expect(w.reached.filter(t => t === 'Bash')).toHaveLength(1)
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: 34, offers: ['o1'], why: ['result-unread'] })
  expect(of(w.events(), 'merge-hold-unread')).toEqual([])
  expect(w.drawn.at(-1)).toMatchObject({
    toolUseId: 'c1',
    reason: `This merge of pull request #34 is held: the guard cannot read the result it keeps for ${SHOWN}.`,
    safeWay: 'The session records the result again, then sends the same merge again.',
  })
  // Where the errors file does not take what the store held, nothing is written over it.
  w.ctl.appendFails = ['errors.jsonl']
  expect((await result($, ONE_TEN, 't2')).deny).toContain(`${FAILED}keep the shape of what the store held as the result of offer o1 before a new result is written over it (`)
  expect(w.store['result:o1']).toEqual(broken)
  expect((await merge($, w)).deny).toContain('kept in its store as result:o1')
  w.ctl.appendFails = []
  const again = await result($, ONE_TEN, 't3')
  expect(again.deny).toBeUndefined()
  expect(said(again)).toContain(`What the store held as its result before did not read as one (its label is none a result has) and was written over: its shape is kept in ${ERRORS_FILE}, and none of its text.`)
  expect(w.errors().filter(l => l.shape !== undefined)).toMatchObject([
    { kind: 'error', doing: 'read what the store held as the result of offer o1, its shape kept here before a new result is written over it', error: 'its label is none a result has', shape: { v: 1, offer: 'string of 2', label: 'string of 7', verdict: 'string of 3' } },
  ])
  expect(w.errors().filter(l => 'replaced' in l)).toEqual([])
  expect(JSON.stringify(w.errors())).not.toContain('garbage')
  expect(w.store['result:o1']).toMatchObject({ v: 1, offer: 'o1', label: 'measured', verdict: 'met' })
  expect(await merge($, w)).toEqual(RAN)
})

test('#4600: a result stored under a newer format holds the merge and says to pull the config and start a new session, the result tool leaves it as it is, and a result is still stored under format 1', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  expect((await result($, ONE_TEN)).deny).toBeUndefined()
  expect(RESULT_FORMAT).toBe(1)
  expect(w.store['result:o1']).toMatchObject({ v: 1 })
  const newer = { ...(w.store['result:o1'] as object), v: 2 }
  w.store['result:o1'] = newer
  const held = await merge($, w)
  expect(held.deny).toContain(`${HELD_JOB}${unreadResult('it was written under format 2, and this version of the guard reads only format 1')}${PULL_FIRST} Then send the same merge again.`)
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: 34, offers: ['o1'], why: ['result-unread'] })
  expect(w.drawn.at(-1)).toMatchObject({ reason: `This merge of pull request #34 is held: the guard cannot read the result it keeps for ${SHOWN}.`, safeWay: PULL_SAFE })
  const refused = await result($, ONE_TEN, 't2')
  expect(refused.deny).toBe(
    `What the store holds as the result of offer o1 is not written over: it was written under format 2, and this version of the guard reads only format 1. Nothing was recorded. ${PULL_FIRST} Record the result there.`,
  )
  expect(of(w.events(), 'result-refused').at(-1)).toMatchObject({ why: 'newer-format', offer: 'o1' })
  expect(w.store['result:o1']).toEqual(newer)
  expect(w.errors().filter(l => l.shape !== undefined || l.replaced !== undefined)).toEqual([])
})

test("#4600: a store that fails the read of one job's result holds that merge and asks for it again, and a store that cannot be read at all still passes the merge with a line", KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  expect((await result($, ONE_TEN)).deny).toBeUndefined()
  w.tctl.faultsOn = 'result:'
  w.tctl.readsLeft = 0
  const held = await merge($, w)
  expect(held.deny).toContain(`${HELD_JOB}${unreadResult('the store could not be read')}If the same merge is held for this again, tell Dan so in one line. Then send the same merge again.`)
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: 34, offers: ['o1'], why: ['result-unread'] })
  expect(w.drawn.at(-1)).toMatchObject({ safeWay: 'The session sends the same merge again.' })
  w.tctl.readsLeft = undefined
  w.tctl.faultsOn = undefined
  expect(await merge($, w)).toEqual(RAN)
  // The store as a whole: no job is known, so nothing is held.
  w.ctl.getFails = true
  w.logs.length = 0
  expect(await merge($, w)).toEqual(RAN)
  w.ctl.getFails = false
  expect(w.logs.some(l => l.startsWith(`${FAILED}judge a merge before it ran (the store could not be read), so the merge was not held`))).toBe(true)
  expect(of(w.events(), 'merge-hold-unread').at(-1)).toMatchObject({ why: 'failed' })
})

test('#4600: one job whose result cannot be read no longer takes the hold of another job of the same merge with it', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await built($, w, HUNDRED, 'o2')
  w.tctl.prs['34'] = pr()
  expect((await result($, ONE_TEN, 't2')).deny).toBeUndefined()
  w.store['result:o1'] = { ...(w.store['result:o1'] as object), verdict: 'fine' }
  const held = await merge($, w)
  expect(held.deny).toContain(`(offer o2). No result is recorded for it.`)
  expect(held.deny).toContain(`${EARLIER('o1', 'o2')}${unreadResult('its verdict is none a result has')}`)
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: 34, offers: ['o2', 'o1'], why: ['no-result', 'result-unread'] })
  expect(of(w.events(), 'merge-hold-unread')).toEqual([])
  expect(w.reached.filter(t => t === 'Bash')).toEqual([])
})

test("#4600: each job of a merge is judged on its own: what judging one throws is said as the guard's own failure for that job alone, and the hold of every other job stands", KIT, async () => {
  const w = engine()
  const hold = (offer: string): Hold => ({ offer, pr: 34, shown: SHOWN, why: 'no-result', said: 'No result is recorded for it.', card: 'no result is recorded.', safe: 'The session records the result.' })
  const seen: string[] = []
  const failed: string[] = []
  const judge = async (job: { offer: string }) => {
    seen.push(job.offer)
    if (job.offer === 'o2') throw new Error('a fault nobody planned for')
    return [hold(job.offer)]
  }
  const holds = await judgedApart(w.$ as never, 34, [{ offer: 'o1' }, { offer: 'o2' }, { offer: 'o3' }], judge, failed)
  // The offer of the job that failed is handed back, so a merge that then passes is not recorded as passed for it.
  expect(failed).toEqual(['o2'])
  expect(passedFor(['o1', 'o2', 'o3'], failed)).toEqual(['o1', 'o3'])
  // Where the only job's judging failed, the merge passed for no job, and no passed event is written.
  expect(passedFor(['o2'], failed)).toBeUndefined()
  // The same where the merge had no job to judge, as with records that do not read and hold nothing.
  expect(passedFor([], [])).toBeUndefined()
  expect(seen).toEqual(['o1', 'o2', 'o3'])
  expect(holds).toEqual([hold('o1'), hold('o3')])
  expect(w.logs).toEqual([
    `${FAILED}judge the job under offer o2 before the merge of pull request 34 (a fault nobody planned for), so the merge was not held for that job, and every other job of the merge was still judged; the error is kept in ${ERRORS_FILE}.`,
  ])
  expect(of(w.events(), 'merge-hold-unread')).toMatchObject([{ why: 'job-failed', pr: '34', offer: 'o2', error: 'a fault nobody planned for' }])
})

test('#4600: where the stored offer cannot be read, a pull request deleting a file Dan has not allowed is held, naming the stored record and why, and one deleting no file is not', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = DELETES
  const good = w.store['offer:o1'] as Record<string, unknown>
  // A newer format.
  w.store['offer:o1'] = { ...good, v: 9 }
  const newer = await merge($, w)
  expect(newer.deny).toContain(
    `${HELD_UNREAD}${FAILED}read the files offer o1 lists among those it deletes (what the store holds under offer:o1 was written under format 9, and this version of the guard reads only format 1, 2, 3, 4: nothing of it is read under another format's rules), so its merge is held for the 1 file pull request 34 deletes (src/legacy/query.ts); the error is kept in ${ERRORS_FILE}. ${PULL_FIRST} Then send the same merge again.`,
  )
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: 34, offers: ['o1'], why: ['offer-unread'] })
  expect(w.drawn.at(-1)).toMatchObject({ reason: `This merge of pull request #34 is held: it deletes 1 file for ${SHOWN}, and the guard cannot read the offer that says which files the bigger version deletes.`, safeWay: PULL_SAFE })
  expect(w.reached.filter(t => t === 'Bash')).toEqual([])
  // Its own format, and no offer any more.
  w.store['offer:o1'] = { ...good, state: 'mislaid' }
  const broken = await merge($, w)
  expect(broken.deny).toContain(`${HELD_UNREAD}${FAILED}read the files offer o1 lists among those it deletes (what the store holds under offer:o1 no longer reads as an offer: `)
  expect(broken.deny).toContain(
    'Tell Dan so in one line. To go on without that offer, put it back on the branch, or make a new offer for this work with mcp__bigger-is-better__offer and, once Dan has picked a version, claim the branch under it: the files it deletes are then checked against that pick. Then send the same merge again.',
  )
  expect(w.drawn.at(-1)).toMatchObject({ safeWay: 'The session tells you what failed, then sends the same merge again.' })
  delete w.store['offer:o1']
  expect((await merge($, w)).deny).toContain(`${HELD_UNREAD}${FAILED}read the files offer o1 lists among those it deletes (the offer is no longer stored as one of two versions), so its merge is held for the 1 file pull request 34 deletes`)
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ why: ['offer-unread'] })
  expect(of(w.events(), 'merge-hold-unread')).toEqual([])
  expect(of(w.decisions(), 'removed')).toEqual([])
  expect(w.kept('owed:')).toEqual([])
  // With no file deleted there is nothing to check against it.
  w.tctl.prs['34'] = pr()
  w.logs.length = 0
  expect(await merge($, w)).toEqual(RAN)
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
})

test('#4600: a file Dan already let the pull request delete is not held for once the stored offer cannot be read, and a file he has not is', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = DELETES
  await chose($, w, await recommended($, (await merge($, w)).deny, 'delete', 'Nothing imports it.'), 'Delete it (Recommended)')
  expect(await merge($, w)).toEqual(RAN)
  ;(w.store['offer:o1'] as Record<string, unknown>).v = 9
  w.logs.length = 0
  expect(await merge($, w)).toEqual(RAN)
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
  w.tctl.prs['34'] = pr({ files: [...DELETES.files, { path: 'src/legacy/range.ts', additions: 0, deletions: 30, changeType: 'DELETED' }] })
  expect((await merge($, w)).deny).toContain('so its merge is held for the 1 file pull request 34 deletes (src/legacy/range.ts)')
})

test('#4600: a merge held for a stored offer that cannot be read is judged against a new offer once Dan has picked a version of it and the branch is claimed under it', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = DELETES
  w.store['offer:o1'] = { ...(w.store['offer:o1'] as object), state: 'mislaid' }
  expect(of(w.events(), 'merge-held')).toEqual([])
  expect((await merge($, w)).deny).toContain('To go on without that offer')
  await built($, w, HUNDRED, 'o2')
  expect((await result($, { ...ONE_TEN, offer: 'o2' }, 't2')).deny).toBeUndefined()
  const asked = await merge($, w)
  expect(asked.deny).toContain('(offer o2). It deletes 1 file the picked version did not list among the files it deletes (src/legacy/query.ts), and Dan has not answered.')
  expect(asked.deny).not.toContain('(offer o1)')
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ offers: ['o2'], why: ['removal-unanswered'] })
})

test('#4600: a pass that cannot be read holds the merge of the branch it is kept for, found by the subject it still names or by its key, and one kept for another branch holds nothing and is said as before', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await w.clock.advance(SEARCHED)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr()
  const key = passKeyOf(w, SUBJECT)
  const good = w.store[key] as Record<string, unknown>
  w.store[key] = { ...good, v: 9 }
  w.logs.length = 0
  const newer = await merge($, w)
  expect(newer.deny).toBe(
    `${HELD_RECORD}${FAILED}read the pass it keeps for ${SHOWN}, in its store as ${key} (it was written under format 9, and this version of the guard reads only format 1), so this merge is held; the error is kept in ${ERRORS_FILE}. With no pass to read, the guard cannot tell which version the job is built under or whether a result is owed for it. ${PULL_FIRST} Then send the same merge again.`,
  )
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: 34, offers: [], records: [key], why: ['record-unread'] })
  expect(w.drawn.at(-1)).toMatchObject({ toolUseId: 'c1', reason: `This merge of pull request #34 is held: the guard cannot read the pass it keeps for ${SHOWN}.`, safeWay: PULL_SAFE })
  expect(w.reached.filter(t => t === 'Bash')).toEqual([])
  // Said once, as the hold: the line for a pass no merge is held for is not said beside it.
  expect(w.logs.filter(l => l.startsWith(FAILED))).toHaveLength(1)
  // A value that names nothing, found by the key a pass of this branch is kept under.
  w.store[key] = 'not a pass'
  const lost = await merge($, w)
  expect(lost.deny).toContain(`${HELD_RECORD}${FAILED}read the pass it keeps for ${SHOWN}, in its store as ${key} (it names no subject), so this merge is held`)
  expect(lost.deny).toContain(`Claim it again with ${CLAIM} under an offer Dan picked: the new pass is written over this one, whose shape is kept in the errors file first, with none of its text. Then send the same merge again.`)
  expect(w.drawn.at(-1)).toMatchObject({ safeWay: CLAIM_SAFE })
  // A pass of a newer format is never written over, by a claim either.
  w.store[key] = { ...good, v: 9 }
  const refused = await tool($, CLAIM, { offer: 'o1', path: FILE })
  expect(refused.deny).toContain('it was written under format 9, and this version of the guard reads only format 1')
  expect(refused.deny).toContain(PULL_FIRST)
  expect(w.store[key]).toEqual({ ...good, v: 9 })
  w.store[key] = 'not a pass'
  const elsewhere = await passKey(SUBJECT, false, 's9')
  w.store[elsewhere] = { ...good, kind: 'mislaid' }
  expect((await merge($, w)).deny).toContain(`read the pass it keeps for ${SHOWN}, in its store as ${elsewhere} (its kind is none a pass has), so this merge is held`)
  const claimed = await tool($, CLAIM, { offer: 'o1', path: FILE })
  expect(claimed.deny).toBeUndefined()
  expect(said(claimed)).not.toContain('did not read')
  expect(w.logs).toContain(replacedOne('it names no subject'))
  expect((await merge($, w)).deny).toContain(`in its store as ${elsewhere} (its kind is none a pass has), so this merge is held`)
  await w.clock.advance(SEARCHED)
  expect(w.logs.at(-1)).toBe(replacedOne('its kind is none a pass has'))
  expect(w.errors().filter(e => 'shape' in e).map(e => e.shape)).toMatchObject(['string of 10', { v: 1, subject: `string of ${SUBJECT.length}`, kind: 'string of 7', lasting: true }])
  expect(w.errors().filter(e => 'replaced' in e)).toEqual([])
  expect(w.store[key]).toMatchObject({ kind: 'claimed', offer: 'o1' })
  expect(w.store[elsewhere]).toBeUndefined()
  expect(await merge($, w)).toEqual(RAN)
  // Where the old value cannot be kept in the errors file, nothing is written over it.
  w.store[key] = 'not a pass'
  w.ctl.appendFails = ['errors.jsonl']
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toContain('so nothing was claimed')
  w.ctl.appendFails = []
  expect(w.store[key]).toBe('not a pass')
  // A claim whose own write fails leaves each unreadable pass where it was, so the merge stays held.
  w.store[elsewhere] = { ...good, kind: 'mislaid' }
  w.tctl.faultsOn = 'pass:'
  w.tctl.writeFailsAt = 1
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toContain('so nothing was claimed')
  w.tctl.faultsOn = undefined
  w.tctl.writeFailsAt = undefined
  expect(w.store[key]).toBe('not a pass')
  expect(w.store[elsewhere]).toEqual({ ...good, kind: 'mislaid' })
  expect((await merge($, w)).deny).toContain('so this merge is held')
  delete w.store[elsewhere]
  // A pass a tool writes of its own accord is not written over one that does not read, which may be one from Dan's answer.
  expect((await tool($, EXEMPT, { reason: 'small mechanical edit', why: 'renaming one helper in two files', kindOfWork: 'upkeep', whatItIsFor: 'config and tooling', path: FILE })).deny).toContain('no longer reads as one')
  expect(w.store[key]).toBe('not a pass')
  // A pass of another branch: this merge is no job of its, and the line is said as before.
  w.store[key] = good
  const other = `${APP}@13-other-work`
  w.store[await passKey(other, true, 's1')] = { ...good, subject: other, v: 9 }
  w.logs.length = 0
  expect(await merge($, w)).toEqual(RAN)
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([
    `${FAILED}read 1 of the passes it keeps before a merge (a stored pass no longer reads as one), so a merge for a job built under one of them was not held; the error is kept in ${ERRORS_FILE}.`,
  ])
})

test('#5579: a question holding words Dan typed, mislaid where a pass and a result are kept, is written over with its shape kept and none of its text in a record file or a line', KIT, async ($, on) => {
  const words = 'does the quokka ledger still run each tuesday'
  const pieces = ['quokka', 'ledger', 'tuesday', 'run each']
  const w = await app($, on)
  await built($, w)
  await w.clock.advance(SEARCHED)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr()
  const key = passKeyOf(w, SUBJECT)
  const elsewhere = await passKey(SUBJECT, false, 's9')
  const mislaid = { ...FORMAT_4_JUDGE, v: 1, subject: SUBJECT, parts: { ...FORMAT_4_JUDGE.parts, header: words, typed: [{ ...FORMAT_4_JUDGE.parts.typed[0], words }] } }
  w.store[key] = mislaid
  w.store[elsewhere] = { ...mislaid, typed: words, [words]: [words] }
  w.logs.length = 0
  const held = await merge($, w)
  expect(held.deny).toContain('so this merge is held')
  const claimed = await tool($, CLAIM, { offer: 'o1', path: FILE })
  expect(claimed.deny).toBeUndefined()
  await w.clock.advance(SEARCHED)
  expect(w.store[key]).toMatchObject({ kind: 'claimed', offer: 'o1' })
  expect(w.store[elsewhere]).toBeUndefined()
  w.store['result:o1'] = { ...mislaid, offer: 'o1' }
  const again = await result($, ONE_TEN, 't2')
  expect(again.deny).toBeUndefined()
  expect(w.store['result:o1']).toMatchObject({ v: 1, offer: 'o1', label: 'measured' })
  const about = w.errors().filter(e => String(e.doing).startsWith('read what the store held as '))
  expect(about.map(e => String(e.doing).replace(/^read what the store held as (a pass|the result).*$/, '$1'))).toEqual(['a pass', 'a pass', 'the result'])
  const everywhere = { 'the errors file': w.errors(), 'the events file': w.events(), 'the decisions file': w.decisions(), 'a line Dan is shown': [w.logs, w.debug], 'what the session is told': [held, claimed, again] }
  for (const [where, written] of Object.entries(everywhere))
    for (const piece of pieces) expect(`${where}: ${JSON.stringify(written).includes(piece) ? `holds "${piece}"` : 'clean'}`).toBe(`${where}: clean`)
  expect(about.map(e => String(e.doing).includes(`in its store as ${e === about[0] ? key : elsewhere}, its shape kept here before`))).toEqual([true, true, false])
  expect(about[0]?.shape).toMatchObject({ v: 1, kind: 'string of 6', subject: `string of ${SUBJECT.length}`, parts: { header: `string of ${words.length}`, typed: [{ words: `string of ${words.length}`, wording: 1 }], wording: 2 } })
  expect(about[1]?.shape).toMatchObject({ v: 1, typed: `string of ${words.length}`, [`(field 17, a name of ${words.length} characters)`]: [`string of ${words.length}`] })
  expect(about[2]?.shape).toMatchObject({ offer: 'string of 2', parts: { typed: [{ words: `string of ${words.length}` }] } })
  expect(w.errors().filter(e => 'replaced' in e)).toEqual([])
  expect(w.logs.filter(l => l === replacedOne('its kind is none a pass has'))).toHaveLength(2)
  expect(said(again)).toContain(`and was written over: its shape is kept in ${ERRORS_FILE}, and none of its text.`)
})

// The world built on mod-kit cannot make this failure: its engine drops a line it could not show
// and answers the mod as if it had, so the notice is refused on an engine asked directly.
test("#4600: a claim under Dan's pick whose notice of the passes it replaced cannot be shown still stands, with its job kept and each pass that did not read removed, and the failure to show it is said as the guard's own", async () => {
  const pass: Pass = { v: 1, subject: SUBJECT, kind: 'claimed', from: 'dan', at: iso(T0), session: 's1', headless: false, agent: null, lasting: true, used: iso(T0), kindOfWork: 'upkeep', whatItIsFor: 'config and tooling', offer: 'o1', picked: 'bigger' }
  const key = await passKey(SUBJECT, true, 's1')
  const elsewhere = await passKey(SUBJECT, false, 's9')
  const w = engine({ [key]: 'not a pass', [elsewhere]: { ...pass, kind: 'mislaid' } })
  const NOTICE = 'The bigger is better guard replaced '
  const refused: string[] = []
  const shown = w.$.ui.log
  ;(w.$.ui as { log: unknown }).log = async (text: string, to?: { to?: string }) => {
    if (!text.startsWith(NOTICE)) return shown(text, to)
    refused.push(text)
    throw new Error('the line could not be shown')
  }
  const kept = await keepPass(w.$ as never, key, () => pass).catch((err: unknown) => ({ threw: String(err) }))
  await w.later()
  expect(refused).toEqual([replacedOne('it names no subject'), replacedOne('its kind is none a pass has')])
  expect(w.store[key]).toEqual(pass)
  expect(w.store[elsewhere]).toBeUndefined()
  expect(w.store['claimed:o1']).toMatchObject({ offer: 'o1', jobs: [{ subject: SUBJECT, at: pass.at }] })
  expect(kept).toMatchObject({ kept: pass, aside: ['it names no subject'] })
  expect(w.errors().filter(e => 'shape' in e).map(e => e.shape)).toMatchObject(['string of 10', { v: 1, subject: `string of ${SUBJECT.length}`, kind: 'string of 7', lasting: true }])
  expect(w.errors().filter(e => 'replaced' in e)).toEqual([])
  const doing = `say that a claim under Dan's pick replaced 1 pass it kept for ${SUBJECT} that did not read as one`
  const unshown = `${FAILED}${doing} (the line could not be shown), so the claim stands, and the shape of the pass it replaced is kept in the errors file; the error is kept in ${ERRORS_FILE}.`
  expect(w.logs).toEqual([unshown, unshown])
  expect(w.errors().at(-1)).toMatchObject({ doing, error: 'the line could not be shown' })
})

test('#4600: a pass that cannot be read is looked up and held for where no other job in the repository reads, with one read of the pull request', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, HUNDRED, 'o1', 'As asked')
  w.tctl.prs['34'] = pr()
  expect(await merge($, w)).toEqual(RAN)
  const before = lookups(w).length
  const key = passKeyOf(w, SUBJECT)
  w.store[key] = { ...(w.store[key] as object), kind: 'mislaid' }
  const held = await merge($, w)
  expect(held.deny).toContain(`${HELD_RECORD}${FAILED}read the pass it keeps for ${SHOWN}, in its store as ${key} (its kind is none a pass has), so this merge is held`)
  expect(lookups(w)).toHaveLength(before + 1)
})

test("#4600: a record of the jobs claimed under an offer that cannot be read holds the merge of a branch it names whose pass names another offer, and holds nothing for a branch whose pass names its own offer", KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await built($, w, HUNDRED, 'o2')
  w.tctl.prs['34'] = pr()
  expect((await result($, { ...ONE_TEN, offer: 'o2' }, 't2')).deny).toBeUndefined()
  expect((await merge($, w)).deny).toContain(`${EARLIER('o1', 'o2')}No result is recorded for it.`)
  // The record that says this branch was claimed under o1 before: with it unread, that pick is not known.
  const first = w.store['claimed:o1'] as Record<string, unknown>
  w.store['claimed:o1'] = { ...first, v: 9 }
  w.logs.length = 0
  const held = await merge($, w)
  expect(held.deny).toBe(
    `${HELD_RECORD}${FAILED}read the jobs claimed under offer o1, in its store as claimed:o1 (it was written under format 9, and this version of the guard reads only format 1), so this merge is held; the error is kept in ${ERRORS_FILE}. That record names ${SHOWN}, so a result may be owed for a bigger pick it was claimed under before. ${PULL_FIRST} Then send the same merge again.`,
  )
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: 34, offers: [], records: ['claimed:o1'], why: ['record-unread'] })
  expect(w.drawn.at(-1)).toMatchObject({ reason: `This merge of pull request #34 is held: the guard cannot read the jobs it keeps as claimed under offer o1, which name ${SHOWN}.`, safeWay: PULL_SAFE })
  expect(w.logs.filter(l => l.startsWith(FAILED))).toHaveLength(1)
  // A result of that offer is refused with the same way out, since sending it again reads the same record.
  const refused = await result($, ONE_TEN, 't2b')
  expect(refused.deny).toBe(
    `What the store holds as the jobs claimed under offer o1 is not read by this session's guard: it was written under format 9, and this version of the guard reads only format 1. Nothing was recorded. ${PULL_FIRST} Record the result there.`,
  )
  expect(of(w.events(), 'result-refused').at(-1)).toMatchObject({ why: 'newer-format', offer: 'o1' })
  expect(w.store['result:o1']).toBeUndefined()
  // A record of its own format that does not read: the branch it names is judged as a job that
  // still owes the result of that offer, Dan having picked its bigger version, so the way out is that result.
  w.store['claimed:o1'] = { ...first, jobs: [{ subject: SUBJECT }] }
  w.logs.length = 0
  const owed = await merge($, w)
  const judged = `${FAILED}read the jobs claimed under offer o1, in its store as claimed:o1 (`
  const judgedSo = `), so ${SHOWN}, which it names, is judged as a job that still owes the result of that offer; the error is kept in ${ERRORS_FILE}.`
  expect(owed.deny).toContain(judged)
  expect(owed.deny).toContain(`${judgedSo} No result is recorded for it.`)
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: 34, offers: ['o1'], why: ['no-result'] })
  expect(w.logs.filter(l => l.startsWith(FAILED))).toHaveLength(1)
  expect((await result($, ONE_TEN, 't3')).deny).toBeUndefined()
  w.logs.length = 0
  expect(await merge($, w)).toEqual(RAN)
  expect(of(w.events(), 'merge-passed').at(-1)).toMatchObject({ pr: 34 })
  expect(w.logs.filter(l => l.startsWith(FAILED))).toHaveLength(1)
  expect(w.logs.find(l => l.startsWith(FAILED))).toContain(judgedSo)
  // The record of the offer the branch's pass names says nothing the pass does not.
  w.store['claimed:o1'] = first
  expect((await result($, ONE_TEN, 't4')).deny).toBeUndefined()
  w.store['claimed:o2'] = { ...(w.store['claimed:o2'] as object), v: 9 }
  w.logs.length = 0
  expect(await merge($, w)).toEqual(RAN)
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([
    `${FAILED}read 1 of the records it keeps of the jobs claimed under an offer before a merge (it was written under format 9, and this version of the guard reads only format 1), so a merge for a job claimed under one of them was not held; the error is kept in ${ERRORS_FILE}.`,
  ])
})

test('#4600: a record of claimed jobs that cannot be read holds nothing for a branch it names where the stored offer says Dan picked the version he asked for', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w, HUNDRED, 'o1', 'As asked')
  await built($, w, HUNDRED, 'o2', 'As asked')
  w.tctl.prs['34'] = pr()
  const first = w.store['claimed:o1'] as object
  expect(first).toBeDefined()
  // The branch has no job under a bigger pick, so with that record skipped no job is judged, and
  // the merge is not recorded as passed for any.
  w.store['claimed:o1'] = { ...first, jobs: [{ subject: SUBJECT }] }
  expect(await merge($, w)).toEqual(RAN)
  expect(of(w.events(), 'merge-held')).toHaveLength(0)
  expect(of(w.events(), 'merge-passed')).toHaveLength(0)
  w.store['claimed:o1'] = first
  await built($, w, HUNDRED, 'o3')
  expect((await result($, { ...ONE_TEN, offer: 'o3' }, 't2')).deny).toBeUndefined()
  expect(await merge($, w)).toEqual(RAN)
  w.store['claimed:o1'] = { ...first, jobs: [{ subject: SUBJECT }] }
  expect(await merge($, w)).toEqual(RAN)
  // The job under the bigger pick was judged, and the passed event names it alone.
  expect(of(w.events(), 'merge-passed')).toHaveLength(2)
  expect(of(w.events(), 'merge-passed').at(-1)).toMatchObject({ pr: 34, offers: ['o3'] })
})

test('#4600: a pass of an issue the pull request closes that cannot be read holds its merge, and naming the issue again under an offer Dan picked writes over it', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  expect((await tool($, COVER, { offer: 'o1', issues: [12], path: FILE })).deny).toBeUndefined()
  w.tctl.prs['34'] = pr({ closingIssuesReferences: [{ number: 12 }] })
  expect(await merge($, w)).toEqual(RAN)
  const key = await passKey(`issue:${APP}#12`, true, 's1')
  const good = w.store[key]
  expect(good).toMatchObject({ kind: 'claimed', offer: 'o1' })
  w.store[key] = { ...(good as object), kind: 'mislaid' }
  const held = await merge($, w)
  expect(held.deny).toContain(`, in its store as ${key} (its kind is none a pass has), so this merge is held`)
  expect(held.deny).toContain(`Name the issue again with ${COVER} under an offer Dan picked: the new pass is written over this one, whose shape is kept in the errors file first, with none of its text. Then send the same merge again.`)
  expect((await tool($, COVER, { offer: 'o1', issues: [12], path: FILE })).deny).toBeUndefined()
  expect(w.errors().filter(e => 'shape' in e).map(e => e.shape)).toMatchObject([{ v: 1, kind: 'string of 7', offer: 'string of 2' }])
  expect(w.errors().filter(e => 'replaced' in e)).toEqual([])
  expect(w.store[key]).toMatchObject({ kind: 'claimed', offer: 'o1' })
  expect(await merge($, w)).toEqual(RAN)
})

const UNREAD_PROMISE = 'what offer o1 promised, which the guard can no longer read'

test('#4600: a job with no result whose stored offer cannot be read still gets one, kept as a result the guard cannot judge, and Dan is asked whether it met what was promised', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  const good = w.store['offer:o1'] as Record<string, unknown>
  // An offer a newer guard wrote is read by a session on that guard, so nothing is recorded here.
  w.store['offer:o1'] = { ...good, v: 9 }
  const newer = await result($, ONE_TEN)
  expect(newer.deny).toContain('Nothing was recorded.')
  expect(newer.deny).toContain(PULL_FIRST)
  expect(w.store['result:o1']).toBeUndefined()
  // An offer of its own format that does not read.
  w.store['offer:o1'] = { ...good, state: 'mislaid' }
  expect((await merge($, w)).deny).toContain('No result is recorded for it.')
  const r = await result($, ONE_TEN, 't2')
  expect(r.deny).toBeUndefined()
  expect(said(r)).toContain('The guard can no longer read offer o1 (')
  expect(said(r)).toContain('), so it cannot judge this result against what the offer promised: Dan is asked whether it met it.')
  expect(kept(w)[0]).toMatchObject({ v: RESULT_FORMAT, offer: 'o1', verdict: 'unjudged', promised: { text: UNREAD_PROMISE }, measured: { text: ONE_TEN.measured, number: 110 } })
  expect(readResult('o1', w.store['result:o1'])).toMatchObject({ result: { verdict: 'unjudged' } })
  const held = await w.call($, 'Bash', { command: MERGE }, { tool_use_id: 't3' })
  expect(held.deny).toContain(`The guard could not judge its result against what was promised, and Dan has not answered. ${NEEDS}`)
  const call = await recommended($, held.deny, 'met', 'Each run came to 110.')
  expect(textOf(call)).toContain(`Promised: ${UNREAD_PROMISE}`)
  await chose($, w, call, 'Yes, it met it, let it ship (Recommended)')
  expect(await merge($, w)).toEqual(RAN)
})

test('#4600: a branch known only by a record of claimed jobs that cannot be read, whose offer cannot be read either, still gets a result: the kind of work is taken from what the record still says of it, or from the pass the branch holds', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await built($, w, HUNDRED, 'o2')
  w.tctl.prs['34'] = pr()
  expect((await result($, { ...ONE_TEN, offer: 'o2' }, 't2')).deny).toBeUndefined()
  const first = w.store['claimed:o1'] as { jobs: Record<string, unknown>[] }
  const job = first.jobs[0] as Record<string, unknown>
  w.store['offer:o1'] = { ...(w.store['offer:o1'] as object), state: 'mislaid' }
  // The record names the branch and nothing else of it: the branch's live pass says what kind of work it is.
  w.store['claimed:o1'] = { ...first, jobs: [{ subject: SUBJECT }] }
  expect((await merge($, w)).deny).toContain('No result is recorded for it.')
  const fromPass = await result($, ONE_TEN, 't3')
  expect(fromPass.deny).toBeUndefined()
  expect(kept(w).find(r => r.offer === 'o1')).toMatchObject({ verdict: 'unjudged', kindOfWork: HUNDRED.kindOfWork, whatItIsFor: HUNDRED.whatItIsFor, promised: { text: UNREAD_PROMISE } })
  // The record still says the kind of work in its own entry for the branch, which is read for that alone.
  delete w.store['result:o1']
  w.store['claimed:o1'] = { ...first, jobs: [{ ...job, kindOfWork: 'bug fix', whatItIsFor: 'background job', at: 7 }] }
  const fromRecord = await result($, ONE_TEN, 't4')
  expect(fromRecord.deny).toBeUndefined()
  expect(kept(w).find(r => r.offer === 'o1')).toMatchObject({ verdict: 'unjudged', kindOfWork: 'bug fix', whatItIsFor: 'background job' })
})

test('#4600: a job with no result whose stored offer is gone gets one the same way, where its pass still says what kind of work it is', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  delete w.store['offer:o1']
  // One that can only be measured after it ships asks nothing yet, and the answer says so.
  const later = await result($, { label: 'after-ship', basis: 'the nightly export log, once a week of real runs is in', date: '2026-12-09' })
  expect(later.deny).toBeUndefined()
  expect(said(later)).toContain(
    'The guard can no longer read offer o1 (it is no longer stored as one of two versions), so it cannot judge a result against what the offer promised: nothing is asked now. Once it is measured and recorded again with ',
  )
  expect(said(later)).toContain(', Dan is asked whether it met it if the guard still cannot read the offer.')
  expect(said(later)).not.toContain('promised: Dan is asked whether it met it.')
  expect(kept(w)[0]).toMatchObject({ label: 'after-ship', verdict: 'pending', promised: { text: UNREAD_PROMISE } })
  expect(w.kept('owed:')).toEqual([])
  const r = await result($, ONE_TEN, 't2')
  expect(r.deny).toBeUndefined()
  expect(said(r)).toContain('The guard can no longer read offer o1 (it is no longer stored as one of two versions), so it cannot judge this result against what the offer promised: Dan is asked whether it met it.')
  expect(kept(w)[0]).toMatchObject({ verdict: 'unjudged', promised: { text: UNREAD_PROMISE } })
  expect(w.kept('owed:')).toHaveLength(1)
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
  // #4638: a folder the guard cannot follow is looked for in each repository a job under a bigger
  // pick is kept for, and the pull request found there is judged as the merge run there is.
  const followed = (await merge($, w, there)).deny
  expect((await merge($, w, lost)).deny).toBe(
    `${followed} The guard could not follow the folder this merge runs in, so it read pull request 34 in billing, where it keeps a job built under Dan's pick of the bigger version. Where the merge is for another repository, send it again from a folder written out in plain words.`,
  )
  expect(of(w.events(), 'merge-placed').at(-1)).toMatchObject({ why: 'unfollowed-folder', outcome: 'judged', pr: 34 })
  expect(w.logs.filter(l => l.includes('which pull request a merge command is for'))).toEqual([])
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

// ---- Merges the hold did not place: no checkout, another repository, GitHub's API, a word the shell fills in (#4788) ----

const OUT = '/tmp/out'
const IN_CHECKOUT = "Send it again from a folder in its repository's checkout, or naming the repository and the pull request (gh pr merge <number> --repo <owner>/<name>): the guard then judges that pull request."
const AS_PR_MERGE = "as gh pr merge <number>, from a folder in its repository's checkout or with --repo <owner>/<name>: the guard then judges that pull request"
const BY_DOCUMENT = "it merges through GitHub's API with a GraphQL document, which names its pull request by an id that gives the guard no number and no repository"
const MAY_MERGE_NOTE = (word: string) =>
  `The guard cannot tell whether this command is a merge: ${word}, a word that says what gh does, is filled in by the shell, so it is held as the merge it may be. If it merges nothing, send it again with that word written out, and it is not held.`
/** A command run in another folder than the session's, as mod-kit reads it: its words, and the folder it runs in. */
const from = (w: TW, folder: string, words: string[]): string => {
  const command = `( cd ${folder} && exec ${words.join(' ')} )`
  w.tctl.pipeline[command] = [{ words, folder }]
  return command
}
/** The same from a folder that is on disk and in no checkout. */
const fromOut = (w: TW, words: string[]): string => {
  w.tctl.outside = [OUT]
  return from(w, OUT, words)
}
/** A call to GitHub's API from the table mod-kit's reader is held to, as the command a session sends. */
const apiRow = (why: string) => {
  const row = API_MERGE_FIXTURES.find(f => f.why === why)
  if (row === undefined) throw new Error(`mod-kit's api-merge-fixtures.ts has no row: ${why}`)
  return row
}
const apiCall = (w: TW, why: string): string => {
  const row = apiRow(why)
  const command = row.words.join(' ')
  w.tctl.pipeline[command] = [{ words: [...row.words] }]
  return command
}
/** The same call with GH_REPO naming a repository, set on the command or exported earlier in the line. */
const apiCallIn = (w: TW, why: string, repo: string, exported = false): string => {
  const words = [...apiRow(why).words]
  const command = exported ? `export GH_REPO=${repo}; ${words.join(' ')}` : `GH_REPO=${repo} ${words.join(' ')}`
  w.tctl.pipeline[command] = exported ? [{ words: ['export', `GH_REPO=${repo}`] }, { words }] : [{ words, env: [`GH_REPO=${repo}`] }]
  return command
}
const REST_34 = 'the REST merge of a pull request, its repository in the address'

test('#4788: a merge sent from a folder in no checkout is judged where a job under a bigger pick is kept, as the same merge sent from that checkout is, and runs once the result is recorded', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  const there = await merge($, w)
  expect(there.deny).toContain('No result is recorded for it.')
  const out = fromOut(w, ['gh', 'pr', 'merge', '34', '--squash'])
  expect((await merge($, w, out)).deny).toBe(
    `${there.deny} The guard found no checkout around the folder this merge runs in, and the command names no repository the guard can read, so it read pull request 34 in app, where it keeps a job built under Dan's pick of the bigger version. Where the merge is for another repository, send it again from a folder in that repository's checkout, or naming the repository (--repo <owner>/<name>).`,
  )
  expect(placed(w).at(-1)).toEqual({ why: 'no-checkout', outcome: 'judged', pr: 34 })
  // Naming no pull request, it may be of any open one of a repository a job is kept for.
  w.tctl.lists['*'] = [OPEN_34]
  expect((await merge($, w, fromOut(w, ['gh', 'pr', 'merge', '--squash']))).deny).toBe(
    `${GUARD_HOLDS} merge. The guard cannot read which pull request it is of: the folder it runs in is in no checkout, and the command names no repository the guard can read, and it names no pull request. ${OPEN_FOR_JOB} ${IN_CHECKOUT}`,
  )
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: null, offers: ['o1'], why: ['no-checkout'], pulls: [34] })
  // A pull request gh cannot read there is not known to be another repository's.
  w.tctl.prs['34'] = 'HTTP 502: bad gateway'
  expect((await merge($, w, out)).deny).toBe(
    `${GUARD_HOLDS} merge. The guard finds no checkout around the folder it runs in, and the command names no repository the guard can read, so it cannot tell which repository pull request 34 is in, and it could not read that pull request in app (HTTP 502: bad gateway), where ${SHOWN} is a job built under Dan's pick of the bigger version. ${IN_CHECKOUT}`,
  )
  w.tctl.prs['34'] = pr()
  await result($, ONE_TEN)
  expect(await merge($, w, out)).toEqual(RAN)
  expect(of(w.events(), 'merge-passed').at(-1)).toMatchObject({ pr: 34, offers: ['o1'] })
  expect(letThrough(w)).toEqual([])
})

test('#4788: a merge sent from a folder in no checkout runs where the guard keeps nothing, and is held while this session holds a bigger pick nothing names, and each step the hold names gets it judged', KIT, async ($, on) => {
  const w = await app($, on)
  w.tctl.prs['34'] = pr()
  const out = fromOut(w, ['gh', 'pr', 'merge', '34', '--squash'])
  expect(await merge($, w, out)).toEqual(RAN)
  expect(lookups(w)).toEqual([])
  await answered($, w, 'o1', HUNDRED)
  expect((await merge($, w, out)).deny).toBe(
    `${GUARD_HOLDS} merge. The guard finds no checkout around the folder it runs in, and the command names no repository the guard can read, so it cannot tell which repository pull request 34 is in or whether it is built under a pass, and ${PICK_STAKED}. ${IN_CHECKOUT}`,
  )
  expect(w.drawn.at(-1)).toMatchObject({
    reason: `This merge is held: the guard finds no checkout around the folder it runs in, so it cannot tell which repository pull request 34 is in, while ${PICK_CARD}.`,
    safeWay: 'The session sends it again from a folder in the checkout, or naming the repository and the pull request.',
  })
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: null, offers: ['o1'], why: ['no-checkout'] })
  expect(placed(w).at(-1)).toEqual({ why: 'no-checkout', outcome: 'unplaced' })
  // The first step it names: from a folder in the checkout, the pull request is read and judged.
  expect((await merge($, w)).deny).toBe(HELD_UNCLAIMED)
  // The second: naming the repository, it is read there and judged for the pick.
  const named = fromOut(w, ['gh', 'pr', 'merge', '34', '--squash', '--repo', 'sam/app'])
  expect((await merge($, w, named)).deny).toContain(`holding this merge of pull request #34 (${BRANCH} in sam/app): ${NO_PASS}`)
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  expect((await merge($, w, named)).deny).toContain('No result is recorded for it.')
  await result($, ONE_TEN)
  expect(await merge($, w, named)).toEqual(RAN)
  expect(await merge($, w, out)).toEqual(RAN)
})

test("#4788: a merge naming its repository from a folder that is not on disk is read from the session's folder, and from the home folder once the session's folder is gone, and is judged in the repository it names", KIT, async ($, on) => {
  const w = await app($, on)
  w.tctl.prs['sam/app#34'] = pr()
  await answered($, w, 'o1', HUNDRED)
  const named = from(w, OUT, ['gh', 'pr', 'merge', '34', '--squash', '--repo', 'sam/app'])
  const held = (await merge($, w, named)).deny
  expect(held).toContain(`holding this merge of pull request #34 (${BRANCH} in sam/app): ${NO_PASS}`)
  expect(placed(w).at(-1)).toEqual({ why: 'another-repository', outcome: 'unplaced', pr: 34 })
  expect(of(w.events(), 'folder-gone')).toEqual([])
  w.tctl.gone = [APP]
  expect((await merge($, w, named)).deny).toBe(held)
  expect(of(w.events(), 'folder-gone')).toMatchObject([{ folder: APP, program: 'gh', instead: HOME }])
})

test("#4788: a merge naming another repository than its folder's is judged in the repository it names, as the same merge sent from that repository's checkout is, from a checkout and from a folder in none", KIT, async ($, on) => {
  const w = treeWorld($, on)
  const OTHER = '/w/billing'
  w.trees[APP] = onBranch('main')
  w.trees[OTHER] = onBranch(BRANCH, [12], { main: OTHER, remote: 'git@github.com:sam/billing.git' })
  await start($, w)
  await built($, w, HUNDRED, 'o1', 'Bigger (Recommended)', `${OTHER}/src/export.ts`)
  // Pull request 34 of billing is the job's, and the app has one of the same number that is no job's.
  w.tctl.prs['sam/billing#34'] = pr()
  w.tctl.prs['sam/app#34'] = pr({ headRefName: '9-app-work' })
  const there = (await merge($, w, from(w, OTHER, ['gh', 'pr', 'merge', '34', '--squash']))).deny
  expect(there).toContain(`holding this merge of pull request #34 (${BRANCH} in billing)`)
  expect(there).toContain('No result is recorded for it.')
  const named = 'gh pr merge 34 --squash --repo sam/billing'
  expect((await merge($, w, named)).deny).toBe(there)
  expect((await merge($, w, 'gh pr merge 34 --squash --repo Sam/Billing')).deny).toBe(there)
  expect((await merge($, w, fromOut(w, ['gh', 'pr', 'merge', '34', '--squash', '--repo', 'sam/billing']))).deny).toBe(there)
  expect(placed(w).slice(-3)).toEqual([1, 2, 3].map(() => ({ why: 'another-repository', outcome: 'judged' })))
  // The app's own pull request 34 is no job's, named by its folder or by its repository from billing.
  expect(await merge($, w)).toEqual(RAN)
  expect(await merge($, w, from(w, OTHER, ['gh', 'pr', 'merge', '34', '--squash', '--repo', 'sam/app']))).toEqual(RAN)
  // A repository the guard keeps nothing for, with no pick nothing names, is asked about by nobody.
  const asked = lookups(w).length
  expect(await merge($, w, 'gh pr merge 77 --squash --repo acme/tools')).toEqual(RAN)
  expect(lookups(w)).toHaveLength(asked)
  expect(placed(w).at(-1)).toEqual({ why: 'another-repository', outcome: 'cleared' })
  expect((await tool($, RESULT, { offer: 'o1', path: `${OTHER}/src/export.ts`, ...ONE_TEN })).deny).toBeUndefined()
  expect(await merge($, w, named)).toEqual(RAN)
  expect(of(w.events(), 'merge-passed').at(-1)).toMatchObject({ pr: 34, offers: ['o1'] })
  expect(letThrough(w)).toEqual([])
})

const ELSEWHERE_SAFE = 'The session claims the job your pick is for, from a checkout of the repository where this pull request is that job, then sends the same merge again.'

test('#4788: a merge naming a repository the guard keeps nothing for is held for an open pull request there while this session holds a bigger pick nothing names, and each way out the hold names releases it', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED)
  w.tctl.prs['acme/tools#77'] = pr({ number: 77, headRefName: 'faster-sync' })
  const tools = 'gh pr merge 77 --squash --repo acme/tools'
  const held = await merge($, w, tools)
  expect(held.deny).toBe(
    `The bigger is better guard is holding this merge of pull request #77 (faster-sync in acme/tools): ${NO_PASS}, and this session holds ${PICK_O1} with no claim and no dispatch under it, so a result for it would be refused. The guard keeps nothing for acme/tools, so it knows no checkout of it to read this pull request's branch in. If this pull request is that job, claim it from a checkout of acme/tools, cloning it first where this Mac has none: ${CLAIM} with offer o1 and the path of a file in that branch's checkout. The merge is then held for its result. If that job is other work, claim it where it is built, under offer o1: this merge is not held once the pick has a claim under it. Then send the same merge again.`,
  )
  expect(w.drawn.at(-1)).toMatchObject({
    reason: `This merge of pull request #77 is held: nothing on record says which version faster-sync in acme/tools builds, and ${PICK_CARD}.`,
    safeWay: ELSEWHERE_SAFE,
  })
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: 77, offers: ['o1'], why: ['unclaimed-pick'] })
  expect(placed(w).at(-1)).toEqual({ why: 'another-repository', outcome: 'unplaced', pr: 77 })
  // Already merged, or no pull request of that repository: nothing there is under no pass, so it runs.
  w.tctl.prs['acme/tools#77'] = pr({ number: 77, state: 'MERGED', headRefName: 'faster-sync' })
  expect(await merge($, w, tools)).toEqual(RAN)
  w.tctl.prs['acme/tools#77'] = 'GraphQL: Could not resolve to a PullRequest with the number of 77. (repository.pullRequest)'
  expect(await merge($, w, tools)).toEqual(RAN)
  expect(of(w.events(), 'merge-hold-unread').at(-1)).toMatchObject({ why: 'gh-failed', pr: '77' })
  // One GitHub does not give the guard is held, and the same merge is read again.
  w.tctl.prs['acme/tools#77'] = 'HTTP 502: bad gateway'
  expect((await merge($, w, tools)).deny).toBe(
    `${GUARD_HOLDS} merge. It names pull request 77, and GitHub did not give the guard that pull request (HTTP 502: bad gateway), so the guard cannot judge the merge before it runs. It may be built under no pass, and ${PICK_STAKED}. Send the same merge again: the guard reads the pull request again and judges it. Where the same reason comes back, tell Dan what GitHub said.`,
  )
  // One whose number the shell fills in names none to read.
  expect((await merge($, w, 'gh pr merge $PR --squash --repo acme/tools')).deny).toBe(
    `${GUARD_HOLDS} merge. The guard cannot read which pull request it is of: the pull request it names, $PR, is filled in by the shell. It may be of a pull request under no pass in acme/tools, and ${PICK_STAKED}. Send it again naming the pull request by its number: the guard then judges that pull request.`,
  )
  w.tctl.prs['acme/tools#77'] = pr({ number: 77, headRefName: 'faster-sync' })
  expect((await merge($, w, tools)).deny).toBe(held.deny)
  // The first way out: the pick is claimed where its job is built, and the merge is held for it no longer.
  expect((await tool($, CLAIM, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  expect(await merge($, w, tools)).toEqual(RAN)
  // The second, under a new pick: the pull request is claimed from a checkout of its repository, and is then held for the result alone.
  await answered($, w, 'o2', { ...HUNDRED, subject: 'keeping the sync from timing out' })
  expect((await merge($, w, tools)).deny).toContain('(offer o2, picked just now) with no claim and no dispatch under it')
  const TOOLS = '/w/tools'
  w.trees[TOOLS] = onBranch('faster-sync', [], { main: TOOLS, remote: 'git@github.com:acme/tools.git' })
  expect((await tool($, CLAIM, { offer: 'o2', path: `${TOOLS}/src/sync.ts` })).deny).toBeUndefined()
  const owed = (await merge($, w, tools)).deny
  expect(owed).toContain('holding this merge of pull request #77 (faster-sync in tools)')
  expect(owed).toContain('(offer o2). No result is recorded for it.')
  expect((await tool($, RESULT, { offer: 'o2', path: `${TOOLS}/src/sync.ts`, ...ONE_TEN })).deny).toBeUndefined()
  expect(await merge($, w, tools)).toEqual(RAN)
})

test("#4788: a merge sent through GitHub's API is held exactly as the same merge sent with gh pr merge is, and a call that merges nothing runs", KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  const named = await merge($, w)
  expect(named.deny).toContain('No result is recorded for it.')
  for (const why of [REST_34, "gh's placeholders for the checkout's repository"]) expect([why, (await merge($, w, apiCall(w, why))).deny]).toEqual([why, named.deny])
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: 34, offers: ['o1'] })
  expect(w.reached.filter(t => t === 'Bash')).toEqual([])
  // A call that sends no merge is asked about by nobody.
  const asked = lookups(w).length
  for (const why of ['the same address read, not written', 'a change to a pull request that is no merge', 'a GraphQL document that only reads', 'a GraphQL mutation that merges nothing'])
    expect([why, await merge($, w, apiCall(w, why))]).toEqual([why, RAN])
  // One whose address names a repository the guard keeps nothing for is judged there, and runs.
  expect(await merge($, w, apiCall(w, 'the same in another repository, with a leading slash, the method spelled out and a field'))).toEqual(RAN)
  expect(lookups(w)).toHaveLength(asked)
  await result($, ONE_TEN)
  expect(await merge($, w, apiCall(w, REST_34))).toEqual(RAN)
  expect(of(w.events(), 'merge-passed').at(-1)).toMatchObject({ pr: 34, offers: ['o1'] })
  expect(letThrough(w)).toEqual([])
})

test("#4788: a merge sent through GitHub's API that names no pull request by a number the guard can read is held where an open pull request is a job's, in words for what could not be read, and runs where none is", KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  w.tctl.lists['*'] = [OPEN_34]
  const behind = '$G api -X PUT repos/sam/app/pulls/34/merge'
  w.tctl.helper[behind] = UNSURE
  const each: [string, string, string][] = [
    [apiCall(w, 'a pull request number the shell fills in'), `${GUARD_HOLDS} merge. The guard cannot read which pull request it is of: the pull request it names, $N, is filled in by the shell. ${OPEN_FOR_JOB} ${PLAIN_WORDS}`, 'unreadable-command'],
    [apiCall(w, 'a GraphQL document whose mutation merges a pull request'), `${GUARD_HOLDS} merge. The guard cannot read which pull request it is of: ${BY_DOCUMENT}. ${OPEN_FOR_JOB} Send it again ${AS_PR_MERGE}.`, 'api-document'],
    [
      apiCall(w, 'a GraphQL document read from a file'),
      `${GUARD_HOLDS} command. It may run a merge, and the guard cannot read which pull request it would merge: it calls GitHub's API with a GraphQL document the guard cannot read (one sent from a file or as a body, or filled in by the shell). ${OPEN_FOR_JOB} Send it again with the document written out (-f query='...'), or, where it merges a pull request, ${AS_PR_MERGE}, and a command that merges nothing is not held.`,
      'api-document',
    ],
    [
      apiCall(w, 'a merge of one branch into another whose head the shell fills in'),
      `${GUARD_HOLDS} merge. The guard cannot read which pull request it is of: it merges one branch into another through GitHub's API, and the branch it merges in is not in its words (its head field is filled in by the shell, or sent from a file or as a body). ${OPEN_FOR_JOB} Send it again with that branch written out (-f head=<branch>): the guard then judges the pull request open from that branch, and a merge of a branch with no open pull request is not held.`,
      'unreadable-command',
    ],
    [
      apiCall(w, 'a GraphQL document the shell fills in'),
      `${GUARD_HOLDS} command. It may run a merge, and the guard cannot read which pull request it would merge: it calls GitHub's API with a GraphQL document the guard cannot read (one sent from a file or as a body, or filled in by the shell). ${OPEN_FOR_JOB} Send it again with the document written out (-f query='...'), or, where it merges a pull request, ${AS_PR_MERGE}, and a command that merges nothing is not held.`,
      'api-document',
    ],
    // gh itself filled in by the shell: the words still name a merge address.
    [behind, `${GUARD_HOLDS} command. It may run a merge, and the guard cannot read which pull request it would merge: ${NOT_IN_WORDS}. ${OPEN_FOR_JOB} ${PLAIN_WORDS}`, 'unreadable-command'],
  ]
  for (const [command, said, why] of each) {
    expect([command, (await merge($, w, command)).deny]).toEqual([command, said])
    expect([command, of(w.events(), 'merge-held').at(-1)]).toMatchObject([command, { pr: null, offers: ['o1'], why: [why], pulls: [34] }])
  }
  expect(w.reached.filter(t => t === 'Bash')).toEqual([])
  // With no open pull request a job's, nothing any of them could merge is the guard's to hold.
  w.tctl.lists['*'] = []
  for (const [command] of each) expect([command, await merge($, w, command)]).toEqual([command, RAN])
  expect(letThrough(w)).toEqual([])
})

test('#4788: a merge sent as a GraphQL document is held while this session holds a bigger pick nothing names, and the same merge sent with gh pr merge is then judged', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED)
  w.tctl.prs['34'] = pr()
  expect((await merge($, w, apiCall(w, 'a GraphQL document whose mutation merges a pull request'))).deny).toBe(
    `${GUARD_HOLDS} merge. The guard cannot read which pull request it is of: ${BY_DOCUMENT}. It may be of a pull request under no pass in any repository, and ${PICK_STAKED}. Send it again ${AS_PR_MERGE}.`,
  )
  expect(w.drawn.at(-1)).toMatchObject({ reason: `This merge is held: the guard cannot read which pull request it is of, while ${PICK_CARD}.`, safeWay: "The session sends it again as gh pr merge with the pull request's number." })
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: null, offers: ['o1'], why: ['api-document'] })
  expect((await merge($, w)).deny).toBe(HELD_UNCLAIMED)
})

test('#4788: a merge sent as a GraphQL document whose words never say merge, and hold no word the shell fills in, is held exactly as the document that names a merge is, and runs where no open pull request is a job\'s', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  w.tctl.lists['*'] = [OPEN_34]
  const queued = apiCall(w, 'a GraphQL document whose mutation adds a pull request to the merge queue, in words that never say merge')
  expect([/merge/i.test(queued), /[$`]/.test(queued)]).toEqual([false, false])
  const named = await merge($, w, apiCall(w, 'a GraphQL document whose mutation merges a pull request'))
  expect(named.deny).toBe(`${GUARD_HOLDS} merge. The guard cannot read which pull request it is of: ${BY_DOCUMENT}. ${OPEN_FOR_JOB} Send it again ${AS_PR_MERGE}.`)
  expect((await merge($, w, queued)).deny).toBe(named.deny)
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: null, offers: ['o1'], why: ['api-document'], pulls: [34] })
  expect(w.reached.filter(t => t === 'Bash')).toEqual([])
  w.tctl.lists['*'] = []
  expect(await merge($, w, queued)).toEqual(RAN)
  expect(letThrough(w)).toEqual([])
})

test('#4788: a gh command whose word for what it does is filled in by the shell is held wherever the merge of the pull request it names would be, in that merge\'s words and then saying the guard cannot tell, and runs where that merge would', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  w.tctl.prs['35'] = pr({ number: 35, headRefName: '15-other-work' })
  const named = await merge($, w, 'gh pr merge 34')
  expect(named.deny).toContain('No result is recorded for it.')
  const filled: [string, string][] = [
    ['gh pr $ACT 34', '$ACT'],
    ['gh $SUB merge 34', '$SUB'],
    ['gh $SUB $ACT 34', '$ACT'],
  ]
  for (const [command, word] of filled) expect([command, (await merge($, w, command)).deny]).toEqual([command, `${named.deny} ${MAY_MERGE_NOTE(word)}`])
  expect(w.drawn.at(-1)).toMatchObject({ reason: expect.stringContaining('This merge of pull request #34 is held'), note: 'The guard cannot tell whether this command is a merge: one of its words is filled in by the shell.' })
  expect(w.reached.filter(t => t === 'Bash')).toEqual([])
  // What could be no merge of a job's pull request runs, and nothing is looked up for a command that could be no merge at all.
  const asked = lookups(w).length
  for (const command of ['gh issue $ACT 34', 'gh $ARGS', 'gh pr view $PR']) expect([command, await merge($, w, command)]).toEqual([command, RAN])
  expect(lookups(w)).toHaveLength(asked)
  // A script or an alias that never says what it does is not read as a command that may merge.
  const placedSoFar = placed(w).length
  for (const command of ['./ship.sh 34', 'shipit 34', 'bash tools/land.sh $PR']) expect([command, await merge($, w, command)]).toEqual([command, RAN])
  expect(lookups(w)).toHaveLength(asked)
  expect(placed(w)).toHaveLength(placedSoFar)
  expect(await merge($, w, 'gh pr $ACT 35')).toEqual(RAN)
  // Behind a word that hides the command, it is held as any command that may merge is.
  const hidden = 'eval "gh pr $ACT 34"'
  w.tctl.helper[hidden] = UNSURE
  w.tctl.lists['*'] = [OPEN_34]
  expect((await merge($, w, hidden)).deny).toBe(`${GUARD_HOLDS} command. It may run a merge, and the guard cannot read which pull request it would merge: ${NOT_IN_WORDS}. ${OPEN_FOR_JOB} ${PLAIN_WORDS}`)
  // The step every one of them shares gets it through: the result recorded.
  await result($, ONE_TEN)
  for (const [command] of filled) expect([command, await merge($, w, command)]).toEqual([command, RAN])
  expect(letThrough(w)).toEqual([])
})

const BRANCH_NOTE = `This command merges the branch ${BRANCH} into another through GitHub's API, and pull request #34 is open from that branch, so it is held as the merge of that pull request is. Merge the pull request itself (gh pr merge 34): once it has merged, or nothing holds its merge, this command runs.`

test("#4788: a merge of one branch into another through GitHub's API is held only where the branch it merges in is the head of a pull request whose merge would be held, as that merge is and naming that pull request, and a merge of any other branch runs", KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  w.tctl.prs[BRANCH] = pr()
  w.tctl.lists['*'] = [OPEN_34]
  const named = await merge($, w)
  expect(named.deny).toContain('No result is recorded for it.')
  const job = apiCall(w, 'the REST merge of one branch into another, with no pull request')
  expect((await merge($, w, job)).deny).toBe(`${named.deny} ${BRANCH_NOTE}`)
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: 34, offers: ['o1'] })
  // Main into dev, as the sync job's fallback sends it, while the job's pull request is open: it merges no job's branch.
  const sync = apiCall(w, "the merge of one long lived branch into another, as a sync job's fallback sends it")
  expect(await merge($, w, sync)).toEqual(RAN)
  // A pull request gh answers with that is from another branch is not this merge's.
  w.tctl.prs['main'] = pr()
  expect(await merge($, w, sync)).toEqual(RAN)
  // The pull request of the branch not read is not known to be nobody's.
  w.tctl.prs[BRANCH] = 'HTTP 502: bad gateway'
  expect((await merge($, w, job)).deny).toContain(`It is judged as the merge of the pull request open from the branch ${BRANCH}, and GitHub did not give the guard that pull request (HTTP 502: bad gateway)`)
  w.tctl.prs[BRANCH] = pr()
  await result($, ONE_TEN)
  expect(await merge($, w, job)).toEqual(RAN)
  expect(letThrough(w)).toEqual([])
})

/** The app on its default branch, and billing checked out beside it with a job under the bigger pick. */
const withBilling = async ($: T$, on: On) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('main')
  w.trees['/w/billing'] = onBranch(BRANCH, [12], { main: '/w/billing', remote: 'git@github.com:sam/billing.git' })
  await start($, w)
  await built($, w, HUNDRED, 'o1', 'Bigger (Recommended)', '/w/billing/src/export.ts')
  w.tctl.prs['sam/billing#34'] = pr()
  w.tctl.prs['sam/app#34'] = pr({ headRefName: '9-app-work' })
  return w
}

test("#4788: a command the shell fills the program of, whose words send a merge to another repository's address, is held where an open pull request of that repository is a job's, from a checkout the guard keeps nothing for", KIT, async ($, on) => {
  const w = await withBilling($, on)
  w.tctl.lists['*'] = [OPEN_34]
  const behind = '$G api -X PUT repos/sam/billing/pulls/34/merge'
  w.tctl.helper[behind] = UNSURE
  const held = (await merge($, w, behind)).deny
  expect(held).toContain(`${GUARD_HOLDS} command. It may run a merge, and the guard cannot read which pull request it would merge: ${NOT_IN_WORDS}. Pull request #34 (${BRANCH} in billing, built under Dan's pick of the bigger version) is open`)
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: null, offers: ['o1'], why: ['unreadable-command'], pulls: [34] })
  expect(placed(w).at(-1)).toEqual({ why: 'unreadable-command', outcome: 'unplaced' })
  // GH_REPO names the repository of such a command as an address does.
  const env = 'GH_REPO=sam/billing $G pr merge 34'
  w.tctl.pipeline[env] = [{ words: ['$G', 'pr', 'merge', '34'], env: ['GH_REPO=sam/billing'] }]
  w.tctl.helper['$G pr merge 34'] = UNSURE
  expect((await merge($, w, env)).deny).toBe(held)
  // The address of a repository the guard keeps nothing for holds nothing.
  const other = '$G api -X PUT repos/acme/tools/pulls/34/merge'
  w.tctl.helper[other] = UNSURE
  expect(await merge($, w, other)).toEqual(RAN)
  w.tctl.lists['*'] = []
  expect(await merge($, w, behind)).toEqual(RAN)
})

test("#4788: a merge run with GH_REPO naming another repository than its folder's is judged in the repository it names, set on the command or earlier in the line, and a repository the command names itself wins", KIT, async ($, on) => {
  const w = await withBilling($, on)
  const words = ['gh', 'pr', 'merge', '34', '--squash']
  const there = (await merge($, w, from(w, '/w/billing', words))).deny
  expect(there).toContain(`holding this merge of pull request #34 (${BRANCH} in billing)`)
  expect(there).toContain('No result is recorded for it.')
  const env = 'GH_REPO=sam/billing gh pr merge 34 --squash'
  w.tctl.pipeline[env] = [{ words, env: ['GH_REPO=sam/billing'] }]
  expect((await merge($, w, env)).deny).toBe(there)
  expect(placed(w).at(-1)).toEqual({ why: 'another-repository', outcome: 'judged' })
  const exported = 'export GH_REPO=github.com/Sam/Billing; gh pr merge 34 --squash'
  w.tctl.pipeline[exported] = [{ words: ['export', 'GH_REPO=github.com/Sam/Billing'] }, { words }]
  expect((await merge($, w, exported)).deny).toBe(there)
  // gh takes the flag over the setting, so the app's own pull request 34, no job's, runs.
  const flag = 'GH_REPO=sam/billing gh pr merge 34 --squash --repo sam/app'
  w.tctl.pipeline[flag] = [{ words: [...words, '--repo', 'sam/app'], env: ['GH_REPO=sam/billing'] }]
  expect(await merge($, w, flag)).toEqual(RAN)
  // Sent from billing with the app named, it is the app's.
  const back = '( cd /w/billing && GH_REPO=sam/app gh pr merge 34 --squash )'
  w.tctl.pipeline[back] = [{ words, env: ['GH_REPO=sam/app'], folder: '/w/billing' }]
  expect(await merge($, w, back)).toEqual(RAN)
  expect((await tool($, RESULT, { offer: 'o1', path: '/w/billing/src/export.ts', ...ONE_TEN })).deny).toBeUndefined()
  expect(await merge($, w, env)).toEqual(RAN)
  expect(letThrough(w)).toEqual([])
})

test("#4788: GH_REPO set after a merge in the line is not read as that merge's repository, so the merge is judged in its folder's repository, and one set before it still is", KIT, async ($, on) => {
  const w = await withBilling($, on)
  const words = ['gh', 'pr', 'merge', '34', '--squash']
  const there = (await merge($, w, from(w, '/w/billing', words))).deny
  expect(there).toContain(`holding this merge of pull request #34 (${BRANCH} in billing)`)
  // Sent from billing, the job's own merge is held, whatever the line sets once it has run.
  const after = '( cd /w/billing && gh pr merge 34 --squash; GH_REPO=sam/app )'
  w.tctl.pipeline[after] = [{ words, folder: '/w/billing' }, { words: ['GH_REPO=sam/app'], folder: '/w/billing' }]
  expect((await merge($, w, after)).deny).toBe(there)
  const exportedAfter = '( cd /w/billing && gh pr merge 34 --squash; export GH_REPO=sam/app )'
  w.tctl.pipeline[exportedAfter] = [{ words, folder: '/w/billing' }, { words: ['export', 'GH_REPO=sam/app'], folder: '/w/billing' }]
  expect((await merge($, w, exportedAfter)).deny).toBe(there)
  // The setting before the merge is the one it runs with, and the one after it changes nothing.
  const both = 'export GH_REPO=sam/billing; gh pr merge 34 --squash; export GH_REPO=sam/app'
  w.tctl.pipeline[both] = [{ words: ['export', 'GH_REPO=sam/billing'] }, { words }, { words: ['export', 'GH_REPO=sam/app'] }]
  expect((await merge($, w, both)).deny).toBe(there)
  // Sent from the app, its own pull request 34 is no job's, and billing named afterwards does not make it billing's.
  const appThenBilling = 'gh pr merge 34 --squash; GH_REPO=sam/billing'
  w.tctl.pipeline[appThenBilling] = [{ words }, { words: ['GH_REPO=sam/billing'] }]
  expect(await merge($, w, appThenBilling)).toEqual(RAN)
  // Of two merges in one line, each is judged with the settings that stand before it.
  const two = 'gh pr merge 34 --squash; export GH_REPO=sam/billing; gh pr merge 34 --squash'
  w.tctl.pipeline[two] = [{ words }, { words: ['export', 'GH_REPO=sam/billing'] }, { words }]
  expect((await merge($, w, two)).deny).toBe(there)
  expect(letThrough(w)).toEqual([])
})

test("#4788: a merge sent as a GraphQL document is held where an open pull request is a job's whatever repository GH_REPO names, since gh sends a document to none, and GH_REPO still names the repository of a merge address written with gh's placeholders", KIT, async ($, on) => {
  const w = await withBilling($, on)
  w.tctl.lists['*'] = [OPEN_34]
  for (const why of ['a GraphQL document whose mutation merges a pull request', 'a GraphQL document read from a file']) {
    const plain = (await merge($, w, apiCall(w, why))).deny
    expect([why, plain]).toEqual([why, expect.stringContaining(`Pull request #34 (${BRANCH} in billing, built under Dan's pick of the bigger version) is open`)])
    expect([why, (await merge($, w, apiCallIn(w, why, 'acme/tools'))).deny]).toEqual([why, plain])
    expect([why, (await merge($, w, apiCallIn(w, why, 'acme/tools', true))).deny]).toEqual([why, plain])
  }
  expect(w.reached.filter(t => t === 'Bash')).toEqual([])
  // gh fills the placeholders of a merge address in from GH_REPO, so that merge is billing's, and an address that names its repository is that one's.
  const there = (await merge($, w, from(w, '/w/billing', ['gh', 'pr', 'merge', '34', '--squash']))).deny
  expect(there).toContain(`holding this merge of pull request #34 (${BRANCH} in billing)`)
  expect((await merge($, w, apiCallIn(w, "gh's placeholders for the checkout's repository", 'sam/billing'))).deny).toBe(there)
  expect(await merge($, w, apiCallIn(w, REST_34, 'sam/billing'))).toEqual(RAN)
  expect(letThrough(w)).toEqual([])
})

test('#4788: a merge naming a repository the guard keeps two checkouts of is judged in each, and is held where either holds it', KIT, async ($, on) => {
  const w = treeWorld($, on)
  const SECOND = '/w/app2'
  w.trees[APP] = onBranch('9-app-work', [9])
  w.trees[SECOND] = onBranch(BRANCH, [12], { main: SECOND })
  await start($, w)
  await built($, w, HUNDRED, 'o1', 'As asked')
  await built($, w, HUNDRED, 'o2', 'Bigger (Recommended)', `${SECOND}/src/export.ts`)
  w.tctl.prs['34'] = pr()
  const there = (await merge($, w, from(w, SECOND, ['gh', 'pr', 'merge', '34', '--squash']))).deny
  expect(there).toContain('No result is recorded for it.')
  const named = fromOut(w, ['gh', 'pr', 'merge', '34', '--squash', '--repo', 'sam/app'])
  expect((await merge($, w, named)).deny).toBe(there)
  expect(placed(w).slice(-2)).toEqual([1, 2].map(() => ({ why: 'another-repository', outcome: 'judged' })))
  expect((await tool($, RESULT, { offer: 'o2', path: `${SECOND}/src/export.ts`, ...ONE_TEN })).deny).toBeUndefined()
  expect(await merge($, w, named)).toEqual(RAN)
})

test('#4788: a gh command that may be a merge is read as one with the repository named between pr and the word the shell fills in, and across a line the shell continues', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.prs['34'] = pr()
  const named = await merge($, w, 'gh pr merge 34')
  expect(named.deny).toContain('No result is recorded for it.')
  expect((await merge($, w, 'gh pr --repo sam/app merge 34')).deny).toBe(named.deny)
  const continued = 'gh pr \\\n$ACT 34'
  w.tctl.pipeline[continued] = [{ words: ['gh', 'pr', '$ACT', '34'] }]
  for (const command of ['gh pr --repo sam/app $ACT 34', 'gh pr -R sam/app $ACT 34', 'gh pr --repo=sam/app $ACT 34', continued])
    expect([command, (await merge($, w, command)).deny]).toEqual([command, `${named.deny} ${MAY_MERGE_NOTE('$ACT')}`])
  expect(await merge($, w, 'gh pr --repo sam/app view $PR')).toEqual(RAN)
  await result($, ONE_TEN)
  expect(await merge($, w, continued)).toEqual(RAN)
  expect(letThrough(w)).toEqual([])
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

test('a result due after shipping is listed at each session start once its day has passed, until a result is recorded, and a shortfall found then asks close the gap, keep it as shipped or roll it back', KIT, async ($, on) => {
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
  expect(said(r)).toContain(`It has shipped, so he decides what happens to it. ${NEEDS}`)
  const call = await recommended($, said(r), 'keep-going')
  expect(textOf(call)).toBe(SHIPPED_TEXT)
  expect(labelsOf(call)).toEqual([`${LIVE_LABELS[0]} (Recommended)`, LIVE_LABELS[1], LIVE_LABELS[2]])
  expect(kept(w)[0]).toMatchObject({ label: 'measured', verdict: 'short', shipped: true })
  const told = await chose($, w, call, 'Roll it back, two versions first')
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
  const told = await chose($, w, await recommended($, said(r), 'keep'), 'Roll it back, two versions first')
  expect(said(told)).toContain(`${ROLL_BACK_TOLD} Recorded on t1.`)
  expect(said(told)).not.toMatch(/revert/i)
  expect(w.kept('owed:')[0]).toMatchObject({ answer: { chose: 'roll-back', session: 's2', recommended: 'keep' } })
  expect(w.decisions().at(-1)).toMatchObject({ kind: 'owed-answered', owed: 't1', owedKind: 'worded', chose: 'roll-back', label: 'Roll it back, two versions first', recommended: 'keep', offer: 'o1' })
  expect(String(w.decisions().at(-1)?.question).split('\n').slice(-3)).toEqual([
    'Close the gap, two versions first: a new job, offered to you first',
    'Keep it as shipped: nothing more is built for it',
    'Roll it back, two versions first: a new job, nothing rolled back yet',
  ])
  // The job's own pass ended at its merge, so a change made now has no pass unless his answer wrote one, and is refused.
  expect(of(w.events(), 'held')).toEqual([])
  expect((await w.call($, 'Edit', { file_path: FILE, old_string: 'a', new_string: 'b' })).deny).toContain('whose pass has ended')
  expect(of(w.events(), 'held')).toMatchObject([{ subject: SUBJECT, tool: 'Edit', file: 'src/export.ts', why: 'pass-ended' }])
  expect(of(w.events(), 'would-have-held')).toEqual([])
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
  // Measured now, it has shipped: a shortfall asks close the gap, keep it as shipped or roll it back.
  const r = await result($, { ...FORTY, path: `${APP}/README.md` })
  const call = await recommended($, said(r), 'keep')
  expect(labelsOf(call)).toEqual([`${LIVE_LABELS[1]} (Recommended)`, LIVE_LABELS[0], LIVE_LABELS[2]])
  const told = await chose($, w, call, 'Close the gap, two versions first')
  expect(said(told)).toContain('Dan chose Close the gap, two versions first: it is a new job. Work out what closes the gap, make the offer for it with mcp__bigger-is-better__offer and ask him, before its first change.')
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
  expect(asked[0]).toEqual(['gh', 'pr', 'list', '--head', BRANCH, '--state', 'merged', '--json', 'number,mergedAt,headRefOid', '--limit', '20'])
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

test('a settled result is moved out to the archive once it is KEEP_DAYS old and no pass names its offer, and one still waiting never is', KIT, async ($, on) => {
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
  expect(w.archive()).toEqual([])
  await w.clock.advance(DAY + HOUR)
  await again($, w, 's3')
  expect(kept(w).map(r => r.offer).sort()).toEqual(['o1', 'o7', 'o8'])
  expect(w.archive().map(l => [l.kind, l.key, (l.value as { verdict: string }).verdict])).toEqual([['archived', 'result:o5', 'met'], ['archived', 'result:o6', 'short']])
  expect(of(w.events(), 'swept').at(-1)).toMatchObject({ mode: 'start', results: 2, keepDays: KEEP_DAYS })
})

test('a record beside a settled result that another write changes just as it is moved out stays in the store as that write left it, and is counted, never passed over as removed', KIT, async ($, on) => {
  const w = await app($, on)
  w.store['result:o5'] = {
    v: 1, offer: 'o5', subject: `${APP}@7-old-report`, main: APP, shown: '7-old-report in app', at: iso(T0), session: 's1', headless: false,
    kindOfWork: 'number goal', whatItIsFor: 'internal tool screen', promised: { text: 'the report loads in 2 seconds', number: 2, unit: 'seconds', direction: 'lower' },
    label: 'measured', verdict: 'short', shipped: false, basis: 'timed over 20 loads', measured: { text: 'it loads in 2.6 seconds', number: 2.6 }, question: 'q5', answer: { at: iso(T0), chose: 'ship' },
  }
  const beside = { v: 1, offer: 'o5', about: { kind: 'happened', what: 'The bigger version for 7-old-report in app', day: '2026-12-02' }, typed: [{ at: iso(T0), day: '2026-12-02', words: 'was the cache cold', step: 'decide' }] }
  const theirs = { ...beside, typed: [...beside.typed, { at: iso(T0 + HOUR), day: '2026-12-02', words: 'and on which copy', step: 'decide' }] }
  w.store['resultAsked:o5'] = beside
  w.store.typedShown = { v: 1, at: iso(T0), shown: [`o5:decide:${iso(T0)}`] }
  w.tctl.raceAtDelete = { key: 'resultAsked:o5', value: theirs }
  await w.clock.advance(KEEP_DAYS * DAY + HOUR)
  await again($, w, 's2')
  expect(kept(w)).toEqual([])
  expect(w.store['resultAsked:o5']).toEqual(theirs)
  expect(of(w.events(), 'swept').at(-1)).toMatchObject({ results: 1, raced: 1, short: false })
  expect(w.archive().map(l => l.key)).toEqual(['result:o5', 'resultAsked:o5'])
  expect(JSON.stringify(w.archive())).not.toContain('was the cache cold')
  w.logs.length = 0
  await w.clock.advance(DAY + HOUR)
  await again($, w, 's3')
  expect(w.logs.join('\n')).toContain('You typed on 2026-12-02: "and on which copy"')
  expect(w.store['resultAsked:o5']).toBeUndefined()
})

test('R7 reader: a settled result past its keep days stays, with the record beside it, until Dan has been shown what he typed at its questions', KIT, async ($, on) => {
  const w = await app($, on)
  w.store['result:o5'] = {
    v: 1, offer: 'o5', subject: `${APP}@7-old-report`, main: APP, shown: '7-old-report in app', at: iso(T0), session: 's1', headless: false,
    kindOfWork: 'number goal', whatItIsFor: 'internal tool screen', promised: { text: 'the report loads in 2 seconds', number: 2, unit: 'seconds', direction: 'lower' },
    label: 'measured', verdict: 'short', shipped: false, basis: 'timed over 20 loads', measured: { text: 'it loads in 2.6 seconds', number: 2.6 }, question: 'q5', answer: { at: iso(T0), chose: 'ship' },
  }
  w.store['resultAsked:o5'] = { v: 1, offer: 'o5', about: { kind: 'happened', what: 'The bigger version for 7-old-report in app', day: '2026-12-02' }, typed: [{ at: iso(T0), day: '2026-12-02', words: 'was the cache cold', step: 'decide' }] }
  await w.clock.advance(KEEP_DAYS * DAY + HOUR)
  await again($, w, 'h1', false)
  expect(kept(w).map(r => r.offer)).toEqual(['o5'])
  expect(w.store['resultAsked:o5']).toBeDefined()
  expect(w.archive()).toEqual([])
  w.logs.length = 0
  await again($, w, 's2')
  expect(readerLines(w)).toEqual([
    `${READER_SAID}1 result question, ${READER_KEPT}`,
    'The bigger version for 7-old-report in app: what now?',
    '  You typed on 2026-12-02: "was the cache cold"',
    '  You chose "Ship it as it is" on 2026-12-02.',
  ])
  expect(kept(w)).toHaveLength(1)
  await w.clock.advance(DAY + HOUR)
  await again($, w, 's3')
  expect(kept(w)).toEqual([])
  expect(w.store['resultAsked:o5']).toBeUndefined()
  expect(w.archive().map(l => l.key)).toEqual(['result:o5', 'resultAsked:o5'])
  expect(JSON.stringify(w.appended)).not.toContain('was the cache cold')
})

test('whichever read of the store a start is refused, a versioned one, a plain one or the listing of its keys, a settled result and the record beside it both stay or both go, the failure of the clearing out is said, and the start still reads the results that wait', KIT, async ($, on) => {
  const w = await app($, on)
  const seed = () => {
    w.store['result:o5'] = {
      v: 1, offer: 'o5', subject: `${APP}@7-old-report`, main: APP, shown: '7-old-report in app', at: iso(T0), session: 's1', headless: false,
      kindOfWork: 'number goal', whatItIsFor: 'internal tool screen', promised: { text: 'the report loads in 2 seconds', number: 2, unit: 'seconds', direction: 'lower' },
      label: 'measured', verdict: 'short', shipped: false, basis: 'timed over 20 loads', measured: { text: 'it loads in 2.6 seconds', number: 2.6 }, question: 'q5', answer: { at: iso(T0), chose: 'ship' },
    }
    w.store['resultAsked:o5'] = { v: 1, offer: 'o5', about: { kind: 'happened', what: 'The bigger version for 7-old-report in app', day: '2026-12-02' }, typed: [{ at: iso(T0), day: '2026-12-02', words: 'was the cache cold', step: 'decide' }] }
    w.store.typedShown = { v: 1, at: iso(T0 + KEEP_DAYS * DAY), shown: [`o5:decide:${iso(T0)}`] }
    delete w.store['sweep:last']
  }
  await w.clock.advance(KEEP_DAYS * DAY + HOUR)
  const SAID = `${FAILED}clear out its store (`
  let started = 0
  const startsRefusedARead = async (refuseTheReadNumbered: (n: number) => void, wasRefused: () => boolean, stop: () => void) => {
    let saidByTheClearingOut = 0
    let cleared = 0
    for (let n = 1; n <= 400 && cleared < 3; n++) {
      seed()
      w.logs.length = 0
      refuseTheReadNumbered(n)
      await again($, w, `s${(started += 1)}`)
      const refused = wasRefused()
      stop()
      const left = [w.store['result:o5'], w.store['resultAsked:o5']].filter(v => v !== undefined).length
      expect([0, 2]).toContain(left)
      expect(w.logs.join('\n')).not.toContain('was the cache cold')
      if (!refused) cleared += 1
      if (!w.logs.some(l => l.startsWith(SAID) && l.includes('the store could not be read'))) continue
      saidByTheClearingOut += 1
      expect(left).toBe(2)
      expect(w.logs.filter(l => l.includes('read the results waiting at this start'))).toEqual([])
    }
    expect(cleared).toBe(3)
    expect(kept(w)).toEqual([])
    expect(w.store['resultAsked:o5']).toBeUndefined()
    return saidByTheClearingOut
  }
  const versionedOnly = await startsRefusedARead(n => (w.tctl.readFailsAt = n), () => w.tctl.readFailsAt === undefined, () => (w.tctl.readFailsAt = undefined))
  const ofAnyKind = await startsRefusedARead(n => (w.ctl.readOfAnyKindFailsAt = n), () => w.ctl.readOfAnyKindFailsAt === undefined, () => (w.ctl.readOfAnyKindFailsAt = undefined))
  expect(versionedOnly).toBeGreaterThan(0)
  expect(ofAnyKind).toBeGreaterThan(versionedOnly)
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
  expect(w.kept('owed:')).toMatchObject([{ v: 4, id: 't1', kind: 'worded' }])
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
  expect(readOwed('t1', worded)).toMatchObject({ owed: { v: 4, kind: 'worded', due: { by: 'asked' }, parts: { header: 'Result' } } })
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
  // The hold is the first hook the feature registers on Bash; the one after it only looks once a command has returned.
  const record = (name: string, matcher: unknown) => ({
    catch: (c: Catch) => void (name === 'tool.call' && (matcher as { tool?: string } | undefined)?.tool === 'Bash' && (caught ??= c)),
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
  expect(of(w.events(), 'merge-size-waiting')).toMatchObject([{ pr: 34, state: 'OPEN', offers: ['o1'] }])
  w.tctl.mergesLand = true
  expect(await merge($, w)).toEqual(RAN)
  expect(of(w.events(), 'merge-size')).toMatchObject([{ offer: 'o1', pr: 34, counted: { files: 9, lines: 1261 } }])
  expect(of(w.decisions(), 'grew')).toHaveLength(1)
  const reads = lookups(w).length
  await later(w, MERGE_SIZE_WAIT.forMs + HOUR)
  expect(lookups(w)).toHaveLength(reads)
  expect(of(w.events(), 'merge-size')).toHaveLength(1)
  expect(of(w.events(), 'merge-size-waiting')).toHaveLength(1)
  expect(of(w.events(), 'merge-unsized')).toEqual([])
})

const later = async (w: TW, ms: number) => {
  await w.clock.advance(ms)
  await w.clock.settle()
}
const LARGE = { additions: 1200, deletions: 61, changedFiles: 9 }

test('#5847: a merge command that returns with its pull request still open is sized once GitHub says it merged, from a reading the guard takes by itself, and never twice', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr(LARGE)
  expect(MERGE_SIZE_WAIT).toEqual({ firstMs: 60_000, mostMs: 30 * 60_000, forMs: DAY, pulls: 20 })
  const returned = w.clock.now()
  expect(await merge($, w)).toEqual(RAN)
  expect(of(w.events(), 'merge-size')).toEqual([])
  const reads = lookups(w).length
  await later(w, MERGE_SIZE_WAIT.firstMs - 1)
  expect(lookups(w)).toHaveLength(reads)
  await later(w, 1)
  expect(lookups(w)).toHaveLength(reads + 1)
  expect(of(w.events(), 'merge-size')).toEqual([])
  w.tctl.prs['34'] = { ...pr(LARGE), state: 'MERGED' }
  await later(w, 2 * MERGE_SIZE_WAIT.firstMs)
  expect(lookups(w)).toHaveLength(reads + 2)
  expect(of(w.events(), 'merge-size')).toMatchObject([{ offer: 'o1', picked: 'bigger', pr: 34, stated: { files: 7, lines: 420 }, counted: { files: 9, lines: 1261 }, waitedMs: 3 * MERGE_SIZE_WAIT.firstMs }])
  expect(of(w.decisions(), 'grew')).toHaveLength(1)
  await later(w, MERGE_SIZE_WAIT.forMs + HOUR)
  expect(await merge($, w)).toEqual(RAN)
  expect(lookups(w).length).toBeLessThanOrEqual(reads + 4)
  expect(of(w.events(), 'merge-size')).toHaveLength(1)
  expect(of(w.decisions(), 'grew')).toHaveLength(1)
  expect(of(w.events(), 'merge-unsized')).toEqual([])
  expect(of(w.events(), 'merge-size-waiting')).toHaveLength(1)
  expect(of(w.events(), 'merge-size-waiting')[0]).toMatchObject({ pr: 34, state: 'OPEN', offers: ['o1'], until: iso(returned + MERGE_SIZE_WAIT.forMs) })
  expect(w.logs.filter(l => l.includes('the size of pull request'))).toEqual([])
})

test('#5847: a pull request still open a day after its merge command returned is written down as unsized once, and is read ever less often and then no more', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr(LARGE)
  expect(await merge($, w)).toEqual(RAN)
  const reads = lookups(w).length
  await later(w, HOUR)
  expect(lookups(w).length - reads).toBe(5)
  expect(of(w.events(), 'merge-unsized')).toEqual([])
  await later(w, MERGE_SIZE_WAIT.forMs)
  const read = lookups(w).length - reads
  expect(read).toBeGreaterThan(40)
  expect(read).toBeLessThan(60)
  expect(of(w.events(), 'merge-unsized')).toHaveLength(1)
  expect(of(w.events(), 'merge-unsized')[0]).toMatchObject({ pr: 34, state: 'OPEN', reads: read })
  expect(Number(of(w.events(), 'merge-unsized')[0]?.waitedMs)).toBeGreaterThanOrEqual(MERGE_SIZE_WAIT.forMs)
  w.tctl.prs['34'] = { ...pr(LARGE), state: 'MERGED' }
  await later(w, MERGE_SIZE_WAIT.forMs)
  expect(lookups(w).length - reads).toBe(read)
  expect(of(w.events(), 'merge-size')).toEqual([])
  expect(of(w.events(), 'merge-unsized')).toHaveLength(1)
})

test('#5847: a pull request closed while its size waited is written down as unsized with how long it waited, and read no more', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr(LARGE)
  expect(await merge($, w)).toEqual(RAN)
  w.tctl.prs['34'] = { ...pr(LARGE), state: 'CLOSED' }
  await later(w, MERGE_SIZE_WAIT.firstMs)
  expect(of(w.events(), 'merge-unsized')).toMatchObject([{ pr: 34, state: 'CLOSED', waitedMs: MERGE_SIZE_WAIT.firstMs }])
  const reads = lookups(w).length
  await later(w, MERGE_SIZE_WAIT.forMs)
  expect(lookups(w)).toHaveLength(reads)
  expect(of(w.events(), 'merge-size')).toEqual([])
  expect(of(w.events(), 'merge-unsized')).toHaveLength(1)
})

test('#5847: a waiting size whose reading fails is read again at its next turn, with nothing said, and is sized once GitHub answers', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr(LARGE)
  expect(await merge($, w)).toEqual(RAN)
  w.tctl.prs['34'] = 'HTTP 502: Bad Gateway'
  await later(w, MERGE_SIZE_WAIT.firstMs)
  expect(of(w.events(), 'merge-size')).toEqual([])
  expect(of(w.events(), 'merge-unsized')).toEqual([])
  expect(w.logs.filter(l => l.includes('the size of pull request'))).toEqual([])
  w.tctl.prs['34'] = { ...pr(LARGE), state: 'MERGED' }
  await later(w, 2 * MERGE_SIZE_WAIT.firstMs)
  expect(of(w.events(), 'merge-size')).toMatchObject([{ offer: 'o1', pr: 34, waitedMs: 3 * MERGE_SIZE_WAIT.firstMs }])
})

test('#5847: a first reading of the size that fails keeps the pull request waiting where its number is known, as unread and never as open, and it is sized once GitHub answers', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr(LARGE)
  w.tctl.prsOnMerge = { '34': 'HTTP 502: Bad Gateway' }
  expect(await merge($, w)).toEqual(RAN)
  expect(of(w.events(), 'merge-size-waiting')).toMatchObject([{ pr: 34, state: 'UNREAD', unread: 'HTTP 502: Bad Gateway', offers: ['o1'] }])
  expect(w.logs.filter(l => l.includes('the size of pull request'))).toEqual([])
  w.tctl.prs['34'] = { ...pr(LARGE), state: 'MERGED' }
  await later(w, MERGE_SIZE_WAIT.firstMs)
  expect(of(w.events(), 'merge-size')).toMatchObject([{ offer: 'o1', pr: 34, counted: { files: 9, lines: 1261 }, waitedMs: MERGE_SIZE_WAIT.firstMs }])
  expect(of(w.events(), 'merge-unsized')).toEqual([])
})

test('#5847: a first reading of the size whose answer does not read as a pull request keeps it waiting as unread too, with nothing said, and it is sized once GitHub answers', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr(LARGE)
  w.tctl.prsOnMerge = { '34': { state: 'MERGED' } }
  expect(await merge($, w)).toEqual(RAN)
  expect(of(w.events(), 'merge-size-waiting')).toMatchObject([{ pr: 34, state: 'UNREAD', unread: "gh's answer for the pull request does not read as one", offers: ['o1'] }])
  expect(of(w.events(), 'merge-size')).toEqual([])
  expect(w.logs.filter(l => l.includes('the size of pull request'))).toEqual([])
  w.tctl.prs['34'] = { ...pr(LARGE), state: 'MERGED' }
  await later(w, MERGE_SIZE_WAIT.firstMs)
  expect(of(w.events(), 'merge-size')).toMatchObject([{ offer: 'o1', pr: 34, counted: { files: 9, lines: 1261 }, waitedMs: MERGE_SIZE_WAIT.firstMs }])
  expect(of(w.events(), 'merge-unsized')).toEqual([])
})

test('#5847: a pull request whose last reading failed is written down as unread, with why, and never as open', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr(LARGE)
  expect(await merge($, w)).toEqual(RAN)
  w.tctl.prs['34'] = 'HTTP 502: Bad Gateway'
  await later(w, MERGE_SIZE_WAIT.forMs + HOUR)
  expect(of(w.events(), 'merge-unsized')).toHaveLength(1)
  expect(of(w.events(), 'merge-unsized')[0]).toMatchObject({ pr: 34, state: 'UNREAD', unread: 'HTTP 502: Bad Gateway' })
  expect(Number(of(w.events(), 'merge-unsized')[0]?.waitedMs)).toBeGreaterThanOrEqual(MERGE_SIZE_WAIT.forMs)
  expect(of(w.events(), 'merge-size')).toEqual([])
})

const waitingOn = (pull: number, offer: string, now: number, dueIn: number) => ({
  root: APP,
  main: APP,
  gh: { positionals: [String(pull)], unreadable: false },
  pr: String(pull),
  pull,
  jobs: [{ offer, picked: 'bigger', subject: SUBJECT }],
  began: now,
  next: now + dueIn,
  until: now + MERGE_SIZE_WAIT.forMs,
  reads: 0,
})

const leftWaiting = async ($: T$, on: On, dueIn: number, more: (now: number) => object[] = () => []) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = { ...pr(), state: 'MERGED' }
  w.tctl.prs['35'] = pr({ number: 35, ...LARGE })
  const now = w.clock.now()
  const left = [...more(now), waitingOn(35, 'o1', now, dueIn)]
  w.ctl.stateWritten = { key: 'results', change: v => ({ ...(v as Record<string, unknown>), waiting: left }) }
  expect(await merge($, w)).toEqual(RAN)
  expect(of(w.events(), 'merge-size').map(e => e.pr)).toEqual([34])
  return w
}

test('#5847: at most 20 sizes wait at once in a session, and the oldest past that is written down as unsized, as waiting and never as open', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr()
  const now = w.clock.now()
  const full = Array.from({ length: MERGE_SIZE_WAIT.pulls }, (_, i) => waitingOn(100 + i, 'o1', now, HOUR))
  w.ctl.stateWritten = { key: 'results', change: v => ({ ...(v as Record<string, unknown>), waiting: full }) }
  expect(await merge($, w)).toEqual(RAN)
  expect(of(w.events(), 'merge-unsized')).toEqual([])
  expect(await merge($, w)).toEqual(RAN)
  expect(of(w.events(), 'merge-unsized')).toMatchObject([{ pr: 100, state: 'WAITING', why: 'too-many-waiting', reads: 0 }])
  expect(of(w.events(), 'merge-size')).toEqual([])
})

test('#5847: a waiting size whose own step fails is said as a failure, and the others waiting are still read by the timer with no further command', KIT, async ($, on) => {
  const w = await leftWaiting($, on, MERGE_SIZE_WAIT.firstMs, now => [waitingOn(36, 'gone', now, MERGE_SIZE_WAIT.firstMs)])
  w.tctl.prs['36'] = { ...pr({ number: 36 }), state: 'MERGED' }
  expect(await w.call($, 'Bash', { command: 'ls' })).toEqual(RAN)
  const reads = lookups(w).length
  await later(w, MERGE_SIZE_WAIT.firstMs)
  expect(lookups(w)).toHaveLength(reads + 2)
  expect(w.logs.filter(l => l.startsWith(`${FAILED}log the size of pull request 36 once it has merged (offer gone is no longer stored)`))).toHaveLength(1)
  w.tctl.prs['35'] = { ...pr({ number: 35, ...LARGE }), state: 'MERGED' }
  await later(w, HOUR)
  expect(of(w.events(), 'merge-size').map(e => e.pr)).toEqual([34, 35])
  expect(w.logs.filter(l => l.includes('once it has merged'))).toHaveLength(1)
})

const MERGED_35 = { ...pr({ number: 35, ...LARGE }), state: 'MERGED' }

test('#5847: a waiting size GitHub says merged, whose size could not be written, is kept and said once as a failure, and is sized at a later reading', KIT, async ($, on) => {
  const w = await leftWaiting($, on, MERGE_SIZE_WAIT.firstMs)
  w.tctl.prs['35'] = MERGED_35
  expect(await w.call($, 'Bash', { command: 'ls' })).toEqual(RAN)
  w.ctl.getFails = true
  await later(w, MERGE_SIZE_WAIT.firstMs)
  expect(of(w.events(), 'merge-size').map(e => e.pr)).toEqual([34])
  expect(of(w.events(), 'merge-unsized')).toEqual([])
  expect(w.logs.filter(l => l.startsWith(`${FAILED}log the size of pull request 35 once it has merged (the store could not be read)`))).toHaveLength(1)
  await later(w, 2 * MERGE_SIZE_WAIT.firstMs)
  expect(of(w.events(), 'merge-size').map(e => e.pr)).toEqual([34])
  expect(w.logs.filter(l => l.includes('once it has merged'))).toHaveLength(1)
  w.ctl.getFails = false
  await later(w, 4 * MERGE_SIZE_WAIT.firstMs)
  expect(of(w.events(), 'merge-size').map(e => [e.pr, e.offer])).toEqual([[34, 'o1'], [35, 'o1']])
  expect(of(w.events(), 'merge-size')[1]).toMatchObject({ counted: { files: 9, lines: 1261 }, waitedMs: 7 * MERGE_SIZE_WAIT.firstMs })
  expect(of(w.events(), 'merge-unsized')).toEqual([])
  const reads = lookups(w).length
  await later(w, MERGE_SIZE_WAIT.forMs + HOUR)
  expect(lookups(w)).toHaveLength(reads)
  expect(of(w.events(), 'merge-size')).toHaveLength(2)
})

test('#5847: a merged pull request whose size could still not be written at its last reading is written down as unsized, as merged and with why, and read no more', KIT, async ($, on) => {
  const w = await leftWaiting($, on, 2 * DAY, now => [waitingOn(36, 'gone', now, MERGE_SIZE_WAIT.firstMs)])
  w.tctl.prs['36'] = { ...pr({ number: 36 }), state: 'MERGED' }
  expect(await w.call($, 'Bash', { command: 'ls' })).toEqual(RAN)
  await later(w, MERGE_SIZE_WAIT.forMs - HOUR)
  expect(of(w.events(), 'merge-unsized')).toEqual([])
  await later(w, 2 * HOUR)
  expect(of(w.events(), 'merge-unsized')).toHaveLength(1)
  expect(of(w.events(), 'merge-unsized')[0]).toMatchObject({ pr: 36, state: 'MERGED', failed: 'offer gone is no longer stored' })
  expect(Number(of(w.events(), 'merge-unsized')[0]?.waitedMs)).toBeGreaterThanOrEqual(MERGE_SIZE_WAIT.forMs)
  expect(w.logs.filter(l => l.includes('pull request 36 once it has merged'))).toHaveLength(1)
  const reads = lookups(w).length
  await later(w, 12 * HOUR)
  expect(lookups(w)).toHaveLength(reads)
  expect(of(w.events(), 'merge-unsized')).toHaveLength(1)
})

test('#5847: one job of a merged pull request whose size could not be written does not keep its other jobs from being sized, and none is sized twice', KIT, async ($, on) => {
  const w = await leftWaiting($, on, 2 * DAY, now => [{ ...waitingOn(36, 'gone', now, MERGE_SIZE_WAIT.firstMs), jobs: ['gone', 'o1'].map(offer => ({ offer, picked: 'bigger', subject: SUBJECT })) }])
  w.tctl.prs['36'] = { ...pr({ number: 36 }), state: 'MERGED' }
  expect(await w.call($, 'Bash', { command: 'ls' })).toEqual(RAN)
  await later(w, MERGE_SIZE_WAIT.firstMs)
  expect(of(w.events(), 'merge-size').map(e => [e.pr, e.offer])).toEqual([[34, 'o1'], [36, 'o1']])
  await later(w, HOUR)
  expect(of(w.events(), 'merge-size').map(e => [e.pr, e.offer])).toEqual([[34, 'o1'], [36, 'o1']])
  expect(w.logs.filter(l => l.includes('pull request 36 once it has merged'))).toHaveLength(1)
})

test('#5847: a merge whose size could not be written when its command returned is kept waiting, as merged and with why, said once, and sized at its next reading', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr(LARGE)
  w.tctl.mergesLand = true
  w.tctl.hangs = argv => {
    if (argv[0] === 'gh' && argv[2] === 'view' && w.reached.includes('Bash')) w.ctl.getFails = true
    return false
  }
  expect(await merge($, w)).toEqual(RAN)
  expect(of(w.events(), 'merge-size')).toEqual([])
  expect(of(w.events(), 'merge-size-waiting')).toMatchObject([{ pr: 34, state: 'MERGED', failed: 'the store could not be read', offers: ['o1'] }])
  expect(w.logs.filter(l => l.startsWith(`${FAILED}log the size of pull request 34 after its merge (the store could not be read)`))).toHaveLength(1)
  w.tctl.hangs = undefined
  w.ctl.getFails = false
  await later(w, MERGE_SIZE_WAIT.firstMs)
  expect(of(w.events(), 'merge-size')).toMatchObject([{ offer: 'o1', pr: 34, counted: { files: 9, lines: 1261 }, waitedMs: MERGE_SIZE_WAIT.firstMs }])
  expect(of(w.events(), 'merge-unsized')).toEqual([])
  expect(w.logs.filter(l => l.includes('the size of pull request 34'))).toHaveLength(1)
})

test('#5847: a waiting size that falls due while another pull request is being read is read by the timer a minute later, with no further command', KIT, async ($, on) => {
  const w = await leftWaiting($, on, MERGE_SIZE_WAIT.firstMs, now => [waitingOn(36, 'o1', now, MERGE_SIZE_WAIT.firstMs + 5_000)])
  w.tctl.prs['35'] = MERGED_35
  w.tctl.prs['36'] = { ...pr({ number: 36 }), state: 'MERGED' }
  w.tctl.takes = argv => (argv[0] === 'gh' && argv[2] === 'view' && argv[3] === '35' ? 10_000 : 0)
  expect(await w.call($, 'Bash', { command: 'ls' })).toEqual(RAN)
  await later(w, MERGE_SIZE_WAIT.firstMs)
  expect(of(w.events(), 'merge-size').map(e => e.pr)).toEqual([34])
  await later(w, 10_000)
  expect(of(w.events(), 'merge-size').map(e => e.pr)).toEqual([34, 35])
  await later(w, MERGE_SIZE_WAIT.firstMs - 1)
  expect(of(w.events(), 'merge-size').map(e => e.pr)).toEqual([34, 35])
  await later(w, 1)
  expect(of(w.events(), 'merge-size').map(e => e.pr)).toEqual([34, 35, 36])
  expect(w.logs.filter(l => l.includes('the size of pull request') || l.includes('whose size waits'))).toEqual([])
})

test('#5847: a waiting size is read by its number, so a new pull request opened on its branch after the merge is never sized in its place', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs[BRANCH] = pr(LARGE)
  expect(await merge($, w, `gh pr merge ${BRANCH} --squash`)).toEqual(RAN)
  expect(of(w.events(), 'merge-size-waiting')).toMatchObject([{ pr: 34, state: 'OPEN', offers: ['o1'] }])
  w.tctl.prs['34'] = { ...pr(LARGE), state: 'MERGED' }
  w.tctl.prs[BRANCH] = pr({ number: 35, additions: 5000, deletions: 0, changedFiles: 40 })
  w.tctl.prs['35'] = w.tctl.prs[BRANCH]
  await later(w, MERGE_SIZE_WAIT.firstMs)
  expect(lookups(w).at(-1)?.[3]).toBe('34')
  expect(of(w.events(), 'merge-size')).toMatchObject([{ offer: 'o1', pr: 34, counted: { files: 9, lines: 1261 }, waitedMs: MERGE_SIZE_WAIT.firstMs }])
  const reads = lookups(w).length
  await later(w, MERGE_SIZE_WAIT.forMs + HOUR)
  expect(lookups(w)).toHaveLength(reads)
  expect(of(w.events(), 'merge-size').map(e => e.pr)).toEqual([34])
  expect(of(w.events(), 'merge-size-waiting').map(e => e.pr)).toEqual([34])
  expect(of(w.events(), 'merge-unsized')).toEqual([])
  expect(w.logs.filter(l => l.includes('the size of pull request'))).toEqual([])
})

test('#5847: a size left waiting with no timer of this copy behind it is read after the next command that returns', KIT, async ($, on) => {
  const w = await leftWaiting($, on, MERGE_SIZE_WAIT.firstMs)
  const reads = lookups(w).length
  await later(w, HOUR)
  expect(lookups(w)).toHaveLength(reads)
  w.tctl.prs['35'] = { ...pr({ number: 35, ...LARGE }), state: 'MERGED' }
  expect(await w.call($, 'Bash', { command: 'ls' })).toEqual(RAN)
  expect(lookups(w)).toHaveLength(reads + 1)
  expect(of(w.events(), 'merge-size').map(e => [e.pr, e.offer])).toEqual([[34, 'o1'], [35, 'o1']])
  expect(of(w.events(), 'merge-size')[1]).toMatchObject({ counted: { files: 9, lines: 1261 }, waitedMs: HOUR })
  await later(w, MERGE_SIZE_WAIT.forMs)
  expect(await w.call($, 'Bash', { command: 'ls' })).toEqual(RAN)
  expect(lookups(w)).toHaveLength(reads + 1)
})

test('#5847: a command that returns before a waiting size is due reads nothing, and sets the reading that takes it when it is due', KIT, async ($, on) => {
  const w = await leftWaiting($, on, 2 * HOUR)
  const reads = lookups(w).length
  w.tctl.prs['35'] = { ...pr({ number: 35, ...LARGE }), state: 'MERGED' }
  await later(w, HOUR)
  expect(await w.call($, 'Bash', { command: 'ls' })).toEqual(RAN)
  expect(lookups(w)).toHaveLength(reads)
  await later(w, HOUR)
  expect(lookups(w)).toHaveLength(reads + 1)
  expect(of(w.events(), 'merge-size').map(e => e.pr)).toEqual([34, 35])
})

test('#5847: the merge command returns before any reading of its size is taken, however long GitHub takes to answer one', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.prs['34'] = pr(LARGE)
  w.tctl.hangs = argv => argv[0] === 'gh' && argv[1] === 'pr' && argv[2] === 'view' && argv.join(' ').includes('additions') && w.reached.includes('Bash')
  const sent = w.clock.now()
  const r = (await $.tool.call({ tool: 'Bash', tool_use_id: 'c1', command: MERGE } as never)) as R
  expect(r).toEqual(RAN)
  expect(w.clock.now() - sent).toBe(0)
  expect(w.hung).toEqual([])
  await later(w, HOUR)
  expect(w.hung.length).toBeGreaterThan(0)
  expect(w.hung[0]).toMatchObject({ from: sent })
  expect(Number(w.hung[0]?.to) - sent).toBeGreaterThan(1000)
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

test('R30: a merge command that only queues the merge is not sized until GitHub says the pull request merged', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await result($, ONE_TEN)
  w.tctl.mergesLand = true
  w.tctl.prs['34'] = pr()
  expect(await merge($, w, 'gh pr merge 34 --squash --auto')).toEqual(RAN)
  expect(of(w.events(), 'merge-size')).toEqual([])
  expect(of(w.events(), 'merge-unsized')).toEqual([])
  expect(of(w.events(), 'merge-size-waiting')).toMatchObject([{ pr: 34, state: 'OPEN' }])
  await later(w, HOUR)
  expect(of(w.events(), 'merge-size')).toEqual([])
  w.tctl.prs['34'] = { ...pr(), state: 'MERGED' }
  await later(w, HOUR)
  expect(of(w.events(), 'merge-size')).toMatchObject([{ offer: 'o1', pr: 34, counted: { files: 1, lines: 340 } }])
  expect(of(w.events(), 'merge-unsized')).toEqual([])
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
  await answeredUnread($, w, 'o1', HUNDRED)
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

// A merge is read through the store's versioned read, which a release this old refuses, so its job
// is reached only where the store keeps a live pass and neither its offer nor its record of claimed
// jobs: the read of the job's result is then the first to meet the old release.
test('R28: on a Claude Code too old for the guard, a merge held because its result cannot be read is never told to send the same merge again', KIT, async ($, on) => {
  const w = await app($, on)
  w.ctl.release = null
  await built($, w)
  w.tctl.prs['34'] = pr()
  for (const k of Object.keys(w.store)) if (k.startsWith('claimed:') || k.startsWith('offer:')) delete w.store[k]
  w.ctl.release = OLD_RELEASE
  const first = await merge($, w)
  expect(first.deny).toBe(`${HELD_UNREAD}${TOO_OLD}`)
  expect(of(w.events(), 'merge-held').at(-1)).toMatchObject({ pr: 34, offers: ['o1'], why: ['result-unread'] })
  expect(w.drawn.at(-1)).toMatchObject({ reason: `This merge of pull request #34 is held: the guard cannot read the result it keeps for ${SHOWN}.` })
  expect(JSON.stringify(w.drawn.at(-1))).not.toContain('again')
  const second = await merge($, w)
  expect(second.deny).toBe(`${HELD_UNREAD}${TOLD_BEFORE}`)
  expect(w.logs.filter(l => l === TOO_OLD)).toHaveLength(1)
})

test('on a Claude Code new enough, a result the store cannot be read for is still refused with the advice to send it again', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.readsLeft = 0
  const r = await result($, ONE_TEN)
  expect(r.deny).toBe(`${FAILED}read what it keeps for offer o1 (the store could not be read), so nothing was recorded; the error is kept in ~/.claude-bigger-is-better/errors.jsonl. Send it again, and if it fails again tell Dan.`)
  expect(kept(w)).toEqual([])
})
