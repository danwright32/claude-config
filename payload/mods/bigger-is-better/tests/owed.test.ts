import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { asked, askedPicker } from '../hooks/asked.ts'
import { pickedAt, storedOffer, versionsSaid } from '../hooks/offer.ts'
import { OWED_SOURCE, RELEASE_SCHEMA, URGENT_SCHEMA, dayOf, fieldsDropped, owed as owedFeature, pickAnswered, readOwed, releasedParts, remotelessSaid, urgentParts, type Owed } from '../hooks/owed.ts'
import { FORMAT_1_PICKED } from './stored-format-1.ts'
import { FORMAT_3_PICKED } from './stored-format-3.ts'
import { FORMAT_4_JUDGE } from './stored-format-4.ts'
import { EXEMPT_REASONS, KEEP_DAYS, URGENT_REASON, issueSubject, readPass } from '../hooks/passes.ts'
import { NONE, TWO } from './fixtures.ts'
import { APP, HANDED, KIT, KIT_SCOPE_LIVE, OLD_RELEASE, T0, T0_DAY, answered, ask, atRest, daysMeasured, engine, offer, offeredUnread, onBranch, said, start, treeWorld, zoneUnmeasured, type R, type T$, type TW } from './world.ts'

daysMeasured()

const URGENT = 'mcp__bigger-is-better__urgent'
const RELEASE = 'mcp__bigger-is-better__release'
const EXEMPT = 'mcp__bigger-is-better__exempt'
const DAY = 24 * 60 * 60 * 1000
const HOUR = 60 * 60 * 1000
const FAILED = 'The bigger is better guard could not '
const FILE = `${APP}/src/signin.ts`
const BROKEN = 'Sign in fails for every agent since the 2 PM deploy.'
const PATCH = { broken: BROKEN, path: FILE }
const iso = (ms: number) => new Date(ms).toISOString()

const tool = async ($: T$, name: string, input: object, extra: object = {}) => (await $.tool.call({ tool: name, tool_use_id: 't1', ...input, ...extra } as never)) as R
/** A turn's end, with what the guard does off its path settled. */
const end = async ($: T$, w: TW, active = false) => {
  const r = (await ($ as unknown as { classic: { Stop: (e: never) => Promise<unknown> } }).classic.Stop({ hook_event_name: 'Stop', stop_hook_active: active } as never)) as { block?: string }
  await w.clock.settle()
  return r
}
/** A world with the invented app checked out on a branch, and a session started. */
const app = async ($: T$, on: Parameters<typeof treeWorld>[1], branch = 'hotfix-signin', issues: number[] = [], isInteractive = true) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch(branch, issues)
  await start($, w, isInteractive)
  return w
}
const owedKept = (w: TW) => w.kept('owed:')
const passesKept = (w: TW) => w.kept('pass:')
const kinds = (lines: Record<string, unknown>[]) => lines.map(l => l.kind)
/** A later session in the same checkout and the same store. */
const again = async ($: T$, w: TW, session: string, isInteractive = true) => {
  w.tctl.session = session
  await start($, w, isInteractive)
}
/** The merge of the patch's pull request, run by the session and seen by the watcher. */
const merged = async ($: T$, w: TW, branch = 'hotfix-signin', pr = 31) => {
  w.tctl.prs[String(pr)] = { number: pr, state: 'MERGED', headRefName: branch, closingIssuesReferences: [] }
  await w.call($, 'Bash', { command: `gh pr merge ${pr} --squash` })
}
/** The call the guard hands over for one question it owes, read out of what it said. */
const callIn = (text: string, id: string): { questions: Record<string, unknown>[]; metadata: { source: string } } => {
  const line = text
    .replace('exactly this input: ', 'exactly this input:\n')
    .split('\n')
    .find(l => l.startsWith('{') && l.includes(`"${OWED_SOURCE}:${id}"`))
  if (line === undefined) throw new Error(`no call for ${id} in: ${text}`)
  return JSON.parse(line)
}
const RECOMMEND = 'mcp__bigger-is-better__recommend'
const NEEDS = 'It is not asked yet: it needs your recommendation first.'
/** The session's recommendation on question `id`, and the call the guard then hands over. */
const recommended = async ($: T$, id: string, chose: string, why: string) => {
  const r = (await $.tool.call({ tool: RECOMMEND, tool_use_id: `rec-${id}`, question: id, why, recommend: chose } as never)) as R
  expect(r.deny).toBeUndefined()
  return callIn(said(r), id)
}

// The questions as Dan reads them, written out here and never taken from the code under test.
// Each is drawn with the recommendation the tests below give it.
const PATCH_WHY = 'The patch covers it.'
const MERGED_QUESTION = [
  'The urgent patch for hotfix-signin in app: build the deeper fix, now that it is merged?',
  '',
  `The patch merged on ${T0_DAY}, as pull request #31.`,
  '',
  'What broke: Sign in fails for every agent since the 2 PM deploy.',
  '',
  `Recommended: Keep the patch. ${PATCH_WHY}`,
].join('\n')
const PATCH_OPTIONS = [
  { label: 'Keep the patch (Recommended)', description: '' },
  { label: 'Start the deeper fix', description: '' },
]
const KEEP_WHY = 'Ten minutes is fresh enough.'
const RETURN_QUESTION = [
  'The bigger version of making the report page faster: build it as well?',
  '',
  `What you asked for was built on ${T0_DAY}, while you slept.`,
  '',
  "Risk: a failed nightly run leaves yesterday's figures",
  '',
  'Recurring cost: one scheduled job a night',
  '',
  'You get: the page loads in 0.4 seconds',
  '',
  `Recommended: Stop at what was built. ${KEEP_WHY}`,
].join('\n')
const RETURN_OPTIONS = [
  { label: 'Stop at what was built (Recommended)', description: '' },
  { label: 'Build the bigger version too', description: '' },
]

// ---- The tools ----

// Each time is built from this machine's own calendar, so the test holds in every zone. On a
// machine whose zone is UTC a day read in UTC passes it too; anywhere else that reading is a day
// off on one side of midnight or the other.
test("the day of a time is the calendar day in this machine's own zone, on each side of its midnight and of the turn of a year", () => {
  expect(dayOf(new Date(2026, 11, 2, 23, 30).getTime())).toBe('2026-12-02')
  expect(dayOf(new Date(2026, 11, 3, 0, 30).getTime())).toBe('2026-12-03')
  expect(dayOf(new Date(2025, 11, 31, 23, 59, 59).getTime())).toBe('2025-12-31')
  expect(dayOf(new Date(2026, 0, 1, 0, 0, 0).getTime())).toBe('2026-01-01')
})

test('the days these tests name are said to be unmeasured on a machine whose zone puts their clock on the day before or the day after, and nothing is said where it is the day they name', () => {
  expect(zoneUnmeasured(T0_DAY)).toBeUndefined()
  for (const other of ['2026-12-03', '2026-12-01']) {
    expect(zoneUnmeasured(other)).toContain('UNMEASURED, and no fault of the guard')
    expect(zoneUnmeasured(other)).toContain(`This machine's zone puts it on ${other}`)
  }
})

test('a start registers the urgent and release tools beside the others, each to load through tool search', KIT, async ($, on) => {
  const w = await app($, on)
  expect(w.tools.map(t => t.name)).toContain('urgent')
  expect(w.tools.map(t => t.name)).toContain('release')
  expect(w.tools.filter(t => ['urgent', 'release'].includes(t.name)).map(t => t.isDeferred)).toEqual([true, true])
  expect(Object.keys(URGENT_SCHEMA.properties)).toEqual(['broken', 'path'])
  expect(URGENT_SCHEMA.required).toEqual(['broken', 'path'])
  expect(Object.keys(RELEASE_SCHEMA.properties)).toEqual(['offer', 'path'])
})

// ---- Urgent ----

test('R8: an urgent patch passes at once: the pass is kept with what is broken, a deeper fix is on record as owed, and Dan is shown a line', KIT, async ($, on) => {
  const w = await app($, on)
  const r = await tool($, URGENT, PATCH)
  expect(r.deny).toBeUndefined()
  expect(passesKept(w)).toHaveLength(1)
  expect(passesKept(w)[0]).toMatchObject({ kind: 'exempt', from: 'tool', subject: `${APP}@hotfix-signin`, exempt: { reason: 'urgent patch', why: BROKEN, files: [], lines: 0 } })
  expect(owedKept(w)).toHaveLength(1)
  expect(owedKept(w)[0]).toMatchObject({ v: 1, id: 't1', kind: 'urgent', subject: `${APP}@hotfix-signin`, main: APP, branch: 'hotfix-signin', broken: BROKEN, session: 's1' })
  expect(owedKept(w)[0]?.due).toBeUndefined()
  expect(w.logs).toEqual([
    'Urgent patch, with no bigger version offered first: Sign in fails for every agent since the 2 PM deploy. For hotfix-signin in app. The deeper fix is offered to you once the patch merges. The pass is for this session only.',
  ])
  expect(kinds(w.decisions())).toEqual(['owed', 'exempt'])
  expect(w.decisions()[0]).toMatchObject({ owed: 't1', owedKind: 'urgent', broken: BROKEN })
  expect(w.decisions()[1]).toMatchObject({ reason: 'urgent patch', why: BROKEN, owed: 't1' })
  expect(said(r)).toContain('never when you say so')
})

test('an urgent pass with no owed record in the store is not given: the record is written first and read back', KIT, async ($, on) => {
  const w = await app($, on)
  w.tctl.lost = 'owed:'
  const r = await tool($, URGENT, PATCH)
  expect(r.deny).toContain(`${FAILED}keep the record that a deeper fix is owed`)
  expect(r.deny).toContain('no urgent pass was given')
  expect(r.deny).toMatch(/\. Send it again, and if it fails again tell Dan\.$/)
  expect(passesKept(w)).toEqual([])
  expect(owedKept(w)).toEqual([])
  expect(kinds(w.decisions())).toEqual([])
  expect(w.errors()).toHaveLength(1)
})

test('an urgent pass that cannot be kept leaves no owed record behind', KIT, async ($, on) => {
  const w = await app($, on)
  // The first conditional write is the owed record, the second the pass.
  w.tctl.writeFailsAt = 2
  const r = await tool($, URGENT, PATCH)
  expect(r.deny).toContain(`${FAILED}keep the pass for this urgent patch`)
  expect(r.deny).toMatch(/\. Send it again, and if it fails again tell Dan\.$/)
  expect(passesKept(w)).toEqual([])
  expect(owedKept(w)).toEqual([])
  expect(kinds(w.decisions())).toEqual([])
})

test('an urgent patch needs a sentence saying what is broken and for whom, a path in a checkout, and the main session', KIT, async ($, on) => {
  const w = await app($, on)
  for (const [input, fault] of [
    [{ path: FILE }, '"broken" must say what is broken and for whom'],
    [{ broken: 'broken', path: FILE }, '"broken" must say what is broken and for whom'],
    [{ broken: 'it is urgent', path: FILE }, '"broken" must say what is broken and for whom'],
    [{ broken: 'Sign in fails\nfor every agent', path: FILE }, '"broken" must be one line'],
    [{ broken: `Sign in fails ${'for every agent '.repeat(12)}`, path: FILE }, '"broken" must be at most 160 characters'],
    [{ broken: BROKEN, path: 'src/signin.ts' }, '"path" must be the absolute path'],
    [{ broken: BROKEN, path: FILE, reason: 'urgent' }, 'the urgent tool has no place for "reason"'],
  ] as const) {
    const r = await tool($, URGENT, input)
    expect(r.deny).toContain(fault)
    expect(r.deny).toContain('Nothing was recorded.')
  }
  expect((await tool($, URGENT, PATCH, { agentId: 'a1' })).deny).toContain('Only the main session declares an urgent patch.')
  expect((await tool($, URGENT, { broken: BROKEN, path: '/elsewhere/notes.txt' })).deny).toContain('is in no git checkout')
  expect(passesKept(w)).toEqual([])
  expect(owedKept(w)).toEqual([])
  expect(w.events().filter(e => e.kind === 'urgent-refused').map(e => e.why)).toEqual(['input', 'input', 'input', 'input', 'input', 'input', 'input', 'subagent', 'no-checkout'])
})

test("a branch already built under Dan's pick gets no urgent pass, and nothing is written for it", KIT, async ($, on) => {
  const w = await app($, on, '12-faster-report', [12])
  await answered($, w, 'o1')
  await tool($, 'mcp__bigger-is-better__claim', { offer: 'o1', path: FILE })
  const r = await tool($, URGENT, PATCH)
  expect(r.deny).toContain("12-faster-report in app is already being built under Dan's pick (offer o1)")
  expect(passesKept(w)).toHaveLength(1)
  expect(passesKept(w)[0]).toMatchObject({ kind: 'claimed' })
  expect(owedKept(w)).toEqual([])
})

// A worktree's folder before the worktree is made: inside the main checkout, and not on disk.
const UNMADE = `${APP}/.claude/worktrees/hotfix-signin`
const NOT_THERE = `${UNMADE} is not on disk yet, so the guard cannot tell which checkout and branch this job is built in. Nothing was recorded.`

test("an urgent patch refuses a path that is not on disk, and is not judged by the pass of the checkout above it", KIT, async ($, on) => {
  const w = await app($, on, '12-faster-report', [12])
  await answered($, w, 'o1')
  await tool($, 'mcp__bigger-is-better__claim', { offer: 'o1', path: FILE })
  w.tctl.gone = [UNMADE]
  const r = await tool($, URGENT, { broken: BROKEN, path: UNMADE })
  expect(r.deny).toBe(`${NOT_THERE} Make the worktree, then send the urgent patch again with its folder as the path.`)
  expect(passesKept(w).map(p => p.kind)).toEqual(['claimed'])
  expect(owedKept(w)).toEqual([])
  expect(w.events().filter(e => e.kind === 'urgent-refused').map(e => e.why)).toEqual(['path-not-there'])
})

