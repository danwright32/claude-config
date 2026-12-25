import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import type { Register } from 'claude-code'
import type {} from '../types/index.d.ts'
import { repoQuestion } from '../hooks/mergedeploy.ts'
import { answerKey, GO_TO_SLEEP, goalQuestion, goalUnreadQuestion, NO_GOAL, SKIP_QUESTION } from '../hooks/bedtime.ts'
import { overnightRules, SLEEP_START } from '../hooks/driver.ts'
import { settledKey } from '../hooks/settled.ts'
import { ackOn } from '../hooks/modes.ts'
import { asleepRecord, bash, BOOT, call, closingChecks, command, CURRENT, DEFAULT_GOAL, deps, isItLive, lastModes, MIN, night, type Opts, say, SESSION, type Session, SLEEP, start, stop, T0, type $T, UNTIL, withDeps, withSteps, world } from './engine-harness.tsx'
import { ctxOf, PLACE, recordOf, interactive, LISTS_PATH, listsFile, NIGHT_REPORT, proposal, PROPOSED, PROPOSED_AT, morningOf, readCall, readResult, REPORT_UNREAD, myQuestion, EARLIER, IN_LEDGER, asked3018, answeredAt, offeredLedger, startBefore, asRegExp, marker, asleepWorker, kinds, stopFailure, BREAKER, noted, turnStart, turnEnd, picker } from './register-shared.ts'

// ---- Sleep mode phase 1 (#840): the machine wide sleep record ----
// SLEEP, CURRENT, UNTIL and asleepRecord live in engine-harness.tsx (#3446).

// The writes of the record itself, leaving out the caffeinate hold's process number (#844) and the
// night's unanswered list (#836).
const recordWrites = (w: { fsWrites: string[] }) =>
  w.fsWrites.filter(f => !f.endsWith('/caffeinate.pid') && !f.includes('/preparing') && !f.includes('/unanswered/') && !f.includes('/morning-review.') && !f.includes('/.morning-review.') && !f.includes('/reports/'))

test('/sleep writes the record whole, enrols the interactive sessions, and the band shows ASLEEP', withSteps, async ($, on) => {
  const { w, clock } = world(on, {
    open: [interactive('s2'), { sessionId: 's3', extra: { 'scope-modes': { isInteractive: false } } }, { sessionId: 's4' }],
    files: { [LISTS_PATH]: listsFile([{ repo: 'o/r', mergeDeploys: false }]) },
    githubRepos: { default: ['o/r'] },
  })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(recordOf(w)).toEqual({
    v: 1,
    generation: `${T0}-s1`,
    since: T0,
    until: UNTIL,
    night: '1969-12-31',
    bootTime: BOOT,
    bootSession: SESSION,
    // In the night's own folder beside the notes, never in Downloads (#4613).
    report: `${SLEEP}/reports/${T0}-s1/1969-12-31 repo s1 sleep report.md`,
    reportsPerSession: true,
    startedBy: { sessionId: 's1', cwd: '/repo' },
    workers: ['s1', 's2'],
    // Each worker's goal, read from its transcript, where Claude Code's /goal records it (#1242).
    goals: { s1: 'Close #7', s2: 'Close #7' },
    placeBefore: 'home',
    repos: { mayDeploy: [], mergeOnly: [{ repo: 'o/r', mergeDeploys: false }], closed: [] },
  })
  // Written beside it and linked into place, never written straight over it; the temp file is gone.
  expect(recordWrites(w).length).toBe(1)
  expect(recordWrites(w)[0]).toMatch(new RegExp(`^${SLEEP}/\\.current-${T0}-s1-[a-z0-9]+\\.tmp$`))
  // The record, the night's list of issues whose before bed question went unanswered (#836): none
  // tonight, and the night waiting on its morning review (#1107), whose reminder the card says, not this text.
  // The report's first render writes what it says needs Dan beside the notes too (#1665).
  expect(Object.keys(w.files).filter(f => !f.endsWith('/caffeinate.pid')).sort()).toEqual(
    [LISTS_PATH, CURRENT, `${SLEEP}/morning-review.json`, `${SLEEP}/notes/${T0}-s1.needs.json`, `${SLEEP}/notes/${T0}-s1.report.md`, `${SLEEP}/reports/${T0}-s1/s1.path`, `${SLEEP}/unanswered/${T0}-s1`].sort(),
  )
  expect(w.files[`${SLEEP}/unanswered/${T0}-s1`]).toBe('')
  expect(lastModes(w)).toEqual(['ASLEEP'])
  expect(r.text).toBe(`Sleep mode is on until noon ET tomorrow (Thu Jan 1). Enrolled to work overnight: this session and 1 other. Not enrolled: 2 sessions that are not interactive or have not said. Tonight's goals: this session, "Close #7"; another session, "Close #7". Told to start now: another session.`)
  // A goal already set is asked about by nobody: no question, and every worker's transcript read.
  expect(w.asked).toEqual([])
  expect(w.goalReads).toEqual([`${'/Users'}/x/.claude/projects/-repo/s1.jsonl`, `${'/Users'}/x/.claude/projects/-repo/s2.jsonl`])
  // The report is started at once from the record just placed, so it exists from the first minute (#835).
  expect(w.reports).toEqual([{ op: 'start', record: CURRENT }])
  expect(w.runs.some(r => r[0] === 'python3')).toBe(false)
})

// $.session.repo().root is the project's main working tree even from a linked worktree (measured on
// Claude Code 2.1.295, #996), while the session registry gives every other worker's own checkout
// (git rev-parse --show-toplevel from its folder). So this session's repository is read from its
// own checkout too, mod-kit's walk from its folder, never the main tree $.session.repo() names.
test("/sleep reads this session's repository from its own checkout, as the registry gives the other workers' (#996)", withDeps, async ($, on) => {
  const own = '/repo/.claude/worktrees/wt'
  const { w, clock } = world(on, {
    cwd: own,
    open: [{ ...interactive('s2'), repoRoot: '/other' }],
    origins: { [own]: 'git@github.com:o/r.git', '/other': 'git@github.com:o/other.git' },
    files: { [LISTS_PATH]: listsFile([{ repo: 'o/r', mergeDeploys: false }, { repo: 'o/other', mergeDeploys: false }]) },
    githubRepos: { default: ['o/r', 'o/other'] },
  })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  const remotesIn = w.runs.filter(r => r[0] === 'git' && r.includes('remote')).map(r => r[r.indexOf('-C') + 1])
  expect(remotesIn).toEqual([own, '/other'])
  expect((recordOf(w) as { repos: unknown }).repos).toEqual({ mayDeploy: [], mergeOnly: [{ repo: 'o/r', mergeDeploys: false }, { repo: 'o/other', mergeDeploys: false }], closed: [] })
})

// Read before #996 as no repository, so this session's repository went unasked at bedtime with
// nothing said; now said, as a worker folder mod-kit cannot read is (#979 review).
test("/sleep whose own checkout mod-kit's walk cannot read does not start, and says why (#996)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { workingTreeFails: 'the disk cannot read /repo', files: { [LISTS_PATH]: listsFile([{ repo: 'o/r', mergeDeploys: false }]) }, githubRepos: { default: ['o/r'] } })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(r.text).toBe("Sleep mode did not start: this session's checkout could not be read (the disk cannot read /repo).")
  expect(w.files[CURRENT]).toBeUndefined()
})

// ---- Each worker's goal (#1242) ----
// Dan, 2026-10-16: "it should just work with the built in /goal ... If there's no goal set, prompt me
// to set one and then only work the goal." A worker whose transcript shows no /goal is asked for one
// among the before bed questions; what Dan types is its goal, and without one it does no work.
const otherWorker = (o: Record<string, unknown> = {}): Session => ({ ...interactive('s2'), repoRoot: '/other', extra: { 'scope-modes': { isInteractive: true }, progress: { request: 'Fix the parser' } }, ...o })
const S2_GOAL_Q = goalQuestion('the session in o/other ("Fix the parser")')
const withOther = (o: Opts = {}): Opts => ({
  open: [otherWorker()],
  origins: { '/other': 'git@github.com:o/other.git' },
  files: { [LISTS_PATH]: listsFile([{ repo: 'o/r', mergeDeploys: false }, { repo: 'o/other', mergeDeploys: false }]) },
  githubRepos: { default: ['o/r', 'o/other'] },
  ...o,
})

test('/sleep asks for a goal for a worker that has none, and keeps the one Dan types (#1242)', withDeps, async ($, on) => {
  const { w, clock } = world(on, withOther({ goals: { s2: null }, issueAnswers: { [S2_GOAL_Q]: 'Close #12 and #14' } }))
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.asked).toEqual([S2_GOAL_Q])
  expect(S2_GOAL_Q).toMatch(/^The session in o\/other \("Fix the parser"\) has no \/goal set, so it does no work tonight unless you give it one\./)
  expect(w.askedOptions[0]).toEqual([NO_GOAL, GO_TO_SLEEP])
  expect(recordOf(w).goals).toEqual({ s1: 'Close #7', s2: 'Close #12 and #14' })
  expect(r.text).toMatch(asRegExp(` Tonight's goals: this session, "Close #7"; the session in o/other ("Fix the parser"), "Close #12 and #14".`))
})

test('a worker left without a goal is kept with none, said, and its repository is not asked about (#1242)', withDeps, async ($, on) => {
  const { w, clock } = world(on, withOther({ goals: { s2: null }, files: { [LISTS_PATH]: listsFile([{ repo: 'o/r', mergeDeploys: false }]) }, issueAnswers: { [S2_GOAL_Q]: NO_GOAL } }))
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  // o/other is on neither list, but nothing works there tonight, so no question about it is asked.
  expect(w.asked).toEqual([S2_GOAL_Q])
  expect(recordOf(w).goals).toEqual({ s1: 'Close #7' })
  expect(recordOf(w).workers).toEqual(['s1', 's2'])
  expect((recordOf(w).repos as { closed: unknown[] }).closed).toEqual([])
  expect(r.text).toMatch(asRegExp(` Tonight's goals: this session, "Close #7". No goal, so no work tonight: the session in o/other ("Fix the parser") (you chose no work for it).`))
})

test('Going to sleep on a goal question asks nothing more, and every worker it left has no goal (#1242)', withDeps, async ($, on) => {
  const { w, clock } = world(on, withOther({ goals: { s1: null, s2: null }, issueAnswers: { [goalQuestion('this session')]: GO_TO_SLEEP } }))
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.asked).toEqual([goalQuestion('this session')])
  expect(recordOf(w).goals).toEqual({})
  expect(r.text).toMatch(asRegExp(' No goal, so no work tonight: this session (you chose to go to sleep first); the session in o/other ("Fix the parser") (not asked: you chose to go to sleep first).'))
})

test('a goal question left unanswered for the ten minutes leaves its worker with no goal, said (#1242)', withDeps, async ($, on) => {
  const { w, clock } = world(on, withOther({ goals: { s2: null }, issueAnswers: { [S2_GOAL_Q]: null } }))
  await start($ as never, clock)
  let done = false
  const pending = command($ as never, 'sleep').then(r => {
    done = true
    return r
  })
  await clock.advance(10 * MIN)
  expect(done).toBe(true)
  const r = await pending
  expect(recordOf(w).goals).toEqual({ s1: 'Close #7' })
  expect(r.text).toMatch(asRegExp(' No goal, so no work tonight: the session in o/other ("Fix the parser") (not answered in 10 minutes).'))
})

// Since #1636 each is asked in the unread question's words, never as a worker with no goal. Since
// #4381 a read that failed is tried once more first, and the question says it failed twice.
test("a transcript whose goal cannot be read, or that cannot be found, is asked about as unread, never read as a goal (#1242, #1636, #4381)", withDeps, async ($, on) => {
  const selfQ = goalUnreadQuestion('this session', 'the read of its transcript failed twice: perl: Permission denied')
  const otherQ = goalUnreadQuestion('the session in o/other ("Fix the parser")', 'its transcript was not found')
  const { w, clock } = world(on, withOther({ open: [otherWorker({ transcriptPath: null })], goals: { s1: { fails: 'perl: Permission denied' } }, issueAnswers: { [selfQ]: NO_GOAL, [otherQ]: NO_GOAL } }))
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.asked).toEqual([selfQ, otherQ])
  expect(w.goalReads).toEqual([`${'/Users'}/x/.claude/projects/-repo/s1.jsonl`, `${'/Users'}/x/.claude/projects/-repo/s1.jsonl`])
  expect(recordOf(w).goals).toEqual({})
  // Why each was asked is said, so a goal Dan did set and the mod could not read is not a mystery.
  expect(r.text).toContain(' The /goal of this session could not be read, because the read of its transcript failed twice: perl: Permission denied.')
  expect(r.text).toContain(' The /goal of the session in o/other ("Fix the parser") could not be read, because its transcript was not found.')
})

// #1636, as it happened on 2026-10-23 at 10:20 PM ET under a load average past 100: the registry's
// lookup of this session's transcript failed, and /sleep asked "This session has no /goal set" of a
// session whose /goal was set. A goal that could not be read is asked about in its own words, saying
// why, so an answer to it is never taken as proof there was none (L10, L11).
const LOOKUP_FAILED = 'the search for s1.jsonl failed (find did not answer within 5 seconds)'
const UNREAD_SELF_Q = `The /goal of this session could not be read, because its transcript could not be looked up: ${LOOKUP_FAILED}. It may have one set, but it does no work tonight unless you give it one here. What should it work toward: a milestone, issues, or a task, in your words? Next time, run /goal-draft in it before /sleep, and it drafts one for you.`
test('a goal whose transcript lookup failed is asked about as unread, with why, never as no goal (#1636)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { selfSession: { transcriptPath: null, transcriptUnread: LOOKUP_FAILED }, issueAnswers: { [UNREAD_SELF_Q]: NO_GOAL } })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.asked).toEqual([UNREAD_SELF_Q])
  expect(w.asked).not.toContain(goalQuestion('this session'))
  expect(r.text).toContain(` The /goal of this session could not be read, because its transcript could not be looked up: ${LOOKUP_FAILED}.`)
})

// #1636: /sleep reads its own session's transcript from what Claude Code itself handed this session
// (each turn end's hook input names it), not only from the registry's lookup.
const OWN_T = `${'/Users'}/x/.claude/projects/-Users-x-started-here/s1.jsonl`
test("/sleep reads this session's own goal from the transcript Claude Code named to it, when the registry's lookup failed (#1636)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { selfSession: { transcriptPath: null, transcriptUnread: LOOKUP_FAILED } })
  await start($ as never, clock)
  await ($ as unknown as $T).classic.Stop({ session_id: 's1', transcript_path: OWN_T, stop_hook_active: false } as never)
  const r = await command($ as never, 'sleep')
  expect(w.goalReads).toEqual([OWN_T])
  expect(w.asked).toEqual([])
  expect(recordOf(w).goals).toEqual({ s1: 'Close #7' })
  expect(r.text).toContain(`Tonight's goals: this session, "Close #7".`)
})

