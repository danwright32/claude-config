import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { prEndpoint, type GhJson } from '../hooks/adminmerge.ts'
import {
  checkEndpoint,
  deployOutcome,
  deploysDirOf,
  fileOf,
  fixLine,
  getsPast,
  judgeDeployStop,
  nightReport,
  oneMergeACall,
  prOfPinned,
  readNight,
  RECENT_MS,
  revertLine,
  STALLED_MS,
  suiteEndpoint,
  type DeployStore,
  type Stop,
} from '../hooks/deploynight.ts'
import { deployChecksOf, deploysPinned, nightRepos, pinnedFormOf, pinnedMergesOf, policyOf, readRepoLists, type Place } from '../hooks/mergedeploy.ts'
import { etWhen } from '../hooks/sleep.ts'
import { readCommands } from './read.ts'

// #4920: the record of each overnight merge that deploys, how its deploy ended as GitHub reports it
// for the checks the repository's entry lists as its deploy, and the stop after a failed or
// unconfirmed one. GitHub's answers and the night's folder are stand ins, so each case says what
// GitHub and the record hold.
const sha = (c: string) => c.repeat(40)
const at12 = (c: string) => sha(c).slice(0, 12)
const T = 1_791_360_000_000
// When an earlier merge of these tests landed, and when a pull request asking was opened: after it.
const LANDED = T - 330_000
const OPENED = T - 60_000
const NAME = 'Deploy app'
const CHECKS = [NAME]
const on = (c: string) => `its merge commit ${at12(c)}`

type Answers = Record<string, unknown>
const apiOf = (answers: Answers, asked: string[] = []): GhJson => async endpoint => {
  asked.push(endpoint)
  if (!Object.prototype.hasOwnProperty.call(answers, endpoint)) return { why: `HTTP 404: Not Found (${endpoint})` }
  const a = answers[endpoint]
  return a !== null && typeof a === 'object' && 'fails' in (a as Record<string, unknown>) ? { why: String((a as { fails: string }).fails) } : { json: a }
}
// One name's runs on a commit as GitHub lists them, the first given the oldest.
type Run = [status: string, conclusion?: string]
const SUITE = 7
const runs = (name: string, ...r: Run[]) => ({ total_count: r.length, check_runs: r.map(([status, conclusion], i) => ({ id: 100 + i, name, status, conclusion: conclusion ?? null, check_suite: { id: SUITE } })) })
// One check run written out, in the workflow run (GitHub's check suite) it belongs to, and a listing of some.
const run = (id: number, name: string, conclusion: string | null, suite: number = SUITE) => ({ id, name, status: conclusion === null ? 'in_progress' : 'completed', conclusion, check_suite: { id: suite } })
const listed = (...check_runs: unknown[]) => ({ total_count: check_runs.length, check_runs })
const PASSED: Run[] = [['completed', 'success']]
const FAILED: Run[] = [['completed', 'failure']]
const RUNNING: Run[] = [['in_progress']]
// What GitHub holds for one merged PR: the PR, and the runs of its deploy check on its merge commit
// (a list of runs, or an answer written out).
const mergedPr = (pr: number, c: string, deploy: unknown, repo = 'o/r', name = NAME): Answers => ({
  [prEndpoint(repo, pr)]: { state: 'closed', merged: true, merge_commit_sha: sha(c), body: '' },
  [checkEndpoint(repo, sha(c), name)]: Array.isArray(deploy) ? runs(name, ...(deploy as Run[])) : deploy,
})
// The same answers with the time GitHub says the pull request merged at.
const mergedAt = (answers: Answers, pr: number, at: number, repo = 'o/r'): Answers => ({ ...answers, [prEndpoint(repo, pr)]: { ...(answers[prEndpoint(repo, pr)] as Record<string, unknown>), merged_at: new Date(at).toISOString() } })
// An open PR, with the time GitHub says it was opened at (null for an answer that gives none).
// GitHub names a merge commit for it too, its trial merge, which is no deploy.
const openPr = (pr: number, body = '', repo = 'o/r', opened: number | string | null = OPENED): Answers => ({
  [prEndpoint(repo, pr)]: { state: 'open', merged: false, merge_commit_sha: sha('f'), body, ...(opened === null ? {} : { created_at: typeof opened === 'number' ? new Date(opened).toISOString() : opened }) },
})

// The night's folder, in memory. `create` never replaces, as a hard link to a new name never does.
// `beside`, where given, is written by another session the moment the first file is made here.
const folder = (files: Record<string, string> = {}, fails: { list?: string; read?: string; create?: string } = {}, beside: Record<string, string> = {}) => {
  const made: string[] = []
  const store: DeployStore = {
    list: async () => {
      if (fails.list) throw new Error(fails.list)
      return Object.keys(files)
    },
    read: async name => {
      if (fails.read) throw new Error(fails.read)
      return files[name] ?? null
    },
    create: async (name, text) => {
      if (fails.create) throw new Error(fails.create)
      if (name in files) return false
      files[name] = text
      made.push(name)
      Object.assign(files, beside)
      return true
    },
  }
  return { store, files, made }
}
const LONG_AGO = T - RECENT_MS - 60_000
// The same answers for an earlier merge that landed just after it was let through.
const landed = (answers: Answers, pr: number, repo = 'o/r'): Answers => mergedAt(answers, pr, LANDED, repo)
// An entry let through long enough ago that only how its deploy ended can hold a merge.
const entry = (pr: number, more: Record<string, unknown> = {}, repo = 'o/r') => ({ [fileOf(repo, pr, 'entry')]: JSON.stringify({ v: 1, repo, pr, at: LONG_AGO, session: 's1', checks: CHECKS, ...more }) })
const failedMark = (pr: number, why: string, repo = 'o/r', more: Record<string, unknown> = {}) => ({ [fileOf(repo, pr, 'failed')]: JSON.stringify({ v: 1, repo, pr, at: T, why, ...more }) })
const heldMark = (pr: number, past: number, more: Record<string, unknown> = {}) => ({ [fileOf('o/r', pr, 'held', past)]: JSON.stringify({ v: 1, repo: 'o/r', pr, at: T, session: 's2', past, ...more }) })
const throughMark = (pr: number, at: number) => ({ [fileOf('o/r', pr, 'through', at)]: JSON.stringify({ v: 1, repo: 'o/r', pr, at, session: 's9' }) })
const SKIPPED: Run[] = [['completed', 'skipped']]
// The workflow run a lone skipped Deploy app sits in, as GitHub lists its checks: that run and what ran beside it.
const itsRun = (...beside: unknown[]) => listed(run(100, NAME, 'skipped'), ...beside)
const CLEAN = { [suiteEndpoint('o/r', SUITE)]: itsRun(run(300, 'Build', 'success')) }
const BROKEN = { [suiteEndpoint('o/r', SUITE)]: itsRun(run(300, 'Build', 'failure')) }
const skippedWhy = (c: string) => `its check Deploy app was skipped on ${on(c)}, in a run where the check Build failed`
const cleanWhy = (c: string) => `its check Deploy app was skipped on ${on(c)} in a run where no check failed`
const PAST_SAID = (pr: number) => `A pull request opened after #${pr} merged that reverts it or fixes it says so in its body, on a line of its own, and may merge now: "Reverts o/r#${pr}", as GitHub's Revert button writes it, or "Fixes the overnight deploy of #${pr}".`
const ask = (pr: number, repo = 'o/r') => ({ repo, pr, session: 's2', now: T, checks: CHECKS })
const refused = (s: Stop) => {
  if (s.letThrough) throw new Error('let through')
  return s
}
const LET = { letThrough: true, recorded: true, past: [] }