test('an urgent patch declared again for the same branch keeps one owed record, with the newer words', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  const r = (await $.tool.call({ tool: URGENT, tool_use_id: 't2', broken: 'Sign in and sign up both fail for every agent.', path: FILE } as never)) as R
  expect(r.deny).toBeUndefined()
  expect(owedKept(w)).toHaveLength(1)
  expect(owedKept(w)[0]).toMatchObject({ id: 't1', broken: 'Sign in and sign up both fail for every agent.' })
})

test('the exempt tool does not take the urgent reason, which only the urgent tool writes, and a stored urgent pass reads as a pass', KIT, async ($, on) => {
  const w = await app($, on)
  expect([...EXEMPT_REASONS]).not.toContain(URGENT_REASON)
  const r = await tool($, EXEMPT, { reason: URGENT_REASON, why: 'patching the sign in', kindOfWork: 'bug fix', whatItIsFor: 'customer screen', path: FILE })
  expect(r.deny).toContain('"reason" must be one of: small mechanical edit, notes or docs only')
  expect(passesKept(w)).toEqual([])
  await tool($, URGENT, PATCH)
  expect(readPass(`${APP}@hotfix-signin`, passesKept(w)[0])).toMatchObject({ pass: { exempt: { reason: 'urgent patch' } } })
})

// ---- When the owed offer comes due, and the turn's end ----

test("the session's word does not make the offer due: with no merge seen, the turn ends and the record still waits", KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  expect((await end($, w)).block).toBeUndefined()
  expect(owedKept(w)[0]?.due).toBeUndefined()
  expect(kinds(w.decisions())).toEqual(['owed', 'exempt'])
})

test('R8: once the guard sees the patch merge, the turn end is held with the question to ask, worded by the guard', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  await merged($, w)
  const r = await end($, w)
  expect(r.block).toContain('The bigger is better guard owes Dan 1 question before this turn ends.')
  expect(owedKept(w)[0]).toMatchObject({ due: { by: 'merged', pr: 31 } })
  expect(w.decisions().find(l => l.kind === 'owed-due')).toMatchObject({ owed: 't1', by: 'merged', pr: 31 })
  expect(r.block).toContain(NEEDS)
  const call = await recommended($, 't1', 'patch', PATCH_WHY)
  expect(call.questions).toEqual([{ question: MERGED_QUESTION, header: 'Deeper fix', options: PATCH_OPTIONS, multiSelect: false }])
  expect(call.metadata).toEqual({ source: 'bigger-is-better-owed:t1' })
})

test('the turn end hold fires once for a question in a chain of turn ends, and again in the next chain while it is unanswered', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  await merged($, w)
  expect((await end($, w)).block).toContain('owes Dan 1 question')
  expect((await end($, w, true)).block).toBeUndefined()
  expect((await end($, w, true)).block).toBeUndefined()
  expect((await end($, w)).block).toContain('owes Dan 1 question')
  expect(w.events().filter(e => e.kind === 'owed-held')).toHaveLength(2)
})

test('the turn end is never held when nobody is at the prompt: a headless session, and a session whose start never said', KIT, async ($, on) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('hotfix-signin')
  // No start has run, so whether anybody is at the prompt is not known.
  await tool($, URGENT, PATCH)
  await merged($, w)
  expect((await end($, w)).block).toBeUndefined()
  expect(owedKept(w)[0]).toMatchObject({ due: { by: 'merged' } })
  await start($, w, false)
  expect((await end($, w)).block).toBeUndefined()
  await start($, w, true)
  expect((await end($, w)).block).toContain('owes Dan 1 question')
})

test('while Dan is away the turn end is not held, and it is once he is home', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  await merged($, w)
  w.tctl.place = 'away'
  expect((await end($, w)).block).toBeUndefined()
  expect(w.tctl.notes).toEqual([])
  w.tctl.place = undefined
  expect((await end($, w)).block).toContain('owes Dan 1 question')
})

test('while Dan is asleep a due question is noted for the morning report, once, and the turn end is not held', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  await merged($, w)
  w.tctl.asleep = true
  expect((await end($, w)).block).toBeUndefined()
  expect((await end($, w)).block).toBeUndefined()
  expect(w.tctl.notes).toHaveLength(1)
  expect(w.tctl.notes[0]).toMatchObject({ kind: 'question', cwd: APP, options: ['Start the deeper fix', 'Keep the patch'] })
  expect(String(w.tctl.notes[0]?.text)).toContain(`The patch merged on ${T0_DAY}, as pull request #31.`)
  expect(w.events().filter(e => e.kind === 'owed-noted')).toHaveLength(1)
  w.tctl.asleep = false
  expect((await end($, w)).block).toContain('owes Dan 1 question')
})

test('asleep, the reading of the sleep predicate alone keeps the turn end unheld: scope modes cannot say whether Dan is away, nothing is held and the question is noted', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  await merged($, w)
  w.tctl.asleep = true
  w.tctl.awayFails = true
  expect((await end($, w)).block).toBeUndefined()
  expect((await end($, w, true)).block).toBeUndefined()
  expect(w.events().filter(e => e.kind === 'owed-held')).toEqual([])
  // Asleep is settled first, so the member that fails is never asked.
  expect(w.events().filter(e => e.kind === 'scope-unread')).toEqual([])
  expect(w.tctl.notes).toHaveLength(1)
})

test('asleep, a hold from a hook beneath stands alone: the guard adds no question for the session to ask', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  await merged($, w)
  w.tctl.asleep = true
  w.tctl.awayFails = true
  w.ctl.stopBlock = 'A card is still owed for pull request 31.'
  expect((await end($, w)).block).toBe('A card is still owed for pull request 31.')
  w.tctl.asleep = false
  w.tctl.awayFails = false
  expect((await end($, w)).block).toContain('A card is still owed for pull request 31.\n\nThe bigger is better guard owes Dan 1 question')
})

test('a question passed over while Dan slept stays stored and unanswered, and once he is awake the next session start lists it and its first turn end is held', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  await merged($, w)
  w.tctl.asleep = true
  w.tctl.awayFails = true
  expect((await end($, w)).block).toBeUndefined()
  expect(owedKept(w)).toHaveLength(1)
  expect(owedKept(w)[0]).toMatchObject({ id: 't1', due: { by: 'merged', pr: 31 } })
  expect(owedKept(w)[0]?.answer).toBeUndefined()
  expect(kinds(w.decisions())).not.toContain('owed-answered')
  w.tctl.asleep = false
  w.tctl.awayFails = false
  await again($, w, 's2')
  expect(w.logs.at(-1)).toContain('has 1 question waiting on you in app: the deeper fix after the urgent patch for hotfix-signin in app')
  expect((await end($, w)).block).toContain('owes Dan 1 question')
})

test('awake and at the prompt the turn end is held, and the sleep predicate is read at each turn end, never remembered from an earlier one', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  await merged($, w)
  w.tctl.asleep = false
  expect((await end($, w)).block).toContain('owes Dan 1 question')
  w.tctl.asleep = true
  expect((await end($, w)).block).toBeUndefined()
  expect(w.tctl.notes).toHaveLength(1)
  w.tctl.asleep = false
  expect((await end($, w)).block).toContain('owes Dan 1 question')
  expect(w.events().filter(e => e.kind === 'owed-held')).toHaveLength(2)
})

test('scope modes not loaded reads as home and awake', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  await merged($, w)
  expect((await end($, w)).block).toContain('owes Dan 1 question')
})
test('a scope modes that cannot answer reads as home and awake', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  await merged($, w)
  w.tctl.scopeFails = true
  expect((await end($, w)).block).toContain('owes Dan 1 question')
})

test('a hold from a hook beneath is kept beside the guard’s, and stands alone when the guard holds nothing'.replace('’', "'"), KIT, async ($, on) => {
  const w = await app($, on)
  w.ctl.stopBlock = 'A card is still owed for pull request 31.'
  expect((await end($, w)).block).toBe('A card is still owed for pull request 31.')
  await tool($, URGENT, PATCH)
  await merged($, w)
  const block = (await end($, w)).block ?? ''
  expect(block.startsWith('A card is still owed for pull request 31.\n\nThe bigger is better guard owes Dan 1 question')).toBe(true)
})

test("a session is held for a question of its own repository or of its own making, and for no other session's question in another repository", KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  await merged($, w)
  await end($, w)
  const kept = owedKept(w)[0] as Record<string, unknown>
  w.store['owed:t1'] = { ...kept, main: '/w/other', subject: '/w/other@hotfix-signin' }
  // Its own making: the session that declared the patch is held wherever the patch was.
  expect((await end($, w)).block).toContain('owes Dan 1 question')
  await again($, w, 's2')
  expect((await end($, w)).block).toBeUndefined()
  w.store['owed:t1'] = kept
  expect((await end($, w)).block).toContain('owes Dan 1 question')
})

test("a session start lists the questions of its own repository and none of another repository's", KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  await merged($, w)
  const kept = owedKept(w)[0] as Record<string, unknown>
  w.store['owed:t1'] = { ...kept, main: '/w/other', subject: '/w/other@hotfix-signin' }
  const before = w.logs.length
  await again($, w, 's2')
  expect(w.logs.slice(before)).toEqual([])
  expect(w.events().filter(e => e.kind === 'owed-listed')).toEqual([])
  w.store['owed:t1'] = kept
  await again($, w, 's3')
  expect(w.logs.slice(before).length).toBe(1)
  expect(w.logs.at(-1)).toContain('has 1 question waiting on you in app: the deeper fix after the urgent patch for hotfix-signin in app')
})

test('an urgent question listed before it is put into words is named as the list names it once it is, from one home', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  // Due and not yet in words, as a merge leaves one whose words could not be built then.
  const first = owedKept(w)[0] as Record<string, unknown>
  expect(first).toMatchObject({ v: 1 })
  w.store['owed:t1'] = { ...first, due: { at: iso(T0), by: 'merged', pr: 31 } }
  await again($, w, 's2')
  const listed = /waiting on you in app: (.*) \(merged, made /.exec(w.logs.at(-1) ?? '')?.[1]
  expect(listed).toBeDefined()
  await end($, w)
  const worded = owedKept(w)[0] as Record<string, unknown>
  expect(worded).toMatchObject({ v: 4 })
  expect(worded.called).toBe(listed)
})

// ---- A merge this session did not run, found with gh ----

test('a patch merged outside the session is found at the next start in that repository, and one merged before the patch was declared is not taken for it', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  w.tctl.lists['hotfix-signin'] = [{ number: 7, state: 'MERGED', mergedAt: iso(T0 - 30 * DAY), url: 'https://github.com/sam/app/pull/7' }]
  await w.clock.advance(HOUR)
  await again($, w, 's2')
  expect(owedKept(w)[0]?.due).toBeUndefined()
  expect(w.logs.at(-1)).toBe(
    'The bigger is better guard is waiting to see 1 urgent patch merge in app: the patch for hotfix-signin in app (made 1 hour ago). The deeper fix is offered once it does. To settle one now, tell the session to ask you about it.',
  )
  w.tctl.lists['hotfix-signin'] = [...(w.tctl.lists['hotfix-signin'] as Record<string, unknown>[]), { number: 31, state: 'MERGED', mergedAt: iso(T0 + 2 * HOUR), url: 'https://github.com/sam/app/pull/31' }]
  await w.clock.advance(2 * HOUR)
  await again($, w, 's3')
  expect(owedKept(w)[0]).toMatchObject({ due: { by: 'merged', pr: 31 } })
  expect(w.logs.at(-1)).toBe(
    'The bigger is better guard has 1 question waiting on you in app: the deeper fix after the urgent patch for hotfix-signin in app (merged, made 3 hours ago). The session asks at the end of its first turn.',
  )
  expect((await end($, w)).block).toContain('owes Dan 1 question')
})

test('a patch whose pull request is open comes due when is it live says it is live, and waits while it says anything else', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  w.tctl.lists['hotfix-signin'] = [{ number: 31, state: 'OPEN', mergedAt: null, url: 'https://github.com/sam/app/pull/31' }]
  w.tctl.verdicts['sam/app#31'] = 'deploying'
  await end($, w)
  expect(owedKept(w)[0]?.due).toBeUndefined()
  w.tctl.verdicts['sam/app#31'] = 'live'
  // gh is asked about one record no more often than every ten minutes.
  await end($, w)
  expect(owedKept(w)[0]?.due).toBeUndefined()
  await w.clock.advance(11 * 60 * 1000)
  expect((await end($, w)).block).toBeUndefined()
  expect(owedKept(w)[0]).toMatchObject({ due: { by: 'live', pr: 31 } })
  const block = (await end($, w)).block ?? ''
  expect(block).toContain(NEEDS)
  expect(JSON.stringify((await recommended($, 't1', 'patch', PATCH_WHY)).questions)).toContain(`The patch was live on ${T0_DAY}, as pull request #31, by its is it live card.`)
})

test('with is it live not loaded an open pull request is not yet live', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  w.tctl.lists['hotfix-signin'] = [{ number: 31, state: 'OPEN', mergedAt: null, url: 'https://github.com/sam/app/pull/31' }]
  await end($, w)
  expect(owedKept(w)[0]?.due).toBeUndefined()
  expect(w.counts.gh.filter(a => a[2] === 'list')).toHaveLength(1)
})