test("a transcript named for this session's earlier conversation (before a /clear) is never read as its own (#1636)", withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await ($ as unknown as $T).classic.Stop({ session_id: 's0', transcript_path: `${'/Users'}/x/.claude/projects/-repo/s0.jsonl`, stop_hook_active: false } as never)
  await command($ as never, 'sleep')
  expect(w.goalReads).toEqual([`${'/Users'}/x/.claude/projects/-repo/s1.jsonl`])
})

test("a subagent's event is never taken as naming this session's transcript (#1636)", withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await ($ as unknown as $T).classic.PermissionRequest({ session_id: 's1', transcript_path: OWN_T, agent_id: 'a1', tool_name: 'Read', tool_input: {} } as never)
  await command($ as never, 'sleep')
  expect(w.goalReads).toEqual([`${'/Users'}/x/.claude/projects/-repo/s1.jsonl`])
})

test("the report's name reads this session's title from the transcript Claude Code named to it too (#1636)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { selfSession: { transcriptPath: null, transcriptUnread: LOOKUP_FAILED }, files: { [OWN_T]: '{"type":"ai-title","aiTitle":"Parser work","sessionId":"s1"}' } })
  await start($ as never, clock)
  await ($ as unknown as $T).classic.Stop({ session_id: 's1', transcript_path: OWN_T, stop_hook_active: false } as never)
  await command($ as never, 'sleep')
  expect(recordOf(w).report).toBe(`${SLEEP}/reports/${T0}-s1/1969-12-31 repo Parser work sleep report.md`)
})

// #1678: in a fresh session, or right after /clear, no classic hook has named this session's
// transcript yet, so /sleep fell back to the registry's lookup, which can fail under load (#1636).
// Claude Code keeps it at ~/.claude/projects/<the folder it started in, spelled as a folder>/<id>.jsonl
// (measured on this Mac 2026-10-25), so that path is tried first, and only when it is really there.
const DERIVED_T = `${'/Users'}/x/.claude/projects/-repo/s1.jsonl`
test("in a fresh session /sleep reads its own goal and title from the transcript at its session id's path, when nothing named it and the registry's lookup failed (#1678)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { selfSession: { transcriptPath: null, transcriptUnread: LOOKUP_FAILED }, files: { [DERIVED_T]: '{"type":"ai-title","aiTitle":"Parser work","sessionId":"s1"}' } })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.goalReads).toEqual([DERIVED_T])
  expect(w.asked).toEqual([])
  expect(recordOf(w).goals).toEqual({ s1: 'Close #7' })
  expect(r.text).toContain(`Tonight's goals: this session, "Close #7".`)
  expect(recordOf(w).report).toBe(`${SLEEP}/reports/${T0}-s1/1969-12-31 repo Parser work sleep report.md`)
})

test("right after /clear the earlier conversation's named transcript is passed over for this one's at its id's path (#1678)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { selfSession: { transcriptPath: null, transcriptUnread: LOOKUP_FAILED }, files: { [DERIVED_T]: '' } })
  await start($ as never, clock)
  await ($ as unknown as $T).classic.Stop({ session_id: 's0', transcript_path: `${'/Users'}/x/.claude/projects/-repo/s0.jsonl`, stop_hook_active: false } as never)
  await command($ as never, 'sleep')
  expect(w.goalReads).toEqual([DERIVED_T])
})

test("a transcript that is not at its id's path is never guessed: the registry's answer, and its why, stand (#1678)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { selfSession: { transcriptPath: null, transcriptUnread: LOOKUP_FAILED }, issueAnswers: { [UNREAD_SELF_Q]: NO_GOAL } })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(w.goalReads).toEqual([])
  expect(w.asked).toEqual([UNREAD_SELF_Q])
})

// #1725: Claude Code spells a folder past 200 characters as its first 200, a hyphen and a hash of
// the path (measured on the real engine, 2.1.310, 2026-10-25), so such a session's transcript is
// found by listing for that start rather than missed. The folder below is the one that run wrote.
const LONG_CWD =
  '/private/var/folders/kd/98c3xw516598081hs59hbkt80000gn/T/measure-long.27sZoY/' +
  Array.from({ length: 22 }, (_, i) => `segment.${String(i + 1).padStart(3, '0')}/`).join('') +
  'end.x'
const LONG_T =
  `${'/Users'}/x/.claude/projects/-private-var-folders-kd-98c3xw516598081hs59hbkt80000gn-T-measure-long-27sZoY-segment-001-segment-002-segment-003-segment-004-segment-005-segment-006-segment-007-segment-008-segment-009-segment-010-seg-20wnth/s1.jsonl`
test("a session in a folder past 200 characters finds its transcript under Claude Code's cut spelling of it (#1725)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { cwd: LONG_CWD, selfSession: { transcriptPath: null, transcriptUnread: LOOKUP_FAILED }, files: { [LONG_T]: '{"type":"ai-title","aiTitle":"Parser work","sessionId":"s1"}' } })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(w.goalReads).toEqual([LONG_T])
  expect(w.asked).toEqual([])
})
test("a listing of the folder of transcripts that fails is said as why, never as not found (#1725)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { cwd: LONG_CWD, selfSession: { transcriptPath: null }, listFails: [`${'/Users'}/x/.claude/projects`] })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.asked[0]).toContain(`its transcript could not be looked up: the folders under ${'/Users'}/x/.claude/projects could not be listed (`)
  expect(r.text).not.toContain('its transcript was not found')
})

// A check at the id's path that fails is no answer (L10, L11): with the registry finding nothing, it
// is said as the why, never read as a transcript that was not found; with the registry failing too,
// both whys are said.
test("a check at the id's path that fails is said as why the goal could not be read, never as not found (#1678)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { selfSession: { transcriptPath: null }, existsFails: [DERIVED_T] })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.asked[0]).toContain(`its transcript could not be looked up: whether it is at ${DERIVED_T} could not be checked (`)
  expect(r.text).not.toContain('its transcript was not found')
})
test("a check at the id's path that fails is said beside the registry's own failure (#1678)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { selfSession: { transcriptPath: null, transcriptUnread: LOOKUP_FAILED }, existsFails: [DERIVED_T] })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(w.asked[0]).toContain(`its transcript could not be looked up: ${LOOKUP_FAILED}; whether it is at ${DERIVED_T} could not be checked (`)
})

// #1677: on 2026-10-23 /sleep said "the list of issues whose before bed question went unanswered
// could not be written (scope-modes: $.process.run(mkdir) aborted)". That was Claude Code refusing
// every call once the command was abandoned, not the step it named. Here the engine refuses every
// call from the unanswered list's mkdir on, as it does once a command is abandoned.
test('a /sleep abandoned mid way says it was interrupted, never blames the step it was on, and the next /sleep starts (#1677)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { refuseFrom: `${SLEEP}/unanswered` })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(r.text).toBe('/sleep was interrupted, so sleep mode did not start. Type /sleep again to start it.')
  expect(r.text).not.toContain('could not be written')
  expect(w.files[`${SLEEP}/current.json`]).toBeUndefined()
  // Its preparing marker could not be removed while every call was refused; this session's next
  // /sleep takes it over at once rather than waiting two hours for it to go stale.
  expect(w.files[`${SLEEP}/preparing`]).toBeDefined()
  w.refusing = false
  w.o.refuseFrom = undefined
  const again = await command($ as never, 'sleep')
  expect(again.text).toMatch(/^Sleep mode is on until/)
  expect(recordOf(w).workers).toEqual(['s1'])
})

test('a /sleep abandoned once its record is in place says sleep mode is on, and that its later steps may not have run (#1677)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { refuseFrom: 'caffeinate' })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(r.text).toBe('/sleep was interrupted after sleep mode started: it is on, but what it does after placing its record (holding the Mac awake, starting the night\'s report, telling the other sessions to start) may not all have run. /wake turns it off.')
  expect(recordOf(w).workers).toEqual(['s1'])
})

// #1252: the goal is read by mod-kit's one reader; a mod-kit that cannot answer is said the same way.
test('a goal reader mod-kit cannot give is said and asked about, never read as a goal (#1252)', withDeps, async ($, on) => {
  const q = goalUnreadQuestion('this session', 'the read of its transcript failed: mod-kit is not loaded')
  const { w, clock } = world(on, { goalReaderFails: true, issueAnswers: { [q]: NO_GOAL } })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.asked).toEqual([q])
  expect(recordOf(w).goals).toEqual({})
  expect(r.text).toContain('The /goal of this session could not be read, because the read of its transcript failed: mod-kit is not loaded.')
})

// #1252's fallback, with no test of its own until now: a mod-kit loaded before it had the goal reader
// (a mod reloaded before the one it depends on keeps the older copy, #1281) has no $.modkit.goal at
// all. The TypeError is thrown at the call itself, so it is caught only because the call is made
// inside the promise; the goal is then said as unreadable, naming the skew, and Dan is asked for one.
const withNoGoalReader = { plugins: [deps, isItLive, { name: 'kit-lacks-goal', register: (() => undefined) as Register }] }
test('a mod-kit with no goal reader at all is said, naming the skew, and the goal is asked for (#1252)', withNoGoalReader, async ($, on) => {
  const { w, clock } = world(on, { ask: NO_GOAL })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(r.text).toMatch(/^Sleep mode is on until/)
  expect(w.asked.length).toBe(1)
  expect(w.asked[0]).toMatch(/^The \/goal of this session could not be read, because the read of its transcript failed: scope-modes and mod-kit are out of step in this session: the mod-kit loaded here has no goal/)
  expect(recordOf(w).goals).toEqual({})
  expect(r.text).toContain('The /goal of this session could not be read, because the read of its transcript failed: scope-modes and mod-kit are out of step in this session: the mod-kit loaded here has no goal')
})

test('with nobody at this session to ask, a worker with no goal is left with none (#1242)', withDeps, async ($, on) => {
  // A session that is not interactive enrols no worker of its own and can ask nothing.
  const { w, clock } = world(on, withOther({ goals: { s2: null } }))
  await ($ as unknown as $T).session.start({ cwd: '/repo', surface: 'terminal', isInteractive: false } as never)
  await clock.settle()
  const r = await command($ as never, 'sleep')
  expect(w.asked).toEqual([])
  expect(recordOf(w).goals).toEqual({})
  expect(r.text).toMatch(asRegExp(' No goal, so no work tonight: the session in o/other ("Fix the parser") (nobody was at this session to ask).'))
})

// A worker idle at its prompt has no turn to end, so the overnight driver, which acts at a Stop,
// never reached it: only a session mid turn, or the one /sleep ran in, worked overnight (#1242). So
// /sleep tells every other worker with a goal to start, and that session's own scope modes starts
// its turn with the overnight rules, as the driver starts one again after a wait.
test('/sleep tells every other worker with a goal to start now, and none without one (#1242)', withDeps, async ($, on) => {
  const third: Session = { ...interactive('s3'), repoRoot: '/third', extra: { 'scope-modes': { isInteractive: true }, progress: { request: 'Read only' } } }
  const S3_GOAL_Q = goalQuestion('the session in o/third ("Read only")')
  const { w, clock } = world(on, withOther({
    open: [otherWorker(), third],
    origins: { '/other': 'git@github.com:o/other.git', '/third': 'git@github.com:o/third.git' },
    goals: { s3: null },
    issueAnswers: { [S3_GOAL_Q]: NO_GOAL },
  }))
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.sent).toEqual([{ to: 's2', text: SLEEP_START }])
  expect(r.text).toMatch(asRegExp(' Told to start now: the session in o/other ("Fix the parser").'))
})

test('a worker that cannot be told to start is said, and noted for the morning (#1242)', withDeps, async ($, on) => {
  const { w, clock } = world(on, withOther({ sends: [{ refused: 'no such session' }, { refused: 'no such session' }] }))
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(r.text).toMatch(asRegExp(' Not started, so it may do no work tonight unless you start it: the session in o/other ("Fix the parser"), because its start message could not be sent (no such session).'))
  expect(w.appended.map(a => JSON.parse(a.line) as Record<string, unknown>).filter(n => n.kind === 'finding').map(n => n.text)).toEqual([
    'the session in o/other ("Fix the parser") was not started at bedtime, because its start message could not be sent (no such session), so it may have done no work tonight',
  ])
  // A send that failed is not the check's, so Claude is not asked to send it either (#2062).
  expect(ctxOf(r)).not.toMatch(/SendMessage/)
})

// #2062: on 2026-11-02 the start message got no verdict from auto mode's check, and Dan read that
// a session might do no work only in the morning. It is said right after the switch, both in the
// command's own text and in Claude's acknowledgement, with how to start the session himself.
test('a worker whose start message got no verdict is said first, in the reply Dan reads before bed (#2062)', withDeps, async ($, on) => {
  const NO_VERDICT = 'Auto mode classifier gave no verdict for SendMessage: the request that produced this action did not ask for one'
  const { w, clock } = world(on, withOther({ sends: [{ refused: NO_VERDICT }, { refused: NO_VERDICT }] }))
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  const said = `Not started, so it may do no work tonight unless you start it: the session in o/other ("Fix the parser"), because auto mode's safety check gave no verdict on its start message (${NO_VERDICT}). To start it, type "start the night's work" in that session before you sleep.`
  // The second sentence of the command's text, straight after the switch itself.
  expect(r.text).toMatch(new RegExp(`^Sleep mode is on until [^.]+\\. ${asRegExp(said).source}`))
  expect(r.text).not.toMatch(/Could not be told to start/)
  // And Claude is told to say it in its acknowledgement, word for word.
  expect(ctxOf(r)).toContain(`Sleep mode is on. ${said}`)
  // Tried as mod-kit tries every refused send, once more and no further.
  expect(w.sent.length).toBe(2)
  // And Claude is asked to send the same message itself in its reply, where the check judges it.
  expect(ctxOf(r)).toContain('the session in o/other ("Fix the parser") (session id s2)')
  expect(ctxOf(r)).toContain(`with SendMessage, exactly this message: "${SLEEP_START}"`)
})

test('a worker whose start message was refused is said, and never sent again or handed to Claude (#2062)', withDeps, async ($, on) => {
  const REFUSED = 'Auto mode classifier blocked action: messaging another session'
  const { w, clock } = world(on, withOther({ sends: [{ refused: REFUSED }, { refused: REFUSED }] }))
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(r.text).toContain(`because auto mode's safety check refused its start message (${REFUSED}).`)
  expect(ctxOf(r)).toContain("auto mode's safety check refused its start message")
  // A refusal is a verdict: nothing asks Claude to send it, and nothing here sends it again.
  expect(ctxOf(r)).not.toMatch(/SendMessage/)
  expect(w.sent.length).toBe(2)
})

test('with every worker told to start, the acknowledgement says nothing about starting (#2062)', withDeps, async ($, on) => {
  const { clock } = world(on, withOther())
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(ctxOf(r)).toContain(ackOn('sleep'))
  expect(ctxOf(r)).not.toMatch(/Not started/)
  expect(r.text).not.toMatch(/Not started/)
})