describe("a deploy's outcome, read from GitHub", () => {
  test('live when the pull request merged and the newest run of each listed check finished as success or neutral, asking only for those names', async () => {
    const asked: string[] = []
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', PASSED), asked))).toEqual({ kind: 'live', why: `its check Deploy app passed on ${on('a')}` })
    expect(asked).toEqual([prEndpoint('o/r', 10), checkEndpoint('o/r', sha('a'), NAME)])
    expect(checkEndpoint('o/r', sha('a'), NAME)).toBe(`repos/o/r/commits/${sha('a')}/check-runs?check_name=Deploy%20app&per_page=100`)
    const two = { ...mergedPr(10, 'a', PASSED), [checkEndpoint('o/r', sha('a'), 'Smoke')]: runs('Smoke', ['completed', 'neutral']) }
    expect(await deployOutcome('o/r', 10, [NAME, 'Smoke'], apiOf(two))).toEqual({ kind: 'live', why: `its checks Deploy app, Smoke passed on ${on('a')}` })
  })

  test('failed when a listed check finished as failure, timed_out, action_required or startup_failure', async () => {
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', FAILED)))).toEqual({ kind: 'failed', why: `its check Deploy app is failure on ${on('a')}` })
    for (const conclusion of ['timed_out', 'action_required', 'startup_failure'])
      expect(await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', [['completed', conclusion]])))).toEqual({ kind: 'failed', why: `its check Deploy app is ${conclusion} on ${on('a')}` })
  })

  test('a check the entry does not list is never asked about, whatever it shows', async () => {
    // The commit also carries a failing scheduled job: only an answer for the listed name exists
    // here, so asking for anything else would read as GitHub not answering.
    const asked: string[] = []
    expect((await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', PASSED), asked))).kind).toBe('live')
    expect(asked.filter(e => e.includes('/check-runs') && !e.includes('check_name=Deploy%20app'))).toEqual([])
    expect(asked.some(e => e.includes('/status'))).toBe(false)
  })

  test('any run of a listed name that failed on the commit is a failed deploy, whatever a newer run of that name shows', async () => {
    // Two workflows can each carry a job of the listed name, so a newer pass does not answer for an older failure.
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', [...FAILED, ...PASSED])))).toEqual({ kind: 'failed', why: `its check Deploy app is failure on ${on('a')}` })
    expect((await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', [...PASSED, ...FAILED])))).kind).toBe('failed')
    expect((await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', [['completed', 'timed_out'], ...RUNNING])))).kind).toBe('failed')
    // A failed run among those listed counts though GitHub did not list every run.
    const cut = { total_count: 140, check_runs: [{ id: 1, name: NAME, status: 'completed', conclusion: 'failure' }] }
    expect((await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', cut)))).kind).toBe('failed')
    // A failed run under another name is not one of the listed check's.
    const other = { total_count: 2, check_runs: [{ id: 1, name: 'Lint', status: 'completed', conclusion: 'failure' }, { id: 2, name: NAME, status: 'completed', conclusion: 'success' }] }
    expect((await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', other)))).kind).toBe('live')
  })

  test('a run of a listed name still going leaves the deploy unconfirmed, whichever run of that name is newer', async () => {
    // Two workflows can each carry a job of the listed name, so a newer pass does not answer for a run that can still fail.
    const name = checkEndpoint('o/r', sha('a'), NAME)
    const older = { ...mergedPr(10, 'a', []), [name]: listed(run(100, NAME, null), run(101, NAME, 'success', 8)) }
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(older))).toEqual({ kind: 'unconfirmed', why: `its check Deploy app is in_progress on ${on('a')}` })
    expect((await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', [...RUNNING, ...PASSED])))).kind).toBe('unconfirmed')
    expect((await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', [...PASSED, ...RUNNING])))).kind).toBe('unconfirmed')
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', [['queued'], ...PASSED])))).toEqual({ kind: 'unconfirmed', why: `its check Deploy app is queued on ${on('a')}` })
    const shuffled = { total_count: 2, check_runs: [{ id: 9, name: NAME, status: 'in_progress', conclusion: null }, { id: 4, name: NAME, status: 'completed', conclusion: 'success' }] }
    expect((await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', shuffled)))).kind).toBe('unconfirmed')
    // It is one to send again, never one that waiting will not change.
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(mergedAt(older, 10, T - 9 * 3_600_000)))).toEqual({ kind: 'unconfirmed', why: `its check Deploy app is in_progress on ${on('a')}` })
  })

  test('among runs of a name that all finished, and none failed or was skipped, the newest decides, by its id wherever GitHub lists it', async () => {
    expect((await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', [['completed', 'cancelled'], ...PASSED])))).kind).toBe('live')
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', [...PASSED, ['completed', 'cancelled']])))).toEqual({ kind: 'unconfirmed', why: `its check Deploy app was canceled on ${on('a')}, so nothing shows the deploy is live` })
    const shuffled = { total_count: 2, check_runs: [{ id: 9, name: NAME, status: 'completed', conclusion: 'cancelled' }, { id: 4, name: NAME, status: 'completed', conclusion: 'success' }] }
    expect((await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', shuffled)))).kind).toBe('unconfirmed')
  })

  test('unconfirmed while a listed check is running, and while one has not reported, each naming the check', async () => {
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', RUNNING)))).toEqual({ kind: 'unconfirmed', why: `its check Deploy app is in_progress on ${on('a')}` })
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', [])))).toEqual({ kind: 'unconfirmed', why: `its check Deploy app has not reported on ${on('a')}` })
    // A name that is spelled wrong in the list never reports, and the words carry the spelling.
    expect(await deployOutcome('o/r', 10, ['Deploy ap'], apiOf({ ...mergedPr(10, 'a', PASSED), ...mergedPr(10, 'a', [], 'o/r', 'Deploy ap') }))).toEqual({ kind: 'unconfirmed', why: `its check Deploy ap has not reported on ${on('a')}` })
    // A run GitHub lists under another name answers for no listed one.
    const other = { total_count: 1, check_runs: [{ id: 1, name: 'Deploy app (preview)', status: 'completed', conclusion: 'success' }] }
    expect((await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', other)))).kind).toBe('unconfirmed')
  })

  test('a listed check that was canceled is unconfirmed, in its own words, and so is one that ended in a way that says neither', async () => {
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', [['completed', 'cancelled']])))).toEqual({ kind: 'unconfirmed', why: `its check Deploy app was canceled on ${on('a')}, so nothing shows the deploy is live` })
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', [['completed', 'stale']])))).toEqual({ kind: 'unconfirmed', why: `its check Deploy app ended as stale on ${on('a')}, which says neither that the deploy is live nor that it failed` })
  })

  test('live when some listed checks passed and the rest were skipped in a run where no check failed', async () => {
    const DOCS = 'Deploy docs'
    const docs = checkEndpoint('o/r', sha('a'), DOCS)
    const asked: string[] = []
    const github = { ...mergedPr(10, 'a', PASSED), [docs]: listed(run(201, DOCS, 'skipped')), [suiteEndpoint('o/r', SUITE)]: listed(run(100, NAME, 'success'), run(201, DOCS, 'skipped'), run(300, 'Build', 'success')) }
    expect(await deployOutcome('o/r', 10, [NAME, DOCS], apiOf(github, asked))).toEqual({ kind: 'live', why: `its check Deploy app passed on ${on('a')}, and Deploy docs was skipped there in a run where no check failed` })
    expect(suiteEndpoint('o/r', SUITE)).toBe('repos/o/r/check-suites/7/check-runs?per_page=100')
    expect(asked).toEqual([prEndpoint('o/r', 10), checkEndpoint('o/r', sha('a'), NAME), docs, suiteEndpoint('o/r', SUITE)])
    // Two skipped in one run: the run's checks are asked for once.
    const API = 'Deploy api'
    const api = checkEndpoint('o/r', sha('a'), API)
    const more = { ...github, [api]: listed(run(202, API, 'skipped')), [suiteEndpoint('o/r', SUITE)]: listed(run(100, NAME, 'success'), run(201, DOCS, 'skipped'), run(202, API, 'skipped')) }
    const again: string[] = []
    expect(await deployOutcome('o/r', 10, [NAME, DOCS, API], apiOf(more, again))).toEqual({ kind: 'live', why: `its check Deploy app passed on ${on('a')}, and Deploy docs, Deploy api were skipped there, each in a run where no check failed` })
    expect(again.filter(e => e.includes('/check-suites/'))).toEqual([suiteEndpoint('o/r', SUITE)])
  })

  test('a listed check skipped in a run where another check failed or timed out is a failed deploy, said as skipped beside that check', async () => {
    const broken = (conclusion: string) => ({ ...mergedPr(10, 'a', SKIPPED), [suiteEndpoint('o/r', SUITE)]: itsRun(run(300, 'Build', conclusion)) })
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(broken('failure')))).toEqual({ kind: 'failed', skipped: true, why: skippedWhy('a') })
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(broken('timed_out')))).toEqual({ kind: 'failed', skipped: true, why: `its check Deploy app was skipped on ${on('a')}, in a run where the check Build timed out` })
    // Any run of the name, as with a failure: a newer pass of it in another run does not answer for the skip.
    const both = { ...broken('failure'), [checkEndpoint('o/r', sha('a'), NAME)]: listed(run(100, NAME, 'skipped'), run(101, NAME, 'success', 8)) }
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(both))).toEqual({ kind: 'failed', skipped: true, why: skippedWhy('a') })
    // A failed check seen in a listing GitHub cut short still counts.
    const cut = { ...mergedPr(10, 'a', SKIPPED), [suiteEndpoint('o/r', SUITE)]: { total_count: 140, check_runs: [run(300, 'Build', 'failure')] } }
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(cut))).toEqual({ kind: 'failed', skipped: true, why: skippedWhy('a') })
    // A run of the name that failed outright is said in preference, in the same check and in another listed one, and no run's checks are then asked for.
    const asked: string[] = []
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', [...SKIPPED, ...FAILED]), asked))).toEqual({ kind: 'failed', why: `its check Deploy app is failure on ${on('a')}` })
    expect(asked.some(e => e.includes('/check-suites/'))).toBe(false)
    const smoke = checkEndpoint('o/r', sha('a'), 'Smoke')
    expect(await deployOutcome('o/r', 10, [NAME, 'Smoke'], apiOf({ ...broken('failure'), [smoke]: runs('Smoke', ...FAILED) }))).toEqual({ kind: 'failed', why: `its check Smoke is failure on ${on('a')}` })
  })

  test('a listed check skipped in a run where a check is still going is unconfirmed until that run ends, never a merge that deployed nothing', async () => {
    const smoke = checkEndpoint('o/r', sha('a'), 'Smoke')
    const why = `its check Deploy app was skipped on ${on('a')}, in a run where the check Build has not finished, so whether a check fails there is not known yet`
    const going = { ...mergedPr(10, 'a', SKIPPED), [suiteEndpoint('o/r', SUITE)]: itsRun(run(300, 'Build', null)) }
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(going))).toEqual({ kind: 'unconfirmed', why })
    // Another listed check that passed does not make it live, and it is one to send again however long ago the merge was.
    expect(await deployOutcome('o/r', 10, [NAME, 'Smoke'], apiOf(mergedAt({ ...going, [smoke]: runs('Smoke', ...PASSED) }, 10, T - 9 * 3_600_000)))).toEqual({ kind: 'unconfirmed', why })
    // A check that already failed there is a failed deploy, and a canceled one beside the one still going waits with it.
    expect((await deployOutcome('o/r', 10, CHECKS, apiOf({ ...going, [suiteEndpoint('o/r', SUITE)]: itsRun(run(300, 'Build', null), run(301, 'Lint', 'failure')) }))).kind).toBe('failed')
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf({ ...going, [suiteEndpoint('o/r', SUITE)]: itsRun(run(301, 'Lint', 'cancelled'), run(300, 'Build', null)) }))).toEqual({ kind: 'unconfirmed', why })
    // A listing cut short that shows one still going says so in those words.
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf({ ...going, [suiteEndpoint('o/r', SUITE)]: { total_count: 140, check_runs: [run(100, NAME, 'skipped'), run(300, 'Build', null)] } }))).toEqual({ kind: 'unconfirmed', why })
  })

  test('a listed check skipped in a run where a check was canceled, and none failed, is unconfirmed as a canceled deploy check is, and waiting will not change it', async () => {
    const smoke = checkEndpoint('o/r', sha('a'), 'Smoke')
    const at = T - 9 * 3_600_000
    const why = `its check Deploy app was skipped on ${on('a')}, in a run where the check Build was canceled, so nothing shows the deploy ran`
    for (const beside of [[run(300, 'Build', 'cancelled')], [run(300, 'Build', 'cancelled'), run(301, 'Lint', 'cancelled')], [run(301, 'Lint', 'success'), run(300, 'Build', 'cancelled')]]) {
      const github = { ...mergedPr(10, 'a', SKIPPED), [suiteEndpoint('o/r', SUITE)]: itsRun(...beside) }
      expect(await deployOutcome('o/r', 10, CHECKS, apiOf(github))).toEqual({ kind: 'unconfirmed', why })
      expect(await deployOutcome('o/r', 10, CHECKS, apiOf(mergedAt(github, 10, at)))).toEqual({ kind: 'unconfirmed', why, since: at })
      // Another listed check that passed does not make it live.
      expect(await deployOutcome('o/r', 10, [NAME, 'Smoke'], apiOf(mergedAt({ ...github, [smoke]: runs('Smoke', ...PASSED) }, 10, at)))).toEqual({ kind: 'unconfirmed', why, since: at })
    }
    // A check that failed beside the canceled one is a failed deploy.
    expect((await deployOutcome('o/r', 10, CHECKS, apiOf({ ...mergedPr(10, 'a', SKIPPED), [suiteEndpoint('o/r', SUITE)]: itsRun(run(300, 'Build', 'cancelled'), run(301, 'Lint', 'timed_out')) }))).kind).toBe('failed')
    // A listing cut short is one another ask may read whole, so it is not yet one that waiting will not change.
    const cut = { ...mergedPr(10, 'a', SKIPPED), [suiteEndpoint('o/r', SUITE)]: { total_count: 140, check_runs: [run(100, NAME, 'skipped'), run(300, 'Build', 'cancelled')] } }
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(mergedAt(cut, 10, at)))).toEqual({ kind: 'unconfirmed', why: `its check Deploy app was skipped on ${on('a')}, and whether a check failed in its run could not be read (GitHub did not list every check of that run)` })
  })

  test('a listed check skipped beside checks that all finished, none failed, timed out or canceled, is no failed deploy', async () => {
    const smoke = checkEndpoint('o/r', sha('a'), 'Smoke')
    const besides: unknown[][] = [[run(300, 'Build', 'neutral'), run(301, 'Lint', 'skipped')], [run(300, 'Build', 'action_required')], []]
    for (const beside of besides) {
      const github = { ...mergedPr(10, 'a', SKIPPED), [suiteEndpoint('o/r', SUITE)]: itsRun(...beside) }
      // It took no part: another listed check that passed makes the deploy live, and one still running leaves it unconfirmed in that check's words.
      expect((await deployOutcome('o/r', 10, [NAME, 'Smoke'], apiOf({ ...github, [smoke]: runs('Smoke', ...PASSED) }))).kind).toBe('live')
      expect(await deployOutcome('o/r', 10, [NAME, 'Smoke'], apiOf({ ...github, [smoke]: runs('Smoke', ...RUNNING) }))).toEqual({ kind: 'unconfirmed', why: `its check Smoke is in_progress on ${on('a')}` })
    }
  })

  test('when every listed check was skipped in a run where no check failed the merge deployed nothing, which is final', async () => {
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf({ ...mergedPr(10, 'a', SKIPPED), ...CLEAN }))).toEqual({ kind: 'skipped', why: cleanWhy('a') })
    const DOCS = 'Deploy docs'
    const two = { ...mergedPr(10, 'a', SKIPPED), [checkEndpoint('o/r', sha('a'), DOCS)]: listed(run(201, DOCS, 'skipped')), [suiteEndpoint('o/r', SUITE)]: listed(run(100, NAME, 'skipped'), run(201, DOCS, 'skipped'), run(300, 'Build', 'success')) }
    expect(await deployOutcome('o/r', 10, [NAME, DOCS], apiOf(two))).toEqual({ kind: 'skipped', why: `its checks Deploy app, Deploy docs were skipped on ${on('a')}, each in a run where no check failed` })
    // A name skipped in two runs is read in each, once.
    const asked: string[] = []
    const twice = { ...mergedPr(10, 'a', listed(run(100, NAME, 'skipped'), run(101, NAME, 'skipped', 8))), ...CLEAN, [suiteEndpoint('o/r', 8)]: listed(run(101, NAME, 'skipped', 8)) }
    expect((await deployOutcome('o/r', 10, CHECKS, apiOf(twice, asked))).kind).toBe('skipped')
    expect(asked.filter(e => e.includes('/check-suites/'))).toEqual([suiteEndpoint('o/r', SUITE), suiteEndpoint('o/r', 8)])
    // And a failed check in either run makes it a failed deploy.
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf({ ...twice, [suiteEndpoint('o/r', 8)]: listed(run(101, NAME, 'skipped', 8), run(300, 'Build', 'failure', 8)) }))).toEqual({ kind: 'failed', skipped: true, why: skippedWhy('a') })
  })

  test('a run of a name skipped where no check failed is left out, and the newest of its other runs decides', async () => {
    const name = checkEndpoint('o/r', sha('a'), NAME)
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf({ ...mergedPr(10, 'a', []), ...CLEAN, [name]: listed(run(100, NAME, 'skipped'), run(101, NAME, 'success', 8)) }))).toEqual({ kind: 'live', why: `its check Deploy app passed on ${on('a')}` })
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf({ ...mergedPr(10, 'a', []), ...CLEAN, [name]: listed(run(100, NAME, 'skipped'), run(101, NAME, null, 8)) }))).toEqual({ kind: 'unconfirmed', why: `its check Deploy app is in_progress on ${on('a')}` })
  })

  test("where the checks of a skipped check's run cannot be read the deploy is unconfirmed, never guessed either way, and never final", async () => {
    const at = T - 9 * 3_600_000
    const suite = suiteEndpoint('o/r', SUITE)
    const unread: [unknown, string][] = [
      [{ fails: 'HTTP 502' }, 'HTTP 502'],
      [{ total_count: 'many' }, "GitHub's answer could not be read"],
      // A listing cut short with no failed check in it says nothing of the checks left off.
      [{ total_count: 140, check_runs: [run(100, NAME, 'skipped'), run(300, 'Build', 'success')] }, 'GitHub did not list every check of that run'],
      [listed(run(300, 'Build', 'success')), 'GitHub did not list the skipped check among them'],
      [listed(run(100, NAME, 'skipped'), { id: 300, name: 'Build' }), "GitHub's answer could not be read"],
    ]
    for (const [answer, reason] of unread)
      expect(await deployOutcome('o/r', 10, CHECKS, apiOf(mergedAt({ ...mergedPr(10, 'a', SKIPPED), [suite]: answer }, 10, at)))).toEqual({ kind: 'unconfirmed', why: `its check Deploy app was skipped on ${on('a')}, and whether a check failed in its run could not be read (${reason})` })
    // No answer at all, and a skipped check GitHub names no run for.
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(mergedAt(mergedPr(10, 'a', SKIPPED), 10, at)))).toEqual({ kind: 'unconfirmed', why: `its check Deploy app was skipped on ${on('a')}, and whether a check failed in its run could not be read (HTTP 404: Not Found (${suite}))` })
    const bare = { total_count: 1, check_runs: [{ id: 100, name: NAME, status: 'completed', conclusion: 'skipped' }] }
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(mergedAt({ ...mergedPr(10, 'a', bare), ...CLEAN }, 10, at)))).toEqual({ kind: 'unconfirmed', why: `its check Deploy app was skipped on ${on('a')}, and whether a check failed in its run could not be read (GitHub named no run for it)` })
    // Another listed check that passed does not make it live, and one that failed is still a failed deploy.
    const smoke = checkEndpoint('o/r', sha('a'), 'Smoke')
    expect((await deployOutcome('o/r', 10, [NAME, 'Smoke'], apiOf({ ...mergedPr(10, 'a', SKIPPED), [suite]: { fails: 'HTTP 502' }, [smoke]: runs('Smoke', ...PASSED) }))).kind).toBe('unconfirmed')
    expect((await deployOutcome('o/r', 10, [NAME, 'Smoke'], apiOf({ ...mergedPr(10, 'a', SKIPPED), [suite]: { fails: 'HTTP 502' }, [smoke]: runs('Smoke', ...FAILED) }))).kind).toBe('failed')
  })

  test('a failed listed check is a failed deploy even where another listed one is running or could not be read, and so is one skipped beside a failed check', async () => {
    const smoke = checkEndpoint('o/r', sha('a'), 'Smoke')
    expect((await deployOutcome('o/r', 10, ['Smoke', NAME], apiOf({ ...mergedPr(10, 'a', FAILED), [smoke]: { fails: 'HTTP 502' } }))).kind).toBe('failed')
    expect((await deployOutcome('o/r', 10, ['Smoke', NAME], apiOf({ ...mergedPr(10, 'a', FAILED), [smoke]: runs('Smoke', ...RUNNING) }))).kind).toBe('failed')
    expect(await deployOutcome('o/r', 10, ['Smoke', NAME], apiOf({ ...mergedPr(10, 'a', SKIPPED), ...BROKEN, [smoke]: runs('Smoke', ...RUNNING) }))).toMatchObject({ kind: 'failed', skipped: true })
  })

  test('an unconfirmed reading that waiting will not change carries when GitHub says the pull request merged, and one that can still change does not', async () => {
    const at = T - 3_600_000
    const cut = { total_count: 140, check_runs: [{ id: 1, name: NAME, status: 'completed', conclusion: 'success' }] }
    for (const deploy of [[], [['completed', 'cancelled']], [['completed', 'stale']], cut])
      expect(await deployOutcome('o/r', 10, CHECKS, apiOf(mergedAt(mergedPr(10, 'a', deploy), 10, at)))).toMatchObject({ kind: 'unconfirmed', since: at })
    for (const deploy of [RUNNING, [['queued']], { fails: 'HTTP 502' }, { total_count: 'many' }])
      expect('since' in (await deployOutcome('o/r', 10, CHECKS, apiOf(mergedAt(mergedPr(10, 'a', deploy), 10, at))))).toBe(false)
    // With no time GitHub can be read to have merged it at, nothing says how long it has been.
    expect('since' in (await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', []))))).toBe(false)
    // One listed check that will not change decides, though another is still running.
    const smoke = checkEndpoint('o/r', sha('a'), 'Smoke')
    expect(await deployOutcome('o/r', 10, ['Smoke', NAME], apiOf({ ...mergedAt(mergedPr(10, 'a', []), 10, at), [smoke]: runs('Smoke', ...RUNNING) }))).toEqual({ kind: 'unconfirmed', why: `its check Deploy app has not reported on ${on('a')}`, since: at })
  })

  test('unconfirmed when GitHub could not be asked, answered something unreadable, or did not list every run of the name', async () => {
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf({}))).toEqual({ kind: 'unconfirmed', why: 'GitHub could not be asked about it (HTTP 404: Not Found (repos/o/r/pulls/10))' })
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf({ [prEndpoint('o/r', 10)]: ['not a PR'] }))).toEqual({ kind: 'unconfirmed', why: "GitHub's answer about it could not be read" })
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf({ [prEndpoint('o/r', 10)]: { merged: true, merge_commit_sha: null } }))).toEqual({ kind: 'unconfirmed', why: 'GitHub named no merge commit for it' })
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', { fails: 'HTTP 502' })))).toEqual({ kind: 'unconfirmed', why: `GitHub could not be asked about its check Deploy app on ${on('a')} (HTTP 502)` })
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', { total_count: 'many' })))).toEqual({ kind: 'unconfirmed', why: `GitHub's answer about its check Deploy app on ${on('a')} could not be read` })
    const cut = { total_count: 140, check_runs: [{ id: 1, name: NAME, status: 'completed', conclusion: 'success' }] }
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', cut)))).toEqual({ kind: 'unconfirmed', why: `GitHub did not list every run of its check Deploy app on ${on('a')}` })
  })

  test('with no check listed nothing reads as live: every check is never the fallback', async () => {
    expect(await deployOutcome('o/r', 10, [], apiOf(mergedPr(10, 'a', PASSED)))).toEqual({ kind: 'unconfirmed', why: 'no deploy check is listed for o/r, so nothing can show its deploy is live' })
  })

  test('a pull request GitHub shows unmerged deployed nothing, and the trial merge commit GitHub names for it is never read', async () => {
    const asked: string[] = []
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(openPr(10), asked))).toEqual({ kind: 'unmerged' })
    expect(asked).toEqual([prEndpoint('o/r', 10)])
  })
})

describe('the pull request that may merge past a failed deploy', () => {
  test('a revert names the pull request it reverts on a line of its own, as GitHub writes it', () => {
    expect(revertLine('o/r', 10)).toBe('Reverts o/r#10')
    // The body GitHub's Revert button wrote, under a template's heading, with its line ends.
    expect(getsPast('## Description\r\n\r\nReverts o/r#10\r\n\r\nFailed in production.', 'o/r', 10)).toBe('revert')
    expect(getsPast('Reverts O/R#10', 'o/r', 10)).toBe('revert')
    expect(getsPast('Reverts o/r#10', 'o/r', 11)).toBeUndefined()
    expect(getsPast('Reverts o/other#10', 'o/r', 10)).toBeUndefined()
    expect(getsPast('This reverts o/r#10 in part.', 'o/r', 10)).toBeUndefined()
    expect(getsPast('Reverts o/r#100', 'o/r', 10)).toBeUndefined()
  })

  test('a fix names the failure it fixes by one fixed line, alone on its line', () => {
    expect(fixLine(10)).toBe('Fixes the overnight deploy of #10')
    expect(getsPast('The migration ran twice.\n\nFixes the overnight deploy of #10\n', 'o/r', 10)).toBe('fix')
    expect(getsPast('  Fixes the overnight deploy of #10  ', 'o/r', 10)).toBe('fix')
    expect(getsPast('Fixes the overnight deploy of #10', 'o/r', 11)).toBeUndefined()
    expect(getsPast('This fixes the overnight deploy of #10, I think.', 'o/r', 10)).toBeUndefined()
    expect(getsPast('Fixes the overnight deploy of #101', 'o/r', 10)).toBeUndefined()
    expect(getsPast('', 'o/r', 10)).toBeUndefined()
  })

  test('the line counts only where a reader of the description sees it as its own line: never inside an HTML comment or a code fence', () => {
    const fix = 'Fixes the overnight deploy of #10'
    const hidden = [
      `<!-- ${fix} -->`,
      `<!--\n${fix}\n-->`,
      '<!--\nReverts o/r#10\n-->',
      `\`\`\`\n${fix}\n\`\`\``,
      `~~~text\n${fix}\n~~~`,
      '```\nReverts o/r#10\n```',
      // A longer fence holds a shorter one, and the other kind of fence closes nothing.
      `\`\`\`\`md\n\`\`\`\n${fix}\n\`\`\`\n\`\`\`\``,
      `\`\`\`\n~~~\n${fix}\n\`\`\``,
      // A comment or a fence left open hides the rest of the description.
      `<!-- template\n${fix}`,
      `Why:\n\`\`\`\n${fix}`,
      // A comment that closes and opens again on one line.
      `<!-- a --> <!--\n${fix}\n-->`,
    ]
    for (const body of hidden) expect(getsPast(body, 'o/r', 10)).toBeUndefined()
    const seen: [string, 'fix' | 'revert'][] = [
      [`<!-- Say what failed. -->\n${fix}`, 'fix'],
      [`\`\`\`\nnpm test\n\`\`\`\n${fix}`, 'fix'],
      [`${fix} <!-- the migration ran twice -->`, 'fix'],
      ['<!--\nold text\n-->\r\nReverts o/r#10\r\n', 'revert'],
      // A fence marker inside a comment opens no fence, and a comment marker inside a fence opens no comment.
      [`<!--\n\`\`\`\n-->\n${fix}`, 'fix'],
      [`\`\`\`\n<!--\n\`\`\`\n${fix}`, 'fix'],
    ]
    for (const [body, how] of seen) expect(getsPast(body, 'o/r', 10)).toBe(how)
  })
})