test('gh failing leaves the record waiting and is said as the guard’s own failure'.replace('’', "'"), KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  w.tctl.lists['hotfix-signin'] = 'HTTP 502'
  await again($, w, 's2')
  expect(owedKept(w)[0]?.due).toBeUndefined()
  expect(w.logs.some(l => l.startsWith(`${FAILED}ask GitHub whether an urgent patch merged`))).toBe(true)
  expect(w.logs.at(-1)).toContain('is waiting to see 1 urgent patch merge in app')
})

test('a start that asked GitHub about a patch is not followed by a turn end asking again inside ten minutes, so one failure is said once', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  w.tctl.lists['hotfix-signin'] = 'HTTP 502'
  await again($, w, 's2')
  const said = () => w.logs.filter(l => l.startsWith(`${FAILED}ask GitHub whether an urgent patch merged`)).length
  expect(said()).toBe(1)
  await end($, w)
  expect(said()).toBe(1)
  await w.clock.advance(11 * 60 * 1000)
  await end($, w)
  expect(said()).toBe(2)
})

// ---- A checkout with no GitHub remote ----

// What gh answers a list of pull requests with in each case, as tests/measured-4181-remotes.txt records it.
const GH_NO_REMOTES = 'no git remotes found'
const GH_NOT_GITHUB = 'none of the git remotes configured for this repository point to a known GitHub host. To tell gh about a new GitHub host, please use `gh auth login`'
const GH_SIGNED_OUT = 'To get started with GitHub CLI, please run:  gh auth login\nAlternatively, populate the GH_TOKEN environment variable with a GitHub API authentication token.'
// The lines as Dan reads them, written out here and never taken from the code under test.
const SETTLE = 'The deeper fix after it comes due only from a merge the guard sees itself, and this is said once. To settle it, tell the session to ask you about it.'
const NO_REMOTE_SAID = `The bigger is better guard cannot ask GitHub whether the urgent patch for hotfix-signin in app merged: git lists no remote for app. ${SETTLE}`
const NOT_GITHUB_SAID = `The bigger is better guard cannot ask GitHub whether the urgent patch for hotfix-signin in app merged: gh finds no GitHub host among the remotes of app. ${SETTLE}`
const NO_REMOTE_LISTED = (made: string) =>
  `The bigger is better guard cannot ask GitHub about 1 urgent patch in app, where the checkout has no GitHub remote: the patch for hotfix-signin in app (made ${made}). The deeper fix after it comes due only from a merge the guard sees itself. To settle it, tell the session to ask you about it.`
const ASK_FAILED = `${FAILED}ask GitHub whether an urgent patch merged`
const MINUTES = 60 * 1000
/** The app's checkout as git and gh answer for it: with no remote, or with one gh cannot use. */
const remoteIs = (w: TW, remote: string | null, gh: string, exit = 1) => {
  w.trees[APP] = { ...onBranch('hotfix-signin'), remote }
  w.tctl.lists['hotfix-signin'] = gh
  w.tctl.listExit = exit
}
const failures = (w: TW) => w.logs.filter(l => l.startsWith(ASK_FAILED)).length
const marked = (w: TW) => w.events().filter(e => e.kind === 'owed-remoteless')

test('a checkout git lists no remote for is said once for a patch, kept on the stored question, and not said again at a turn end, after ten minutes, or in a new session', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  remoteIs(w, null, GH_NO_REMOTES)
  await w.clock.advance(HOUR)
  const before = w.logs.length
  await again($, w, 's2')
  expect(w.logs.slice(before)).toEqual([NO_REMOTE_SAID])
  expect(owedKept(w)[0]).toMatchObject({ v: 3, kind: 'urgent', broken: BROKEN, remoteless: { at: iso(T0 + HOUR), why: 'no-remote' } })
  expect(owedKept(w)[0]?.due).toBeUndefined()
  expect(marked(w)).toMatchObject([{ owed: 't1', why: 'no-remote', subject: `${APP}@hotfix-signin` }])
  expect(w.events().filter(e => e.kind === 'owed-listed').at(-1)).toMatchObject({ due: 0, waiting: 0, remoteless: 1 })
  await end($, w)
  await w.clock.advance(11 * MINUTES)
  await end($, w)
  await w.clock.advance(11 * MINUTES)
  expect((await end($, w)).block).toBeUndefined()
  expect(w.logs.slice(before)).toEqual([NO_REMOTE_SAID])
  expect(w.errors()).toEqual([])
  await again($, w, 's3')
  expect(w.logs.slice(before)).toEqual([NO_REMOTE_SAID, NO_REMOTE_LISTED('1 hour ago')])
  await w.clock.advance(3 * DAY)
  await again($, w, 's4')
  expect(w.logs.slice(before)).toEqual([NO_REMOTE_SAID, NO_REMOTE_LISTED('1 hour ago'), NO_REMOTE_LISTED('3 days ago')])
  expect(marked(w)).toHaveLength(1)
  expect(failures(w)).toBe(0)
})

test('a turn end that finds the checkout has no remote says it once too, and the later turn ends of that session say nothing', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  remoteIs(w, null, GH_NO_REMOTES)
  const before = w.logs.length
  await w.clock.advance(11 * MINUTES)
  await end($, w)
  expect(w.logs.slice(before)).toEqual([NO_REMOTE_SAID])
  await w.clock.advance(11 * MINUTES)
  await end($, w)
  await w.clock.advance(11 * MINUTES)
  await end($, w)
  expect(w.logs.slice(before)).toEqual([NO_REMOTE_SAID])
  expect(w.counts.gh.filter(a => a[2] === 'list')).toHaveLength(3)
})

test('gh finding no GitHub host among the remotes is said once in its own words, and no other account is asked', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  remoteIs(w, 'git@git.example.invalid:sam/app.git', GH_NOT_GITHUB)
  const before = w.logs.length
  await again($, w, 's2')
  await w.clock.advance(11 * MINUTES)
  await end($, w)
  expect(w.logs.slice(before)).toEqual([NOT_GITHUB_SAID])
  expect(owedKept(w)[0]).toMatchObject({ v: 3, remoteless: { why: 'no-github-remote' } })
  expect(w.counts.gh.filter(a => a[1] === 'auth')).toEqual([])
})

test('gh not signed in is said as the guard’s own failure each time it is asked, in a checkout that has a remote, and nothing is kept on the question'.replace('’', "'"), KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  remoteIs(w, 'git@github.com:sam/app.git', GH_SIGNED_OUT, 4)
  await again($, w, 's2')
  expect(failures(w)).toBe(1)
  expect(w.logs.find(l => l.startsWith(ASK_FAILED))).toContain('(To get started with GitHub CLI, please run:  gh auth login)')
  await w.clock.advance(11 * MINUTES)
  await end($, w)
  expect(failures(w)).toBe(2)
  await again($, w, 's3')
  expect(failures(w)).toBe(3)
  expect(owedKept(w)[0]).toMatchObject({ v: 1 })
  expect(owedKept(w)[0]?.remoteless).toBeUndefined()
  expect(marked(w)).toEqual([])
  expect(w.logs.at(-1)).toContain('is waiting to see 1 urgent patch merge in app')
})

test('gh not signed in, in a checkout git lists no remote for, is the missing remote: said once', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  remoteIs(w, null, GH_SIGNED_OUT, 4)
  const before = w.logs.length
  await again($, w, 's2')
  await w.clock.advance(11 * MINUTES)
  await end($, w)
  expect(w.logs.slice(before)).toEqual([NO_REMOTE_SAID])
})

test('a cause that cannot be classified is said as the guard’s own failure every time: words of gh’s the guard does not know, and remotes git could not list'.replaceAll('’', "'"), KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  remoteIs(w, 'git@github.com:sam/app.git', 'no git remotes were found in this place')
  await again($, w, 's2')
  expect(failures(w)).toBe(1)
  remoteIs(w, null, GH_SIGNED_OUT, 4)
  w.tctl.remotesFail = true
  await w.clock.advance(11 * MINUTES)
  await end($, w)
  expect(failures(w)).toBe(2)
  remoteIs(w, 'git@github.com:sam/app.git', 'HTTP 403: API rate limit exceeded')
  w.tctl.remotesFail = false
  await w.clock.advance(11 * MINUTES)
  await end($, w)
  expect(failures(w)).toBe(3)
  expect(owedKept(w)[0]?.remoteless).toBeUndefined()
  expect(marked(w)).toEqual([])
})

test('the saying comes before the record of it: where the question cannot be written the line is said, the write is the guard’s own failure, and the line is said again the next time'.replace('’', "'"), KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  remoteIs(w, null, GH_NO_REMOTES)
  const before = w.logs.length
  w.tctl.lost = 'owed:'
  await w.clock.advance(11 * MINUTES)
  await end($, w)
  expect(w.logs.slice(before)).toEqual([NO_REMOTE_SAID, expect.stringContaining(`${FAILED}keep on question t1 that it said its checkout has no GitHub remote`)])
  expect(w.logs.at(-1)).toContain('so the same line is said again the next time GitHub is asked')
  expect(owedKept(w)[0]?.remoteless).toBeUndefined()
  w.tctl.lost = undefined
  await w.clock.advance(11 * MINUTES)
  await end($, w)
  expect(w.logs.filter(l => l === NO_REMOTE_SAID)).toHaveLength(2)
  expect(owedKept(w)[0]).toMatchObject({ v: 3, remoteless: { why: 'no-remote' } })
  await w.clock.advance(11 * MINUTES)
  await end($, w)
  expect(w.logs.filter(l => l === NO_REMOTE_SAID)).toHaveLength(2)
})

test("no rewrite drops a field another format holds: format 5 drops a question's parts, format 4 drops its tie to an issue, and either is refused rather than written", async () => {
  const urgent = { v: 1, id: 't1', kind: 'urgent', subject: `${APP}@hotfix-signin`, main: APP, branch: 'hotfix-signin', lasting: false, shown: 'hotfix-signin in app', at: iso(T0), session: 's1', headless: false, broken: BROKEN } as const
  const fromParts = { ...urgent, v: 4, called: 'the deeper fix for hotfix-signin in app', parts: FORMAT_4_JUDGE.parts } as const
  const tie = { issue: 18, subject: issueSubject(APP, 18), at: iso(T0) }
  expect(readOwed('t1', fromParts)).toMatchObject({ owed: { v: 4 } })
  expect(fieldsDropped('t1', { ...fromParts, v: 5, dispatched: tie } as never)).toEqual(['called', 'parts'])
  expect(fieldsDropped('t1', { ...urgent, v: 4, called: fromParts.called, parts: fromParts.parts, dispatched: tie } as never)).toEqual(['dispatched'])
  expect(fieldsDropped('t1', { ...urgent, v: 5, dispatched: tie } as never)).toEqual([])
  expect(fieldsDropped('t1', { ...fromParts, remoteless: { at: iso(T0), why: 'no-remote' } } as never)).toEqual([])
  // The format that holds both drops neither.
  expect(fieldsDropped('t1', { ...fromParts, v: 6, dispatched: tie } as never)).toEqual([])
  expect(fieldsDropped('t1', { ...fromParts, v: 3, remoteless: { at: iso(T0), why: 'no-remote' } } as never)).toEqual(['called', 'parts'])
})

test('an urgent question built from parts, marked as having no remote, keeps its parts and its format with the mark beside them, and is never rewritten under format 3, which drops its parts', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  const fromParts = { ...owedKept(w)[0], v: 4, called: 'the deeper fix for hotfix-signin in app', parts: FORMAT_4_JUDGE.parts }
  w.store['owed:t1'] = fromParts
  remoteIs(w, null, GH_NO_REMOTES)
  await again($, w, 's2')
  expect(owedKept(w)[0]).toEqual({ ...fromParts, remoteless: { at: (owedKept(w)[0]?.remoteless as { at: string }).at, why: 'no-remote' } })
  expect(w.errors().filter(e => e.doing === 'keep on question t1 that it said its checkout has no GitHub remote')).toEqual([])
  // GitHub answering again takes the mark off and leaves the rest as it was.
  remoteIs(w, 'git@github.com:sam/app.git', '')
  w.tctl.lists['hotfix-signin'] = []
  await w.clock.advance(HOUR)
  await again($, w, 's3')
  expect(owedKept(w)[0]).toEqual(fromParts)
})

test('a line that could not be shown is not recorded as said: the question is left as it was, nothing is written to the store, and the failure is kept', async () => {
  const kept = { v: 1, id: 't1', kind: 'urgent', subject: `${APP}@hotfix-signin`, main: APP, branch: 'hotfix-signin', lasting: false, shown: 'hotfix-signin in app', at: iso(T0), session: 's1', headless: false, broken: BROKEN } as const
  const w = engine({ 'owed:t1': kept })
  const shown: string[] = []
  ;(w.$.ui as { log: unknown }).log = async (text: string) => {
    shown.push(text)
    throw new Error('the line could not be shown')
  }
  expect(await remotelessSaid(w.$ as never, kept, 'no-remote')).toEqual(kept)
  expect(shown[0]).toBe(NO_REMOTE_SAID)
  expect(w.store).toEqual({ 'owed:t1': kept })
  expect(w.errors()).toMatchObject([{ doing: 'say that the checkout of an urgent patch has no GitHub remote (hotfix-signin in app)', error: 'the line could not be shown' }])
  expect(w.events()).toEqual([])
})

test('a question Dan answered while the line was being said is left as he answered it, with nothing kept beside his answer', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  remoteIs(w, null, GH_NO_REMOTES)
  const answer = { at: iso(T0 + MINUTES), session: 's1', chose: 'patch' }
  w.tctl.race = { key: 'owed:t1', value: { ...(owedKept(w)[0] as Record<string, unknown>), answer } }
  const before = w.logs.length
  await w.clock.advance(11 * MINUTES)
  await end($, w)
  expect(w.logs.slice(before)).toEqual([NO_REMOTE_SAID])
  expect(owedKept(w)[0]).toMatchObject({ v: 1, answer })
  expect(owedKept(w)[0]?.remoteless).toBeUndefined()
  expect(marked(w)).toEqual([])
})