test("a worker told to start begins its night's work with the overnight rules, in a turn of its own (#1242)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepWorker() } })
  await start($ as never, clock)
  const r = (await ($ as unknown as { session: { receive: (e: never) => Promise<unknown> } }).session.receive({ origin: { kind: 'peer', plugin: 'scope-modes' }, text: SLEEP_START } as never)) as { consumed?: string }
  expect(r.consumed).toMatch(/started the night's work/)
  await clock.settle()
  expect(w.prompts.length).toBe(1)
  expect(w.prompts[0]).toMatch(/^Sleep mode is on and Dan is asleep: start the night's work now\. Overnight rules \(sleep mode\)/)
  expect(w.prompts[0]).toContain(`Tonight's goal, as Dan set it: "Close #7 and #9".`)
})

test('a start for a session with no goal, or not a worker, or from the model starts nothing (#1242)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'], goals: {} }) } })
  await start($ as never, clock)
  const receive = (e: unknown) => ($ as unknown as { session: { receive: (e: never) => Promise<unknown> } }).session.receive(e as never) as Promise<{ consumed?: string; text?: string }>
  expect((await receive({ origin: { kind: 'peer', plugin: 'scope-modes' }, text: SLEEP_START })).consumed).toMatch(/no goal/)
  // Written by a model rather than this mod, it is a message like any other, passed on.
  expect((await receive({ origin: { kind: 'peer' }, text: SLEEP_START })).text).toBe(SLEEP_START)
  w.files[CURRENT] = asleepRecord()
  expect((await receive({ origin: { kind: 'peer', plugin: 'scope-modes' }, text: SLEEP_START })).consumed).toMatch(/not a worker/)
  await clock.settle()
  expect(w.prompts).toEqual([])
})

// #3136: the session /sleep runs in is a worker too, and nothing started it. Claude Code records a
// command's notes for the model but starts no turn with them (an idle /sleep sat until some other
// prompt came), and a /sleep typed mid turn prints its answer only when that turn ends and drops its
// notes, so a turn whose Stop came before the record was in place ended with nothing to drive it.
const NIGHT_START = /^Sleep mode is on and Dan is asleep: start the night's work now\. Overnight rules \(sleep mode\)/

test('/sleep typed while its session is idle starts that session on its night in a turn of its own (#3136)', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(r.context).toEqual([ackOn('sleep')])
  await clock.settle()
  expect(w.prompts.length).toBe(1)
  expect(w.prompts[0]).toMatch(NIGHT_START)
})

test('/sleep typed mid turn leaves the turn running, hands its notes to the next tool result, and the driver takes the turn on at its Stop (#3136)', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await turnStart($, 't1')
  const r = await command($ as never, 'sleep')
  // Claude Code drops a mid turn command's notes, so they are held, never left in the answer to be lost.
  expect(r.context).toBeUndefined()
  expect(w.toasts).toContain(`${r.text?.split('. ')[0]}. Its full answer shows when this turn ends.`)
  // A subagent's call is not the main conversation's: the notes wait.
  const fromAgent = (await ($ as unknown as $T).tool.call({ ...(bash('ls', 'a') as object), agentId: 'a1' } as never)) as { context?: string[] }
  expect(fromAgent.context ?? []).not.toContain(ackOn('sleep'))
  const next = (await ($ as unknown as $T).tool.call(bash('ls', 'c2'))) as { context?: string[] }
  expect(next.context).toContain(ackOn('sleep'))
  const again = (await ($ as unknown as $T).tool.call(bash('ls', 'c3'))) as { context?: string[] }
  expect(again.context ?? []).not.toContain(ackOn('sleep'))
  // The record was in place at the Stop, so the overnight driver decided it: no second start.
  await stop($ as never)
  await turnEnd($, 't1')
  await clock.settle()
  expect(w.prompts).toEqual([])
})

test('/sleep typed mid turn whose turn ends before the driver reaches a Stop starts the session once the turn is over, its notes with it (#3136)', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await turnStart($, 't1')
  await command($ as never, 'sleep')
  await clock.settle()
  expect(w.prompts).toEqual([])
  await turnEnd($, 't1', 'interrupted')
  await clock.settle()
  expect(w.prompts.length).toBe(1)
  // This mod's own prompt passes none of its own prompt hooks, so the held notes open its words.
  const [prompt = ''] = w.prompts
  expect(prompt.startsWith(`${ackOn('sleep')}\n\n`)).toBe(true)
  expect(prompt.slice(ackOn('sleep').length + 2)).toMatch(NIGHT_START)
  // Started once: another turn's end starts nothing more.
  await turnStart($, 't2')
  await turnEnd($, 't2')
  await clock.settle()
  expect(w.prompts.length).toBe(1)
})

test('a night owed at a turn end that cannot be started is said in a toast, with how to start it (#3136)', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await turnStart($, 't1')
  await command($ as never, 'sleep')
  w.o.noRepo = true
  w.o.cwdThrows = true
  await turnEnd($, 't1')
  await clock.settle()
  expect(w.prompts).toEqual([])
  // The reason is whatever the read threw, as the engine passes it on.
  expect(w.toasts.filter(t => /^Sleep mode is on, but this session could not be started on the night's work \(.+\)\. Type "start the night's work" here to start it\.$/.test(t)).length).toBe(1)
})

test('an idle /sleep whose own start cannot be made says so in its answer, with how to start it (#3136)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { noRepo: true, cwdThrowsAsleep: true })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  await clock.settle()
  expect(w.prompts).toEqual([])
  expect(r.text).toMatch(/ This session could not be started on the night's work \(.+\): type "start the night's work" here to start it\.$/)
})

test("a night start whose prompt does not go in keeps the notes it carried for the next prompt, and says why in the log (#3136)", withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await turnStart($, 't1')
  await command($ as never, 'sleep')
  w.o.promptFails = 1
  await turnEnd($, 't1')
  await clock.settle()
  expect(w.prompts).toEqual([])
  // The reason is whatever the submit threw, as the engine passes it on.
  expect(w.logs.join('\n')).toContain("scope-modes: the night's work could not be started: ")
  const typed = await say($ as never, 'still there?')
  expect(typed.context ?? []).toContain(ackOn('sleep'))
})

test('a /sleep mid turn that started no night, and one in a session with no goal, start nothing (#3136)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { goals: { s1: null }, ask: NO_GOAL })
  await start($ as never, clock)
  await turnStart($, 't1')
  await command($ as never, 'sleep')
  await turnEnd($, 't1')
  await command($ as never, 'sleep')
  await clock.settle()
  expect(w.prompts).toEqual([])
})

test('a scope mode switched mid turn says so in a toast, and its notes reach the model at the next prompt when no tool result came first (#3136)', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await turnStart($, 't1')
  const r = await command($ as never, 'nobuild')
  expect(r.text).toBe('No build is on.')
  expect(r.context).toBeUndefined()
  expect(w.toasts).toContain('No build is on. Its full answer shows when this turn ends.')
  await turnEnd($, 't1')
  const typed = await say($ as never, 'what next')
  expect(typed.context?.join('\n')).toContain(ackOn('NO BUILD'))
  // Read once.
  expect((await say($ as never, 'and then')).context?.join('\n') ?? '').not.toContain(ackOn('NO BUILD'))
  // Idle, a switch keeps its notes in its answer, as Claude Code records them there.
  expect((await command($ as never, 'build')).context).toEqual([expect.stringContaining('Dan turned no build off')])
})

test('/sleep says when the report could not be started, and sleep still holds (#835)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { reportFails: { start: `the report could not be written to ${SLEEP}/reports/g0/Sleep report 1969-12-31.md (Permission denied)` } })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  // Followed only by what became of the morning reminder (#1107).
  expect(r.text).toMatch(/ The night's report could not be started: the report could not be written to \/Users\/x\/\.claude\/state\/sleep\/reports\/g0\/Sleep report 1969-12-31\.md \(Permission denied\)\. The reminder to end sleep mode/)
  expect(lastModes(w)).toEqual(['ASLEEP'])
})

// Dan, 2026-10-21 (#1479): from 9 AM ET a /sleep is the coming night, to noon ET the next day; before
// 9 AM it is still the night just ending. The record and what /sleep says both follow the one nightOf.
test('a /sleep in the late morning is the coming night, to noon tomorrow, and says so (#1479)', withDeps, async ($, on) => {
  // 11:59:55 AM EDT on Wed Oct 21 2026, the moment whose record ended 4.8 seconds later (#1469).
  const at = Date.UTC(2026, 9, 21, 15, 59, 55)
  const { w, clock } = world(on, { now: at })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(recordOf(w).night).toBe('2026-10-21')
  expect(recordOf(w).until).toBe(Date.UTC(2026, 9, 22, 16))
  expect(r.text).toMatch(/^Sleep mode is on until noon ET tomorrow \(Thu Oct 22\)\. /)
})
test('a /sleep before 9 AM is still the night just ending, to noon today, and says so (#1479)', withDeps, async ($, on) => {
  // 8:59 AM EDT on Wed Oct 21 2026.
  const { w, clock } = world(on, { now: Date.UTC(2026, 9, 21, 12, 59) })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(recordOf(w).night).toBe('2026-10-20')
  expect(recordOf(w).until).toBe(Date.UTC(2026, 9, 21, 16))
  expect(r.text).toMatch(/^Sleep mode is on until noon ET today \(Wed Oct 21\)\. /)
})

// The menu's line for /sleep is read at any hour, so it names no day: before 9 AM the end is today's
// noon, from 9 AM tomorrow's (#1479).
test('the /sleep command says it runs until noon ET, true at any hour (#1479)', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  const sleep = w.commands.find(c => c.name === 'sleep')
  expect(sleep?.description).toBe('Sleep: the whole Mac goes quiet until noon ET; interactive sessions are enrolled to work overnight.')
  expect(sleep?.description).not.toMatch(/today|tomorrow/)
})

test('/sleep run twice says when and where sleep started, and changes nothing', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await command($ as never, 'sleep')
  const first = w.files[CURRENT]
  await clock.advance(10 * MIN)
  const r = await command($ as never, 'sleep')
  expect(r.text).toBe('Sleep mode is already on: it started at 7:16 PM ET on Wed Dec 31 in /repo, and ends at noon ET tomorrow (Thu Jan 1). Nothing changed.')
  expect(w.files[CURRENT]).toBe(first)
  expect(recordWrites(w).length).toBe(1)
})

test('/sleep started by another session, or being prepared, changes nothing', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  expect((await command($ as never, 'sleep')).text).toMatch(/^Sleep mode is already on: it started at 7:11 PM ET on Wed Dec 31 in \/other/)
  delete w.files[CURRENT]
  w.files[`${SLEEP}/preparing`] = JSON.stringify({ owner: 's2', at: T0, nonce: 'n7' })
  w.o.open = [{ sessionId: 's2' }]
  expect((await command($ as never, 'sleep')).text).toBe('Sleep mode is already being prepared in session s2 since 7:16 PM ET on Wed Dec 31. Nothing changed; if that session has gone, /wake clears it.')
  // Only a marker of its own was tried, and it is gone again.
  expect(w.fsWrites.filter(f => !f.includes('/preparing'))).toEqual([])
  expect(Object.keys(w.files).filter(f => f.includes('/preparing.'))).toEqual([])
})

test('two /sleep at once: one record, and the second says it is already on', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  const [a, b] = await Promise.all([command($ as never, 'sleep'), command($ as never, 'sleep')])
  const texts = [a.text, b.text]
  expect(texts.filter(t => t?.startsWith('Sleep mode is on until')).length).toBe(1)
  // The other finds the first one's record, or its preparing marker while it is still settling the
  // night, said as this session's own /sleep, since both run here (#2582), never as one no longer asking.
  expect(texts.filter(t => /^(Sleep mode is already on|This session's own \/sleep is still asking)/.test(t ?? '')).length).toBe(1)
  expect(texts.filter(t => /another session|session s1|no longer asking/.test(t ?? ''))).toEqual([])
  // The record, the one night's unanswered list beside it (#836), the one night waiting on its morning
  // review (#1107), the one session's report name (#1287), and the whole night's report (#4613).
  expect(Object.keys(w.files).filter(f => !f.endsWith('/caffeinate.pid')).sort()).toEqual([CURRENT, `${SLEEP}/morning-review.json`, `${SLEEP}/notes/${T0}-s1.needs.json`, `${SLEEP}/notes/${T0}-s1.report.md`, `${SLEEP}/reports/${T0}-s1/s1.path`, `${SLEEP}/unanswered/${T0}-s1`])
  expect(JSON.parse(w.files[`${SLEEP}/morning-review.json`] as string)).toEqual([{ generation: `${T0}-s1`, night: '1969-12-31' }])
  // Each attempt writes its own marker, so one attempt's cleanup never removes the other's.
  expect(new Set(w.fsWrites.filter(f => f.includes('/preparing.'))).size).toBe(2)
})

test('a record that cannot be written is said, and nothing is left behind', withDeps, async ($, on) => {
  const { w, clock } = world(on, { lnFails: 'Permission denied' })
  await start($ as never, clock)
  expect((await command($ as never, 'sleep')).text).toBe(`Sleep mode did not start: the record could not be put in place (ln: ${'/Users'}/x/.claude/state/sleep/current.json: Permission denied).`)
  expect(Object.keys(w.files)).toEqual([])
  expect(w.modes.some(m => m.includes('ASLEEP'))).toBe(false)
})

test('/sleep refuses when this boot cannot be read, since the record could never be told apart from an old one', withDeps, async ($, on) => {
  const { w, clock } = world(on, { boot: null })
  await start($ as never, clock)
  expect((await command($ as never, 'sleep')).text).toBe("Sleep mode did not start: this boot's start could not be read (sysctl: unknown oid).")
  expect(Object.keys(w.files)).toEqual([])
})

test('a record that cannot be read reads as awake, /sleep leaves it, and /wake clears it', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: '{"v":1,' } })
  await start($ as never, clock)
  expect((await command($ as never, 'sleep')).text).toBe('A sleep record is already there but cannot be read (the sleep record is not JSON). Nothing changed; /wake clears it.')
  expect(w.modes.some(m => m.includes('ASLEEP'))).toBe(false)
  expect((await command($ as never, 'wake')).text).toBe('Sleep mode is off. Its record could not be read (the sleep record is not JSON), so where each session delivers is left as it is.')
  expect(Object.keys(w.files).filter(f => f.startsWith(`${SLEEP}/ended/`)).length).toBe(1)
  expect(w.files[CURRENT]).toBeUndefined()
})