describe("the night's record", () => {
  test('the folder is named by the night, so a new night starts empty', () => {
    expect(deploysDirOf('/h/.claude/state/sleep', 'g1')).toBe('/h/.claude/state/sleep/deploys/g1')
    expect(deploysDirOf('/h/.claude/state/sleep', 'g 1/x')).toBe('/h/.claude/state/sleep/deploys/g_1_x')
    expect(deploysDirOf('/h/.claude/state/sleep', 'g1')).not.toBe(deploysDirOf('/h/.claude/state/sleep', 'g2'))
  })

  test('no folder yet is an empty night; each kind of record is read back as written', async () => {
    expect(await readNight(folder().store)).toEqual({ entries: [], failed: [], ended: [], held: [], past: [], through: [] })
    expect(fileOf('O/R', 14, 'past', 10)).toBe('o@r@14.past-10.json')
    // A merge held behind two deploys leaves two records, and each later let through of one merge its own.
    expect(fileOf('O/R', 12, 'held', 10)).toBe('o@r@12.held-10.json')
    expect(fileOf('o/r', 12, 'through', T + 5)).toBe(`o@r@12.through-${T + 5}.json`)
    const files = {
      ...entry(10),
      ...entry(9),
      ...failedMark(10, 'its check Deploy app is failure'),
      ...failedMark(9, skippedWhy('b'), 'o/r', { skipped: true }),
      [fileOf('o/r', 11, 'ended')]: JSON.stringify({ v: 1, repo: 'o/r', pr: 11, at: T, how: 'live', why: 'its check Deploy app passed' }),
      ...heldMark(12, 10),
      [fileOf('o/r', 14, 'past', 10)]: JSON.stringify({ v: 1, repo: 'o/r', pr: 14, at: T, session: 's2', past: 10, how: 'fix' }),
      ...throughMark(10, T + 5),
      'o@r@10.entry.json.ab12.tmp': 'half written',
    }
    expect(await readNight(folder(files).store)).toEqual({
      entries: [
        { v: 1, repo: 'o/r', pr: 10, at: LONG_AGO, session: 's1', checks: CHECKS },
        { v: 1, repo: 'o/r', pr: 9, at: LONG_AGO, session: 's1', checks: CHECKS },
      ],
      failed: [
        { v: 1, repo: 'o/r', pr: 10, at: T, why: 'its check Deploy app is failure' },
        { v: 1, repo: 'o/r', pr: 9, at: T, why: skippedWhy('b'), skipped: true },
      ],
      ended: [{ v: 1, repo: 'o/r', pr: 11, at: T, how: 'live', why: 'its check Deploy app passed' }],
      held: [{ v: 1, repo: 'o/r', pr: 12, at: T, session: 's2', past: 10 }],
      past: [{ v: 1, repo: 'o/r', pr: 14, at: T, session: 's2', past: 10, how: 'fix' }],
      through: [{ v: 1, repo: 'o/r', pr: 10, at: T + 5, session: 's9' }],
    })
  })

  test('a record that cannot be listed or read, or holds an entry that is not one, is unreadable and never an empty night', async () => {
    expect(await readNight(folder({}, { list: 'EACCES: permission denied' }).store)).toEqual({ why: 'its folder could not be listed (EACCES: permission denied)' })
    expect(await readNight(folder(entry(10), { read: 'EIO: i/o error' }).store)).toEqual({ why: `${fileOf('o/r', 10, 'entry')} could not be read (EIO: i/o error)` })
    expect(await readNight(folder({ [fileOf('o/r', 10, 'entry')]: '{"v":1,"repo":"o/r"' }).store)).toEqual({ why: `${fileOf('o/r', 10, 'entry')} is not JSON` })
    const unknown = { why: `${fileOf('o/r', 10, 'entry')} is not a record this reader knows` }
    expect(await readNight(folder(entry(10, { pr: '10' })).store)).toEqual(unknown)
    // An entry that does not say which checks are its deploy cannot be read as one that passed.
    for (const checks of [undefined, [], [''], 'Deploy app']) expect(await readNight(folder(entry(10, { checks })).store)).toEqual(unknown)
    // An entry under another pull request's name answers for neither.
    expect(await readNight(folder({ [fileOf('o/r', 11, 'entry')]: JSON.stringify({ v: 1, repo: 'o/r', pr: 10, at: T, session: 's1', checks: CHECKS }) }).store)).toEqual({ why: `${fileOf('o/r', 11, 'entry')} holds the record of another pull request` })
    const how = { [fileOf('o/r', 14, 'past', 10)]: JSON.stringify({ v: 1, repo: 'o/r', pr: 14, at: T, session: 's2', past: 10, how: 'because' }) }
    expect(await readNight(folder(how).store)).toEqual({ why: `${fileOf('o/r', 14, 'past', 10)} is not a record this reader knows` })
    // An ending is a live deploy or a merge that deployed nothing, and nothing else.
    const ended = (how: string) => ({ [fileOf('o/r', 11, 'ended')]: JSON.stringify({ v: 1, repo: 'o/r', pr: 11, at: T, how, why: 'its check Deploy app was skipped' }) })
    expect(await readNight(folder(ended('skipped')).store)).toMatchObject({ ended: [{ pr: 11, how: 'skipped', why: 'its check Deploy app was skipped' }] })
    expect(await readNight(folder(ended('failed')).store)).toEqual({ why: `${fileOf('o/r', 11, 'ended')} is not a record this reader knows` })
    // A held record and a later let through are each read only under the name that says which.
    expect(await readNight(folder({ [fileOf('o/r', 12, 'held', 9)]: Object.values(heldMark(12, 10))[0] as string }).store)).toEqual({ why: `${fileOf('o/r', 12, 'held', 9)} holds the record of another pull request` })
    expect(await readNight(folder({ [fileOf('o/r', 12, 'through', T)]: Object.values(throughMark(12, T + 1))[0] as string }).store)).toEqual({ why: `${fileOf('o/r', 12, 'through', T)} holds the record of another pull request` })
  })
})