test('a question kept as having no remote still has every other failure said: GitHub not answering is the guard’s own failure, each time'.replace('’', "'"), KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  remoteIs(w, null, GH_NO_REMOTES)
  await again($, w, 's2')
  expect(owedKept(w)[0]).toMatchObject({ v: 3 })
  remoteIs(w, 'git@github.com:sam/app.git', 'HTTP 502')
  await w.clock.advance(11 * MINUTES)
  await end($, w)
  expect(failures(w)).toBe(1)
  await w.clock.advance(11 * MINUTES)
  await end($, w)
  expect(failures(w)).toBe(2)
  expect(owedKept(w)[0]).toMatchObject({ v: 3, remoteless: { why: 'no-remote' } })
})

test('a start with nobody at the prompt says the line and keeps it on the question, and the next start with Dan there lists the patch', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  remoteIs(w, null, GH_NO_REMOTES)
  const before = w.logs.length
  await again($, w, 's2', false)
  expect(w.logs.slice(before)).toEqual([NO_REMOTE_SAID])
  expect(owedKept(w)[0]).toMatchObject({ v: 3 })
  await again($, w, 's3', false)
  expect(w.logs.slice(before)).toEqual([NO_REMOTE_SAID])
  await again($, w, 's4')
  expect(w.logs.slice(before)).toEqual([NO_REMOTE_SAID, NO_REMOTE_LISTED('just now')])
})

test('once GitHub answers for the patch again the question is an ordinary waiting one: listed as waiting, and due when its pull request merges', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  remoteIs(w, null, GH_NO_REMOTES)
  await again($, w, 's2')
  expect(owedKept(w)[0]).toMatchObject({ v: 3 })
  remoteIs(w, 'git@github.com:sam/app.git', '')
  w.tctl.lists['hotfix-signin'] = []
  await w.clock.advance(HOUR)
  await again($, w, 's3')
  expect(owedKept(w)[0]).toMatchObject({ v: 1, kind: 'urgent', broken: BROKEN })
  expect(owedKept(w)[0]?.remoteless).toBeUndefined()
  expect(w.events().filter(e => e.kind === 'owed-remote-found')).toMatchObject([{ owed: 't1' }])
  expect(w.logs.at(-1)).toBe(
    'The bigger is better guard is waiting to see 1 urgent patch merge in app: the patch for hotfix-signin in app (made 1 hour ago). The deeper fix is offered once it does. To settle one now, tell the session to ask you about it.',
  )
  w.tctl.lists['hotfix-signin'] = [{ number: 31, state: 'MERGED', mergedAt: iso(T0 + 2 * HOUR), url: 'https://github.com/sam/app/pull/31' }]
  await w.clock.advance(2 * HOUR)
  await again($, w, 's4')
  // Coming due, it is put into words in the same write, under the format that holds them.
  expect(owedKept(w)[0]).toMatchObject({ v: 4, due: { by: 'merged', pr: 31 } })
})

test('a question tied to the issue its patch was dispatched for keeps the tie, under format 5, when its checkout is found to have no remote and when GitHub answers again', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  const tie = { issue: 18, subject: issueSubject(APP, 18), at: iso(T0) }
  w.store['owed:t1'] = { ...owedKept(w)[0], v: 5, dispatched: tie }
  remoteIs(w, null, GH_NO_REMOTES)
  await again($, w, 's2')
  expect(owedKept(w)[0]).toMatchObject({ v: 5, kind: 'urgent', remoteless: { why: 'no-remote' }, dispatched: tie })
  remoteIs(w, 'git@github.com:sam/app.git', '')
  w.tctl.lists['hotfix-signin'] = []
  await w.clock.advance(HOUR)
  await again($, w, 's3')
  expect(owedKept(w)[0]).toMatchObject({ v: 5, kind: 'urgent', dispatched: tie })
  expect(owedKept(w)[0]?.remoteless).toBeUndefined()
  expect(w.events().filter(e => e.kind === 'owed-remote-found')).toMatchObject([{ owed: 't1' }])
})

test('a merge the guard saw makes a question marked as having no remote due, and it is then listed as due and held for like any other', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  remoteIs(w, null, GH_NO_REMOTES)
  await w.clock.advance(11 * MINUTES)
  await end($, w)
  expect(owedKept(w)[0]).toMatchObject({ v: 3, remoteless: { why: 'no-remote' } })
  w.trees[APP] = onBranch('hotfix-signin')
  await merged($, w)
  expect((await end($, w)).block).toContain('owes Dan 1 question')
  expect(owedKept(w)[0]).toMatchObject({ v: 4, remoteless: { why: 'no-remote' }, due: { by: 'merged', pr: 31 } })
  await again($, w, 's2')
  expect(w.logs.at(-1)).toContain('has 1 question waiting on you in app: the deeper fix after the urgent patch for hotfix-signin in app')
})

test('the question of a patch whose checkout has no remote is still Dan’s to settle: the session asks it in the guard’s words and his answer closes it'.replaceAll('’', "'"), KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  remoteIs(w, null, GH_NO_REMOTES)
  await again($, w, 's2')
  const r = await ask($, { questions: [{ question: 'Which?', header: 'Which', options: [{ label: 'A', description: 'a' }, { label: 'B', description: 'b' }], multiSelect: false }], metadata: { source: 'bigger-is-better-owed:' } })
  expect(r.deny).toContain(NEEDS)
  expect(r.deny).toContain('The urgent patch for hotfix-signin in app: build the deeper fix, before the guard has seen it merge?')
  const call = await recommended($, 't1', 'deeper', 'Sign in broke twice this month.')
  w.ctl.answer = 'Start the deeper fix (Recommended)'
  expect((await ask($, call)).deny).toBeUndefined()
  expect(owedKept(w)[0]).toMatchObject({ v: 4, remoteless: { why: 'no-remote' }, answer: { chose: 'deeper', session: 's2' } })
  const logged = w.logs.length
  await again($, w, 's3')
  expect(w.logs).toHaveLength(logged)
})

test('a start lists what is due, what waits on a merge and what has no remote each on a line of its own, and two patches with no remote on one', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  const first = owedKept(w)[0] as Record<string, unknown>
  const at = iso(T0)
  w.store['owed:t2'] = { ...first, id: 't2', v: 3, subject: `${APP}@hotfix-export`, branch: 'hotfix-export', shown: 'hotfix-export in app', remoteless: { at, why: 'no-remote' } }
  w.store['owed:t3'] = { ...first, id: 't3', v: 3, subject: `${APP}@hotfix-login`, branch: 'hotfix-login', shown: 'hotfix-login in app', remoteless: { at, why: 'no-github-remote' } }
  w.store['owed:t4'] = { ...first, id: 't4', subject: `${APP}@hotfix-mail`, branch: 'hotfix-mail', shown: 'hotfix-mail in app', due: { at, by: 'merged', pr: 9 } }
  w.tctl.lists['hotfix-export'] = GH_NO_REMOTES
  w.tctl.lists['hotfix-login'] = GH_NO_REMOTES
  await w.clock.advance(HOUR)
  const before = w.logs.length
  await again($, w, 's2')
  expect(w.logs.slice(before)).toEqual([
    'The bigger is better guard has 1 question waiting on you in app: the deeper fix after the urgent patch for hotfix-mail in app (merged, made 1 hour ago). The session asks at the end of its first turn.',
    'The bigger is better guard is waiting to see 1 urgent patch merge in app: the patch for hotfix-signin in app (made 1 hour ago). The deeper fix is offered once it does. To settle one now, tell the session to ask you about it.',
    'The bigger is better guard cannot ask GitHub about 2 urgent patches in app, where the checkout has no GitHub remote: the patch for hotfix-export in app (made 1 hour ago); the patch for hotfix-login in app (made 1 hour ago). The deeper fix after each comes due only from a merge the guard sees itself. To settle one, tell the session to ask you about it.',
  ])
  expect(w.events().filter(e => e.kind === 'owed-listed').at(-1)).toMatchObject({ due: 1, waiting: 1, remoteless: 2 })
})

test('a question GitHub cannot be asked about is stored under a format of its own, read field by field, and holds only an urgent patch that says when and why', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  const plain = owedKept(w)[0] as Record<string, unknown>
  remoteIs(w, null, GH_NO_REMOTES)
  await again($, w, 's2')
  const good = owedKept(w)[0] as Record<string, unknown>
  expect(readOwed('t1', good)).toEqual({ owed: { ...plain, v: 3, remoteless: { at: iso(T0), why: 'no-remote' } } })
  for (const [change, why] of [
    [{ remoteless: undefined }, 'it does not say when and why GitHub could not be asked about it'],
    [{ remoteless: 'no-remote' }, 'it does not say when and why GitHub could not be asked about it'],
    [{ remoteless: { at: 'this morning', why: 'no-remote' } }, 'it does not say when and why GitHub could not be asked about it'],
    [{ remoteless: { at: good.at, why: 'gh was not signed in' } }, 'it does not say when and why GitHub could not be asked about it'],
    [{ kind: 'released', offer: 'o1', absent: 'away', asked: 'Cache the report query.', basis: 'Nothing bigger is in reach.' }, 'it is not an urgent patch, the one kind this format holds'],
    [{ broken: undefined }, 'it is an urgent patch and does not say what was broken'],
    [{ id: 't9' }, 'it is kept under another id than its own'],
    [{ v: 4 }, 'it does not say what a list calls it'],
  ] as const)
    expect(readOwed('t1', { ...good, ...change })).toEqual({ unread: why })
  // Format 1 holds no such field: one written beside it is read as nothing, never taken on trust.
  expect(readOwed('t1', { ...plain, remoteless: { at: good.at, why: 'no-remote' } })).toEqual({ owed: plain })
})

// ---- The guard's own question ----

/** An urgent patch, merged, with the turn end held and the session's recommendation given: the call to ask with. */
const due = async ($: T$, w: TW) => {
  await tool($, URGENT, PATCH)
  await merged($, w)
  expect((await end($, w)).block).toContain(NEEDS)
  return recommended($, 't1', 'patch', PATCH_WHY)
}
const KEEP_PATCH = 'Keep the patch (Recommended)'
const DEEPER = 'Start the deeper fix'

test('R8: Dan leaving it at the patch is recorded as his answer, and the question is not held, listed or asked again', KIT, async ($, on) => {
  const w = await app($, on)
  const call = await due($, w)
  w.ctl.answer = KEEP_PATCH
  const r = await ask($, call)
  expect(w.asked.at(-1)?.questions).toEqual([{ question: MERGED_QUESTION, header: 'Deeper fix', options: PATCH_OPTIONS, multiSelect: false }])
  expect(said(r)).toContain('Dan chose Keep the patch: nothing more is built for it. Recorded on t1.')
  expect(owedKept(w)[0]).toMatchObject({ answer: { chose: 'patch', session: 's1' } })
  expect(w.decisions().at(-1)).toMatchObject({ kind: 'owed-answered', owed: 't1', owedKind: 'urgent', chose: 'patch', recommended: 'patch' })
  expect((await end($, w)).block).toBeUndefined()
  const logged = w.logs.length
  await again($, w, 's2')
  expect(w.logs).toHaveLength(logged)
  expect((await ask($, call)).deny).toContain('was already answered: Dan chose Keep the patch')
  expect((await ask($, call)).deny).toContain('It is not asked again.')
})

test('R8: Dan choosing the deeper fix is recorded, and the session is told it is a new job that gets its own offer', KIT, async ($, on) => {
  const w = await app($, on)
  const call = await due($, w)
  w.ctl.answer = DEEPER
  const r = await ask($, call)
  expect(said(r)).toContain('Dan chose Start the deeper fix: it is a new job: work out the fix under the patch, make the offer for it with mcp__bigger-is-better__offer and ask him, before its first change. Recorded on t1.')
  expect(owedKept(w)[0]).toMatchObject({ answer: { chose: 'deeper' } })
  expect(kinds(w.decisions())).not.toContain('picked')
})

test('under the guard’s source only its own words are asked: other text, a second question, answers filled in and a subagent are refused, and the right call is handed back'.replace('’', "'"), KIT, async ($, on) => {
  const w = await app($, on)
  const call = await due($, w)
  const before = w.asked.length
  const other = { ...call, questions: [{ ...(call.questions[0] as object), question: 'Shall I build the deeper fix now?' }] }
  const refused = await ask($, other)
  expect(refused.deny).toContain('This is not the question the bigger is better guard worded for t1.')
  expect(JSON.parse((refused.deny ?? '').slice((refused.deny ?? '').indexOf(HANDED) + HANDED.length))).toEqual(call)
  expect((await ask($, { ...call, questions: [...call.questions, ...call.questions] })).deny).toContain('This is not the question')
  expect((await ask($, { ...call, answers: { [MERGED_QUESTION]: DEEPER } })).deny).toContain('without answers already filled in')
  expect((await ask($, call, { agentId: 'a1' })).deny).toContain('Only the main session asks Dan')
  expect(w.asked).toHaveLength(before)
  expect(owedKept(w)[0]?.answer).toBeUndefined()
  expect(w.events().filter(e => e.kind === 'owed-ask-refused').map(e => e.why)).toEqual(['other-text', 'other-text', 'prefilled', 'subagent'])
})