test('/wake moves the record aside, puts every session back where it was, and a second /wake does nothing', withDeps, async ($, on) => {
  const { w, clock } = world(on, { open: [{ sessionId: 's2' }], files: { [CURRENT]: asleepRecord({ placeBefore: 'away' }) } })
  await start($ as never, clock)
  await clock.settle()
  const r = await command($ as never, 'wake')
  expect(r.text).toBe(`Sleep mode is off. It began at 7:11 PM ET on Wed Dec 31. Away is on in this session; the other open session switches to away within a minute. The other open session puts to you within a minute whatever it has from the night: its summary if it worked overnight, and the questions and approvals that need you. One session that worked overnight has closed since, so what of its night needs you is put to you here.`)
  // The waking session notes its usage on the record it moved aside, then renders the report once more, checked against GitHub (#835).
  const moved = `${SLEEP}/ended/${T0}-woke-s1.json`
  // The overnight check's one line goes first, every night, so the report can tell it ran (#2766).
  expect(w.appended.map(a => [a.file, JSON.parse(a.line)])).toEqual([
    [moved, { kind: 'checked', at: T0, by: 's1', text: expect.stringMatching(/^The overnight check read /), steps: expect.any(Array) }],
    [moved, { kind: 'woke', at: T0, by: 's1', usage: { costUsd: 1.5, rateLimits: [{ kind: 'five_hour', percentUsed: 40 }] } }],
  ])
  expect(w.reports.map(x => x.op)).toEqual(['note', 'note', 'render'])
  expect(w.reports[2]).toEqual({ op: 'render', record: moved, final: true })
  expect(w.files[CURRENT]).toBeUndefined()
  expect(Object.keys(w.files).filter(f => f.startsWith(SLEEP)).sort()).toEqual([`${SLEEP}/ended/${T0}-woke-s1.json`, `${SLEEP}/notes/g0.needs.json`, `${SLEEP}/notes/g0.report.md`])
  expect(lastModes(w)).toEqual(['AWAY'])
  // The other sessions follow the record waking wrote (#2099), never a message.
  expect(JSON.parse(w.files[PLACE] as string)).toEqual({ v: 1, place: 'away', at: expect.any(Number), by: 's1', cwd: '/repo', how: 'wake' })
  expect(w.sent).toEqual([])
  const placeWrites = () => w.fileOps.filter(op => op[0] === 'mv' && op[op.length - 1] === PLACE).length
  expect(placeWrites()).toBe(1)
  expect((await command($ as never, 'wake')).text).toBe('Sleep mode was not on.')
  expect(placeWrites()).toBe(1)
  // Nothing opens the report, away or back home, and the held card holds no item to open it (#4613).
  expect(w.opened).toEqual([])
  await command($ as never, 'home')
  expect(JSON.stringify(w.bands)).not.toMatch(/sleep report|BBEdit/)
  expect(w.opened).toEqual([])
})

test('two /wake calls at once: only the one whose move succeeds acts', withDeps, async ($, on) => {
  const { w, clock } = world(on, { open: [{ sessionId: 's2' }], files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  const [a, b] = await Promise.all([command($ as never, 'wake'), command($ as never, 'wake')])
  const texts = [a.text, b.text].sort()
  expect(texts[0]).toMatch(/^Sleep mode is off\./)
  expect(texts[1]).toBe('Sleep mode was already woken by another session.')
  // The switch recorded for the other sessions once, never twice (#2099).
  expect(w.fileOps.filter(op => op[0] === 'mv' && op[op.length - 1] === PLACE).length).toBe(1)
  expect(Object.keys(w.files).filter(f => f.startsWith(`${SLEEP}/ended/`)).length).toBe(1)
})

test('a move that fails for another reason leaves sleep on and says so', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() }, mvFails: 'Operation not permitted' })
  await start($ as never, clock)
  expect((await command($ as never, 'wake')).text).toBe(`Sleep mode could not be turned off (mv: rename ${CURRENT} to ${SLEEP}/ended/${T0}-woke-s1.json: Operation not permitted). It is still on.`)
  expect(w.files[CURRENT]).toBeDefined()
})
const NOTES = `${SLEEP}/notes/g0.jsonl`

// ---- Sleep mode phase 6 (#836): the before bed questions about the queue's issues ----

const UNANSWERED = `${SLEEP}/unanswered/${T0}-s1`
const NOTES_OLD = `${SLEEP}/notes/g-old.jsonl`
const ANSWERED = `${SLEEP}/answered/`
// A night's notes from earlier: questions sessions noted about issues, and two that name no issue.
const OLD_NOTES = [
  noted({ kind: 'question', repo: 'o/r', issue: 12, text: 'Keep the old flag?' }),
  noted({ kind: 'question', repo: 'o/r', issue: 14, text: 'Keep the old flag?' }),
  noted({ kind: 'question', repo: 'o/r', issue: 12, text: 'Which copy?', options: ['Short', 'Long'] }),
  noted({ kind: 'question', repo: 'o/r', issue: 20, text: 'Rename it?' }),
  // Not a worker's repository, so not in tonight's queue.
  noted({ kind: 'question', repo: 'o/other', issue: 5, text: 'Elsewhere?' }),
  // A refused question names only a folder, and a closed repository is phase 7's own question.
  noted({ kind: 'question', cwd: '/repo', questions: ['Merge PR #31?'] }),
  noted({ kind: 'question', repo: 'o/r', questions: ['Overnight in o/r, what may Claude do?'] }),
].join('\n')
const ONE_NOTE = noted({ kind: 'question', repo: 'o/r', issue: 20, text: 'Rename it?' })
const LISTED = () => listsFile([{ repo: 'o/r', mergeDeploys: false }])
const morningQuestions = (w: { appended: { line: string }[] }) =>
  w.appended.map(a => JSON.parse(a.line) as Record<string, unknown>).filter(n => n.kind === 'question' && n.issue !== undefined)
const answeredRecords = (w: { files: Record<string, string> }) => Object.keys(w.files).filter(f => f.startsWith(ANSWERED) && f.endsWith('.json'))

test("the open questions on the queue's issues are asked one at a time after the repository question, most unblocking first, and each answer is posted on its issue as a dated decision", withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: listsFile([]), [NOTES_OLD]: OLD_NOTES },
    githubRepos: { default: ['o/r'] },
    repoAnswer: 'Allowed to deploy',
    issueAnswers: { 'o/r#12 and #14: Keep the old flag?': 'Drop it', 'o/r#20: Rename it?': 'Skip this one', 'o/r#12: Which copy?': 'Short' },
  })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  // The repository first: its answer lasts every night and covers every issue there. Then the
  // question two issues wait on; then issue 20's, its only one, before issue 12's second.
  expect(w.asked).toEqual([repoQuestion('o/r'), 'o/r#12 and #14: Keep the old flag?', 'o/r#20: Rename it?', 'o/r#12: Which copy?'])
  expect(w.askedOptions.slice(1)).toEqual([
    // Two yes or no questions noted before options were asked for are offered Yes and No (#1771).
    ['Yes', 'No', SKIP_QUESTION, GO_TO_SLEEP],
    ['Yes', 'No', SKIP_QUESTION, GO_TO_SLEEP],
    // The last, with the choices its session suggested, and no skip: nothing follows it (#1771).
    ['Short', 'Long', GO_TO_SLEEP],
  ])
  // Every question carries go to sleep, the repository question too.
  expect(w.askedOptions[0]).toContain(GO_TO_SLEEP)
  expect(w.comments.map(c => `${c.repo}#${c.issue}`)).toEqual(['o/r#12', 'o/r#14', 'o/r#12'])
  expect(w.comments[0]?.body).toBe('**Decision from Dan, 1969-12-31 (ET)**, answered before bed as sleep mode started.\n\n> Keep the old flag?\n\nAnswer: Drop it')
  expect(w.comments[2]?.body).toMatch(/> Which copy\?\n\nAnswer: Short$/)
  // The issue whose question was skipped is left out of tonight's queue, in the file it reads.
  expect(w.files[UNANSWERED]).toBe('o/r#20\n')
  // Written before the record, so no worker reads a queue without it.
  const listed = w.fileOps.findIndex(op => op[0] === 'mv' && op[2] === UNANSWERED)
  const placed = w.fileOps.findIndex(op => op[0] === 'ln' && op[2] === CURRENT)
  expect(listed).toBeGreaterThan(-1)
  expect(placed).toBeGreaterThan(listed)
  // Each question left is named with why it was not asked or answered (#1279).
  expect(r.text).toMatch(asRegExp(' Before bed: 2 questions answered and posted on o/r#12 and o/r#14. Left for the morning, so tonight the queue skips them: o/r#20, "Rename it?" (you skipped it).'))
  // The one left is noted for the morning report as the same question, so it is asked again next time.
  expect(morningQuestions(w).map(n => [n.repo, n.issue, n.text, n.why])).toEqual([['o/r', 20, 'Rename it?', 'you skipped it']])
  // Every answer posted is kept, one record per issue and question.
  expect(answeredRecords(w).length).toBe(3)
})

test('a question answered and posted on an earlier night is not asked again', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [LISTS_PATH]: LISTED(), [NOTES_OLD]: ONE_NOTE }, githubRepos: { default: ['o/r'] }, issueAnswers: { 'o/r#20: Rename it?': 'Yes, to Ledger' } })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(w.asked).toEqual(['o/r#20: Rename it?'])
  expect(w.files[UNANSWERED]).toBe('')
  await command($ as never, 'wake')
  w.asked.length = 0
  w.comments.length = 0
  await command($ as never, 'sleep')
  expect(w.asked).toEqual([])
  expect(w.comments).toEqual([])
})

test('Going to sleep asks nothing more: every question left is its issue skipped tonight, and nothing is posted', withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED(), [NOTES_OLD]: OLD_NOTES },
    githubRepos: { default: ['o/r'] },
    issueAnswers: { 'o/r#12 and #14: Keep the old flag?': GO_TO_SLEEP },
  })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.asked).toEqual(['o/r#12 and #14: Keep the old flag?'])
  expect(w.comments).toEqual([])
  expect(w.files[UNANSWERED]).toBe('o/r#12\no/r#14\no/r#20\n')
  expect(r.text).toMatch(/^Sleep mode is on until/)
  expect(r.text).toMatch(asRegExp(' Left for the morning, so tonight the queue skips them: o/r#12 and o/r#14, "Keep the old flag?" (you chose to go to sleep); o/r#20, "Rename it?" (not asked: you chose to go to sleep first); o/r#12, "Which copy?" (not asked: you chose to go to sleep first).'))
})

test('Going to sleep on the repository question asks no issue question either, and closes that repository tonight', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [LISTS_PATH]: listsFile([]), [NOTES_OLD]: OLD_NOTES }, githubRepos: { default: ['o/r'] }, repoAnswer: GO_TO_SLEEP })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(w.asked).toEqual([repoQuestion('o/r')])
  expect(recordOf(w).repos).toEqual({ mayDeploy: [], mergeOnly: [], closed: [{ repo: 'o/r', why: 'Dan chose to go to sleep before answering about o/r' }] })
  // Nothing is written into this Mac's lists file: the question is asked again next time.
  expect(JSON.parse(w.files[LISTS_PATH] as string)).toEqual({ v: 1, mergeOnly: [], mayDeploy: [] })
  expect(w.files[UNANSWERED]).toBe('o/r#12\no/r#14\no/r#20\n')
})

test('the ten minutes are shared with the repository questions: once they run out the rest are not asked, and a late answer is still posted for the nights after', withDeps, async ($, on) => {
  let answer = (_: string) => undefined as void
  const late = new Promise<string>(r => {
    answer = r
  })
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED(), [NOTES_OLD]: OLD_NOTES },
    githubRepos: { default: ['o/r'] },
    issueAnswers: { 'o/r#12 and #14: Keep the old flag?': late },
  })
  await start($ as never, clock)
  const pending = command($ as never, 'sleep')
  await clock.advance(10 * MIN)
  const r = await pending
  expect(w.asked).toEqual(['o/r#12 and #14: Keep the old flag?'])
  expect(w.files[UNANSWERED]).toBe('o/r#12\no/r#14\no/r#20\n')
  expect(r.text).toMatch(asRegExp(' Left for the morning, so tonight the queue skips them: o/r#12 and o/r#14, "Keep the old flag?" (not answered in the 10 minutes); o/r#20, "Rename it?" (not asked: the 10 minutes for bedtime questions ran out); o/r#12, "Which copy?" (not asked: the 10 minutes for bedtime questions ran out).'))
  // Dan answers after sleep began: the decision is posted, and the issue stays out of tonight's queue.
  answer('Drop it')
  await clock.settle()
  expect(w.comments.map(c => `${c.repo}#${c.issue}`)).toEqual(['o/r#12', 'o/r#14'])
  expect(w.files[UNANSWERED]).toBe('o/r#12\no/r#14\no/r#20\n')
  expect(answeredRecords(w).length).toBe(2)
})

test('an answer that could not be posted leaves its issue out tonight, is said, and is noted for the morning; it is asked again next time', withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED(), [NOTES_OLD]: ONE_NOTE },
    githubRepos: { default: ['o/r'] },
    issueAnswers: { 'o/r#20: Rename it?': 'Yes' },
    commentFails: { 20: 'HTTP 502: Bad Gateway' },
  })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  const said = 'Your answer on o/r#20 ("Yes") could not be posted (HTTP 502: Bad Gateway), so the issue is skipped tonight and the question is asked again next time.'
  expect(w.files[UNANSWERED]).toBe('o/r#20\n')
  expect(r.text).toMatch(asRegExp(` ${said}`))
  // Nothing reached an issue, so nothing is said to have been posted.
  expect(r.text).not.toMatch(/Before bed/)
  expect(answeredRecords(w)).toEqual([])
  const notes = w.appended.map(a => JSON.parse(a.line) as Record<string, unknown>)
  expect(notes.filter(n => n.kind === 'finding').map(n => n.text)).toEqual([said])
  expect(morningQuestions(w).map(n => [n.issue, n.text])).toEqual([[20, 'Rename it?']])
})

test('a question on a closed issue is not asked', withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED(), [NOTES_OLD]: OLD_NOTES },
    githubRepos: { default: ['o/r'] },
    gh: { pr: null, issues: { 12: 'CLOSED', 14: 'CLOSED' } },
    issueAnswers: { 'o/r#20: Rename it?': 'Skip this one' },
  })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(w.asked).toEqual(['o/r#20: Rename it?'])
  expect(w.files[UNANSWERED]).toBe('o/r#20\n')
})

test('a question whose issue cannot be read from GitHub is asked rather than dropped', withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED(), [NOTES_OLD]: ONE_NOTE },
    githubRepos: { default: ['o/r'] },
    issueViewFails: 'error connecting to api.github.com',
    issueAnswers: { 'o/r#20: Rename it?': 'Skip this one' },
  })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(w.asked).toEqual(['o/r#20: Rename it?'])
})

test('a more urgent issue is asked about first when nothing else separates two questions', withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: {
      [LISTS_PATH]: LISTED(),
      [NOTES_OLD]: [noted({ kind: 'question', repo: 'o/r', issue: 3, text: 'Old p3?' }, T0 - 9 * MIN), noted({ kind: 'question', repo: 'o/r', issue: 4, text: 'New p0?' }, T0 - 1 * MIN)].join('\n'),
    },
    githubRepos: { default: ['o/r'] },
    issueLabels: { 3: ['priority-p3'], 4: ['bug', 'priority-p0'] },
    issueAnswers: { 'o/r#4: New p0?': 'Skip this one', 'o/r#3: Old p3?': 'Skip this one' },
  })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(w.asked).toEqual(['o/r#4: New p0?', 'o/r#3: Old p3?'])
})

test('a question dismissed or that could not be shown leaves its issue out, said as dismissed, never as unanswered (L11)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [LISTS_PATH]: LISTED(), [NOTES_OLD]: ONE_NOTE }, githubRepos: { default: ['o/r'] }, issueAnswers: { 'o/r#20: Rename it?': '__dismissed' } })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.files[UNANSWERED]).toBe('o/r#20\n')
  expect(r.text).toMatch(asRegExp(' Left for the morning, so tonight the queue skips them: o/r#20, "Rename it?" (the question was dismissed or could not be shown: '))
})