describe('the stop after a failed or unconfirmed overnight deploy', () => {
  test('the first merge of the night is let through, and written to the record before it is, with the checks its deploy is read by', async () => {
    const f = folder()
    expect(await judgeDeployStop(ask(12), f.store, apiOf(openPr(12)))).toEqual(LET)
    expect(JSON.parse(f.files[fileOf('o/r', 12, 'entry')] as string)).toEqual({ v: 1, repo: 'o/r', pr: 12, at: T, session: 's2', checks: CHECKS })
  })

  test('a write repeated leaves one entry, the first, whoever asks again and whenever', async () => {
    const f = folder()
    const api = apiOf(openPr(12))
    await judgeDeployStop(ask(12), f.store, api)
    expect(await judgeDeployStop({ ...ask(12), session: 's3', now: T + 9 }, f.store, api)).toEqual(LET)
    // The second ask leaves the entry as it was and says beside it when it was let through again.
    expect(f.made).toEqual([fileOf('o/r', 12, 'entry'), fileOf('o/r', 12, 'through', T + 9)])
    expect(JSON.parse(f.files[fileOf('o/r', 12, 'entry')] as string)).toMatchObject({ at: T, session: 's2' })
    expect(JSON.parse(f.files[fileOf('o/r', 12, 'through', T + 9)] as string)).toEqual({ v: 1, repo: 'o/r', pr: 12, at: T + 9, session: 's3' })
  })

  test('a merge let through again long after its first ask holds another pull request for the minutes after that, until GitHub shows it merged', async () => {
    const f = folder()
    const api = apiOf({ ...openPr(12), ...openPr(13) })
    await judgeDeployStop(ask(12), f.store, api)
    // Its last ask before the merge, an hour on: the merge may land any moment from now.
    const again = T + 3_600_000
    expect(await judgeDeployStop({ ...ask(12), now: again }, f.store, api)).toEqual(LET)
    const s = refused(await judgeDeployStop({ ...ask(13), now: again + 1_000 }, f.store, api))
    expect(s).toMatchObject({ cause: 'unconfirmed', again: true, blocker: 12 })
    expect(s.why).toBe(`PR #12 was let through there moments ago, at ${etWhen(again)}, and GitHub does not show it merged yet, so its deploy cannot be read`)
    expect(refused(await judgeDeployStop({ ...ask(13), now: again + RECENT_MS - 1 }, f.store, api)).blocker).toBe(12)
    expect(await judgeDeployStop({ ...ask(13), now: again + RECENT_MS }, f.store, api)).toMatchObject({ letThrough: true })
  })

  test('two merges let through again at the same moment, long after their first asks, are each refused and may be sent again', async () => {
    // Both asked again before either wrote, so neither saw the other on its first reading.
    const f = folder({ ...entry(12), ...entry(13) }, {}, throughMark(13, T))
    const s = refused(await judgeDeployStop(ask(12), f.store, apiOf({ ...openPr(12), ...openPr(13) })))
    expect(s).toMatchObject({ cause: 'unconfirmed', again: true, blocker: 13 })
    expect(s.why).toBe('PR #13 was let through there at the same moment, so its deploy cannot be read yet')
  })

  test('an earlier deploy that is live holds nothing, and is kept as live so GitHub is not asked about it again', async () => {
    const f = folder(entry(10))
    expect(await judgeDeployStop(ask(12), f.store, apiOf({ ...mergedPr(10, 'a', PASSED), ...openPr(12) }))).toEqual(LET)
    expect(JSON.parse(f.files[fileOf('o/r', 10, 'ended')] as string)).toEqual({ v: 1, repo: 'o/r', pr: 10, at: T, how: 'live', why: `its check Deploy app passed on ${on('a')}` })
    const asked: string[] = []
    expect(await judgeDeployStop({ ...ask(13), now: T + RECENT_MS }, f.store, apiOf({ ...mergedPr(10, 'a', FAILED), ...openPr(12), ...openPr(13) }, asked))).toEqual(LET)
    expect(asked.filter(e => e.includes('/pulls/10') || e.includes('/check-runs'))).toEqual([])
  })

  test('an earlier merge whose every deploy check was skipped where no check failed deployed nothing, holds nothing, and is kept as that', async () => {
    const f = folder(entry(10))
    expect(await judgeDeployStop(ask(12), f.store, apiOf({ ...mergedPr(10, 'a', SKIPPED), ...CLEAN, ...openPr(12) }))).toEqual(LET)
    expect(JSON.parse(f.files[fileOf('o/r', 10, 'ended')] as string)).toEqual({ v: 1, repo: 'o/r', pr: 10, at: T, how: 'skipped', why: cleanWhy('a') })
    expect(fileOf('o/r', 10, 'failed') in f.files).toBe(false)
    // Final: the next merge asks GitHub nothing about it.
    const asked: string[] = []
    expect(await judgeDeployStop({ ...ask(13), now: T + RECENT_MS }, f.store, apiOf({ ...openPr(12), ...openPr(13) }, asked))).toEqual(LET)
    expect(asked.filter(e => e.includes('/pulls/10') || e.includes(sha('a')) || e.includes('/check-suites/'))).toEqual([])
  })

  test('an earlier deploy with a run still going, or skipped in a run not yet ended, holds the next merge and is not kept as ended, so the failure that follows is read', async () => {
    const name = checkEndpoint('o/r', sha('a'), NAME)
    const twoRuns = (older: string | null) => ({ ...mergedPr(10, 'a', []), [name]: listed(run(100, NAME, older), run(101, NAME, 'success', 8)), ...openPr(12) })
    const f = folder(entry(10))
    const held = refused(await judgeDeployStop(ask(12), f.store, apiOf(twoRuns(null))))
    expect(held).toMatchObject({ cause: 'unconfirmed', again: true, blocker: 10 })
    expect(held.why).toBe(`the deploy of PR #10, merged there earlier tonight, is still unconfirmed (its check Deploy app is in_progress on ${on('a')})`)
    expect(fileOf('o/r', 10, 'ended') in f.files).toBe(false)
    expect(refused(await judgeDeployStop(ask(12), f.store, apiOf(twoRuns('failure'))))).toMatchObject({ cause: 'failed', again: false, blocker: 10 })
    const g = folder(entry(10))
    const going = { ...mergedPr(10, 'a', SKIPPED), [suiteEndpoint('o/r', SUITE)]: itsRun(run(300, 'Build', null)), ...openPr(12) }
    expect(refused(await judgeDeployStop(ask(12), g.store, apiOf(going)))).toMatchObject({ cause: 'unconfirmed', again: true, blocker: 10 })
    expect(fileOf('o/r', 10, 'ended') in g.files).toBe(false)
    expect(refused(await judgeDeployStop(ask(12), g.store, apiOf({ ...going, ...BROKEN })))).toMatchObject({ cause: 'failed', again: false, blocker: 10 })
  })

  test('an earlier merge with one deploy check passed and another skipped where no check failed is live and holds nothing', async () => {
    const DOCS = 'Deploy docs'
    const f = folder(entry(10, { checks: [NAME, DOCS] }))
    const github = { ...mergedPr(10, 'a', PASSED), [checkEndpoint('o/r', sha('a'), DOCS)]: listed(run(201, DOCS, 'skipped')), [suiteEndpoint('o/r', SUITE)]: listed(run(100, NAME, 'success'), run(201, DOCS, 'skipped')), ...openPr(12) }
    expect(await judgeDeployStop({ ...ask(12), checks: [NAME, DOCS] }, f.store, apiOf(github))).toEqual(LET)
    expect(JSON.parse(f.files[fileOf('o/r', 10, 'ended')] as string)).toMatchObject({ how: 'live' })
  })

  test("an earlier merge whose skipped check's run cannot be read holds the next merge as one to send again, however long ago it merged", async () => {
    const merged = T - 9 * 3_600_000
    const f = folder(entry(10, { at: merged - 60_000 }))
    const s = refused(await judgeDeployStop(ask(12), f.store, apiOf({ ...mergedAt(mergedPr(10, 'a', SKIPPED), 10, merged), [suiteEndpoint('o/r', SUITE)]: { fails: 'HTTP 502' }, ...openPr(12) })))
    expect(s).toMatchObject({ cause: 'unconfirmed', again: true, blocker: 10 })
    expect(Object.keys(f.files)).toEqual([fileOf('o/r', 10, 'entry')])
  })

  test('an earlier merge whose deploy check was skipped in a run where a check failed stops the night as a failed deploy, in words that say what was read, with the same way past it', async () => {
    const f = folder(entry(10))
    const s = refused(await judgeDeployStop(ask(12), f.store, apiOf({ ...mergedPr(10, 'a', SKIPPED), ...BROKEN, ...openPr(12) })))
    expect(s).toMatchObject({ cause: 'failed', again: false, blocker: 10 })
    const why = `the deploy of PR #10, merged there earlier tonight, did not run (${skippedWhy('a')}), which is read as a failed deploy, so nothing more merges in o/r tonight except a pull request that reverts #10 or fixes it`
    expect(s.why).toBe(why)
    expect(s.why).not.toContain('tonight, failed')
    expect(s.next).toBe(`${PAST_SAID(10)} Any other pull request stays open: write a note for the morning report saying what is waiting and why, and carry on with other work.`)
    // Kept as a failure that says it was a skip, and never as an ending.
    expect(JSON.parse(f.files[fileOf('o/r', 10, 'failed')] as string)).toEqual({ v: 1, repo: 'o/r', pr: 10, at: T, why: skippedWhy('a'), skipped: true })
    expect(fileOf('o/r', 10, 'ended') in f.files).toBe(false)
    expect(fileOf('o/r', 12, 'entry') in f.files).toBe(false)
    // It holds for the rest of the night from the record, in the same words, whatever GitHub shows later.
    const asked: string[] = []
    expect(refused(await judgeDeployStop(ask(13), f.store, apiOf({ ...mergedPr(10, 'a', PASSED), ...openPr(13) }, asked))).why).toBe(why)
    expect(asked).toEqual([prEndpoint('o/r', 13)])
    expect(await judgeDeployStop(ask(14), f.store, apiOf({ ...landed(mergedPr(10, 'a', PASSED), 10), ...openPr(14, 'Reverts o/r#10') }))).toEqual({ letThrough: true, recorded: true, past: [{ pr: 10, how: 'revert' }] })
  })

  test('a live reading that cannot be kept still lets the merge through: it is only read again next time', async () => {
    const files: Record<string, string> = { ...entry(10) }
    const f = folder(files)
    const create = f.store.create
    f.store.create = async (name, text) => {
      if (name === fileOf('o/r', 10, 'ended')) throw new Error('EIO: i/o error')
      return create(name, text)
    }
    expect(await judgeDeployStop(ask(12), f.store, apiOf({ ...mergedPr(10, 'a', PASSED), ...openPr(12) }))).toEqual(LET)
  })

  test('an earlier pull request let through long ago that GitHub shows unmerged deployed nothing and holds nothing', async () => {
    const f = folder(entry(10))
    expect(await judgeDeployStop(ask(12), f.store, apiOf({ ...openPr(10), ...openPr(12) }))).toEqual(LET)
    expect(fileOf('o/r', 10, 'ended') in f.files).toBe(false)
  })

  test('another pull request let through in the last few minutes that GitHub does not show merged yet holds the merge, until the clock says the minutes have passed', async () => {
    const f = folder(entry(10, { at: T - 60_000 }))
    const github = { ...openPr(10), ...openPr(12) }
    const s = refused(await judgeDeployStop(ask(12), f.store, apiOf(github)))
    expect(s).toMatchObject({ cause: 'unconfirmed', again: true, blocker: 10 })
    expect(s.why).toBe(`PR #10 was let through there moments ago, at ${etWhen(T - 60_000)}, and GitHub does not show it merged yet, so its deploy cannot be read`)
    expect(s.next).toBe('This refusal is not final: send the same command again in a few minutes.')
    expect(fileOf('o/r', 12, 'entry') in f.files).toBe(false)
    // A body that names it gets nothing past it: there is no deploy yet to revert or fix.
    expect(refused(await judgeDeployStop(ask(12), f.store, apiOf({ ...openPr(10), ...openPr(12, 'Fixes the overnight deploy of #10') }))).cause).toBe('unconfirmed')
    expect(refused(await judgeDeployStop({ ...ask(12), now: T - 60_000 + RECENT_MS - 1 }, f.store, apiOf(github))).cause).toBe('unconfirmed')
    expect(await judgeDeployStop({ ...ask(12), now: T - 60_000 + RECENT_MS }, f.store, apiOf(github))).toMatchObject({ letThrough: true })
  })

  test('a merge written to the record at the same moment as another there is refused, and may be sent again', async () => {
    // Both asked before either wrote, so neither saw the other on its first reading.
    const f = folder({}, {}, entry(13, { at: T, session: 's9' }))
    const s = refused(await judgeDeployStop(ask(12), f.store, apiOf({ ...openPr(12), ...openPr(13) })))
    expect(s).toMatchObject({ cause: 'unconfirmed', again: true, blocker: 13 })
    expect(s.why).toBe('PR #13 was let through there at the same moment, so its deploy cannot be read yet')
    expect(s.next).toBe('This refusal is not final: send the same command again in a few minutes.')
  })

  test('while an earlier deploy is unconfirmed the merge is refused, in words that name it and say the same command may be sent again', async () => {
    const f = folder(entry(10))
    const s = refused(await judgeDeployStop(ask(12), f.store, apiOf({ ...mergedPr(10, 'a', RUNNING), ...openPr(12) })))
    expect(s).toMatchObject({ cause: 'unconfirmed', again: true, blocker: 10 })
    expect(s.why).toBe(`the deploy of PR #10, merged there earlier tonight, is still unconfirmed (its check Deploy app is in_progress on ${on('a')})`)
    expect(s.next).toBe(
      'This refusal is not final: send the same command again once that deploy has finished. A pull request opened after #10 merged that reverts it or fixes it says so in its body, on a line of its own, and may merge now: "Reverts o/r#10", as GitHub\'s Revert button writes it, or "Fixes the overnight deploy of #10".',
    )
    // Nothing was let through, so nothing was written.
    expect(Object.keys(f.files)).toEqual([fileOf('o/r', 10, 'entry')])
    // Once it has finished, the same ask is let through.
    expect((await judgeDeployStop(ask(12), f.store, apiOf({ ...mergedPr(10, 'a', PASSED), ...openPr(12) }))).letThrough).toBe(true)
  })

  test('a failed deploy refuses the next merge in that repository, in its own words, and the held merge is kept for the morning', async () => {
    const f = folder(entry(10))
    const s = refused(await judgeDeployStop(ask(12), f.store, apiOf({ ...mergedPr(10, 'a', FAILED), ...openPr(12) })))
    expect(s).toMatchObject({ cause: 'failed', again: false, blocker: 10 })
    expect(s.why).toBe(`the deploy of PR #10, merged there earlier tonight, failed (its check Deploy app is failure on ${on('a')}), so nothing more merges in o/r tonight except a pull request that reverts #10 or fixes it`)
    expect(s.next).toBe(
      'A pull request opened after #10 merged that reverts it or fixes it says so in its body, on a line of its own, and may merge now: "Reverts o/r#10", as GitHub\'s Revert button writes it, or "Fixes the overnight deploy of #10". Any other pull request stays open: write a note for the morning report saying what is waiting and why, and carry on with other work.',
    )
    expect(fileOf('o/r', 12, 'entry') in f.files).toBe(false)
    expect(JSON.parse(f.files[fileOf('o/r', 10, 'failed')] as string)).toEqual({ v: 1, repo: 'o/r', pr: 10, at: T, why: `its check Deploy app is failure on ${on('a')}` })
    expect(JSON.parse(f.files[fileOf('o/r', 12, 'held', 10)] as string)).toEqual({ v: 1, repo: 'o/r', pr: 12, at: T, session: 's2', past: 10 })
  })

  test('an unconfirmed deploy that waiting will not change is refused as one to send again until three hours after its merge, and from then finally, kept for the morning', async () => {
    expect(STALLED_MS).toBe(180 * 60_000)
    const merged = T - STALLED_MS
    const cut = { total_count: 140, check_runs: [{ id: 1, name: NAME, status: 'completed', conclusion: 'success' }] }
    const whys: [unknown, string][] = [
      [[], `its check Deploy app has not reported on ${on('a')}`],
      [[['completed', 'cancelled']], `its check Deploy app was canceled on ${on('a')}, so nothing shows the deploy is live`],
      [cut, `GitHub did not list every run of its check Deploy app on ${on('a')}`],
    ]
    for (const [deploy, why] of whys) {
      const f = folder(entry(10, { at: merged - 60_000 }))
      const github = { ...mergedAt(mergedPr(10, 'a', deploy), 10, merged), ...openPr(12) }
      // One ms short of the time, the session is still told to send it again, and nothing is kept.
      const early = refused(await judgeDeployStop({ ...ask(12), now: T - 1 }, f.store, apiOf(github)))
      expect(early).toMatchObject({ cause: 'unconfirmed', again: true, blocker: 10 })
      expect(early.next).toBe(`This refusal is not final: send the same command again once that deploy has finished. ${PAST_SAID(10)}`)
      expect(Object.keys(f.files)).toEqual([fileOf('o/r', 10, 'entry')])
      const s = refused(await judgeDeployStop(ask(12), f.store, apiOf(github)))
      expect(s).toMatchObject({ cause: 'unconfirmed', again: false, blocker: 10 })
      expect(s.why).toBe(`the deploy of PR #10 is still unconfirmed 3 hours or more after it merged there at ${etWhen(merged)} (${why}), which waiting will not change`)
      expect(s.next).toBe(`This refusal is final for tonight: leave the green PR open and write a note for the morning report saying what is waiting and why, and carry on with other work. ${PAST_SAID(10)}`)
      expect(JSON.parse(f.files[fileOf('o/r', 12, 'held', 10)] as string)).toEqual({ v: 1, repo: 'o/r', pr: 12, at: T, session: 's2', past: 10 })
      expect(fileOf('o/r', 12, 'entry') in f.files).toBe(false)
      // A pull request that names it as reverted or fixed still passes, as before the time.
      expect(await judgeDeployStop(ask(14), f.store, apiOf({ ...github, ...openPr(14, 'Fixes the overnight deploy of #10') }))).toMatchObject({ letThrough: true, past: [{ pr: 10, how: 'fix' }] })
    }
  })

  test('a deploy still running is one to send again for however long it runs, and so is one GitHub could not be asked about', async () => {
    const merged = T - 8 * 3_600_000
    for (const deploy of [RUNNING, { fails: 'HTTP 502' }]) {
      const f = folder(entry(10, { at: merged - 60_000 }))
      const s = refused(await judgeDeployStop(ask(12), f.store, apiOf({ ...mergedAt(mergedPr(10, 'a', deploy), 10, merged), ...openPr(12) })))
      expect(s).toMatchObject({ cause: 'unconfirmed', again: true, blocker: 10 })
      expect(Object.keys(f.files)).toEqual([fileOf('o/r', 10, 'entry')])
    }
  })

  test('a merge held after a failed deploy and then let through as a fix of it is no longer held', async () => {
    const f = folder(entry(10))
    const failed = landed(mergedPr(10, 'a', FAILED), 10)
    refused(await judgeDeployStop(ask(12), f.store, apiOf({ ...failed, ...openPr(12) })))
    const row = `o/r: the deploy of PR #10, let through at ${etWhen(LONG_AGO)}, failed (its check Deploy app is failure on ${on('a')}).`
    expect((await nightReport(f.store, null))[0]?.text).toBe(`${row} Held after it: PR #12.`)
    // The session adds the line the refusal quoted and sends the same merge again.
    expect(await judgeDeployStop({ ...ask(12), now: T + 60_000 }, f.store, apiOf({ ...failed, ...openPr(12, 'Fixes the overnight deploy of #10') }))).toMatchObject({ letThrough: true })
    expect((await nightReport(f.store, null))[0]?.text).toBe(`${row} Let past it: PR #12 as a fix.`)
  })

  test('a merge let through and then held at its last ask is still held, and a line added to it then gets it no further: it was open before that deploy', async () => {
    const f = folder()
    const open = { ...openPr(12), ...openPr(13) }
    await judgeDeployStop(ask(12), f.store, apiOf(open))
    await judgeDeployStop({ ...ask(13), now: T + RECENT_MS }, f.store, apiOf(open))
    // PR 12 merged and its deploy failed before PR 13's run asked again.
    const failed = { ...mergedAt(mergedPr(12, 'c', FAILED), 12, T + RECENT_MS + 30_000), ...openPr(13) }
    expect(refused(await judgeDeployStop({ ...ask(13), now: T + 2 * RECENT_MS }, f.store, apiOf(failed))).cause).toBe('failed')
    expect((await nightReport(f.store, null))[0]?.text).toContain(' Held after it: PR #13.')
    const s = refused(await judgeDeployStop({ ...ask(13), now: T + 3 * RECENT_MS }, f.store, apiOf({ ...failed, ...openPr(13, 'Reverts o/r#12') })))
    expect(s).toMatchObject({ cause: 'failed', again: false, blocker: 12 })
    const text = (await nightReport(f.store, null))[0]?.text
    expect(text).toContain(' Held after it: PR #13.')
    expect(text).not.toContain('Let past it')
  })

  test('a merge held behind a failed deploy that the record shows let through later is no longer held', async () => {
    const held = { ...entry(10), ...failedMark(10, 'its check Deploy app is failure'), ...entry(13, { at: T }), ...heldMark(13, 10, { at: T + RECENT_MS }) }
    expect((await nightReport(folder(held).store, null))[0]?.text).toContain(' Held after it: PR #13.')
    expect((await nightReport(folder({ ...held, ...throughMark(13, T + 2 * RECENT_MS) }).store, null))[0]?.text).not.toContain('Held after it')
  })

  test('once a deploy has failed the stop holds for the rest of the night, whatever GitHub shows later', async () => {
    const f = folder(entry(10))
    await judgeDeployStop(ask(12), f.store, apiOf({ ...mergedPr(10, 'a', FAILED), ...openPr(12) }))
    // The failed check was run again and passed, and GitHub is not even asked about it now.
    const asked: string[] = []
    const later = refused(await judgeDeployStop(ask(13), f.store, apiOf({ ...mergedPr(10, 'a', PASSED), ...openPr(13) }, asked)))
    expect(later).toMatchObject({ cause: 'failed', again: false, blocker: 10 })
    expect(asked).toEqual([prEndpoint('o/r', 13)])
  })

  test('a failed deploy holds a merge asked for under another spelling of the repository', async () => {
    const f = folder({ ...entry(10), ...failedMark(10, 'its check Deploy app is failure') })
    expect(refused(await judgeDeployStop(ask(12, 'O/R'), f.store, apiOf(openPr(12, '', 'O/R')))).blocker).toBe(10)
    // And one read as failed now, under that spelling, is kept under the one name its file has.
    const g = folder(entry(10))
    expect(refused(await judgeDeployStop(ask(12, 'O/R'), g.store, apiOf({ ...mergedPr(10, 'a', FAILED, 'O/R'), ...openPr(12, '', 'O/R') }))).cause).toBe('failed')
    expect(fileOf('o/r', 10, 'failed') in g.files).toBe(true)
  })

  test('past a failed deploy, a revert of that pull request or one naming it as the failure it fixes is let through, and the record says which deploy it named and how', async () => {
    const f = folder(entry(10))
    const failed = landed(mergedPr(10, 'a', FAILED), 10)
    expect(await judgeDeployStop(ask(14), f.store, apiOf({ ...failed, ...openPr(14, 'Reverts o/r#10\r\n') }))).toEqual({ letThrough: true, recorded: true, past: [{ pr: 10, how: 'revert' }] })
    expect(JSON.parse(f.files[fileOf('o/r', 14, 'past', 10)] as string)).toEqual({ v: 1, repo: 'o/r', pr: 14, at: T, session: 's2', past: 10, how: 'revert' })
    // It is itself a merge whose deploy is then read like any other.
    expect(JSON.parse(f.files[fileOf('o/r', 14, 'entry')] as string)).toMatchObject({ pr: 14, checks: CHECKS })
    // The second asks once the first is no longer one let through moments ago.
    const later = { ...ask(15), now: T + RECENT_MS }
    const waiting = { ...failed, ...openPr(14), ...openPr(15, 'One guard was missing.\n\nFixes the overnight deploy of #10') }
    expect(await judgeDeployStop(later, f.store, apiOf(waiting))).toMatchObject({ letThrough: true, past: [{ pr: 10, how: 'fix' }] })
    expect(JSON.parse(f.files[fileOf('o/r', 15, 'past', 10)] as string)).toMatchObject({ pr: 15, past: 10, how: 'fix' })
    // One that reverts or fixes some other pull request is held like any other.
    expect(refused(await judgeDeployStop({ ...ask(16), now: T + 2 * RECENT_MS }, f.store, apiOf({ ...waiting, ...openPr(15), ...openPr(16, 'Reverts o/r#9\nFixes the overnight deploy of #11') }))).cause).toBe('failed')
  })

  test('a merge that cannot be recorded as let past a failed deploy is not let through', async () => {
    const f = folder(entry(10))
    const create = f.store.create
    f.store.create = async (name, text) => {
      if (name === fileOf('o/r', 14, 'past', 10)) throw new Error('ENOSPC: no space left on device')
      return create(name, text)
    }
    const s = refused(await judgeDeployStop(ask(14), f.store, apiOf({ ...landed(mergedPr(10, 'a', FAILED), 10), ...openPr(14, 'Reverts o/r#10') })))
    expect(s).toMatchObject({ cause: 'record', again: false })
    expect(fileOf('o/r', 14, 'entry') in f.files).toBe(false)
  })

  test('past an unconfirmed deploy, a revert or a fix naming it is let through too', async () => {
    const f = folder(entry(10))
    expect(await judgeDeployStop(ask(14), f.store, apiOf({ ...landed(mergedPr(10, 'a', RUNNING), 10), ...openPr(14, 'Fixes the overnight deploy of #10') }))).toEqual({ letThrough: true, recorded: true, past: [{ pr: 10, how: 'fix' }] })
  })

  describe('a revert or a fix is proven by its line and by GitHub showing it opened after the merge it names', () => {
    const FIX = 'Fixes the overnight deploy of #10'
    const failed = landed(mergedPr(10, 'a', FAILED), 10)
    const base = `the deploy of PR #10, merged there earlier tonight, failed (its check Deploy app is failure on ${on('a')}), so nothing more merges in o/r tonight except a pull request that reverts #10 or fixes it`
    const notAfter = (how: string, opened: number, merged = LANDED) =>
      `, and PR #14 does not get past it: its description says it ${how} #10, but GitHub shows it was opened at ${etWhen(opened)} and #10 merged at ${etWhen(merged)}, so it was not opened after the deploy it says it ${how}`

    test('the line on a pull request opened after the failed merge lets it through, down to the instant after', async () => {
      const f = folder(entry(10))
      const asked: string[] = []
      expect(await judgeDeployStop(ask(14), f.store, apiOf({ ...failed, ...openPr(14, FIX, 'o/r', LANDED + 1000) }, asked))).toEqual({ letThrough: true, recorded: true, past: [{ pr: 10, how: 'fix' }] })
      // The time of the merge it names is asked of GitHub, after its deploy was read.
      expect(asked.filter(a => a === prEndpoint('o/r', 10))).toHaveLength(2)
    })

    test('the line on a pull request opened before the failed merge is refused for the night, in words that say it was not opened after the deploy it says it fixes', async () => {
      const f = folder(entry(10))
      const s = refused(await judgeDeployStop(ask(14), f.store, apiOf({ ...failed, ...openPr(14, FIX, 'o/r', LANDED - 3_600_000) })))
      expect(s).toMatchObject({ cause: 'failed', again: false, blocker: 10 })
      expect(s.why).toBe(`${base}${notAfter('fixes', LANDED - 3_600_000)}`)
      expect(s.next).toBe(`${PAST_SAID(10)} Any other pull request stays open: write a note for the morning report saying what is waiting and why, and carry on with other work.`)
      // Held for the morning like any other merge, and never written as one let past.
      expect(fileOf('o/r', 14, 'held', 10) in f.files).toBe(true)
      expect(fileOf('o/r', 14, 'past', 10) in f.files).toBe(false)
      expect(fileOf('o/r', 14, 'entry') in f.files).toBe(false)
      // A revert says the same of itself, and the instant of the merge is not after it.
      const g = folder(entry(10))
      expect(refused(await judgeDeployStop(ask(15), g.store, apiOf({ ...failed, ...openPr(15, 'Reverts o/r#10', 'o/r', LANDED) }))).why).toBe(`${base}${notAfter('reverts', LANDED).replace('PR #14', 'PR #15')}`)
    })

    test('a pull request opened after the failed merge that carries no line is refused', async () => {
      const f = folder(entry(10))
      const s = refused(await judgeDeployStop(ask(14), f.store, apiOf({ ...failed, ...openPr(14, 'It mentions Fixes the overnight deploy of #10 in passing.', 'o/r', T - 1000) })))
      expect(s).toMatchObject({ cause: 'failed', again: false, blocker: 10 })
      expect(s.why).toBe(base)
    })

    test('a time written in the description proves nothing: only the one GitHub gives is read', async () => {
      const f = folder(entry(10))
      const body = `${FIX}\ncreated_at: ${new Date(T).toISOString()}\nOpened after #10 merged.`
      expect(refused(await judgeDeployStop(ask(14), f.store, apiOf({ ...failed, ...openPr(14, body, 'o/r', LANDED - 1000) }))).cause).toBe('failed')
    })

    test('when GitHub does not say when the pull request was opened it is refused as one to send again, and nothing is kept', async () => {
      for (const opened of [null, 'soon', ''] as const) {
        const f = folder(entry(10))
        const s = refused(await judgeDeployStop(ask(14), f.store, apiOf({ ...failed, ...openPr(14, FIX, 'o/r', opened) })))
        expect(s).toMatchObject({ cause: 'unread', again: true, blocker: 10 })
        expect(s.why).toBe("PR #14 says it fixes the deploy of PR #10, but when PR #14 was opened could not be read from GitHub (its answer gives no time it was opened at), so that it was opened after that deploy is not proven")
        expect(s.next).toBe('This refusal is not final: send the same command again once GitHub shows that time.')
        expect(Object.keys(f.files).filter(n => n.includes('@14.'))).toEqual([])
      }
    })

    test('when GitHub does not say when the named merge landed it is refused as one to send again, and nothing is kept', async () => {
      // The failure is on record, so GitHub is asked about the named merge only for its time.
      const f = folder({ ...entry(10), ...failedMark(10, 'its check Deploy app is failure') })
      const down = refused(await judgeDeployStop(ask(14), f.store, apiOf({ [prEndpoint('o/r', 10)]: { fails: 'HTTP 502: Bad Gateway' }, ...openPr(14, FIX) })))
      expect(down).toMatchObject({ cause: 'unread', again: true, blocker: 10 })
      expect(down.why).toBe('PR #14 says it fixes the deploy of PR #10, but when PR #10 merged could not be read from GitHub (HTTP 502: Bad Gateway), so that it was opened after that deploy is not proven')
      expect(down.next).toBe('This refusal is not final: send the same command again once GitHub shows that time.')
      const bare = refused(await judgeDeployStop(ask(14), f.store, apiOf({ ...mergedPr(10, 'a', FAILED), ...openPr(14, 'Reverts o/r#10') })))
      expect(bare).toMatchObject({ cause: 'unread', again: true, blocker: 10 })
      expect(bare.why).toBe('PR #14 says it reverts the deploy of PR #10, but when PR #10 merged could not be read from GitHub (its answer gives no time it merged at), so that it was opened after that deploy is not proven')
      expect(Object.keys(f.files).filter(n => n.includes('@14.'))).toEqual([])
    })

    test('past an unconfirmed deploy the same proof is asked: opened before its merge, the line gets nothing past it and the merge may still be sent again', async () => {
      const f = folder(entry(10))
      const running = landed(mergedPr(10, 'a', RUNNING), 10)
      const s = refused(await judgeDeployStop(ask(14), f.store, apiOf({ ...running, ...openPr(14, FIX, 'o/r', LANDED - 1000) })))
      expect(s).toMatchObject({ cause: 'unconfirmed', again: true, blocker: 10 })
      expect(s.why).toBe(`the deploy of PR #10, merged there earlier tonight, is still unconfirmed (its check Deploy app is in_progress on ${on('a')})${notAfter('fixes', LANDED - 1000)}`)
      expect(Object.keys(f.files).filter(n => n.includes('@14.'))).toEqual([])
    })
  })

  test('with two deploys in the way, a pull request gets past only by naming each, and the failed one is said first', async () => {
    const f = folder({ ...entry(10, { at: LONG_AGO - 30_000 }), ...entry(11) })
    const github = { ...landed(mergedPr(10, 'a', RUNNING), 10), ...landed(mergedPr(11, 'b', FAILED), 11) }
    expect(refused(await judgeDeployStop(ask(14), f.store, apiOf({ ...github, ...openPr(14) }))).blocker).toBe(11)
    expect(refused(await judgeDeployStop(ask(14), f.store, apiOf({ ...github, ...openPr(14, 'Fixes the overnight deploy of #11') })))).toMatchObject({ cause: 'unconfirmed', blocker: 10, again: true })
    expect(await judgeDeployStop(ask(14), f.store, apiOf({ ...github, ...openPr(14, 'Reverts o/r#11\nFixes the overnight deploy of #10') }))).toEqual({
      letThrough: true,
      recorded: true,
      past: [{ pr: 11, how: 'revert' }, { pr: 10, how: 'fix' }],
    })
  })

  test('a pull request is never held by its own entry, written moments ago, so the last ask before its merge passes after the first', async () => {
    const f = folder()
    const api = apiOf(openPr(12))
    await judgeDeployStop(ask(12), f.store, api)
    // Its own entry is one let through moments ago that GitHub shows unmerged: for any other pull
    // request that holds a merge.
    expect(await judgeDeployStop({ ...ask(12), now: T + 1_000 }, f.store, api)).toEqual(LET)
    expect(refused(await judgeDeployStop({ ...ask(13), now: T + 1_000 }, f.store, apiOf({ ...openPr(12), ...openPr(13) }))).blocker).toBe(12)
  })

  test('a deploy that failed while a run was waiting refuses that run at its last ask', async () => {
    const f = folder()
    // Two runs are let through, minutes apart, while nothing has deployed.
    await judgeDeployStop(ask(12), f.store, apiOf({ ...openPr(12), ...openPr(13) }))
    await judgeDeployStop({ ...ask(13), now: T + RECENT_MS }, f.store, apiOf({ ...openPr(12), ...openPr(13) }))
    // The first merged and its deploy failed before the second asked again.
    expect(refused(await judgeDeployStop({ ...ask(13), now: T + 2 * RECENT_MS }, f.store, apiOf({ ...mergedPr(12, 'c', FAILED), ...openPr(13) })))).toMatchObject({ cause: 'failed', blocker: 12 })
  })

  test("another repository's failed deploy holds nothing here", async () => {
    const f = folder(entry(10, {}, 'o/other'))
    expect((await judgeDeployStop(ask(12), f.store, apiOf({ ...mergedPr(10, 'a', FAILED, 'o/other'), ...openPr(12) }))).letThrough).toBe(true)
    expect(Object.keys(f.files).sort()).toEqual([fileOf('o/other', 10, 'entry'), fileOf('o/r', 12, 'entry')].sort())
  })

  test('a merge asked about with no deploy check listed is refused: every check is never the fallback', async () => {
    const s = refused(await judgeDeployStop({ ...ask(12), checks: [] }, folder().store, apiOf(openPr(12))))
    expect(s).toMatchObject({ cause: 'record', again: false })
    expect(s.why).toBe('no deploy check is listed for o/r, so how a deploy there ended could not be read')
  })

  test('a record that cannot be read refuses the merge and says why, never reading as an empty night', async () => {
    const s = refused(await judgeDeployStop(ask(12), folder({}, { list: 'EACCES: permission denied' }).store, apiOf(openPr(12))))
    expect(s).toMatchObject({ cause: 'record', again: false })
    expect(s.why).toBe("the record of tonight's deploys could not be read (its folder could not be listed (EACCES: permission denied)), so whether an earlier deploy in o/r failed is not known")
  })

  test('a record that cannot be written refuses the merge, so nothing is let through unrecorded', async () => {
    const s = refused(await judgeDeployStop(ask(12), folder({}, { create: 'ENOSPC: no space left on device' }).store, apiOf(openPr(12))))
    expect(s).toMatchObject({ cause: 'record', again: false })
    expect(s.why).toBe("this merge could not be written to the record of tonight's deploys (ENOSPC: no space left on device), so it was not let through")
  })

  describe('a record that cannot be read or written stops only its own repository', () => {
    const BAD = fileOf('o/a', 10, 'entry')
    const unread = (why: string) => `the record of tonight's deploys could not be read (${why}), so whether an earlier deploy in o/a failed is not known`
    // Repository o/b beside it: one merge let through earlier, whose deploy passed.
    const beside = { ...entry(20, {}, 'o/b') }
    const github = { ...mergedPr(20, 'b', PASSED, 'o/b'), ...openPr(21, '', 'o/b') }

    test("one repository's record that cannot be read refuses its merges, a named fix among them, and another repository is judged from its own", async () => {
      const bad: [string, string, string][] = [
        [BAD, '{', `${BAD} is not JSON`],
        [fileOf('o/a', 10, 'failed'), '{"v":1}', `${fileOf('o/a', 10, 'failed')} is not a record this reader knows`],
        [fileOf('o/a', 11, 'held', 10), Object.values(entry(11, {}, 'o/b'))[0] as string, `${fileOf('o/a', 11, 'held', 10)} is not a record this reader knows`],
        // A name spelled in another case is still that repository's, never one passed over.
        ['O@A@10.entry.json', Object.values(entry(10, {}, 'o/a'))[0] as string, 'O@A@10.entry.json holds the record of another pull request'],
      ]
      for (const [name, text, why] of bad) {
        const f = folder({ [name]: text, ...beside })
        const asked: string[] = []
        const plain = refused(await judgeDeployStop(ask(12, 'o/a'), f.store, apiOf(openPr(12, '', 'o/a'), asked)))
        expect(plain).toMatchObject({ cause: 'record', again: false })
        expect(plain.why).toBe(unread(why))
        const fix = refused(await judgeDeployStop(ask(13, 'o/a'), f.store, apiOf(openPr(13, 'Fixes the overnight deploy of #10', 'o/a'), asked)))
        expect(fix).toMatchObject({ cause: 'record', again: false })
        expect(fix.why).toBe(unread(why))
        expect(asked).toEqual([])
        expect(await judgeDeployStop(ask(21, 'o/b'), f.store, apiOf(github))).toEqual(LET)
        expect(Object.keys(f.files).sort()).toEqual([name, fileOf('o/b', 20, 'entry'), fileOf('o/b', 20, 'ended'), fileOf('o/b', 21, 'entry')].sort())
      }
    })

    test("a file of one repository that goes bad while another's merge is written does not refuse that merge", async () => {
      const f = folder({ ...beside }, {}, { [BAD]: '{' })
      expect(await judgeDeployStop(ask(21, 'o/b'), f.store, apiOf(github))).toEqual(LET)
      expect(refused(await judgeDeployStop(ask(12, 'o/a'), f.store, apiOf(openPr(12, '', 'o/a')))).why).toBe(unread(`${BAD} is not JSON`))
    })

    test("one repository's record that cannot be written refuses its merges, a named fix among them, and another repository's merge is written and let through", async () => {
      const f = folder({ ...entry(10, {}, 'o/a'), ...beside })
      const create = f.store.create
      f.store.create = async (name, text) => {
        if (name.startsWith('o@a@')) throw new Error('EACCES: permission denied')
        return create(name, text)
      }
      const unwritten = "this merge could not be written to the record of tonight's deploys (EACCES: permission denied), so it was not let through"
      const passed = { ...mergedPr(10, 'a', PASSED, 'o/a'), ...openPr(12, '', 'o/a') }
      expect(refused(await judgeDeployStop(ask(12, 'o/a'), f.store, apiOf(passed)))).toMatchObject({ cause: 'record', again: false, why: unwritten })
      const failed = { ...landed(mergedPr(10, 'a', FAILED, 'o/a'), 10, 'o/a'), ...openPr(13, 'Fixes the overnight deploy of #10', 'o/a') }
      expect(refused(await judgeDeployStop(ask(13, 'o/a'), f.store, apiOf(failed)))).toMatchObject({ cause: 'record', again: false, why: unwritten })
      expect(await judgeDeployStop(ask(21, 'o/b'), f.store, apiOf(github))).toEqual(LET)
      expect(Object.keys(f.files).filter(n => n.startsWith('o@a@'))).toEqual([fileOf('o/a', 10, 'entry')])
    })

    test('with both records readable each repository is judged from its own, as before', async () => {
      const f = folder({ ...entry(10, {}, 'o/a'), ...beside })
      const s = refused(await judgeDeployStop(ask(12, 'o/a'), f.store, apiOf({ ...mergedPr(10, 'a', FAILED, 'o/a'), ...openPr(12, '', 'o/a') })))
      expect(s).toMatchObject({ cause: 'failed', again: false, blocker: 10 })
      expect(await judgeDeployStop(ask(21, 'o/b'), f.store, apiOf(github))).toEqual(LET)
    })

    test('a folder that cannot be listed is every repository\'s record unread, so each is refused', async () => {
      const f = folder({ ...beside }, { list: 'EACCES: permission denied' })
      expect(refused(await judgeDeployStop(ask(12, 'o/a'), f.store, apiOf(openPr(12, '', 'o/a')))).cause).toBe('record')
      expect(refused(await judgeDeployStop(ask(21, 'o/b'), f.store, apiOf(github))).cause).toBe('record')
    })

    test("readNight asked for one repository reads that repository's records and no other's", async () => {
      const f = folder({ [BAD]: '{', ...beside })
      expect(await readNight(f.store, 'o/a')).toEqual({ why: `${BAD} is not JSON` })
      expect(await readNight(f.store, 'O/B')).toMatchObject({ entries: [{ repo: 'o/b', pr: 20 }] })
      expect(await readNight(f.store)).toEqual({ why: `${BAD} is not JSON` })
    })
  })

  test('a pull request GitHub cannot be asked about is refused until GitHub answers, and one already merged merges nothing, so it is let through unrecorded', async () => {
    const f = folder()
    const s = refused(await judgeDeployStop(ask(12), f.store, apiOf({ [prEndpoint('o/r', 12)]: { fails: 'HTTP 502' } })))
    expect(s).toMatchObject({ cause: 'unread', again: true })
    expect(s.why).toBe('GitHub could not be asked about PR #12 (HTTP 502), so it could not be judged')
    expect(s.next).toBe('This refusal is not final: send the same command again once GitHub answers.')
    expect(await judgeDeployStop(ask(12), f.store, apiOf(mergedPr(12, 'c', FAILED)))).toEqual({ letThrough: true, recorded: false, past: [] })
    expect(Object.keys(f.files)).toEqual([])
  })
})