test('words Dan typed, a dialog that closed by itself and an empty answer record nothing, and the question is still owed', KIT, async ($, on) => {
  const w = await app($, on)
  const call = await due($, w)
  w.ctl.answer = 'afk'
  expect(said(await ask($, call))).toContain('Dan did not answer: the dialog closed by itself')
  w.ctl.answer = undefined
  expect(said(await ask($, call))).toContain('Dan gave no answer, so nothing is recorded')
  // What he types is kept with the question, so it comes last here: the next asking opens with a reply to it.
  w.ctl.answer = 'do the deeper one but next week'
  expect(said(await ask($, call))).toContain('Dan typed "do the deeper one but next week" instead of choosing an answer')
  expect(owedKept(w)[0]?.answer).toBeUndefined()
  expect(kinds(w.decisions())).not.toContain('owed-answered')
  expect(w.events().filter(e => e.kind === 'owed-unanswered').map(e => e.why)).toEqual(['closed-by-itself', 'empty', 'typed'])
  expect((await end($, w)).block).toContain('owes Dan 1 question')
})

test('the dialog answering for other words than the guard sent records nothing and says so', KIT, async ($, on) => {
  const w = await app($, on)
  const call = await due($, w)
  w.ctl.answer = DEEPER
  w.ctl.drawnAs = 'Build it?'
  const r = await ask($, call)
  expect(said(r)).toContain(`${FAILED}record Dan's answer on t1`)
  expect(owedKept(w)[0]?.answer).toBeUndefined()
})

test('an answer the store took and did not keep is read back, said as not recorded, and written to no decisions line', KIT, async ($, on) => {
  const w = await app($, on)
  const call = await due($, w)
  const before = w.decisions().length
  w.ctl.answer = DEEPER
  w.ctl.setLost = true
  const r = await ask($, call)
  expect(said(r)).toContain(`${FAILED}record Dan's answer on t1 (the store did not keep it: read back, the question holds no such answer), so his choice of Start the deeper fix is not recorded`)
  expect(said(r)).toContain('Dan chose Start the deeper fix, and it is not recorded.')
  expect(w.decisions().length).toBe(before)
  w.ctl.setLost = false
  expect((await ask($, call)).deny).toBeUndefined()
  expect(owedKept(w)[0]).toMatchObject({ answer: { chose: 'deeper' } })
})

// The question as another session's dialog on it leaves it in the store once Dan answers there:
// the write of his answer takes the record of an open dialog off with it.
const answeredElsewhere = (w: TW, chose: string): Record<string, unknown> => {
  const q = owedKept(w)[0] as unknown as Record<string, unknown> & { parts: { wording: number } }
  return { ...atRest(q), answer: { at: iso(T0), session: 's2', chose, wording: q.parts.wording, recommended: 'patch' } }
}

for (const [held, same] of [['deeper', true], ['patch', false]] as const)
  test(`#4553 ${same ? 'R1' : 'R2'} R3: an answer given on a question that came to hold ${same ? 'that same answer' : 'another answer'} while its dialog was open ${same ? 'is said as recorded and not asked again, and nothing is written' : 'is never written over it, and is said as not recorded'}`, KIT, async ($, on) => {
    const w = await app($, on)
    const call = await due($, w)
    const lines = w.decisions().length
    let after: unknown
    w.ctl.whileOpen = () => {
      after = answeredElsewhere(w, held)
      w.store['owed:t1'] = after
      w.ctl.whileOpen = undefined
    }
    const logged = w.logs.length
    w.ctl.answer = DEEPER
    const r = await ask($, call)
    expect(r.deny).toBeUndefined()
    // Whichever answer he gave here, the one the store held first is the one it holds, as it was written.
    expect(w.store['owed:t1']).toEqual(after)
    expect(w.decisions()).toHaveLength(lines)
    const stood = w.events().filter(e => e.kind === 'owed-answer-stood')
    if (same) {
      expect(w.logs).toHaveLength(logged)
      expect(said(r)).toContain(
        'Dan chose Start the deeper fix: it is a new job: work out the fix under the patch, make the offer for it with mcp__bigger-is-better__offer and ask him, before its first change. Recorded on t1. The question already held this answer of his when this dialog was answered, so nothing was written to it and it is not asked again.',
      )
      expect(said(r)).not.toMatch(/is not recorded|ask him again/)
      expect(stood).toMatchObject([{ owed: 't1', chose: 'deeper' }])
      expect((await end($, w)).block).toBeUndefined()
    } else {
      expect(said(r)).toContain(`${FAILED}record Dan's answer on t1 (the question was answered while this dialog was open (Dan chose Keep the patch (Recommended). The answer refused here is Start the deeper fix.)), so his choice of Start the deeper fix is not recorded`)
      expect(said(r)).toContain('Dan chose Start the deeper fix, and it is not recorded.')
      expect(said(r)).not.toMatch(/Recorded on t1|already held this answer/)
      expect(stood).toEqual([])
    }
  })

test('#4553 R2: the same choice on a question that was worded again and answered while this dialog was open is not counted as the answer the store holds', KIT, async ($, on) => {
  const w = await app($, on)
  const call = await due($, w)
  let after: unknown
  w.ctl.whileOpen = () => {
    // Another session recommended the other answer, so Dan read other words there, and chose the deeper fix.
    const q = answeredElsewhere(w, 'deeper') as { parts: { wording: number; recommend: object }; answer: object }
    after = { ...q, parts: { ...q.parts, wording: q.parts.wording + 1, recommend: { ...q.parts.recommend, chose: 'deeper', why: 'The patch will not hold.' } }, answer: { ...q.answer, wording: q.parts.wording + 1, recommended: 'deeper' } }
    w.store['owed:t1'] = after
    w.ctl.whileOpen = undefined
  }
  w.ctl.answer = DEEPER
  const r = await ask($, call)
  expect(w.store['owed:t1']).toEqual(after)
  expect(said(r)).toContain(`${FAILED}record Dan's answer on t1 (the question was answered while this dialog was open (Dan chose Start the deeper fix (Recommended). The answer refused here is Start the deeper fix.))`)
  expect(said(r)).not.toMatch(/Recorded on t1|already held this answer/)
  expect(w.events().filter(e => e.kind === 'owed-answer-stood')).toEqual([])
})

test('a source that names no question the guard owes is refused with the questions that wait in this repository and the call for each', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  const r = await ask($, { questions: [{ question: 'Which?', header: 'Which', options: [{ label: 'A', description: 'a' }, { label: 'B', description: 'b' }], multiSelect: false }], metadata: { source: 'bigger-is-better-owed:' } })
  expect(r.deny).toContain('This source names no question the bigger is better guard owes Dan.')
  expect(r.deny).toContain(NEEDS)
  const call = await recommended($, 't1', 'patch', PATCH_WHY)
  expect(JSON.stringify(call.questions)).toContain(`The patch was declared on ${T0_DAY}, and the guard has not seen it merge.`)
  // A waiting question is Dan's to settle early: asked, his answer closes it.
  w.ctl.answer = KEEP_PATCH
  expect((await ask($, call)).deny).toBeUndefined()
  expect(owedKept(w)[0]).toMatchObject({ answer: { chose: 'patch' } })
  expect((await ask($, { ...call, metadata: { source: 'bigger-is-better-owed:nothing-here' } })).deny).toContain('No question waits on Dan in this repository.')
})

test("a picker that is not the guard's passes the hook as it was sent, and the offer's own picker is still the offer feature's", KIT, async ($, on) => {
  const w = await app($, on)
  const deploy = { questions: [{ question: 'Deploy now?', header: 'Deploy', options: [{ label: 'Yes', description: 'a' }, { label: 'No', description: 'b' }], multiSelect: false }], metadata: { source: 'area-check:c1' } }
  w.ctl.answer = 'Yes'
  expect((await ask($, deploy)).deny).toBeUndefined()
  expect(w.asked.at(-1)).toEqual(deploy)
  await answered($, w, 'o1')
  expect(kinds(w.decisions())).toEqual(['offered', 'picked'])
})

// ---- Release ----

/** The Mac asleep, an offer made and still waiting on him, on a branch naming issue 12. */
const asleepWith = async ($: T$, on: Parameters<typeof treeWorld>[1], input: object = TWO) => {
  const w = await app($, on, '12-faster-report', [12])
  w.tctl.asleep = true
  expect((await offer($, input, 'o1')).deny).toBeUndefined()
  return w
}
/** A commit on the released job's branch, made as it was released: what was asked for was built. */
const wasBuilt = (w: TW) => void (w.trees[APP] = onBranch('12-faster-report', [12], { commits: [iso(T0)] }))

test('a release with no stored offer is refused, and nothing is written', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on, '12-faster-report', [12])
  w.tctl.asleep = true
  const r = await tool($, RELEASE, { offer: 'o9', path: FILE })
  expect(r.deny).toContain('No offer is stored under o9. A job is released only once its offer is stored: make the offer with mcp__bigger-is-better__offer first.')
  expect(passesKept(w)).toEqual([])
  expect(owedKept(w)).toEqual([])
  expect(w.events().filter(e => e.kind === 'release-refused').map(e => e.why)).toEqual(['unknown-offer'])
  expect(kinds(w.decisions())).toEqual([])
})

test('a release refuses a path that is not on disk, and nothing is written', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await asleepWith($, on)
  w.tctl.gone = [UNMADE]
  const r = await tool($, RELEASE, { offer: 'o1', path: UNMADE })
  expect(r.deny).toBe(`${NOT_THERE} Make the worktree, then send the release again with its folder as the path.`)
  expect(passesKept(w)).toEqual([])
  expect(owedKept(w)).toEqual([])
  expect(w.events().filter(e => e.kind === 'release-refused').map(e => e.why)).toEqual(['path-not-there'])
})

test('R9: asleep, a stored offer is released as asked: its own kind of pass and record, never a pick, with the bigger version kept as a question', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await asleepWith($, on)
  const r = await tool($, RELEASE, { offer: 'o1', path: FILE })
  expect(r.deny).toBeUndefined()
  expect(said(r)).toContain('build the version Dan asked for (Cache the report query for ten minutes) and nothing of the bigger one')
  expect(passesKept(w)).toHaveLength(1)
  expect(passesKept(w)[0]).toMatchObject({ kind: 'released', from: 'tool', subject: `${APP}@12-faster-report`, lasting: true, kindOfWork: 'number goal', whatItIsFor: 'internal tool screen' })
  expect(passesKept(w)[0]?.picked).toBeUndefined()
  expect(owedKept(w)[0]).toMatchObject({ kind: 'released', offer: 'o1', absent: 'asleep', due: { by: 'released' }, asked: 'Cache the report query for ten minutes.', bigger: 'Precompute the report nightly and serve it from a table.' })
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
  expect(kinds(w.decisions())).toEqual(['offered', 'owed', 'released'])
  expect(w.decisions()[2]).toMatchObject({ offer: 'o1', owed: 't1', absent: 'asleep', read: 'scope modes says the Mac is asleep', kindOfWork: 'number goal', whatItIsFor: 'internal tool screen' })
  expect(w.logs).toEqual([
    'Built as asked while you are asleep, with no pick of yours: Cache the report query for ten minutes. For 12-faster-report in app, offer o1. The bigger version waits as a question for your return.',
  ])
})

test('a release names why nobody could answer: asleep before away', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await asleepWith($, on)
  w.tctl.place = 'away'
  await tool($, RELEASE, { offer: 'o1', path: FILE })
  expect(owedKept(w)[0]).toMatchObject({ absent: 'asleep' })
  expect(w.decisions().at(-1)).toMatchObject({ absent: 'asleep', read: 'scope modes says the Mac is asleep' })
  expect(w.logs.at(-1)).toContain('Built as asked while you are asleep, with no pick of yours')
})
test('a headless session releases with nobody at the prompt, scope modes loaded or not', KIT, async ($, on) => {
  const w = await app($, on, '12-faster-report', [12], false)
  await offer($, TWO, 'o1')
  expect((await tool($, RELEASE, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  expect(owedKept(w)[0]).toMatchObject({ absent: 'headless', headless: true })
  expect(w.decisions().at(-1)).toMatchObject({ kind: 'released', absent: 'headless', read: "the session start's interactive flag" })
  expect(w.logs.at(-1)).toContain('Built as asked with nobody at the prompt, with no pick of yours')
})

test('with Dan at the prompt nothing is released: he is asked, and scope modes not loaded reads as at the prompt', KIT, async ($, on) => {
  const w = await app($, on, '12-faster-report', [12])
  await offer($, TWO, 'o1')
  const r = await tool($, RELEASE, { offer: 'o1', path: FILE })
  expect(r.deny).toContain('Dan is at the prompt, so nothing is released')
  expect(passesKept(w)).toEqual([])
  expect(owedKept(w)).toEqual([])
  expect(w.events().filter(e => e.kind === 'release-refused').map(e => e.why)).toEqual(['at-the-prompt'])
})

test('an offer Dan answered, one he closed, one of another session and a subagent release nothing', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on, '12-faster-report', [12])
  await answered($, w, 'o1')
  await answered($, w, 'o2', NONE, 'Look for a bigger version')
  w.tctl.session = 's0'
  await offer($, TWO, 'o3')
  w.tctl.session = undefined
  await offer($, TWO, 'o4')
  w.tctl.asleep = true
  expect((await tool($, RELEASE, { offer: 'o1', path: FILE })).deny).toContain('Offer o1 was already answered by Dan, so there is nothing to release: claim it with mcp__bigger-is-better__claim')
  expect((await tool($, RELEASE, { offer: 'o2', path: FILE })).deny).toContain('Offer o2 was closed with no pick')
  expect((await tool($, RELEASE, { offer: 'o3', path: FILE })).deny).toContain('Offer o3 was made in another session')
  expect((await tool($, RELEASE, { offer: 'o4', path: FILE }, { agentId: 'a1' })).deny).toContain('Only the main session releases a job.')
  expect((await tool($, RELEASE, { offer: 'o4', path: 'src/x.ts' })).deny).toContain('"path" must be the absolute path')
  expect(passesKept(w)).toEqual([])
  expect(owedKept(w)).toEqual([])
  expect(w.events().filter(e => e.kind === 'release-refused').map(e => e.why)).toEqual(['answered', 'declined', 'another-session', 'subagent', 'input'])
})

test('a release whose question cannot be kept passes nothing: the stored question comes before the pass', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await asleepWith($, on)
  w.tctl.lost = 'owed:'
  const r = await tool($, RELEASE, { offer: 'o1', path: FILE })
  expect(r.deny).toContain(`${FAILED}keep the question this release owes Dan`)
  expect(r.deny).toMatch(/\. Send it again, and if it fails again tell Dan\.$/)
  expect(passesKept(w)).toEqual([])
  expect(kinds(w.decisions())).toEqual(['offered'])
})