// #1279, the night of 2026-10-16 as far as the stand in can play it: goal questions answered quickly
// with no work for the other workers, then earlier nights' questions on this worker's repository.
// They are asked, never left for the morning unasked. On that night they were left, said only as
// "2 questions left for the morning"; this stand in does not reproduce it, so the cause lies in
// something it does not model (the real dialog, or the record on the work MacBook), and every
// question left now carries why, so the next night that happens says it.
test('earlier questions are asked after goal questions answered quickly with no work (#1279, 2026-10-16)', withDeps, async ($, on) => {
  const { w, clock } = world(on, withOther({
    goals: { s2: null },
    files: { [LISTS_PATH]: listsFile([{ repo: 'o/r', mergeDeploys: false }, { repo: 'o/other', mergeDeploys: false }]), [NOTES_OLD]: OLD_NOTES },
    issueAnswers: { [S2_GOAL_Q]: NO_GOAL, 'o/r#12 and #14: Keep the old flag?': 'Drop it', 'o/r#20: Rename it?': 'Yes', 'o/r#12: Which copy?': 'Short' },
  }))
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.asked).toEqual([S2_GOAL_Q, 'o/r#12 and #14: Keep the old flag?', 'o/r#20: Rename it?', 'o/r#12: Which copy?'])
  expect(w.files[UNANSWERED]).toBe('')
  expect(r.text).not.toContain('Left for the morning')
})

// #1279, Dan 2026-10-17: /sleep asks every open item in the Open questions section of each goal's
// issues before the night begins, as well as the questions earlier nights noted, each once, and
// checks an answered one off in the section, so it is never asked again and the issue shows it.
const SECTIONED = ['The bug.', '', '## Open questions', '', '- [ ] Keep the old flag?', '- [x] Rename it? (answered 2026-10-15 ET: Yes)', '', 'Claude-Session: https://claude.ai/code/session_01AbCdEf'].join('\n')
test("the open questions in a goal issue's section are asked before the night, answered, posted and checked off (#1279)", withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED() },
    githubRepos: { default: ['o/r'] },
    issueBodies: { 7: SECTIONED },
    issueAnswers: { 'o/r#7: Keep the old flag?': 'Drop it' },
  })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  // The goal is "Close #7": its one open item is asked, the answered one is not.
  expect(w.asked).toEqual(['o/r#7: Keep the old flag?'])
  expect(w.comments.map(c => `${c.repo}#${c.issue}`)).toEqual(['o/r#7'])
  expect(w.edits).toEqual([{ repo: 'o/r', issue: 7, body: SECTIONED.replace('- [ ] Keep the old flag?', '- [x] Keep the old flag? (answered 1969-12-31 ET: Drop it)') }])
  expect(w.files[UNANSWERED]).toBe('')
  expect(r.text).toMatch(asRegExp(' Before bed: 1 question answered and posted on o/r#7.'))
})

// #4377, Dan 2026-12-03: "that's a lot of questions that came up after only 9 minutes in sleep mode.
// shouldn't they have been asked at the start of sleep mode since it seems those sessions already
// knew about them?" They had been: he skipped them at bedtime, and the morning asked them again.
const TWO_OPEN = ['The bug.', '', '## Open questions', '', '- [ ] Keep the old flag?', '- [ ] Which copy? (choices: Short / Long)', ''].join('\n')
// The night's notes as the report script keeps them: every line /sleep appended, in its night's file.
const keepNotes = (w: { files: Record<string, string>; appended: { line: string }[] }) => {
  const gen = String((JSON.parse(w.files[CURRENT] as string) as { generation: string }).generation)
  w.files[`${SLEEP}/notes/${gen.replace(/[^\w.-]/g, '_')}.jsonl`] = `${w.appended.map(a => a.line).join('\n')}\n`
}
test('a question skipped at bedtime is not asked when sleep ends minutes later, and is named with when it was skipped (#4377)', withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED() },
    githubRepos: { default: ['o/r'] },
    issueBodies: { 7: TWO_OPEN },
    issueAnswers: { 'o/r#7: Keep the old flag?': SKIP_QUESTION, 'o/r#7: Which copy?': 'Short' },
  })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(morningQuestions(w).map(n => [n.issue, n.text, n.why])).toEqual([[7, 'Keep the old flag?', 'you skipped it']])
  keepNotes(w)
  await clock.advance(9 * MIN)
  await command($ as never, 'wake')
  await clock.settle()
  const m = morningOf(w)[0] as string
  expect(m).not.toContain('3.1 ')
  expect(m).toMatch(/\n10\.1 o\/r #7: Keep the old flag\? \(skipped at \d+:\d\d [AP]M ET on \w+ \w+ \d+\)\n/)
  // The quiet ends at his next /sleep, which asks it again.
  w.asked.length = 0
  await command($ as never, 'sleep')
  expect(w.asked).toContain('o/r#7: Keep the old flag?')
})

test("an earlier night's question skipped at the latest bedtime stays quiet in a session started later; one skipped before a later /sleep is offered (#4377)", withDeps, async ($, on) => {
  const OLDER = `${SLEEP}/notes/${T0 - 10 * MIN}-s8.jsonl`
  const skip = (n: Record<string, unknown>) => asked3018({ why: 'you skipped it', skippedAt: T0 - 2 * MIN, ...n })
  const { w, clock } = world(on, {
    ...IN_LEDGER,
    files: {
      [EARLIER]: `${skip({ repo: 'exampleco/ledger', issue: 41, text: 'Keep the flag?', options: ['Keep it', 'Drop it'] })}\n`,
      [OLDER]: `${skip({ repo: 'exampleco/ledger', issue: 42, text: 'Rename it?', options: ['Yes', 'No'] })}\n${skip({ repo: 'exampleco/ledger', issue: 41, text: 'Keep the flag?' })}\n`,
    },
  })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.settle()
  const offered = offeredLedger(w)
  expect(offered.length).toBe(1)
  expect(offered[0]).toContain('3.1 exampleco/ledger #42: Rename it? (choices: Yes / No)')
  expect(offered[0]).not.toContain('3.2 ')
  // Never asked, from either night: named only, as skipped at the latest bedtime.
  expect(offered[0]).not.toMatch(/3\.\d+ exampleco\/ledger #41/)
  expect(offered[0]).toContain('10.1 exampleco/ledger #41: Keep the flag? (skipped at ')
})

// A morning answer is Dan's decision as much as a bedtime one, so the mod posts it and checks it off,
// whichever session asked, under a claim, so two sessions answering one question post it once.
const flagNote = proposal({ kind: 'question', by: 's1', repo: 'o/r', issue: 7, text: 'Keep the old flag?', options: ['Keep it', 'Drop it'] })
// What the session is told with the picker's result.
const flagPicker = async ($: unknown) =>
  ctxOf(
    (await ($ as $T).tool.call({ tool: 'AskUserQuestion', tool_use_id: 'p1', questions: [{ question: '3.1 Keep the old flag?', header: 'Flag', multiSelect: false, options: [{ label: 'Keep it', description: 'x' }, { label: 'Drop it', description: 'y' }] }] } as never)) as {
      context?: string[]
    },
  )
const FLAG_CLAIM = `${SLEEP}/morning-posts/${settledKey('o/r', { issue: 7, text: 'Keep the old flag?' })}`
const MORNING_DECISION = '**Decision from Dan, 1969-12-31 (ET)**, answered in a morning picker after sleep mode ended.\n\n> Keep the old flag?\n\nAnswer: Drop it'

test('a morning answer is posted on its issue and checked off in its Open questions by sleep mode, once however often it is answered (#4377)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ask: 'Drop it', issueBodies: { 7: SECTIONED }, files: { [CURRENT]: asleepRecord({ workers: ['s1'] }), [PROPOSED_AT]: `${flagNote}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  expect(morningOf(w)[0]).toContain('3.1 o/r #7: Keep the old flag? (choices: Keep it / Drop it)')
  const r = await flagPicker($)
  expect(w.comments).toEqual([{ repo: 'o/r', issue: '7', body: MORNING_DECISION }])
  expect(w.edits).toEqual([{ repo: 'o/r', issue: 7, body: SECTIONED.replace('- [ ] Keep the old flag?', '- [x] Keep the old flag? (answered 1969-12-31 ET: Drop it)') }])
  expect(JSON.parse(w.files[answeredAt('o/r', 7, 'Keep the old flag?')] as string)).toMatchObject({ repo: 'o/r', issue: 7, answer: 'Drop it', by: 's1' })
  expect(String(r)).toContain('Dan\'s answer to 3.1 ("Drop it") is posted on o/r#7 as his dated decision and checked off in its Open questions by sleep mode: never post it again, and never pass it to another session.')
  // Put to him and answered again, nothing more is posted.
  await flagPicker($)
  expect(w.comments.length).toBe(1)
})

test('a morning answer another session already claimed is posted by that session alone, never twice (#4377)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ask: 'Drop it', issueBodies: { 7: SECTIONED }, files: { [CURRENT]: asleepRecord({ workers: ['s1'] }), [PROPOSED_AT]: `${flagNote}\n`, [FLAG_CLAIM]: 's9' } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const r = await flagPicker($)
  expect(w.comments).toEqual([])
  expect(w.edits).toEqual([])
  expect(w.files[FLAG_CLAIM]).toBe('s9')
  // A claim proves only that a post began, so with no record of it landing that is what is said.
  expect(String(r)).toContain("Dan's answer to 3.1 was claimed for posting on o/r#7 by another session, and no record says the post landed (it may still be under way, or have stopped), so it is not posted again here. Check o/r#7 for the decision.")
  // Once the other session's post has landed, it is said as posted, and still not posted here.
  w.files[answeredAt('o/r', 7, 'Keep the old flag?')] = '{"answer":"Drop it"}\n'
  expect(await flagPicker($)).toContain("Dan's answer to 3.1 is posted on o/r#7 already, by another session, so it is not posted again here.")
  expect(w.comments).toEqual([])
})

test('a morning answer that could not be posted is said, is not recorded answered, and posts when answered again (#4377)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ask: 'Drop it', issueBodies: { 7: SECTIONED }, commentFails: { 7: 'HTTP 502: Bad Gateway' }, files: { [CURRENT]: asleepRecord({ workers: ['s1'] }), [PROPOSED_AT]: `${flagNote}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const r = await flagPicker($)
  const said = 'Your answer on o/r#7, "Keep the old flag?" ("Drop it"), could not be posted (HTTP 502: Bad Gateway), so it is not recorded as answered and is asked again.'
  expect(w.toasts).toContain(said)
  expect(String(r)).toContain(said)
  expect(w.comments).toEqual([])
  expect(w.files[answeredAt('o/r', 7, 'Keep the old flag?')]).toBeUndefined()
  expect(w.files[FLAG_CLAIM]).toBeUndefined()
  w.o.commentFails = {}
  await flagPicker($)
  expect(w.comments).toEqual([{ repo: 'o/r', issue: '7', body: MORNING_DECISION }])
})

test('a morning answer claim whose holder cannot be read is said as held by a session that could not be read, and nothing is posted (#4377)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ask: 'Drop it', issueBodies: { 7: SECTIONED }, unreadableFiles: [FLAG_CLAIM], files: { [CURRENT]: asleepRecord({ workers: ['s1'] }), [PROPOSED_AT]: `${flagNote}\n`, [FLAG_CLAIM]: 's9' } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const said = await flagPicker($)
  expect(said).toContain(`Dan's answer to 3.1 was claimed for posting on o/r#7 by a session that could not be read (the file could not be read: permission denied (${FLAG_CLAIM})), and no record says the post landed`)
  expect(w.comments).toEqual([])
  expect(w.files[answeredAt('o/r', 7, 'Keep the old flag?')]).toBeUndefined()
})

test('a morning answer whose claim cannot be written is not posted, is said, and is not recorded answered (#4377)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ask: 'Drop it', issueBodies: { 7: SECTIONED }, files: { [CURRENT]: asleepRecord({ workers: ['s1'] }), [PROPOSED_AT]: `${flagNote}\n` } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  w.o.markerFails = 'Operation not permitted'
  const said = await flagPicker($)
  const words = `Your answer on o/r#7, "Keep the old flag?" ("Drop it"), could not be posted (the claim that keeps two sessions from posting it could not be written: ln: ${FLAG_CLAIM}: Operation not permitted), so it is not recorded as answered and is asked again.`
  expect(said).toContain(words)
  expect(w.toasts).toContain(words)
  expect(w.comments).toEqual([])
  expect(w.files[answeredAt('o/r', 7, 'Keep the old flag?')]).toBeUndefined()
  expect(w.files[FLAG_CLAIM]).toBeUndefined()
})

test('a failed morning post whose claim cannot be taken away says so and where, and is not recorded answered (#4377)', withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    ask: 'Drop it',
    issueBodies: { 7: SECTIONED },
    commentFails: { 7: 'HTTP 502: Bad Gateway' },
    rmFails: { path: FLAG_CLAIM, error: 'Operation not permitted' },
    files: { [CURRENT]: asleepRecord({ workers: ['s1'] }), [PROPOSED_AT]: `${flagNote}\n` },
  })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const said = await flagPicker($)
  const words = `Your answer on o/r#7, "Keep the old flag?" ("Drop it"), could not be posted (HTTP 502: Bad Gateway; its claim could not be taken away either (rm: Operation not permitted), so it is not posted when asked again until ${FLAG_CLAIM} is removed), so it is not recorded as answered and is asked again.`
  expect(said).toContain(words)
  expect(w.toasts).toContain(words)
  expect(w.comments).toEqual([])
  expect(w.files[answeredAt('o/r', 7, 'Keep the old flag?')]).toBeUndefined()
  expect(w.files[FLAG_CLAIM]).toBe('s1')
})