describe('which merges the stop holds', () => {
  const HELD = { repo: 'o/r', mergeDeploys: true, deployingMerge: 'green-pinned', deployChecks: CHECKS }
  const night = {
    mayDeploy: ['o/free'],
    mergeOnly: [HELD, { repo: 'o/held', mergeDeploys: true }, { repo: 'o/quiet', mergeDeploys: false, adminMerge: 'green-pinned' }],
    closed: [],
  }
  const place = (own: string): Place => ({ defaultBranch: 'main', currentBranch: 'feature', scripts: null, own })
  const HELPER = 'bash ~/.claude/hooks/lib/merge-when-ready.sh 12 --squash'
  const ADMIN = `gh pr merge 13 --admin --squash --match-head-commit ${sha('a')}`
  const lists = (entry: Record<string, unknown>) => readRepoLists(JSON.stringify({ v: 1, mergeOnly: [entry], mayDeploy: [] }))
  const why = (entry: Record<string, unknown>) => {
    const r = lists(entry)
    return 'why' in r ? r.why : 'read'
  }

  test('only a repository that is merge only, whose merge deploys, with deployingMerge and its deploy checks', () => {
    expect(deploysPinned(policyOf(night, 'o/r'))).toBe(true)
    expect(deployChecksOf(policyOf(night, 'O/R'))).toEqual(CHECKS)
    for (const repo of ['o/held', 'o/quiet', 'o/free', 'o/unlisted']) {
      expect(deploysPinned(policyOf(night, repo))).toBe(false)
      expect(deployChecksOf(policyOf(night, repo))).toEqual([])
    }
  })

  test('an entry that says deployingMerge lists the checks that are its deploy, or the whole file is unreadable', () => {
    const r = lists(HELD)
    expect('lists' in r && r.lists.mergeOnly).toEqual([HELD])
    expect('lists' in r && nightRepos(r, []).mergeOnly).toEqual([HELD])
    const none = 'mods/sleep-repos.local.json gives o/r a deployingMerge and no deployChecks: list the names of the checks that are its deploy, since a merge there runs overnight only where how its deploy ended can be read'
    expect(why({ repo: 'o/r', mergeDeploys: true, deployingMerge: 'green-pinned' })).toBe(none)
    const bad = 'mods/sleep-repos.local.json gives o/r a deployChecks that is not a list of check names, at least one and none of them empty'
    for (const deployChecks of [[], [''], ['Deploy app', ' '], 'Deploy app', ['Deploy app', 7], null]) expect(why({ ...HELD, deployChecks })).toBe(bad)
    const misplaced = 'mods/sleep-repos.local.json gives o/r a deployChecks, which is only for an entry that says deployingMerge'
    expect(why({ repo: 'o/r', mergeDeploys: true, deployChecks: CHECKS })).toBe(misplaced)
    expect(why({ repo: 'o/r', mergeDeploys: false, adminMerge: 'green-pinned', deployChecks: CHECKS })).toBe(misplaced)
  })

  test('a sleep record whose entry says deployingMerge with no readable deploy checks opts nothing in', () => {
    const stored = (entry: Record<string, unknown>) => policyOf({ mayDeploy: [], mergeOnly: [entry], closed: [] }, 'o/r')
    for (const deployChecks of [undefined, [], [''], 'Deploy app', ['Deploy app', 7]]) {
      const policy = stored({ repo: 'o/r', mergeDeploys: true, deployingMerge: 'green-pinned', deployChecks })
      expect(policy).toEqual({ kind: 'merge-only', repo: 'o/r', mergeDeploys: true })
      expect(deploysPinned(policy)).toBe(false)
    }
  })

  test('the merge a call makes there in a pinned form, with the checks its deploy is read by, and none anywhere else', () => {
    for (const [line, form] of [[HELPER, 'helper'], [ADMIN, 'admin']] as const) {
      const commands = readCommands(line)
      expect(pinnedMergesOf(night, commands, commands.map(() => place('o/r')), undefined, line).map(m => [m.repo, m.form, m.checks])).toEqual([['o/r', form, CHECKS]])
      for (const own of ['o/held', 'o/quiet', 'o/free', 'o/unlisted']) expect(pinnedMergesOf(night, commands, commands.map(() => place(own)), undefined, line)).toEqual([])
    }
    const otherLine = 'git status && gh pr view 12'
    const other = readCommands(otherLine)
    expect(pinnedMergesOf(night, other, other.map(() => place('o/r')), undefined, otherLine)).toEqual([])
    // A caller that does not hand over the line as written lists no helper merge, and the admin form as before.
    const helper = readCommands(HELPER)
    expect(pinnedMergesOf(night, helper, helper.map(() => place('o/r')))).toEqual([])
    const admin = readCommands(ADMIN)
    expect(pinnedMergesOf(night, admin, admin.map(() => place('o/r'))).map(m => m.form)).toEqual(['admin'])
  })

  test('a call that makes more than one merge in a repository where a merge deploys is refused, saying to send one merge a call', () => {
    expect(oneMergeACall([{ repo: 'o/r' }])).toBeUndefined()
    expect(oneMergeACall([{ repo: 'o/r' }, { repo: 'o/other' }])).toBeUndefined()
    expect(oneMergeACall([{ repo: 'o/other' }, { repo: 'o/r' }, { repo: 'O/R' }])).toEqual({
      repo: 'o/r',
      count: 2,
      why: 'a merge in o/r deploys, and how each deploy there ended is read before the next merge is let through, which one call making 2 merges leaves no room for',
      next: 'Send one merge a call, each on its own: this refusal is not final for any of them.',
    })
  })

  test('a merge there names its pull request by number: the helper by its argument, an admin merge by number or link', () => {
    const one = (command: string) => readCommands(command)[0] as ReturnType<typeof readCommands>[number]
    expect(prOfPinned(one(HELPER), 'helper', 'o/r')).toEqual({ pr: 12 })
    expect(prOfPinned(one('bash ~/.claude/hooks/lib/merge-when-ready.sh 12 --repo o/r --squash --delete-branch'), 'helper', 'o/r')).toEqual({ pr: 12 })
    expect(prOfPinned(one(ADMIN), 'admin', 'o/r')).toEqual({ pr: 13 })
    expect(prOfPinned(one(`gh pr merge https://github.com/o/r/pull/13 --admin --squash --match-head-commit ${sha('a')}`), 'admin', 'o/r')).toEqual({ pr: 13 })
    expect(prOfPinned(one(`${ADMIN} 2>&1`), 'admin', 'o/r')).toEqual({ pr: 13 })
    const unnamed = 'it does not name its pull request by number, and a merge in o/r deploys, so overnight each merge there is recorded by its number: name it, as the first argument of merge-when-ready.sh or as the number or link gh pr merge is given'
    expect(prOfPinned(one('bash ~/.claude/hooks/lib/merge-when-ready.sh --squash'), 'helper', 'o/r')).toEqual({ unnamed })
    expect(prOfPinned(one('bash ~/.claude/hooks/lib/merge-when-ready.sh 12 13 --squash'), 'helper', 'o/r')).toEqual({ unnamed })
    expect(prOfPinned(one(`gh pr merge --admin --squash --match-head-commit ${sha('a')}`), 'admin', 'o/r')).toEqual({ unnamed })
    expect(prOfPinned(one(`gh pr merge my-branch --admin --squash --match-head-commit ${sha('a')}`), 'admin', 'o/r')).toEqual({ unnamed })
  })

  test("every line the installed helper may be typed as gives its pull request's number (#5567)", () => {
    const fronts = ['', 'cd ~/Apps/project && ', 'cd "/w/My Project" && ']
    const runners = ['', 'rtk ', 'bash ', '/bin/bash ', 'rtk bash ']
    const helpers = ['~/.claude/hooks/lib/merge-when-ready.sh', '"$HOME/.claude/hooks/lib/merge-when-ready.sh"', '"${HOME}/.claude/hooks/lib/merge-when-ready.sh"']
    const handed = ['12', '12 --repo o/r --squash --delete-branch', '-R o/r -s -d 12', '--repo=o/r 12 --merge --first', '12 -m', '12 --rebase', '12 -r']
    const ends = ['', ' 2>&1', '\t2>&1 ', ' 2>&1\n']
    const lines = fronts.flatMap(f => runners.flatMap(r => helpers.flatMap(h => handed.flatMap(w => ends.map(e => `${f}${r}${h} ${w}${e}`)))))
    expect(lines.length).toBe(1260)
    const wrong = lines.flatMap(line => {
      const run = readCommands(line).find(c => c.mergeHelper)
      const form = run && pinnedFormOf(run, undefined, line)
      const named = run && form ? prOfPinned(run, form, 'o/r') : { form }
      return 'pr' in named && named.pr === 12 ? [] : [{ line, named }]
    })
    expect(wrong).toEqual([])
  })
})