test('R9: a stored offer from an ended session is listed at the next session start once Dan is no longer asleep, and not while he is asleep or nobody is at the prompt', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await asleepWith($, on)
  await tool($, RELEASE, { offer: 'o1', path: FILE })
  wasBuilt(w)
  const logged = w.logs.length
  await w.clock.advance(9 * HOUR)
  await again($, w, 's2')
  expect(w.logs).toHaveLength(logged)
  await again($, w, 's3', false)
  expect(w.logs).toHaveLength(logged)
  w.tctl.asleep = false
  await again($, w, 's4')
  expect(w.logs.slice(logged)).toEqual([
    'The bigger is better guard has 1 question waiting on you in app: what was built as asked while you were asleep for 12-faster-report in app (made 9 hours ago). The session asks at the end of its first turn.',
  ])
  expect(w.events().filter(e => e.kind === 'owed-listed').map(e => [e.due, e.waiting, e.said])).toEqual([[1, 0, false], [1, 0, false], [1, 0, true]])
  expect((await end($, w)).block).toContain(NEEDS)
  const call = await recommended($, 't1', 'keep', KEEP_WHY)
  expect(call.questions).toEqual([{ question: RETURN_QUESTION, header: 'On return', options: RETURN_OPTIONS, multiSelect: false }])
})

test('R9: on his return Dan keeping what was built, or choosing the bigger one next, is its own kind of record and never a pick', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await asleepWith($, on)
  await tool($, RELEASE, { offer: 'o1', path: FILE })
  wasBuilt(w)
  w.tctl.asleep = false
  await end($, w)
  const call = await recommended($, 't1', 'keep', KEEP_WHY)
  w.ctl.answer = 'Build the bigger version too'
  const r = await ask($, call)
  expect(said(r)).toContain(
    'Dan chose Build the bigger version too: it is a new job, and this answer is no pick the claim tool reads: make the offer for it with mcp__bigger-is-better__offer and ask him, before its first change. The bigger version: Precompute the report nightly and serve it from a table. Recorded on t1.',
  )
  expect(owedKept(w)[0]).toMatchObject({ answer: { chose: 'bigger' } })
  expect(w.decisions().at(-1)).toMatchObject({ kind: 'owed-answered', owedKind: 'released', chose: 'bigger', offer: 'o1' })
  expect(kinds(w.decisions())).not.toContain('picked')
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
  expect((await end($, w)).block).toBeUndefined()
})

test('keeping what was built closes the question', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await asleepWith($, on)
  await tool($, RELEASE, { offer: 'o1', path: FILE })
  wasBuilt(w)
  w.tctl.asleep = false
  await end($, w)
  w.ctl.answer = 'Stop at what was built (Recommended)'
  const r = await ask($, await recommended($, 't1', 'keep', KEEP_WHY))
  expect(said(r)).toContain('Dan chose Stop at what was built: the bigger version is not built. Recorded on t1.')
  expect(owedKept(w)[0]).toMatchObject({ answer: { chose: 'keep' } })
  expect(kinds(w.decisions())).not.toContain('picked')
})

test('a released offer of no bigger version asks whether to keep it or look for a bigger one', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await asleepWith($, on, NONE)
  await tool($, RELEASE, { offer: 'o1', path: FILE })
  wasBuilt(w)
  w.tctl.asleep = false
  await end($, w)
  const call = await recommended($, 't1', 'keep', 'One retry has covered every refusal.')
  expect(call.questions).toEqual([
    {
      question: [
        'The job on 12-faster-report in app: look for a bigger version of it?',
        '',
        `It was built as you asked on ${T0_DAY}, while you slept: Retry the nightly export once when the file server refuses it.`,
        '',
        'No bigger version was offered then: one retry covers every refusal in 90 days of the export log, all of which cleared within a minute.',
        '',
        'Recommended: Leave it as built. One retry has covered every refusal.',
      ].join('\n'),
      header: 'On return',
      options: [
        { label: 'Leave it as built (Recommended)', description: '' },
        { label: 'Look for a bigger version', description: '' },
      ],
      multiSelect: false,
    },
  ])
  w.ctl.answer = 'Look for a bigger version'
  expect(said(await ask($, call))).toContain('Dan chose Look for a bigger version: he does not accept that there is none.')
  expect(owedKept(w)[0]).toMatchObject({ answer: { chose: 'look-again' } })
})

// ---- What the store keeps of a question ----

/** Every question the store holds, by its store key. */
const owedKeys = (w: TW) => Object.keys(w.store).filter(k => k.startsWith('owed:'))

/** A question kept unanswered past KEEP_DAYS, then answered: what the store held under its key just after the answer. */
const answeredOne = async ($: T$, on: Parameters<typeof treeWorld>[1]) => {
  const w = await asleepWith($, on)
  await tool($, RELEASE, { offer: 'o1', path: FILE })
  await w.clock.advance((KEEP_DAYS + 30) * DAY)
  await again($, w, 's2')
  expect(owedKept(w)).toHaveLength(1)
  wasBuilt(w)
  w.tctl.asleep = false
  await end($, w)
  w.ctl.answer = 'Stop at what was built (Recommended)'
  await ask($, await recommended($, 't1', 'keep', KEEP_WHY))
  const [key] = owedKeys(w)
  return { w, key: key as string }
}

test('an answered question is archived without the words Dan typed and removed from the store a day after its answer, once the pass its release gave has ended, and an unanswered one never is', KIT_SCOPE_LIVE, async ($, on) => {
  const { w, key } = await answeredOne($, on)
  await w.clock.advance(DAY / 2)
  await again($, w, 's3')
  expect(owedKeys(w)).toEqual([key])
  expect(w.archive()).toEqual([])
  const kept = w.store[key] as { parts: Record<string, unknown> }
  kept.parts.typed = [{ at: new Date(T0).toISOString(), day: T0_DAY, words: 'cache it for an hour instead' }]
  const held = structuredClone(kept)
  await w.clock.advance(DAY)
  await again($, w, 's4')
  // The pass the release gave still stands, and a change under it reads the answered question for its offer.
  expect(owedKeys(w)).toEqual([key])
  expect(w.archive().filter(l => l.key === key)).toEqual([])
  await merged($, w, '12-faster-report', 34)
  await w.clock.advance(DAY + 1000)
  await again($, w, 's5')
  expect(owedKept(w)).toEqual([])
  const archived = w.archive().filter(l => l.key === key)
  expect(archived).toHaveLength(1)
  expect(archived[0]).toMatchObject({ kind: 'archived', key })
  const { typed: _typed, ...parts } = held.parts
  expect(archived[0]?.value).toEqual({ ...held, parts })
  expect(JSON.stringify(w.appended)).not.toContain('cache it for an hour instead')
  expect(w.events().filter(e => e.kind === 'swept').at(-1)).toMatchObject({ owed: 1, short: false })
  expect(w.decisions().some(l => l.kind === 'owed-answered')).toBe(true)
})

test('an answered question whose archive line cannot be written stays in the store past the day', KIT_SCOPE_LIVE, async ($, on) => {
  const { w, key } = await answeredOne($, on)
  await merged($, w, '12-faster-report', 34)
  w.ctl.appendFails = ['archive.jsonl']
  await w.clock.advance(2 * DAY)
  await again($, w, 's3')
  expect(owedKeys(w)).toEqual([key])
  expect(w.archive()).toEqual([])
  expect(w.events().filter(e => e.kind === 'swept').at(-1)).toMatchObject({ owed: 0, short: true })
  w.ctl.appendFails = []
  await again($, w, 's4')
  expect(owedKeys(w)).toEqual([])
  expect(w.archive().map(l => l.key)).toContain(key)
})

test('a stored question is read by the format that wrote it, field by field, and one that does not read is the guard’s own failure, said, with the others still listed'.replace('’', "'"), KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  await merged($, w)
  await end($, w)
  // The question as the first format held it, before it was put into words.
  const { called: _called, parts: _parts, ...first } = owedKept(w)[0] as Record<string, unknown>
  const good: Record<string, unknown> = { ...first, v: 1 }
  expect(readOwed('t1', good)).toMatchObject({ owed: { id: 't1', kind: 'urgent', v: 1 } })
  for (const [change, why] of [
    [{ v: 4 }, 'it does not say what a list calls it'],
    [{ v: 2 }, 'it is not a question another feature of the guard worded, the one kind this format holds'],
    [{ v: 5 }, 'it does not say which issue its patch was dispatched for'],
    [{ v: 5, dispatched: { issue: 0, subject: issueSubject(APP, 18), at: good.at } }, 'it does not say which issue its patch was dispatched for'],
    [{ v: 5, kind: 'released' }, 'it is not an urgent patch, the one kind this format holds'],
    [{ v: 5, dispatched: { issue: 18, subject: issueSubject(APP, 18), at: good.at }, remoteless: { at: good.at } }, 'it does not say when and why GitHub could not be asked about it'],
    [{ v: 6, kind: 'released' }, 'it is not an urgent patch, the one kind this format holds'],
    [{ v: 8 }, 'it was written under format 8, and this version of the guard reads only format 1, 2, 3, 4, 5, 6, 7'],
    [{ v: undefined }, 'it names no format it was written under'],
    [{ id: 't9' }, 'it is kept under another id than its own'],
    [{ kind: 'pick' }, 'its kind is none a question has'],
    [{ broken: undefined }, 'it is an urgent patch and does not say what was broken'],
    [{ subject: 7 }, 'it does not say what it is about'],
    [{ at: 'yesterday' }, 'it does not say when it was written'],
    [{ due: { at: good.at, by: 'the session said so' } }, 'it is marked due and its record of that does not read'],
    [{ answer: { at: good.at, session: 's1', chose: 'bigger' } }, 'it holds an answer its question does not offer'],
  ] as const)
    expect(readOwed('t1', { ...good, ...change })).toEqual({ unread: why })
  w.store['owed:t2'] = { ...good, id: 't2', kind: 'pick' }
  await again($, w, 's2')
  expect(w.logs.some(l => l.startsWith(`${FAILED}read 1 of the questions it owes Dan`))).toBe(true)
  expect(w.logs.at(-1)).toContain('has 1 question waiting on you in app')
})

test('a question another feature worded is read by the reader of the format that wrote it, and the first format reads none of it', KIT, async () => {
  const good = {
    v: 2,
    id: 'q2',
    kind: 'worded',
    subject: `${APP}@12-faster-report`,
    main: APP,
    branch: '12-faster-report',
    lasting: true,
    shown: '12-faster-report in app',
    at: iso(T0),
    session: 's1',
    headless: false,
    offer: 'o1',
    due: { at: iso(T0), by: 'asked' },
    worded: {
      about: 'the short result for 12-faster-report in app',
      lines: ['The page loads in 0.9 seconds.', 'Ship it, or keep going?'],
      header: 'Result',
      options: [
        { chose: 'ship', label: 'Ship as is', description: 'It ships.', tells: 'the result ships as it is.' },
        { chose: 'keep-going', label: 'Keep going', description: 'More is built.', tells: 'keep building.' },
      ],
    },
  }
  expect(readOwed('q2', good)).toEqual({ owed: good })
  expect(readOwed('q2', { ...good, answer: { at: iso(T0), session: 's2', chose: 'ship' } })).toMatchObject({ owed: { answer: { chose: 'ship' } } })
  expect(readOwed('q2', { ...good, v: 1 })).toEqual({ unread: 'its kind is none a question has' })
  const worded = (change: object) => ({ ...good, worded: { ...good.worded, ...change } })
  for (const [kept, why] of [
    [{ ...good, id: 'q9' }, 'it is kept under another id than its own'],
    [{ ...good, kind: 'urgent' }, 'it is not a question another feature of the guard worded, the one kind this format holds'],
    [{ ...good, main: 'app' }, 'it does not say what it is about'],
    [{ ...good, at: 'yesterday' }, 'it does not say when it was written'],
    [{ ...good, session: '' }, 'it does not say what session wrote it'],
    [{ ...good, offer: 'no such id!' }, 'it names an offer by no id an offer has'],
    [{ ...good, due: undefined }, 'it does not say when it came due'],
    [{ ...good, due: { at: iso(T0), by: 'merged' } }, 'it does not say when it came due'],
    [{ ...good, worded: undefined }, 'it holds no words to ask'],
    [worded({ about: ' ' }), 'it holds no words to ask'],
    [worded({ lines: [] }), 'it holds no words to ask'],
    [worded({ lines: ['One.', 7] }), 'it holds no words to ask'],
    [worded({ options: [good.worded.options[0]] }), 'it offers fewer than two answers, or more than four'],
    [worded({ options: [good.worded.options[0], { ...good.worded.options[1], label: 'Ship as is' }] }), 'two of its answers read alike'],
    [worded({ options: [good.worded.options[0], { ...good.worded.options[1], chose: 'Ship It' }] }), 'one of its answers does not read as an answer'],
    [worded({ options: [good.worded.options[0], { ...good.worded.options[1], tells: '' }] }), 'one of its answers does not read as an answer'],
    [{ ...good, answer: { at: iso(T0), session: 's2', chose: 'patch' } }, 'it holds an answer its question does not offer'],
    [{ ...good, noted: 'this morning' }, 'it is marked noted for the morning report and does not say when'],
  ] as const)
    expect(readOwed('q2', kept)).toEqual({ unread: why })
})