// #1771, Dan 2026-10-19: "when entering sleep mode the questions don't actually provide answer
// choices. just skip and go to sleep now". No real source filled a question's choices in: the
// overnight rules never asked a worker for them, and Open questions items were read with none. Each
// real source is driven here as it really writes: the worker's note from the example the rules
// themselves give, and the section's items as register.ts reads a goal issue's body.
test('a question from each real source reaches the dialog with its answer choices: a worker note as the overnight rules show it, and Open questions items (#1771)', withDeps, async ($, on) => {
  const example = /sleep_note '(\{"kind":"question"[^']*\})'/.exec(overnightRules('s7', '/r', DEFAULT_GOAL))?.[1]
  expect(example).toBeDefined()
  const fromWorker = JSON.parse(
    (example as string)
      .replace('owner/name', 'o/r')
      .replace('<its number>', '12')
      .replace('<the question>', 'Which copy?')
      .replaceAll('<the answer you recommend>', 'Keep the short copy')
      .replace('<another answer>', 'Use the long copy')
      .replace('<why, in one line>', 'It fits on one line.'),
  ) as Record<string, unknown>
  expect(fromWorker.issue).toBe(12)
  const body = [
    'The bug.',
    '',
    '## Open questions',
    '',
    '- [ ] Which mechanism measures it?',
    '- [ ] Keep the old flag? (choices: Keep it / Drop it)',
    '- [ ] Is the cache safe to clear?',
    '',
    'Claude-Session: https://claude.ai/code/session_01AbCdEf',
  ].join('\n')
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED(), [NOTES_OLD]: noted(fromWorker) },
    githubRepos: { default: ['o/r'] },
    issueBodies: { 7: body },
    issueAnswers: { 'o/r#12: Which copy?': 'Keep the short copy (Recommended)', 'o/r#7: Keep the old flag?': 'Drop it', 'o/r#7: Is the cache safe to clear?': 'Yes' },
  })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  // An item giving no choices that is not yes or no has nothing to pick, so it is not asked (#5177).
  expect(w.asked).toEqual(['o/r#12: Which copy?', 'o/r#7: Keep the old flag?', 'o/r#7: Is the cache safe to clear?'])
  expect(w.askedOptions).toEqual([
    // The worker's own choices, the one it recommends first (#4734).
    ['Keep the short copy (Recommended)', 'Use the long copy', SKIP_QUESTION, GO_TO_SLEEP],
    // The choices the item names.
    ['Keep it', 'Drop it', SKIP_QUESTION, GO_TO_SLEEP],
    // A yes or no item, asked last, so without skip, which there would do what going to sleep does.
    ['Yes', 'No', GO_TO_SLEEP],
  ])
  // The item that named its choices is checked off by its words, never added a second time.
  expect(w.edits.map(x => x.body)).toEqual([
    body.replace('- [ ] Keep the old flag? (choices: Keep it / Drop it)', '- [x] Keep the old flag? (answered 1969-12-31 ET: Drop it)'),
    body
      .replace('- [ ] Keep the old flag? (choices: Keep it / Drop it)', '- [x] Keep the old flag? (answered 1969-12-31 ET: Drop it)')
      .replace('- [ ] Is the cache safe to clear?', '- [x] Is the cache safe to clear? (answered 1969-12-31 ET: Yes)'),
  ])
  // The one not asked is noted for the morning as itself, with why, so a morning picker asks it.
  expect(morningQuestions(w).map(n => [n.issue, n.text, n.options, n.why])).toEqual([[7, 'Which mechanism measures it?', [], 'not asked before bed, since it has fewer than two answers to pick from']])
})

test('a question left before bed is noted with its choices, so it is offered them again the next night (#1771)', withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED(), [NOTES_OLD]: noted({ kind: 'question', repo: 'o/r', issue: 12, text: 'Which copy?', options: ['Short', 'Long'] }) },
    githubRepos: { default: ['o/r'] },
    issueAnswers: { 'o/r#12: Which copy?': GO_TO_SLEEP },
  })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(w.askedOptions).toEqual([['Short', 'Long', GO_TO_SLEEP]])
  expect(morningQuestions(w).map(n => [n.issue, n.text, n.options, n.why])).toEqual([[12, 'Which copy?', ['Short', 'Long'], 'you chose to go to sleep']])
})

// #1792: an item with three choices, like #1505's, lost its third whenever it was not asked last,
// since skip kept its place, and nothing said one was hidden. Asked first here, before a two choice
// item that keeps skip and a yes or no item asked last.
test('a three choice Open questions item asked first offers all three; the two choice item after it keeps skip (#1792)', withDeps, async ($, on) => {
  const body = [
    'The bug.',
    '',
    '## Open questions',
    '',
    '- [ ] Slot shape? (choices: Every Nth / One fixed option / A weekly pick)',
    '- [ ] Keep the old flag? (choices: Keep it / Drop it)',
    '- [ ] Is the cache safe to clear?',
    '',
    'Claude-Session: https://claude.ai/code/session_01AbCdEf',
  ].join('\n')
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED() },
    githubRepos: { default: ['o/r'] },
    issueBodies: { 7: body },
    issueAnswers: { 'o/r#7: Slot shape?': 'A weekly pick', 'o/r#7: Keep the old flag?': SKIP_QUESTION, 'o/r#7: Is the cache safe to clear?': GO_TO_SLEEP },
  })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(w.asked).toEqual(['o/r#7: Slot shape?', 'o/r#7: Keep the old flag?', 'o/r#7: Is the cache safe to clear?'])
  expect(w.askedOptions).toEqual([
    ['Every Nth', 'One fixed option', 'A weekly pick', GO_TO_SLEEP],
    ['Keep it', 'Drop it', SKIP_QUESTION, GO_TO_SLEEP],
    ['Yes', 'No', GO_TO_SLEEP],
  ])
  // The third choice, picked, is checked off as the answer.
  expect(w.edits.map(x => x.body)).toEqual([
    body.replace('- [ ] Slot shape? (choices: Every Nth / One fixed option / A weekly pick)', '- [x] Slot shape? (answered 1969-12-31 ET: A weekly pick)'),
  ])
})

test("a goal issue's question answered after the ten minutes is posted and checked off too (#1279 lessons review)", withDeps, async ($, on) => {
  let answer = (_: string) => undefined as void
  const late = new Promise<string>(r => {
    answer = r
  })
  const { w, clock } = world(on, { files: { [LISTS_PATH]: LISTED() }, githubRepos: { default: ['o/r'] }, issueBodies: { 7: SECTIONED }, issueAnswers: { 'o/r#7: Keep the old flag?': late } })
  await start($ as never, clock)
  const pending = command($ as never, 'sleep')
  await clock.advance(10 * MIN)
  await pending
  expect(w.edits).toEqual([])
  answer('Drop it')
  await clock.settle()
  expect(w.comments.map(c => `${c.repo}#${c.issue}`)).toEqual(['o/r#7'])
  expect(w.edits.map(x => x.body)).toEqual([SECTIONED.replace('- [ ] Keep the old flag?', '- [x] Keep the old flag? (answered 1969-12-31 ET: Drop it)')])
})

test('a goal number that is a pull request is not read as a goal issue (#1279 lessons review)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [LISTS_PATH]: LISTED() }, githubRepos: { default: ['o/r'] }, issueBodies: { 7: 'The change, with no section.' }, pullNumbers: [7] })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.asked).toEqual([])
  expect(r.text).not.toContain('Open questions')
})

test('a question in both a goal issue\'s section and an earlier night\'s notes is asked once (#1279)', withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED(), [NOTES_OLD]: noted({ kind: 'question', repo: 'o/r', issue: 7, text: 'Keep the old flag?' }) },
    githubRepos: { default: ['o/r'] },
    issueBodies: { 7: SECTIONED },
    issueAnswers: { 'o/r#7: Keep the old flag?': 'Skip this one' },
  })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.asked).toEqual(['o/r#7: Keep the old flag?'])
  expect(w.edits).toEqual([])
  expect(r.text).toMatch(asRegExp(' Left for the morning, so tonight the queue skips them: o/r#7, "Keep the old flag?" (you skipped it).'))
})

test("a goal issue with no section, or whose section cannot be read or checked off, is said, never passed over silently (#1279)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [LISTS_PATH]: LISTED() }, githubRepos: { default: ['o/r'] }, issueBodies: { 7: 'The bug, from before sections.' } })
  await start($ as never, clock)
  let r = await command($ as never, 'sleep')
  expect(w.asked).toEqual([])
  expect(r.text).toContain('o/r#7 has no Open questions section, so nothing in it was asked.')
  await command($ as never, 'wake')
  w.o.issueViewFails = 'HTTP 502'
  r = await command($ as never, 'sleep')
  expect(r.text).toContain("The Open questions of o/r#7 could not be read (HTTP 502), so none of them was asked.")
  await command($ as never, 'wake')
  w.o.issueViewFails = undefined
  w.o.issueBodies = { 7: SECTIONED }
  w.o.editFails = 'HTTP 403'
  w.o.issueAnswers = { 'o/r#7: Keep the old flag?': 'Drop it' }
  r = await command($ as never, 'sleep')
  expect(w.comments.map(c => `${c.repo}#${c.issue}`)).toEqual(['o/r#7'])
  expect(r.text).toContain('Your answer on o/r#7 is posted, but it could not be checked off in its Open questions (HTTP 403), so the issue still shows it open; it is not asked again, and /sleep checks it off when it next reads that issue.')
})

test("a question a session settled whose check off failed is checked off later as settled, never as Dan's answer (#5715)", withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED(), [answeredAt('o/r', 7, 'Keep the old flag?')]: '{"answer":"Drop it","how":"settled"}\n' },
    githubRepos: { default: ['o/r'] },
    issueBodies: { 7: SECTIONED },
    editFails: 'HTTP 403',
  })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.asked).toEqual([])
  expect(r.text).toContain('What a session settled for you on o/r#7, "Keep the old flag?" ("Drop it"), is posted but its Open questions still shows it open')
  await command($ as never, 'wake')
  w.o.editFails = undefined
  await command($ as never, 'sleep')
  expect(w.edits.map(x => x.body)).toEqual([SECTIONED.replace('- [ ] Keep the old flag?', '- [x] Keep the old flag? (answered 1969-12-31 ET: Drop it, settled without asking Dan)')])
})

test("an answered item a failed check off left open is checked off on a later night, never asked again or dropped silently (#1279 lessons review)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [LISTS_PATH]: LISTED() }, githubRepos: { default: ['o/r'] }, issueBodies: { 7: SECTIONED }, editFails: 'HTTP 403', issueAnswers: { 'o/r#7: Keep the old flag?': 'Drop it' } })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  await command($ as never, 'wake')
  expect(w.edits).toEqual([])
  // Still failing the next night: said again, with the answer already given, and not asked.
  let r = await command($ as never, 'sleep')
  expect(w.asked).toEqual(['o/r#7: Keep the old flag?'])
  expect(r.text).toContain('Your answer on o/r#7, "Keep the old flag?" ("Drop it"), is posted but its Open questions still shows it open, and checking it off failed again (HTTP 403); it is not asked again.')
  await command($ as never, 'wake')
  // Once the edit can land, the item is checked off with the answer on record.
  w.o.editFails = undefined
  r = await command($ as never, 'sleep')
  expect(w.asked).toEqual(['o/r#7: Keep the old flag?'])
  expect(w.comments.map(c => `${c.repo}#${c.issue}`)).toEqual(['o/r#7'])
  expect(w.edits.map(x => x.body)).toEqual([SECTIONED.replace('- [ ] Keep the old flag?', '- [x] Keep the old flag? (answered 1969-12-31 ET: Drop it)')])
  expect(r.text).not.toContain('still shows it open')
})

// #2261: a design round guard question on an issue's Open questions is settled only by the guard's
// own picker, which records the answer the guard reads. Asked by /sleep, the answer records nothing,
// so the item is never asked there and never checked off, on the repair path either (an answer on
// record from before this fix), and /sleep says so once.
test('/sleep never asks or checks off a design round guard question, on the repair path either, and says so once (#2261)', withDeps, async ($, on) => {
  const body = ['The screen.', '', '## Open questions', '', '- [ ] Skip design rounds for this issue?', '- [ ] Is this design settled?', '- [ ] Keep the old flag?', '', 'Claude-Session: https://claude.ai/code/session_01AbCdEf'].join('\n')
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED(), [`${ANSWERED}${answerKey('o/r', 7, 'Skip design rounds for this issue?')}.json`]: JSON.stringify({ answer: 'Yes' }) },
    githubRepos: { default: ['o/r'] },
    issueBodies: { 7: body },
    issueAnswers: { 'o/r#7: Is this design settled?': 'Yes', 'o/r#7: Keep the old flag?': 'Drop it' },
  })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.asked).toEqual(['o/r#7: Keep the old flag?'])
  expect(w.edits.map(x => x.body)).toEqual([body.replace('- [ ] Keep the old flag?', '- [x] Keep the old flag? (answered 1969-12-31 ET: Drop it)')])
  const said = 'Not asked, since only the design round guard\'s own question can settle them: o/r#7 "Skip design rounds for this issue?" and o/r#7 "Is this design settled?".'
  expect(r.text).toContain(said)
  expect((r.text ?? '').split(said).length).toBe(2)
})

// #2585: a held guard question whose issue is closed is left out and marked, so its issue is not
// read again, with the notes it came from left as they were; one whose issue cannot be read is still
// named, saying so (L215). Each read is bounded short, since /sleep reads while Dan waits.
test('/sleep leaves out a held design round guard question on a closed issue, marks it, and names one it could not check (#2585)', withDeps, async ($, on) => {
  const notes = [30, 31, 32].map(issue => noted({ kind: 'question', repo: 'o/r', issue, text: 'Is this design settled?' })).join('\n')
  const { w, clock } = world(on, { files: { [LISTS_PATH]: LISTED(), [NOTES_OLD]: notes }, githubRepos: { default: ['o/r'] }, gh: { pr: null, issues: { 31: 'CLOSED' } }, issueViewFailsOn: { 32: 'HTTP 502' } })
  await start($ as never, clock)
  let r = await command($ as never, 'sleep')
  expect(r.text).toContain('Not asked, since only the design round guard\'s own question can settle them: o/r#30 "Is this design settled?" and o/r#32 "Is this design settled?" (whether its issue is still open could not be checked: HTTP 502).')
  expect(r.text).not.toContain('o/r#31')
  expect(w.files[NOTES_OLD]).toBe(notes)
  expect(JSON.parse(w.files[`${SLEEP}/closed-holds/${answerKey('o/r', 31, 'Is this design settled?')}.json`] as string)).toMatchObject({ repo: 'o/r', issue: 31, text: 'Is this design settled?', state: 'CLOSED' })
  expect(w.issueViewTimeouts.length).toBeGreaterThan(0)
  expect(w.issueViewTimeouts.filter(t => t === undefined || t > 8_000)).toEqual([])
  await command($ as never, 'wake')
  const before = w.runs.length
  r = await command($ as never, 'sleep')
  expect(w.runs.slice(before).filter(a => a.slice(0, 4).join(' ') === 'gh issue view 31')).toEqual([])
  expect(r.text).not.toContain('o/r#31')
})

test('notes that cannot be read are said, and the questions in the rest are still asked (L215)', withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED(), [NOTES_OLD]: ['{"kind":"question"', ONE_NOTE].join('\n') },
    githubRepos: { default: ['o/r'] },
    issueAnswers: { 'o/r#20: Rename it?': 'Skip this one' },
  })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.asked).toEqual(['o/r#20: Rename it?'])
  expect(r.text).toMatch(asRegExp(' 1 line of earlier notes could not be read, so a question in it may not have been asked.'))
})

test('a notes folder that cannot be listed is said, and sleep still starts', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [LISTS_PATH]: LISTED(), [NOTES_OLD]: OLD_NOTES }, githubRepos: { default: ['o/r'] }, lsFails: 'Permission denied' })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.asked).toEqual([])
  expect(r.text).toMatch(/^Sleep mode is on until/)
  expect(r.text).toMatch(asRegExp(` Questions from earlier nights could not be read (ls: ${SLEEP}/notes: Permission denied), so none were asked.`))
})