describe("the morning report's lead", () => {
  const WHEN = etWhen(LONG_AGO)

  test('each deploy with how it ended: failed first with what was held after it and let past it, then unconfirmed, and only those two are put to Dan', async () => {
    const files = {
      ...entry(10),
      ...entry(11),
      ...entry(12),
      ...entry(13),
      ...entry(16),
      ...entry(17),
      ...entry(18),
      ...entry(20, {}, 'o/other'),
      ...failedMark(12, `its check Deploy app is failure on ${on('c')}`),
      ...heldMark(15, 12),
      ...heldMark(14, 12, { session: 's3' }),
      [fileOf('o/r', 16, 'past', 12)]: JSON.stringify({ v: 1, repo: 'o/r', pr: 16, at: T, session: 's2', past: 12, how: 'revert' }),
      ...failedMark(17, skippedWhy('e'), 'o/r', { skipped: true }),
      [fileOf('o/r', 18, 'ended')]: JSON.stringify({ v: 1, repo: 'o/r', pr: 18, at: T, how: 'skipped', why: cleanWhy('f') }),
    }
    const asked: string[] = []
    const github = { ...mergedPr(10, 'a', PASSED), ...mergedPr(11, 'b', RUNNING), ...mergedPr(12, 'c', PASSED), ...openPr(13), ...mergedPr(16, 'd', PASSED), ...mergedPr(20, 'd', PASSED, 'o/other') }
    expect(await nightReport(folder(files).store, apiOf(github, asked))).toEqual([
      { look: true, repo: 'o/r', text: `o/r: the deploy of PR #12, let through at ${WHEN}, failed (its check Deploy app is failure on ${on('c')}). Held after it: PR #14, PR #15. Let past it: PR #16 as a revert.` },
      { look: true, repo: 'o/r', text: `o/r: the deploy of PR #17, let through at ${WHEN}, did not run (${skippedWhy('e')}), which is read as a failed deploy.` },
      { look: true, repo: 'o/r', text: `o/r: the deploy of PR #11, let through at ${WHEN}, is unconfirmed (its check Deploy app is in_progress on ${on('b')}).` },
      { look: false, repo: 'o/other', text: `o/other: the deploy of PR #20, let through at ${WHEN}, is live (its check Deploy app passed on ${on('d')}).` },
      { look: false, repo: 'o/r', text: `o/r: the deploy of PR #10, let through at ${WHEN}, is live (its check Deploy app passed on ${on('a')}).` },
      { look: false, repo: 'o/r', text: `o/r: the deploy of PR #16, let through at ${WHEN}, is live (its check Deploy app passed on ${on('d')}). It was let past the deploy of PR #12 as a revert.` },
      { look: false, repo: 'o/r', text: `o/r: PR #18, let through at ${WHEN}, merged and did not deploy (${cleanWhy('f')}).` },
      { look: false, repo: 'o/r', text: `o/r: PR #13 was let through at ${WHEN} and GitHub shows it unmerged, so it deployed nothing.` },
    ])
    // A failure already kept is not asked of GitHub again, nor is a merge kept as one that deployed nothing.
    expect(asked.filter(e => e.includes('/pulls/12') || e.includes('/pulls/17') || e.includes('/pulls/18'))).toEqual([])
  })

  test('a deploy whose check GitHub shows skipped at wake in a run where a check failed is a row put to Dan, saying it was skipped, and one skipped where none failed is a merge that did not deploy and no row put to him', async () => {
    expect(await nightReport(folder(entry(10)).store, apiOf({ ...mergedPr(10, 'a', SKIPPED), ...BROKEN }))).toEqual([
      { look: true, repo: 'o/r', text: `o/r: the deploy of PR #10, let through at ${WHEN}, did not run (${skippedWhy('a')}), which is read as a failed deploy.` },
    ])
    expect(await nightReport(folder(entry(10)).store, apiOf({ ...mergedPr(10, 'a', SKIPPED), ...CLEAN }))).toEqual([
      { look: false, repo: 'o/r', text: `o/r: PR #10, let through at ${WHEN}, merged and did not deploy (${cleanWhy('a')}).` },
    ])
  })

  test('each deploy is read by the checks its own entry was let through with', async () => {
    const files = entry(10, { checks: ['Ship it'] })
    expect(await nightReport(folder(files).store, apiOf(mergedPr(10, 'a', FAILED, 'o/r', 'Ship it')))).toEqual([
      { look: true, repo: 'o/r', text: `o/r: the deploy of PR #10, let through at ${WHEN}, failed (its check Ship it is failure on ${on('a')}).` },
    ])
  })

  test('before wake nothing is asked of GitHub: a failure already recorded is said and put to Dan, and the rest wait for the reading at wake', async () => {
    const files = { ...entry(10), ...entry(12), ...failedMark(12, 'its check Deploy app is failure') }
    expect(await nightReport(folder(files).store, null)).toEqual([
      { look: true, repo: 'o/r', text: `o/r: the deploy of PR #12, let through at ${WHEN}, failed (its check Deploy app is failure).` },
      { look: false, repo: 'o/r', text: `o/r: PR #10 was let through at ${WHEN}; how its deploy ended is read from GitHub at wake.` },
    ])
  })

  test('a night with no such merge says nothing, and a record that cannot be read says so and is put to Dan', async () => {
    expect(await nightReport(folder().store, apiOf({}))).toEqual([])
    expect(await nightReport(folder({}, { list: 'EACCES: permission denied' }).store, apiOf({}))).toEqual([
      { look: true, repo: null, text: "The record of tonight's deploys could not be read (its folder could not be listed (EACCES: permission denied)), so which merges deployed overnight and how each ended is not known." },
    ])
  })

  test("one repository's record that cannot be read is named first and put to Dan, and the other repositories' deploys are still reported", async () => {
    const bad = fileOf('o/a', 10, 'entry')
    const files = { [bad]: '{', ...entry(11, {}, 'o/a'), ...entry(20, {}, 'o/b'), [fileOf('o/b', 20, 'ended')]: JSON.stringify({ v: 1, repo: 'o/b', pr: 20, at: T, how: 'live', why: 'its check Deploy app passed' }) }
    expect(await nightReport(folder(files).store, null)).toEqual([
      { look: true, repo: 'o/a', text: `The record of tonight's deploys in o/a could not be read (${bad} is not JSON), so which merges deployed there overnight and how each ended is not known.` },
      { look: false, repo: 'o/b', text: `o/b: the deploy of PR #20, let through at ${etWhen(LONG_AGO)}, is live (its check Deploy app passed).` },
    ])
  })

  test('a record file that names no repository is said and put to Dan, and stops no repository', async () => {
    const files = { 'stray.entry.json': '{', ...entry(20, {}, 'o/b') }
    expect((await nightReport(folder(files).store, null))[0]).toEqual({ look: true, repo: null, text: "The record of tonight's deploys holds stray.entry.json, which names no repository, so it was not read." })
    expect(await judgeDeployStop(ask(21, 'o/b'), folder(files).store, apiOf({ ...mergedPr(20, 'b', PASSED, 'o/b'), ...openPr(21, '', 'o/b') }))).toEqual(LET)
  })
})