// ---- The question's hook failing outside its own handling ----

type Catch = ($: unknown, e: unknown, next: unknown) => unknown
const askCatch = (): Catch => {
  let caught: Catch | undefined
  const record = (name: string, matcher: unknown) => ({
    catch: (c: Catch) => void (name === 'tool.call' && (matcher as { tool?: string } | undefined)?.tool === 'AskUserQuestion' && (caught = c)),
  })
  owedFeature(record as never, () => {})
  if (caught === undefined) throw new Error("the owed feature registered no catch on the question's hook")
  return caught
}
const cutNext = (called: boolean, settled?: unknown, kind = 'error') => {
  const next = Object.assign(async () => ((next.times += 1), settled), { called, times: 0, error: { kind, message: 'the hook was cut here' } })
  return next
}
const AT = iso(T0)
const DUE = { v: 1, id: 't1', kind: 'urgent', subject: `${APP}@hotfix-signin`, main: APP, branch: 'hotfix-signin', lasting: false, shown: 'hotfix-signin in app', at: AT, session: 's1', headless: false, broken: BROKEN, due: { at: AT, by: 'merged', pr: 31 } }
// The same question once it is put into words, with the session's recommendation on it: what the store holds while Dan is asked.
const WORDED = (() => {
  const made = asked({ ...urgentParts(DUE as Owed, AT), recommend: { chose: 'patch', why: PATCH_WHY, at: AT, session: 's1' } })
  if ('fault' in made) throw new Error(made.fault)
  return { ...DUE, v: 4, called: 'the deeper fix after the urgent patch for hotfix-signin in app', parts: made.asked }
})()
const OWN = { tool: 'AskUserQuestion', tool_use_id: 'q1', questions: [{ question: MERGED_QUESTION, header: 'Deeper fix', options: PATCH_OPTIONS, multiSelect: false }], metadata: { source: 'bigger-is-better-owed:t1' } }
const dialogSaid = (label: string) => ({ result: { questions: [{ question: MERGED_QUESTION }], answers: { [MERGED_QUESTION]: label } } })
const context = (r: unknown) => ((r as { context?: string[] }).context ?? []).join(' ')

test("a picker that is not the guard's question, whose hook was cut, is answered nothing by the catch, the offer's own picker included", async () => {
  const w = engine()
  for (const metadata of [{ source: 'area-check:c1' }, { source: 'bigger-is-better:o1' }, { source: 'bigger-is-better-owed' }, { source: 7 }, undefined]) {
    const next = cutNext(false)
    expect(await askCatch()(w.$, { ...OWN, metadata }, next)).toBeUndefined()
    expect(next.times).toBe(0)
  }
  expect(w.logs).toEqual([])
})

test("the guard's own question, whose hook was cut before it passed the call on, is refused in the guard's name and Dan is not asked", async () => {
  const w = engine({ 'owed:t1': DUE })
  const next = cutNext(false)
  expect(await askCatch()(w.$, OWN, next)).toEqual({
    deny: 'Blocked: the bigger is better guard could not check this call (it failed), so the call was refused and did not run. This is not a judgement of what the call does: send the same call again. If it keeps happening, tell Dan.',
  })
  expect(next.times).toBe(0)
})

test('R13: a hook cut after Dan answered and before his answer was stored says it is not recorded, to him and to the session, and to ask again', async () => {
  const w = engine({ 'owed:t1': WORDED })
  const r = await askCatch()(w.$, OWN, cutNext(true, dialogSaid(DEEPER), 'timeout'))
  expect((r as { result: unknown }).result).toEqual(dialogSaid(DEEPER).result)
  expect(w.logs).toHaveLength(1)
  expect(w.logs[0]).toContain(`${FAILED}record Dan's answer on t1 (it ran out of time), so his answer is not recorded`)
  expect(context(r)).toContain('Start nothing on the strength of this answer. Tell Dan so in one line, then ask him again with the same call.')
  expect(w.events().map(e => [e.kind, e.why])).toEqual([['owed-unanswered', 'hook-cut']])
  expect(w.store['owed:t1']).toEqual(WORDED)
})

test('R15: a hook cut after his answer was stored says the answer stands, and one that disagrees with the store names both', async () => {
  const stored = { ...WORDED, answer: { at: AT, session: 's1', chose: 'deeper', wording: WORDED.parts.wording, recommended: 'patch' } }
  const w = engine({ 'owed:t1': stored })
  // The cut can land between the store and the decisions file, so a line the stored answer lacks is written here, once.
  const same = await askCatch()(w.$, OWN, cutNext(true, dialogSaid(DEEPER)))
  expect(context(same)).toContain("his answer stands in the guard's store and its decisions.jsonl line, which was missing, is now written")
  expect(context(same)).toContain('Dan chose Start the deeper fix: it is a new job: work out the fix under the patch')
  expect(w.decisions().map(l => [l.kind, l.owed, l.chose])).toEqual([['owed-answered', 't1', 'deeper']])
  const again = await askCatch()(w.$, OWN, cutNext(true, dialogSaid(DEEPER)))
  expect(context(again)).toContain('his answer was recorded before that')
  expect(w.decisions()).toHaveLength(1)
  const other = await askCatch()(w.$, OWN, cutNext(true, dialogSaid(KEEP_PATCH)))
  expect(context(other)).toContain('the store holds Start the deeper fix for t1, and this dialog answered Keep the patch (Recommended)')
  w.ctl.getFails = true
  const unread = await askCatch()(w.$, OWN, cutNext(true, dialogSaid(DEEPER)))
  expect(context(unread)).toContain('whether his answer is recorded is not known')
})

/** An offer of two versions that waits on Dan's choice, as format 3 stores it: its bigger version takes two things away and deletes two files. */
const WAITING = { ...FORMAT_3_PICKED, id: 'o1', state: 'pending', picked: undefined }
/** The same offer where neither version takes anything away or deletes a file. */
const WAITING_KEEPS = { ...WAITING, offer: { ...WAITING.offer, bigger: { ...WAITING.offer.bigger, removes: [] as string[], removesPaths: [] as string[] } } }
/**
 * The question of a release nothing was built under, worded from `stored` with the session's
 * recommendation of the bigger version. `says` is what the guard read of the offer when it worded
 * the question: whether it waited, and whether no version of it took anything away.
 */
const nothingBuiltOn = (stored: { offer: { subject: string; asked: { what: string }; bigger: { what: string; promises: { text: string } } } }, says: { waits: boolean; removesNothing: boolean }) => {
  const record = { v: 1, id: 't1', kind: 'released', subject: `${APP}@12-faster-report`, main: APP, branch: '12-faster-report', lasting: true, shown: '12-faster-report in app', at: AT, session: 's1', headless: false, offer: 'o1', absent: 'away', asked: stored.offer.asked.what, bigger: stored.offer.bigger.what, promises: stored.offer.bigger.promises.text, due: { at: AT, by: 'released' } }
  const made = asked({ ...releasedParts(record as Owed, { built: 'nothing', offer: { subject: stored.offer.subject, versions: versionsSaid(stored.offer as never), ...says } }), recommend: { chose: 'bigger', why: 'It removes the slow query.', at: AT, session: 's1' } })
  if ('fault' in made) throw new Error(made.fault)
  return { made, open: { ...record, v: 4, called: 'what was to be built as asked while you were away for 12-faster-report in app', parts: made.asked } }
}
const PICK_WORDS = { waits: true, removesNothing: true }
const doesOf = (open: { parts: { answers: { does: string }[] } }) => open.parts.answers.map(a => a.does)

test('rule 3: a hook cut after Dan answered the nothing built question writes no pick from what the dialog said, before his answer was stored or after it, and says a pick only where the offer holds it', async () => {
  const waiting = WAITING_KEEPS
  const { made, open } = nothingBuiltOn(waiting, PICK_WORDS)
  const question = askedPicker(made.asked).question
  const own = { ...OWN, questions: [askedPicker(made.asked)] }
  const BIGGER_LABEL = 'Build the bigger version (Recommended)'
  const chosen = { result: { questions: [{ question }], answers: { [question]: BIGGER_LABEL } } }
  // Cut before his answer was stored: neither the question nor the offer takes anything from the dialog's result.
  const before = engine({ 'owed:t1': open, 'offer:o1': waiting })
  const unstored = await askCatch()(before.$, own, cutNext(true, chosen))
  expect(context(unstored)).toContain('Start nothing on the strength of this answer.')
  expect(before.store['owed:t1']).toEqual(open)
  expect(before.store['offer:o1']).toEqual(waiting)
  // Cut after his answer was stored and before the pick was: the offer still waits, and the session is told to offer again.
  const answer = { answer: { at: AT, session: 's1', chose: 'bigger', wording: 0, recommended: 'bigger' } }
  const between = engine({ 'owed:t1': { ...open, ...answer }, 'offer:o1': waiting })
  const unpicked = await askCatch()(between.$, own, cutNext(true, chosen))
  expect(context(unpicked)).toContain('this answer could not be recorded as his pick on offer o1: make the offer for it again with mcp__bigger-is-better__offer and ask him')
  expect(context(unpicked)).not.toMatch(/it is his pick|already holds this pick/)
  expect(between.store['offer:o1']).toEqual(waiting)
  expect(between.decisions().map(l => l.kind)).toEqual(['owed-answered'])
  // The question said his answer would be his pick, and the line written for his answer says what came of it: no pick.
  expect(doesOf(open)).toEqual(['recorded as your pick on its offer', 'recorded as your pick on its offer'])
  const cameOf = (w: { decisions: () => Record<string, unknown>[] }) => String(w.decisions()[0]?.question).split('\n').slice(-2)
  expect(cameOf(between)).toEqual(['Build the bigger version: offered to you again first, for your pick', 'Build it as asked: not chosen'])
  expect(JSON.stringify(between.decisions())).not.toMatch(/recorded as (your|his) pick/)
  // Cut after both were stored: the pick the offer holds is said, and nothing more is written to it.
  const picked = { ...waiting, state: 'picked', picked: { picked: 'bigger', recommended: 'bigger', at: AT, session: 's1' } }
  const after = engine({ 'owed:t1': { ...open, ...answer }, 'offer:o1': picked })
  const stands = await askCatch()(after.$, own, cutNext(true, chosen))
  expect(context(stands)).toContain('Dan chose Build the bigger version: offer o1 already holds this pick of his, so it is not asked again. Claim it with mcp__bigger-is-better__claim before the first change, and build the bigger version (Precompute the report nightly and serve it from a table).')
  expect(after.store['offer:o1']).toEqual(picked)
  // The line his answer lacked says the pick the offer holds, which this hook did not write.
  expect(after.decisions().map(l => l.kind)).toEqual(['owed-answered'])
  expect(cameOf(after)).toEqual(['Build the bigger version: already your pick on its offer', 'Build it as asked: not chosen'])
})

const PICKED_SINCE = { state: 'picked', picked: { picked: 'asked', recommended: 'bigger', at: AT, session: 's0' } }
const DECLINED_SINCE = { state: 'declined', declined: { at: AT, session: 's0' } }

test('rule 3: an answer that names a version is the pick only while its offer still waits: on the offer picked or declined since, it is none, whichever words the question was put in', () => {
  const worded = nothingBuiltOn(WAITING_KEEPS, PICK_WORDS).open
  expect(doesOf(worded)).toEqual(['recorded as your pick on its offer', 'recorded as your pick on its offer'])
  // The control: on the offer as it waits, each version he names is that pick.
  expect(pickAnswered(worded as never, 'bigger', WAITING_KEEPS as never)).toBe('bigger')
  expect(pickAnswered(worded as never, 'asked', WAITING_KEEPS as never)).toBe('asked')
  // Worded after the offer was answered, the question says the job is offered again, and the guard words it so still.
  const wordedAfter = nothingBuiltOn(WAITING_KEEPS, { waits: false, removesNothing: true }).open
  expect(doesOf(wordedAfter)).toEqual(['offered to you again first, for your pick', 'offered to you again first, for your pick'])
  for (const since of [PICKED_SINCE, DECLINED_SINCE])
    for (const open of [worded, wordedAfter])
      for (const chose of ['bigger', 'asked']) expect(pickAnswered(open as never, chose, { ...WAITING_KEEPS, ...since } as never)).toBeUndefined()
})

test('rule 4: an answer that names a version is no pick where a version of the offer takes something away or deletes a file, whichever words the question was put in', () => {
  const deletesOnly = { ...WAITING, offer: { ...WAITING.offer, bigger: { ...WAITING.offer.bigger, removes: [] as string[] } } }
  const takesOnly = { ...WAITING, offer: { ...WAITING.offer, bigger: { ...WAITING.offer.bigger, removesPaths: [] as string[] } } }
  const askedTakes = { ...WAITING_KEEPS, offer: { ...WAITING_KEEPS.offer, asked: { ...WAITING_KEEPS.offer.asked, removes: ['the refresh button'] } } }
  for (const stored of [WAITING, deletesOnly, takesOnly, askedTakes]) {
    // As the guard words it from this offer: its record does not say the answer is his pick.
    const worded = nothingBuiltOn(stored, { waits: true, removesNothing: false }).open
    expect(doesOf(worded)).toEqual(['offered to you again first, for your pick', 'offered to you again first, for your pick'])
    expect(JSON.stringify(worded.parts.answers)).not.toMatch(/recorded as (your|his) pick/)
    // And a question that says it is, put in those words by any other route, is still no pick on this offer.
    const saysPick = nothingBuiltOn(stored, PICK_WORDS).open
    for (const open of [worded, saysPick]) for (const chose of ['bigger', 'asked']) expect(pickAnswered(open as never, chose, stored as never)).toBeUndefined()
  }
  // The control: the same question on the offer with nothing taken away or deleted is the pick.
  expect(pickAnswered(nothingBuiltOn(WAITING_KEEPS, PICK_WORDS).open as never, 'bigger', WAITING_KEEPS as never)).toBe('bigger')
})