test('no notes yet is no question, and nothing is said about questions', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [LISTS_PATH]: LISTED() }, githubRepos: { default: ['o/r'] } })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(w.asked).toEqual([])
  expect(r.text).not.toMatch(/question|Before bed/)
  expect(w.files[UNANSWERED]).toBe('')
})

test('with no one at this session to ask, every open question on a worker\'s repository leaves its issue out tonight', withDeps, async ($, on) => {
  // This session is not interactive; another, which is, works in o/r overnight.
  const { w, clock } = world(on, { open: [{ ...interactive('s2'), repoRoot: '/repo' }], files: { [LISTS_PATH]: LISTED(), [NOTES_OLD]: OLD_NOTES }, githubRepos: { default: ['o/r'] } })
  await ($ as unknown as $T).session.start({ cwd: '/repo', surface: 'terminal', isInteractive: false } as never)
  await clock.settle()
  await command($ as never, 'sleep')
  expect(w.asked).toEqual([])
  expect(w.files[UNANSWERED]).toBe('o/r#12\no/r#14\no/r#20\n')
})

test('an unanswered list that cannot be written stops sleep starting, since the queue would work issues waiting on Dan (L42)', withDeps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [LISTS_PATH]: LISTED(), [NOTES_OLD]: ONE_NOTE },
    githubRepos: { default: ['o/r'] },
    issueAnswers: { 'o/r#20: Rename it?': 'Skip this one' },
    mvFails: 'Read-only file system',
  })
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(r.text).toMatch(/^Sleep mode did not start: the list of issues whose before bed question went unanswered could not be written \(mv: rename .* Read-only file system\)\.$/)
  expect(CURRENT in w.files).toBe(false)
  expect(`${SLEEP}/preparing` in w.files).toBe(false)
})

test('a /sleep that throws after the questions leaves no unanswered list behind, and releases its marker', withDeps, async ($, on) => {
  // The folder stops reading once the question is answered, so the throw comes after the questions:
  // /sleep reads it before them too, for this session's own checkout (#996).
  const late = { o: undefined as { cwdThrows?: boolean } | undefined }
  const answered = { then: <T,>(reply: (a: string) => T) => Promise.resolve().then(() => { if (late.o) late.o.cwdThrows = true; return reply('Skip this one') }) } as unknown as Promise<string>
  const { w, clock } = world(on, { files: { [LISTS_PATH]: LISTED(), [NOTES_OLD]: ONE_NOTE }, githubRepos: { default: ['o/r'] }, issueAnswers: { 'o/r#20: Rename it?': answered } })
  late.o = w.o
  await start($ as never, clock)
  // The engine reports the folder read failing as its own HooksError around the command.
  const thrown = await command($ as never, 'sleep').then(() => 'did not throw', (err: unknown) => String(err))
  expect(thrown).toMatch(/^HooksError: no implementation for command\.run/)
  expect(UNANSWERED in w.files).toBe(false)
  expect(CURRENT in w.files).toBe(false)
  expect(`${SLEEP}/preparing` in w.files).toBe(false)
})

// Sleep and wake saying what they do (#1086) are in sleepwake.test.ts.

// ---- The morning reminder (#1107), and since #1283 ending sleep is the night's review ----
// Dan, 2026-10-12 and 13: "Basically I want a way to remember in the morning to review the issues."
// Dan, 2026-10-17 (#1283): "It should be on every session and it should be completed automatically
// when I exit sleep mode." So the step is pinned in every live session while asleep, says waking is
// the whole of it, and comes off everywhere once the night has ended, by any route, never gated on
// pickers answered. The tests of that gate are gone with the rule his words reversed.
const REVIEWS = `${SLEEP}/morning-review.json`
const NIGHT_STEP = {
  title: 'When you are up, end sleep mode (1969-12-31)',
  location: 'Any Claude Code session on this Mac',
  clicks: ["Say I'm up, or type /wake, in any session"],
}
const ENDED = "Sleep mode is off, so the reminder to end it came off this session's manual steps card, and comes off every other session's within a minute."
const stepsCalls = (w: { logs: string[] }) => w.logs.filter(l => l.startsWith('STEPS ')).map(l => l.slice('STEPS '.length))
const pendingG0 = JSON.stringify([{ generation: 'g0', night: '1969-12-31' }])
const reviewsOf = (w: { files: Record<string, string> }) => JSON.parse(w.files[REVIEWS] ?? 'null') as unknown
const ADD_G0 = `add ${JSON.stringify({ heading: 'The morning after sleep mode', step: NIGHT_STEP })}`
const FINISH_G0 = `finish ${JSON.stringify({ title: NIGHT_STEP.title })}`

test('/sleep pins the reminder, saying waking is the whole step, and notes the night as waiting on it (#1107, #1283)', withSteps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  // The card says it, so the reply does not again (L605).
  expect(r.text).toMatch(/^Sleep mode is on until /)
  expect(r.text).not.toMatch(/report is at/)
  expect(stepsCalls(w)[0]).toBe(`add ${JSON.stringify({ heading: 'The morning after sleep mode', step: { ...NIGHT_STEP } })}`)
  expect(reviewsOf(w)).toEqual([{ generation: `${T0}-s1`, night: '1969-12-31' }])
  // Its own minute pins nothing more.
  await clock.advance(2 * MIN)
  expect(stepsCalls(w).filter(c => c.startsWith('add ')).length).toBe(1)
})

test('a /sleep that changes nothing pins nothing, and the mod not loaded is said rather than read as pinned (#1107)', { plugins: [deps, isItLive] }, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  const r = await command($ as never, 'sleep')
  expect(r.text).toContain(' The reminder to end sleep mode could not be pinned: the manual steps mod is not loaded.')
  expect((await command($ as never, 'sleep')).text).toMatch(/^Sleep mode is already on/)
  expect(stepsCalls(w)).toEqual([])
})

test('every other live session pins the reminder on its own card at its next minute while asleep, once (#1283)', withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord(), [REVIEWS]: pendingG0 } })
  await start($ as never, clock)
  await clock.advance(MIN)
  expect(stepsCalls(w)).toEqual([ADD_G0])
  await clock.advance(3 * MIN)
  expect(stepsCalls(w)).toEqual([ADD_G0])
})

// #1703: a hot reload of the mod (a second session.start in one process, over the same $.state), the
// session going on: the reminder this session pinned, or took off, is not pinned or taken off again.
test('a reload of the mod keeps that the reminder was pinned here tonight, so it is pinned once (#1703)', withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord(), [REVIEWS]: pendingG0 } })
  await start($ as never, clock)
  await clock.advance(MIN)
  expect(stepsCalls(w)).toEqual([ADD_G0])
  await start($ as never, clock)
  await clock.advance(3 * MIN)
  expect(stepsCalls(w)).toEqual([ADD_G0])
})

test('a record of where the reminder was pinned that cannot be read or written is logged, and the card is not drawn again each minute (#1703)', withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord(), [REVIEWS]: pendingG0 } })
  const unreadable = { on: false }
  on('state.set', async ($, e, next) => ((e as { key?: string }).key === 'pinnedHere' ? ({ deny: 'state store unavailable' } as never) : next(e)))
  on('state.get', async ($, e, next) => (unreadable.on && (e as { key?: string }).key === 'pinnedHere' ? ({ deny: 'state store unavailable' } as never) : next(e)))
  await start($ as never, clock)
  await clock.advance(MIN)
  expect(stepsCalls(w)).toEqual([ADD_G0])
  expect(w.logs.filter(l => l.includes('could not record that the reminder to end sleep mode was pinned here') && l.includes('state store unavailable')).length).toBe(1)
  // A reload, so this module holds no mark of its own, and then nothing can be read either.
  await start($ as never, clock)
  unreadable.on = true
  await clock.advance(3 * MIN)
  expect(stepsCalls(w)).toEqual([ADD_G0])
  expect(w.logs.some(l => l.includes('could not read where the reminder to end sleep mode was pinned or taken off'))).toBe(true)
})

// Push review of PR for #1703: a mark that cannot be written, while reads work, is still held by this
// module, so the minute neither pins the reminder again nor takes it off again.
test('a pin whose mark cannot be written is not repeated every minute (#1703)', withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord(), [REVIEWS]: pendingG0 } })
  on('state.set', async ($, e, next) => {
    const k = (e as { key?: string }).key
    return k === 'pinnedHere' || k === 'takenOff' ? ({ deny: 'state store unavailable' } as never) : next(e)
  })
  await start($ as never, clock)
  await clock.advance(MIN)
  await clock.advance(3 * MIN)
  expect(stepsCalls(w)).toEqual([ADD_G0])
})

test('a take off whose mark cannot be written is not repeated every minute (#1703)', withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord(), [REVIEWS]: pendingG0 } })
  on('state.set', async ($, e, next) => ((e as { key?: string }).key === 'takenOff' ? ({ deny: 'state store unavailable' } as never) : next(e)))
  const began = UNTIL - 5 * MIN + 40_000
  await startBefore($ as never, clock, began + MIN)
  await clock.set(UNTIL + MIN)
  await clock.settle()
  await clock.advance(4 * MIN)
  expect(stepsCalls(w).filter(c => c === FINISH_G0).length).toBe(1)
})

test('a reload of the mod keeps that the reminder was taken off here, so it is taken off once (#1703)', withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord(), [REVIEWS]: pendingG0 } })
  const began = UNTIL - 5 * MIN + 40_000
  await startBefore($ as never, clock, began + MIN)
  await clock.set(UNTIL + MIN)
  await clock.settle()
  await clock.advance(MIN)
  expect(stepsCalls(w).filter(c => c === FINISH_G0).length).toBe(1)
  await start($ as never, clock)
  await clock.advance(3 * MIN)
  expect(stepsCalls(w).filter(c => c === FINISH_G0).length).toBe(1)
})

test('a night /sleep did not note (begun where nobody sat at the prompt) is noted by the first session to pin it, so something takes it off (#1283)', withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  await clock.advance(MIN)
  expect(reviewsOf(w)).toEqual([{ generation: 'g0', night: '1969-12-31' }])
  expect(stepsCalls(w)).toEqual([ADD_G0])
})

test('a session with nobody at its prompt pins nothing (#1283)', withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord(), [REVIEWS]: pendingG0 } })
  await $.session.start({ cwd: '/repo', surface: 'terminal', isInteractive: false } as never)
  await clock.settle()
  await clock.advance(2 * MIN)
  expect(stepsCalls(w)).toEqual([])
})

test('/wake ends the night, so the reminder comes off here at once, the night is noted ended, and the reply says so; no picker need be answered (#1283)', withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }), [PROPOSED_AT]: PROPOSED, [REVIEWS]: pendingG0 } })
  await start($ as never, clock)
  const r = await command($ as never, 'wake')
  expect(r.text).toContain(` ${ENDED}`)
  expect(stepsCalls(w)).toContain(FINISH_G0)
  expect(reviewsOf(w)).toEqual([{ generation: 'g0', night: '1969-12-31', done: { at: T0, how: 'sleep-ended' } }])
})

test('woken from the phone, the reminder comes off too (#1283)', withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }), [PROPOSED_AT]: PROPOSED, [REVIEWS]: pendingG0 } })
  await start($ as never, clock)
  await command($ as never, 'wake', 'bridge')
  expect(stepsCalls(w)).toContain(FINISH_G0)
  expect(reviewsOf(w)).toEqual([{ generation: 'g0', night: '1969-12-31', done: { at: T0, how: 'sleep-ended' } }])
})

test('sleep ending by itself at noon notes the night ended and takes the reminder off (#1283)', withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord(), [REVIEWS]: pendingG0 } })
  const began = UNTIL - 5 * MIN + 40_000
  await startBefore($ as never, clock, began + MIN)
  await clock.set(UNTIL + MIN)
  await clock.settle()
  expect(w.files[CURRENT]).toBeUndefined()
  await clock.advance(MIN)
  expect((reviewsOf(w) as { done?: { how: string } }[])[0]?.done?.how).toBe('sleep-ended')
  expect(stepsCalls(w)).toContain(FINISH_G0)
})

test('a night that ended with nothing marking it (its record gone, a session that died mid wake) is noted ended by the next minute anywhere (#1283)', withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [REVIEWS]: pendingG0 } })
  await start($ as never, clock)
  await clock.advance(MIN)
  expect(reviewsOf(w)).toEqual([{ generation: 'g0', night: '1969-12-31', done: { at: T0 + MIN, how: 'sleep-ended' } }])
  expect(stepsCalls(w)).toContain(FINISH_G0)
})

test('a night still asleep keeps its reminder, while an older pending one comes off (#1283)', withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ generation: 'g1', night: '1970-01-01' }), [REVIEWS]: JSON.stringify([{ generation: 'g0', night: '1969-12-31' }, { generation: 'g1', night: '1970-01-01' }]) } })
  await start($ as never, clock)
  await clock.advance(MIN)
  const all = reviewsOf(w) as { generation: string; done?: unknown }[]
  expect(all.find(x => x.generation === 'g0')?.done).toBeDefined()
  expect(all.find(x => x.generation === 'g1')?.done).toBeUndefined()
  expect(stepsCalls(w)).toContain(FINISH_G0)
  expect(stepsCalls(w)).not.toContain(`finish ${JSON.stringify({ title: 'When you are up, end sleep mode (1970-01-01)' })}`)
})

test('a record asleep that names no generation closes no pending night (#1283 lessons review)', withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: JSON.stringify({ ...JSON.parse(asleepRecord()), generation: undefined }), [REVIEWS]: pendingG0 } })
  await start($ as never, clock)
  await clock.advance(2 * MIN)
  expect(reviewsOf(w)).toEqual([{ generation: 'g0', night: '1969-12-31' }])
  expect(stepsCalls(w)).toEqual([])
})

test('a night that pinned no reminder says nothing of one at wake (#1107)', withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }) } })
  await start($ as never, clock)
  const r = await command($ as never, 'wake')
  expect(r.text).not.toContain('reminder')
  expect(stepsCalls(w)).toEqual([])
})

test('a session whose card holds the step takes it off once the night reads ended, once, whatever older way it was written done (#1107, #1283)', withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [REVIEWS]: JSON.stringify([{ generation: 'g0', night: '1969-12-31', done: { at: 1, how: 'pickers-answered' } }]) } })
  await start($ as never, clock)
  await clock.advance(MIN)
  expect(stepsCalls(w)).toEqual([FINISH_G0])
  await clock.advance(3 * MIN)
  expect(stepsCalls(w).length).toBe(1)
})

test('a step that could not be taken off is tried again at the next minute, and then left alone (#1107 lessons review)', withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [REVIEWS]: JSON.stringify([{ generation: 'g0', night: '1969-12-31', done: { at: 1, how: 'sleep-ended' } }]), [`${'/Users'}/x/finish-fails`]: '' } })
  await start($ as never, clock)
  await clock.advance(MIN)
  expect(stepsCalls(w).length).toBe(1)
  expect(w.logs.some(l => l.includes("could not be taken off this session's card (the steps card changed under every one of 10 attempts to update it)"))).toBe(true)
  delete w.files[`${'/Users'}/x/finish-fails`]
  await clock.advance(MIN)
  expect(stepsCalls(w).length).toBe(2)
  await clock.advance(2 * MIN)
  expect(stepsCalls(w).length).toBe(2)
})