test('rule 4: the question of a release nothing was built under reads the same to Dan whether or not a version takes something away: only what its record says each answer does differs', () => {
  const picks = nothingBuiltOn(WAITING_KEEPS, PICK_WORDS).made.asked
  const offeredAgain = nothingBuiltOn(WAITING_KEEPS, { waits: true, removesNothing: false }).made.asked
  expect(askedPicker(offeredAgain)).toEqual(askedPicker(picks))
  expect(offeredAgain.answers.map(a => a.does)).not.toEqual(picks.answers.map(a => a.does))
})

test("rule 3: the offer's write of a pick given at another question writes nothing unless the offer still waits, is the offer the question was worded from, and has the version picked", async () => {
  const waiting = WAITING_KEEPS
  const at = { owed: 't1', label: 'Build the bigger version', question: 'No version of making the report page faster was built: build which?' }
  const refused = async (stored: object | undefined, picked: 'bigger' | 'asked' | 'none-bigger-confirmed', read: object, why: string) => {
    const w = engine(stored === undefined ? {} : { 'offer:o1': stored })
    const before = JSON.stringify(w.store)
    await expect(pickedAt(w.$ as never, 'o1', picked, read as never, at)).rejects.toThrow(why)
    expect(JSON.stringify(w.store)).toBe(before)
    expect(w.decisions()).toEqual([])
  }
  // The offer as a question reads it from the store, which is what its answer is held to.
  const read = (await storedOffer(engine({ 'offer:o1': waiting }).$ as never, 'o1'))?.offer as { bigger: object }
  await refused(undefined, 'bigger', read, 'the offer is no longer in the store')
  await refused({ ...waiting, state: 'picked', picked: { picked: 'asked', recommended: 'bigger', at: AT, session: 's0' } }, 'bigger', read, 'the offer was answered while his answer was being recorded (Offer o1 was already answered: Dan chose As asked. The answer refused here is Bigger (Recommended).)')
  await refused(waiting, 'bigger', { ...read, bigger: { ...read.bigger, risk: 'another risk' } }, 'the stored offer changed while his answer was being recorded')
  await refused(waiting, 'none-bigger-confirmed', read, 'the offer has no such version to pick')
  // Rule 4: nor where a version of the offer takes something away or deletes a file, whichever version is picked.
  const readOf = async (stored: object) => (await storedOffer(engine({ 'offer:o1': stored }).$ as never, 'o1'))?.offer as object
  const REMOVES = 'a version of the offer takes something away or deletes a file, or does not say'
  const bigger = WAITING.offer.bigger
  const removing = [
    WAITING,
    { ...WAITING, offer: { ...WAITING.offer, bigger: { ...bigger, removes: [] } } },
    { ...WAITING, offer: { ...WAITING.offer, bigger: { ...bigger, removesPaths: [] } } },
    { ...WAITING_KEEPS, offer: { ...WAITING_KEEPS.offer, asked: { ...WAITING_KEEPS.offer.asked, removesPaths: ['src/report/refresh.ts'] } } },
  ]
  for (const stored of removing) for (const picked of ['bigger', 'asked'] as const) await refused(stored, picked, await readOf(stored), REMOVES)
  // An offer stored before offers listed the files they delete does not say it deletes none.
  const old = { ...FORMAT_1_PICKED, id: 'o1', state: 'pending', picked: undefined, offer: { ...FORMAT_1_PICKED.offer, bigger: { ...FORMAT_1_PICKED.offer.bigger, removes: [] } } }
  await refused(old, 'bigger', await readOf(old), REMOVES)
  // The control: the same call on the offer as it waits writes the pick, his, with its line.
  const w = engine({ 'offer:o1': waiting })
  expect(await pickedAt(w.$ as never, 'o1', 'bigger', read as never, at)).toMatchObject({ stood: false, kept: { state: 'picked', picked: { picked: 'bigger', recommended: 'bigger', session: 's1' } } })
  expect(w.store['offer:o1']).toMatchObject({ state: 'picked', picked: { picked: 'bigger' } })
  expect(w.decisions()).toMatchObject([{ kind: 'picked', offer: 'o1', picked: 'bigger', ...at }])
})

test("#4553 R1 R3: the offer's write of a pick the offer already holds, on the offer the question was worded from, writes nothing and says the pick stood", async () => {
  const at = { owed: 't1', label: 'Build the bigger version', question: 'No version of making the report page faster was built: build which?' }
  const read = (await storedOffer(engine({ 'offer:o1': WAITING_KEEPS }).$ as never, 'o1'))?.offer as { bigger: object }
  const picked = { ...WAITING_KEEPS, state: 'picked', picked: { picked: 'bigger', recommended: 'bigger', at: AT, session: 's0' } }
  const w = engine({ 'offer:o1': picked })
  const before = JSON.stringify(w.store)
  expect(await pickedAt(w.$ as never, 'o1', 'bigger', read as never, at)).toMatchObject({ stood: true, kept: { state: 'picked', picked: { picked: 'bigger', session: 's0' } } })
  expect(JSON.stringify(w.store)).toBe(before)
  expect(w.decisions()).toEqual([])
  // R2: the same pick on that offer in other words is not the pick the store holds, and is refused as any answered offer is.
  await expect(pickedAt(w.$ as never, 'o1', 'bigger', { ...read, bigger: { ...read.bigger, risk: 'another risk' } } as never, at)).rejects.toThrow('the offer was answered while his answer was being recorded (Offer o1 was already answered: Dan chose Bigger (Recommended). The answer refused here is Bigger (Recommended).)')
  expect(JSON.stringify(w.store)).toBe(before)
})

test('a question answered under a version that kept no words of it still has its missing decisions line written after a cut, by the labels that version drew', async () => {
  const stored = { ...DUE, answer: { at: AT, session: 's1', chose: 'deeper' } }
  const w = engine({ 'owed:t1': stored })
  const said = (label: string) => ({ result: { questions: [{ question: 'Build the deeper fix, or leave it at the patch?' }], answers: { 'Build the deeper fix, or leave it at the patch?': label } } })
  const same = await askCatch()(w.$, OWN, cutNext(true, said('Build the deeper fix')))
  expect(context(same)).toContain("his answer stands in the guard's store and its decisions.jsonl line, which was missing, is now written")
  expect(w.decisions()).toMatchObject([{ kind: 'owed-answered', owed: 't1', chose: 'deeper', label: 'Build the deeper fix' }])
  expect(w.decisions()[0]?.question).toBeUndefined()
})

// ---- A turn end that fails, and a folder that is gone ----

test("R29: a turn end that cannot keep what it read of the questions owed is logged and said as the guard's own, and the turn end is not held", KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  const before = w.logs.length
  const errorsBefore = w.errors().length
  w.ctl.stateFails = true
  const r = await end($, w)
  expect(r.block).toBeUndefined()
  const said = w.logs.slice(before).filter(l => l.startsWith(FAILED))
  expect(said).toHaveLength(1)
  expect(said[0]).toContain(`${FAILED}read what it owes Dan at this turn end (the state could not be kept)`)
  expect(w.errors().length).toBe(errorsBefore + 1)
})

test('a folder a program of the guard was to run in that is gone is said once a session, and each time it is met is kept in the errors file', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  w.tctl.gone = [APP]
  const before = w.logs.length
  const errorsBefore = w.errors().length
  await w.clock.advance(11 * MINUTES)
  await end($, w)
  await w.clock.advance(11 * MINUTES)
  await end($, w)
  const said = w.logs.slice(before).filter(l => l.startsWith(FAILED))
  expect(said).toHaveLength(1)
  expect(said[0]).toContain(`${FAILED}ask GitHub whether an urgent patch merged (hotfix-signin in app): the folder ${APP} it runs gh in is gone`)
  expect(said[0]).toContain('This is said once a session for that folder')
  expect(w.errors().length).toBe(errorsBefore + 2)
  expect(w.counts.gh).toEqual([])
})

/** Two turn ends a while apart with the app's folder gone, and what the guard said of its own failures at them. */
const goneAtTwoEnds = async ($: T$, w: TW) => {
  await tool($, URGENT, PATCH)
  w.tctl.gone = [APP]
  const before = w.logs.length
  await w.clock.advance(11 * MINUTES)
  await end($, w)
  await w.clock.advance(11 * MINUTES)
  await end($, w)
  return w.logs.slice(before).filter(l => l.startsWith(FAILED))
}

test('a gone folder is still said where the state refuses the note that it was told, and is said again the next time it is met, never lost', KIT, async ($, on) => {
  const w = await app($, on)
  w.ctl.stateRefused = ['goneTold']
  const said = await goneAtTwoEnds($, w)
  expect(said).toHaveLength(2)
  expect(said.every(l => l.includes(`the folder ${APP} it runs gh in is gone`))).toBe(true)
})

test('a gone folder whose note loses to another call noting another folder is said the first time it is met, and not again', KIT, async ($, on) => {
  const w = await app($, on)
  await tool($, URGENT, PATCH)
  w.tctl.gone = [APP]
  w.ctl.stateRaced = { key: 'goneTold', value: { session: 's1', folders: ['/w/billing'] } }
  const before = w.logs.length
  await w.clock.advance(11 * MINUTES)
  await end($, w)
  const first = w.logs.slice(before).filter(l => l.startsWith(FAILED))
  expect(first).toHaveLength(1)
  expect(first[0]).toContain(`the folder ${APP} it runs gh in is gone`)
  await w.clock.advance(11 * MINUTES)
  await end($, w)
  expect(w.logs.slice(before).filter(l => l.startsWith(FAILED))).toHaveLength(1)
})

test('a gone folder whose note loses to another call noting the same folder is left to that call to say', KIT, async ($, on) => {
  const w = await app($, on)
  w.ctl.stateRaced = { key: 'goneTold', value: { session: 's1', folders: [APP] } }
  expect(await goneAtTwoEnds($, w)).toEqual([])
})

// ---- A Claude Code older than the store's versions ----

const TOO_OLD =
  'The bigger is better guard cannot judge changes in this session: this Claude Code is 2.1.328, too old for it, and the guard needs 2.1.333 or newer. No claim, cover or exemption is kept, and nothing is held. This is said once a session; the error is kept in ~/.claude-bigger-is-better/errors.jsonl.'
const TOLD_BEFORE = 'The bigger is better guard recorded nothing: this Claude Code is too old for it, as its earlier line in this session says.'
const tooOldLines = (w: TW) => w.events().filter(e => e.kind === 'too-old')

// The release is read once a load of the mod, so each world is put on the old release before the
// guard first reads the store through its versioned read.

test('R28: on a Claude Code too old for the guard, a first urgent patch is refused in the one line Dan is shown, with no advice to send it again, and the one after it in a few words', KIT, async ($, on) => {
  const w = await app($, on)
  w.logs.length = 0
  w.ctl.release = OLD_RELEASE
  expect((await tool($, URGENT, PATCH)).deny).toBe(TOO_OLD)
  const after = await tool($, URGENT, PATCH)
  expect(after.deny).toBe(TOLD_BEFORE)
  expect(after.result).toBeUndefined()
  expect(w.logs).toEqual([TOO_OLD])
  expect(w.errors()).toHaveLength(1)
  expect(tooOldLines(w)).toHaveLength(1)
  expect(passesKept(w)).toEqual([])
  expect(owedKept(w)).toEqual([])
})

test('R28: on a Claude Code too old for the guard, a first release with nobody at the prompt is refused in the one line Dan is shown, with no advice to send it again, and the one after it in a few words', KIT, async ($, on) => {
  const w = await app($, on, '12-faster-report', [12], false)
  expect((await offeredUnread($, w, TWO, 'o1')).deny).toBeUndefined()
  w.logs.length = 0
  w.ctl.release = OLD_RELEASE
  expect((await tool($, RELEASE, { offer: 'o1', path: FILE })).deny).toBe(TOO_OLD)
  const after = await tool($, RELEASE, { offer: 'o1', path: FILE })
  expect(after.deny).toBe(TOLD_BEFORE)
  expect(after.result).toBeUndefined()
  expect(w.logs).toEqual([TOO_OLD])
  expect(w.errors()).toHaveLength(1)
  expect(tooOldLines(w)).toHaveLength(1)
  expect(passesKept(w)).toEqual([])
  expect(owedKept(w)).toEqual([])
  expect(w.store['offer:o1']).toMatchObject({ state: 'pending' })
})

test('R28: on a Claude Code too old for the guard, a question the store holds is not asked: the first ask is refused in the one line Dan is shown, with no advice to send it again, and the one after it in a few words', KIT, async ($, on) => {
  const w = await app($, on)
  w.store['owed:t1'] = DUE
  w.logs.length = 0
  w.ctl.release = OLD_RELEASE
  const call = { questions: OWN.questions, metadata: OWN.metadata }
  expect((await ask($, call)).deny).toBe(TOO_OLD)
  const after = await ask($, call)
  expect(after.deny).toBe(TOLD_BEFORE)
  expect(after.result).toBeUndefined()
  expect(w.asked).toEqual([])
  expect(w.logs).toEqual([TOO_OLD])
  expect(w.errors()).toHaveLength(1)
  expect(tooOldLines(w)).toHaveLength(1)
  expect(w.store['owed:t1']).toEqual(DUE)
})