// Lessons review of #1281: a manual steps loaded before it had finish may still show the step, so
// the step is not taken for off: it is said, the skew's sentence, and tried again.
const olderStepsNoun: { name: string; register: Register } = {
  name: 'manual-steps',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      return { ...built, manualSteps: { add: async () => ({ isShown: true }) } }
    })
  },
}
test('a manual steps whose loaded copy lacks finish leaves the step on, said as the skew, and tried again (#1281 lessons review)', { plugins: [deps, isItLive, olderStepsNoun] }, async ($, on) => {
  const { w, clock } = world(on, { files: { [REVIEWS]: JSON.stringify([{ generation: 'g0', night: '1969-12-31', done: { at: 1, how: 'pickers-answered' } }]) } })
  await start($ as never, clock)
  await clock.advance(MIN)
  const said = (l: string) => l.includes("could not be taken off this session's card (scope-modes and manual-steps are out of step in this session: the manual-steps loaded here has no finish")
  expect(w.logs.filter(said).length).toBe(1)
  await clock.advance(MIN)
  expect(w.logs.filter(said).length).toBe(2)
})

test('/sleep waits on another session changing the record of the nights, then says so rather than writing over it (#1107 lessons review)', withSteps, async ($, on) => {
  const RLOCK = `${SLEEP}/morning-review.lock`
  const { w, clock } = world(on, { open: [{ sessionId: 's2' }], files: { [REVIEWS]: pendingG0, [RLOCK]: marker('s2', T0) } })
  await start($ as never, clock)
  const pending = command($ as never, 'sleep')
  await clock.advance(MIN)
  const r = await pending
  expect(r.text).toContain(' The reminder to end sleep mode was not pinned: the night could not be noted as waiting on it (session s2 has been changing the record of the morning reviews since ')
  expect(w.files[REVIEWS]).toBe(pendingG0)
  expect(w.files[RLOCK]).toBe(marker('s2', T0))
  expect(stepsCalls(w)).toEqual([])
})

test("the morning reviews' lock held by this session itself is said as this session's, not another's (#2582)", withSteps, async ($, on) => {
  const RLOCK = `${SLEEP}/morning-review.lock`
  const { w, clock } = world(on, { files: { [REVIEWS]: pendingG0, [RLOCK]: marker('s1', T0) } })
  await start($ as never, clock)
  const pending = command($ as never, 'sleep')
  await clock.advance(MIN)
  const r = await pending
  expect(r.text).toContain(' The reminder to end sleep mode was not pinned: the night could not be noted as waiting on it (this session has been changing the record of the morning reviews since ')
  expect(r.text).not.toMatch(/session s1/)
  expect(w.files[RLOCK]).toBe(marker('s1', T0))
})

test('/sleep over a record of the nights that cannot be read keeps it aside rather than writing over it (#1107 lessons review)', withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [REVIEWS]: '{' } })
  await start($ as never, clock)
  await command($ as never, 'sleep')
  expect(reviewsOf(w)).toEqual([{ generation: `${T0}-s1`, night: '1969-12-31' }])
  const aside = Object.keys(w.files).filter(f => f.startsWith(`${REVIEWS}.unreadable-`))
  expect(aside.length).toBe(1)
  expect(w.files[aside[0] as string]).toBe('{')
  expect(stepsCalls(w).length).toBe(1)
})

test('a record of the nights that cannot be read is said in the debug log, and no session pins or takes off anything on a guess (L215, #1107, #1283)', withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord(), [REVIEWS]: '{' } })
  await start($ as never, clock)
  await clock.advance(MIN)
  expect(stepsCalls(w)).toEqual([])
  expect(w.logs.some(l => l.includes('the record of the morning reviews could not be read (it is not JSON)'))).toBe(true)
})

test("a morning picker left unanswered is put to Dan again with his next message in that session, once; an answered morning adds nothing (#1285 lessons review)", withSteps, async ($, on) => {
  const { w, clock } = world(on, {
    files: { [CURRENT]: asleepRecord({ workers: ['s1'] }), [PROPOSED_AT]: `${PROPOSED}${myQuestion}\n` },
    issueAnswers: { 'Keep the old export flag?': '__dismissed' },
  })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  await turnStart($, 'm1', morningOf(w)[0])
  await call($ as never, picker('Keep the old export flag?', 'q1')).catch(() => 'dismissed')
  await turnEnd($, 'm1')
  const again = ctxOf(await say($ as never, 'morning'))
  expect(again).toMatch(/This session's morning is not finished/)
  expect(ctxOf(await say($ as never, 'and then?'))).not.toMatch(/morning is not finished/)
})

test('a summary only morning interrupted asks nothing again, since it had no picker to ask (#1285 lessons review)', withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }) } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  await turnStart($, 'm1', morningOf(w)[0])
  await turnEnd($, 'm1', 'interrupted')
  expect(ctxOf(await say($ as never, 'morning'))).not.toMatch(/morning is not finished/)
})

test("a picker the night's report led to, left unanswered, is put to Dan again though the morning had none of its own (#4613)", withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }) }, issueAnswers: { 'Look into the session that went quiet?': '__dismissed' } })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  await turnStart($, 'm1', morningOf(w)[0])
  await call($ as never, readCall(NIGHT_REPORT, 'r1'))
  await readResult($ as never, 'r1')
  await call($ as never, picker('Look into the session that went quiet?', 'q1')).catch(() => 'dismissed')
  await turnEnd($, 'm1')
  const again = ctxOf(await say($ as never, 'morning'))
  expect(again).toMatch(/This session's morning is not finished/)
  expect(again).not.toContain(REPORT_UNREAD)
})

test('a morning whose pickers were all answered adds nothing to his next message (#1285 lessons review)', withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }), [PROPOSED_AT]: `${myQuestion}\n` }, ask: 'Yes' })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  await turnStart($, 'm1', morningOf(w)[0])
  await call($ as never, picker('Keep the old export flag?', 'q1'))
  await turnEnd($, 'm1')
  expect(ctxOf(await say($ as never, 'morning'))).not.toMatch(/morning is not finished/)
})

// #2132: mod-kit reloads scope-modes when a mod it depends on changes, and a reload drops every wait
// in flight: a prompt the mod sent and is waiting to see entered, a question waiting on Dan. So each
// one holds that reload back while it waits.
test('a hold mod-kit refuses is said in the debug log, and the morning prompt is still sent (#2132)', withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }) }, holdFails: 'this mod-kit has no hold' })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  expect(morningOf(w)).toHaveLength(1)
  expect(w.unheld).toHaveLength(1)
  expect(w.logs.join('\n')).toContain('scope-modes: could not hold back a reload while it waits on the prompt putting the morning to Dan, so one now would drop that wait')
  expect(w.logs.join('\n')).toContain('this mod-kit has no hold')
})

test('a morning prompt that cannot be entered still lets go of its hold on a reload (#2132)', withSteps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord({ workers: ['s1'] }) }, promptFails: 1 })
  await start($ as never, clock)
  await command($ as never, 'wake')
  await clock.settle()
  const morning = w.held.filter(h => h === 'submit' || h.includes('"morning'))
  expect(morning.slice(0, 3)).toEqual([
    `hold ${JSON.stringify({ mod: 'scope-modes', id: 'morning', what: 'the prompt putting the morning to Dan', ms: 3_600_000 })}`,
    'submit',
    `release ${JSON.stringify({ mod: 'scope-modes', id: 'morning' })}`,
  ])
  expect(w.holding.size).toBe(0)
})

// #3330: the watchdog times every claim the session holds from its own start, and leaves alone a
// claim the session noted done, released or not. A claim with no done note is parked as before.
const claimLine = (issue: number, at: number) => JSON.stringify({ repo: 'o/r', issue, attempts: 1, entries: [{ kind: 'claim', session: 's1', at }] })
const PAST = T0 - 2 * 60 * MIN + 40_000

test('the watchdog parks an older claim past its 2 hours though the newest claim is young (#3330)', withDeps, async ($, on) => {
  const claims = [claimLine(1, PAST), claimLine(2, T0 - 60 * MIN), claimLine(3, T0 - 5 * MIN)].join('\n')
  const { w, clock } = world(on, { files: { [CURRENT]: asleepWorker() }, claims })
  await start($ as never, clock)
  // The first Stop, which starts the driver's counter, is still inside every claim's 2 hours.
  expect((await stop($ as never)).block).toMatch(/^You hold #3 in o\/r/)
  await clock.advance(MIN)
  expect(w.released).toEqual([['/repo', '1', 's1', 'parked', '120 minutes of active work on it, past the 2 hours an issue gets']])
})

test('the watchdog never parks a claim its session noted done, though it was never released (#3330)', withDeps, async ($, on) => {
  const done = JSON.stringify({ v: 1, kind: 'done', repo: 'o/r', issue: 7, pr: 12, text: 'merged', by: 's1', at: T0 - 10 * MIN })
  const { w, clock } = world(on, { files: { [CURRENT]: asleepWorker(), [NOTES]: `${done}\n` }, claims: claimLine(7, PAST) })
  await start($ as never, clock)
  // The Stop never tells the session to carry on with it, and the watchdog never parks it.
  expect((await stop($ as never)).block).toMatch(/^You hold no issue/)
  await clock.advance(3 * MIN)
  expect(w.released).toEqual([])
  expect((await stop($ as never)).block).toMatch(/^You hold no issue/)
  expect(w.released).toEqual([])
})

test('the watchdog still parks a stuck claim with no done note beside one noted done (#3330)', withDeps, async ($, on) => {
  const done = JSON.stringify({ v: 1, kind: 'done', repo: 'o/r', issue: 2, pr: 12, text: 'merged', by: 's1', at: T0 - 10 * MIN })
  // The one noted done is the newer, so the stuck one is timed only once claims are timed one by one.
  const claims = [claimLine(1, PAST), claimLine(2, T0 - 30 * MIN)].join('\n')
  const { w, clock } = world(on, { files: { [CURRENT]: asleepWorker(), [NOTES]: `${done}\n` }, claims })
  await start($ as never, clock)
  expect((await stop($ as never)).block).toMatch(/^You hold #1 in o\/r/)
  await clock.advance(MIN)
  expect(w.released).toEqual([['/repo', '1', 's1', 'parked', '120 minutes of active work on it, past the 2 hours an issue gets']])
})

test('two claims the watchdog parks a minute apart are both said at the next Stop, the first never written over (#3330)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepWorker() }, claims: [claimLine(1, PAST), claimLine(2, PAST + 30_000)].join('\n') })
  await start($ as never, clock)
  expect((await stop($ as never)).block).toMatch(/^You hold #2 in o\/r/)
  await clock.advance(MIN)
  expect(w.released.map(r => r[1])).toEqual(['1'])
  w.o.claims = claimLine(2, PAST + 30_000)
  await clock.advance(MIN)
  expect(w.released.map(r => r[1])).toEqual(['1', '2'])
  w.o.claims = ''
  expect((await stop($ as never)).block).toMatch(/^The watchdog parked #1 \(.*\); its claim is ended, so leave it and claim the next issue\. The watchdog parked #2 \(.*\); its claim is ended, so leave it and claim the next issue\. You hold no issue/)
})

// #3342: a session holding several claims at once had only the newest ended when it was stopped,
// and the older ones were left held by a session no longer working. Three claims, none past its 2
// hours, the newest (#3) in hand: every stop ends all three through the queue, each once.
const THREE = [claimLine(1, T0 - 90 * MIN), claimLine(2, T0 - 60 * MIN), claimLine(3, T0 - 5 * MIN)].join('\n')
const appendedNotes = (w: { appended: { line: string }[] }) => w.appended.map(a => JSON.parse(a.line) as { kind: string; issue?: number; text?: string })

test('the circuit breaker ends all three claims a session holds, each failed with its reason (#3342)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepWorker() }, claims: THREE })
  await start($ as never, clock)
  for (let n = 0; n < 4; n++) expect((await stop($ as never)).block).toBeDefined()
  expect((await stop($ as never)).block).toBeUndefined()
  expect(w.released).toEqual([['/repo', '3', 's1', 'failed', BREAKER], ['/repo', '1', 's1', 'failed', BREAKER], ['/repo', '2', 's1', 'failed', BREAKER]])
  expect(w.releasedBy).toEqual(['1', '1', '1'])
  expect(kinds(w).filter(k => k === 'stopped')).toEqual(['stopped'])
})

test('an API error that stops the night ends all three claims (#3342)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepWorker() }, claims: THREE })
  await start($ as never, clock)
  await stopFailure($ as never, 'billing_error', 'API Error: 402')
  const why = 'the API answered billing_error (API Error: 402), which waiting does not cure'
  expect(w.released).toEqual([['/repo', '3', 's1', 'failed', why], ['/repo', '1', 's1', 'failed', why], ['/repo', '2', 's1', 'failed', why]])
})

test('a counter that cannot be written on a Stop ends all three claims (#3342)', withDeps, async ($, on) => {
  const one = world(on, { files: { [CURRENT]: asleepWorker() }, claims: THREE, driverWriteFails: [1] })
  await start($ as never, one.clock)
  expect((await stop($ as never)).block).toBeUndefined()
  expect(one.w.released.map(r => r.slice(0, 4))).toEqual([['/repo', '3', 's1', 'failed'], ['/repo', '1', 's1', 'failed'], ['/repo', '2', 's1', 'failed']])
  expect(new Set(one.w.released.map(r => r[4])).size).toBe(1)
})

test('an API error whose wait cannot be recorded ends all three claims (#3342)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepWorker() }, claims: THREE, driverWriteFails: [1] })
  await start($ as never, clock)
  await stopFailure($ as never, 'rate_limit')
  expect(w.released.map(r => r.slice(0, 4))).toEqual([['/repo', '3', 's1', 'failed'], ['/repo', '1', 's1', 'failed'], ['/repo', '2', 's1', 'failed']])
})

test('claims the queue refused to end at a stop are each said once, by issue (#3342)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepWorker() }, claims: THREE, releaseFails: 'not-released\tthe queue is busy' })
  await start($ as never, clock)
  await stopFailure($ as never, 'billing_error', 'API Error: 402')
  const findings = appendedNotes(w).filter(n => n.kind === 'finding')
  expect(findings.map(n => n.issue)).toEqual([3, 1, 2])
  for (const n of findings) expect(n.text).toBe(`the claim on #${n.issue} could not be ended as failed: not-released\tthe queue is busy`)
})

test('a counter that cannot be written, with claims the queue refused, says each refused claim once (#3342)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepWorker() }, claims: THREE, driverWriteFails: [1], releaseFails: 'not-released\tthe queue is busy' })
  await start($ as never, clock)
  expect((await stop($ as never)).block).toBeUndefined()
  const notes = appendedNotes(w)
  expect(notes.filter(n => n.kind === 'stopped').length).toBe(1)
  const all = notes.map(n => n.text ?? '').join('\n')
  for (const issue of [1, 2, 3]) expect(all.split(`the claim on #${issue} could not be ended`).length - 1).toBe(1)
})

closingChecks({ holds: ['bedtime', 'earlier night', 'morning', 'night start'], ownAsksOver: 50 })
