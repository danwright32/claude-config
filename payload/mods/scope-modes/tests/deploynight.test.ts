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
  type DeployStore,
  type Stop,
} from '../hooks/deploynight.ts'
import { deployChecksOf, deploysPinned, nightRepos, pinnedMergesOf, policyOf, readRepoLists, type Place } from '../hooks/mergedeploy.ts'
import { etWhen } from '../hooks/sleep.ts'
import { readCommands } from './read.ts'

// #4920: the record of each overnight merge that deploys, how its deploy ended as GitHub reports it
// for the checks the repository's entry lists as its deploy, and the stop after a failed or
// unconfirmed one. GitHub's answers and the night's folder are stand ins, so each case says what
// GitHub and the record hold.
const sha = (c: string) => c.repeat(40)
const at12 = (c: string) => sha(c).slice(0, 12)
const T = 1_791_360_000_000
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
const runs = (name: string, ...r: Run[]) => ({ total_count: r.length, check_runs: r.map(([status, conclusion], i) => ({ id: 100 + i, name, status, conclusion: conclusion ?? null })) })
const PASSED: Run[] = [['completed', 'success']]
const FAILED: Run[] = [['completed', 'failure']]
const RUNNING: Run[] = [['in_progress']]
// What GitHub holds for one merged PR: the PR, and the runs of its deploy check on its merge commit
// (a list of runs, or an answer written out).
const mergedPr = (pr: number, c: string, deploy: unknown, repo = 'o/r', name = NAME): Answers => ({
  [prEndpoint(repo, pr)]: { state: 'closed', merged: true, merge_commit_sha: sha(c), body: '' },
  [checkEndpoint(repo, sha(c), name)]: Array.isArray(deploy) ? runs(name, ...(deploy as Run[])) : deploy,
})
// An open PR. GitHub names a merge commit for it too, its trial merge, which is no deploy.
const openPr = (pr: number, body = '', repo = 'o/r'): Answers => ({ [prEndpoint(repo, pr)]: { state: 'open', merged: false, merge_commit_sha: sha('f'), body } })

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
// An entry let through long enough ago that only how its deploy ended can hold a merge.
const entry = (pr: number, more: Record<string, unknown> = {}, repo = 'o/r') => ({ [fileOf(repo, pr, 'entry')]: JSON.stringify({ v: 1, repo, pr, at: LONG_AGO, session: 's1', checks: CHECKS, ...more }) })
const failedMark = (pr: number, why: string, repo = 'o/r') => ({ [fileOf(repo, pr, 'failed')]: JSON.stringify({ v: 1, repo, pr, at: T, why }) })
const ask = (pr: number, repo = 'o/r') => ({ repo, pr, session: 's2', now: T, checks: CHECKS })
const refused = (s: Stop) => {
  if (s.allow) throw new Error('let through')
  return s
}
const LET = { allow: true, recorded: true, past: [] }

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

  test('the newest run of a name decides, so a run again that passed lifts an older failure and a newer failure outranks an older pass', async () => {
    expect((await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', [...FAILED, ...PASSED])))).kind).toBe('live')
    expect((await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', [...PASSED, ...FAILED])))).kind).toBe('failed')
    // GitHub's order is not relied on: the newest is the highest id wherever it is listed.
    const shuffled = { total_count: 2, check_runs: [{ id: 9, name: NAME, status: 'completed', conclusion: 'failure' }, { id: 4, name: NAME, status: 'completed', conclusion: 'success' }] }
    expect((await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', shuffled)))).kind).toBe('failed')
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

  test('a listed check that was skipped means the merge did not deploy', async () => {
    expect(await deployOutcome('o/r', 10, CHECKS, apiOf(mergedPr(10, 'a', [['completed', 'skipped']])))).toEqual({ kind: 'skipped', why: `its check Deploy app was skipped on ${on('a')}` })
  })

  test('a failed listed check is failed even where another listed one is running or could not be read', async () => {
    const smoke = checkEndpoint('o/r', sha('a'), 'Smoke')
    expect((await deployOutcome('o/r', 10, ['Smoke', NAME], apiOf({ ...mergedPr(10, 'a', FAILED), [smoke]: { fails: 'HTTP 502' } }))).kind).toBe('failed')
    expect((await deployOutcome('o/r', 10, ['Smoke', NAME], apiOf({ ...mergedPr(10, 'a', FAILED), [smoke]: runs('Smoke', ...RUNNING) }))).kind).toBe('failed')
    // And one still running outranks one skipped: nothing is final until every listed check is.
    expect((await deployOutcome('o/r', 10, ['Smoke', NAME], apiOf({ ...mergedPr(10, 'a', RUNNING), [smoke]: runs('Smoke', ['completed', 'skipped']) }))).kind).toBe('unconfirmed')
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
})

describe("the night's record", () => {
  test('the folder is named by the night, so a new night starts empty', () => {
    expect(deploysDirOf('/h/.claude/state/sleep', 'g1')).toBe('/h/.claude/state/sleep/deploys/g1')
    expect(deploysDirOf('/h/.claude/state/sleep', 'g 1/x')).toBe('/h/.claude/state/sleep/deploys/g_1_x')
    expect(deploysDirOf('/h/.claude/state/sleep', 'g1')).not.toBe(deploysDirOf('/h/.claude/state/sleep', 'g2'))
  })

  test('no folder yet is an empty night; each kind of record is read back as written', async () => {
    expect(await readNight(folder().store)).toEqual({ entries: [], failed: [], ended: [], held: [], past: [] })
    expect(fileOf('O/R', 14, 'past', 10)).toBe('o@r@14.past-10.json')
    const files = {
      ...entry(10),
      ...failedMark(10, 'its check Deploy app is failure'),
      [fileOf('o/r', 11, 'ended')]: JSON.stringify({ v: 1, repo: 'o/r', pr: 11, at: T, how: 'live', why: 'its check Deploy app passed' }),
      [fileOf('o/r', 12, 'held')]: JSON.stringify({ v: 1, repo: 'o/r', pr: 12, at: T, session: 's2', past: 10 }),
      [fileOf('o/r', 14, 'past', 10)]: JSON.stringify({ v: 1, repo: 'o/r', pr: 14, at: T, session: 's2', past: 10, how: 'fix' }),
      'o@r@10.entry.json.ab12.tmp': 'half written',
    }
    expect(await readNight(folder(files).store)).toEqual({
      entries: [{ v: 1, repo: 'o/r', pr: 10, at: LONG_AGO, session: 's1', checks: CHECKS }],
      failed: [{ v: 1, repo: 'o/r', pr: 10, at: T, why: 'its check Deploy app is failure' }],
      ended: [{ v: 1, repo: 'o/r', pr: 11, at: T, how: 'live', why: 'its check Deploy app passed' }],
      held: [{ v: 1, repo: 'o/r', pr: 12, at: T, session: 's2', past: 10 }],
      past: [{ v: 1, repo: 'o/r', pr: 14, at: T, session: 's2', past: 10, how: 'fix' }],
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
    expect(f.made).toEqual([fileOf('o/r', 12, 'entry')])
    expect(JSON.parse(f.files[fileOf('o/r', 12, 'entry')] as string)).toMatchObject({ at: T, session: 's2' })
  })

  test('an earlier deploy that is live holds nothing, and is kept as live so GitHub is not asked about it again', async () => {
    const f = folder(entry(10))
    expect(await judgeDeployStop(ask(12), f.store, apiOf({ ...mergedPr(10, 'a', PASSED), ...openPr(12) }))).toEqual(LET)
    expect(JSON.parse(f.files[fileOf('o/r', 10, 'ended')] as string)).toEqual({ v: 1, repo: 'o/r', pr: 10, at: T, how: 'live', why: `its check Deploy app passed on ${on('a')}` })
    const asked: string[] = []
    expect(await judgeDeployStop({ ...ask(13), now: T + RECENT_MS }, f.store, apiOf({ ...mergedPr(10, 'a', FAILED), ...openPr(12), ...openPr(13) }, asked))).toEqual(LET)
    expect(asked.filter(e => e.includes('/pulls/10') || e.includes('/check-runs'))).toEqual([])
  })

  test('an earlier merge whose deploy check was skipped did not deploy, holds nothing, and is kept as that', async () => {
    const f = folder(entry(10))
    expect(await judgeDeployStop(ask(12), f.store, apiOf({ ...mergedPr(10, 'a', [['completed', 'skipped']]), ...openPr(12) }))).toEqual(LET)
    expect(JSON.parse(f.files[fileOf('o/r', 10, 'ended')] as string)).toMatchObject({ how: 'skipped', why: `its check Deploy app was skipped on ${on('a')}` })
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
    expect(await judgeDeployStop({ ...ask(12), now: T - 60_000 + RECENT_MS }, f.store, apiOf(github))).toMatchObject({ allow: true })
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
      'This refusal is not final: send the same command again once that deploy has finished. A pull request that reverts #10 or fixes it says so in its body, on a line of its own, and may merge now: "Reverts o/r#10", as GitHub\'s Revert button writes it, or "Fixes the overnight deploy of #10".',
    )
    // Nothing was let through, so nothing was written.
    expect(Object.keys(f.files)).toEqual([fileOf('o/r', 10, 'entry')])
    // Once it has finished, the same ask is let through.
    expect((await judgeDeployStop(ask(12), f.store, apiOf({ ...mergedPr(10, 'a', PASSED), ...openPr(12) }))).allow).toBe(true)
  })

  test('a failed deploy refuses the next merge in that repository, in its own words, and the held merge is kept for the morning', async () => {
    const f = folder(entry(10))
    const s = refused(await judgeDeployStop(ask(12), f.store, apiOf({ ...mergedPr(10, 'a', FAILED), ...openPr(12) })))
    expect(s).toMatchObject({ cause: 'failed', again: false, blocker: 10 })
    expect(s.why).toBe(`the deploy of PR #10, merged there earlier tonight, failed (its check Deploy app is failure on ${on('a')}), so nothing more merges in o/r tonight except a pull request that reverts #10 or fixes it`)
    expect(s.next).toBe(
      'A pull request that reverts #10 or fixes it says so in its body, on a line of its own, and may merge now: "Reverts o/r#10", as GitHub\'s Revert button writes it, or "Fixes the overnight deploy of #10". Any other pull request stays open: write a note for the morning report saying what is waiting and why, and carry on with other work.',
    )
    expect(fileOf('o/r', 12, 'entry') in f.files).toBe(false)
    expect(JSON.parse(f.files[fileOf('o/r', 10, 'failed')] as string)).toEqual({ v: 1, repo: 'o/r', pr: 10, at: T, why: `its check Deploy app is failure on ${on('a')}` })
    expect(JSON.parse(f.files[fileOf('o/r', 12, 'held')] as string)).toEqual({ v: 1, repo: 'o/r', pr: 12, at: T, session: 's2', past: 10 })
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
    const failed = mergedPr(10, 'a', FAILED)
    expect(await judgeDeployStop(ask(14), f.store, apiOf({ ...failed, ...openPr(14, 'Reverts o/r#10\r\n') }))).toEqual({ allow: true, recorded: true, past: [{ pr: 10, how: 'revert' }] })
    expect(JSON.parse(f.files[fileOf('o/r', 14, 'past', 10)] as string)).toEqual({ v: 1, repo: 'o/r', pr: 14, at: T, session: 's2', past: 10, how: 'revert' })
    // It is itself a merge whose deploy is then read like any other.
    expect(JSON.parse(f.files[fileOf('o/r', 14, 'entry')] as string)).toMatchObject({ pr: 14, checks: CHECKS })
    // The second asks once the first is no longer one let through moments ago.
    const later = { ...ask(15), now: T + RECENT_MS }
    const waiting = { ...failed, ...openPr(14), ...openPr(15, 'One guard was missing.\n\nFixes the overnight deploy of #10') }
    expect(await judgeDeployStop(later, f.store, apiOf(waiting))).toMatchObject({ allow: true, past: [{ pr: 10, how: 'fix' }] })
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
    const s = refused(await judgeDeployStop(ask(14), f.store, apiOf({ ...mergedPr(10, 'a', FAILED), ...openPr(14, 'Reverts o/r#10') })))
    expect(s).toMatchObject({ cause: 'record', again: false })
    expect(fileOf('o/r', 14, 'entry') in f.files).toBe(false)
  })

  test('past an unconfirmed deploy, a revert or a fix naming it is let through too', async () => {
    const f = folder(entry(10))
    expect(await judgeDeployStop(ask(14), f.store, apiOf({ ...mergedPr(10, 'a', RUNNING), ...openPr(14, 'Fixes the overnight deploy of #10') }))).toEqual({ allow: true, recorded: true, past: [{ pr: 10, how: 'fix' }] })
  })

  test('with two deploys in the way, a pull request gets past only by naming each, and the failed one is said first', async () => {
    const f = folder({ ...entry(10, { at: LONG_AGO - 30_000 }), ...entry(11) })
    const github = { ...mergedPr(10, 'a', RUNNING), ...mergedPr(11, 'b', FAILED) }
    expect(refused(await judgeDeployStop(ask(14), f.store, apiOf({ ...github, ...openPr(14) }))).blocker).toBe(11)
    expect(refused(await judgeDeployStop(ask(14), f.store, apiOf({ ...github, ...openPr(14, 'Fixes the overnight deploy of #11') })))).toMatchObject({ cause: 'unconfirmed', blocker: 10, again: true })
    expect(await judgeDeployStop(ask(14), f.store, apiOf({ ...github, ...openPr(14, 'Reverts o/r#11\nFixes the overnight deploy of #10') }))).toEqual({
      allow: true,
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
    expect((await judgeDeployStop(ask(12), f.store, apiOf({ ...mergedPr(10, 'a', FAILED, 'o/other'), ...openPr(12) }))).allow).toBe(true)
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

  test('a pull request GitHub cannot be asked about is refused until GitHub answers, and one already merged merges nothing, so it is let through unrecorded', async () => {
    const f = folder()
    const s = refused(await judgeDeployStop(ask(12), f.store, apiOf({ [prEndpoint('o/r', 12)]: { fails: 'HTTP 502' } })))
    expect(s).toMatchObject({ cause: 'unread', again: true })
    expect(s.why).toBe('GitHub could not be asked about PR #12 (HTTP 502), so it could not be judged')
    expect(s.next).toBe('This refusal is not final: send the same command again once GitHub answers.')
    expect(await judgeDeployStop(ask(12), f.store, apiOf(mergedPr(12, 'c', FAILED)))).toEqual({ allow: true, recorded: false, past: [] })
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
      expect(pinnedMergesOf(night, commands, commands.map(() => place('o/r'))).map(m => [m.repo, m.form, m.checks])).toEqual([['o/r', form, CHECKS]])
      for (const own of ['o/held', 'o/quiet', 'o/free', 'o/unlisted']) expect(pinnedMergesOf(night, commands, commands.map(() => place(own)))).toEqual([])
    }
    const other = readCommands('git status && gh pr view 12')
    expect(pinnedMergesOf(night, other, other.map(() => place('o/r')))).toEqual([])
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
    const unnamed = 'it does not name its pull request by number, and a merge in o/r deploys, so overnight each merge there is recorded by its number: name it, as the first argument of merge-when-ready.sh or as the number or link gh pr merge is given'
    expect(prOfPinned(one('bash ~/.claude/hooks/lib/merge-when-ready.sh --squash'), 'helper', 'o/r')).toEqual({ unnamed })
    expect(prOfPinned(one('bash ~/.claude/hooks/lib/merge-when-ready.sh 12 13 --squash'), 'helper', 'o/r')).toEqual({ unnamed })
    expect(prOfPinned(one(`gh pr merge --admin --squash --match-head-commit ${sha('a')}`), 'admin', 'o/r')).toEqual({ unnamed })
    expect(prOfPinned(one(`gh pr merge my-branch --admin --squash --match-head-commit ${sha('a')}`), 'admin', 'o/r')).toEqual({ unnamed })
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
      ...entry(20, {}, 'o/other'),
      ...failedMark(12, `its check Deploy app is failure on ${on('c')}`),
      [fileOf('o/r', 15, 'held')]: JSON.stringify({ v: 1, repo: 'o/r', pr: 15, at: T, session: 's2', past: 12 }),
      [fileOf('o/r', 14, 'held')]: JSON.stringify({ v: 1, repo: 'o/r', pr: 14, at: T, session: 's3', past: 12 }),
      [fileOf('o/r', 16, 'past', 12)]: JSON.stringify({ v: 1, repo: 'o/r', pr: 16, at: T, session: 's2', past: 12, how: 'revert' }),
      [fileOf('o/r', 17, 'ended')]: JSON.stringify({ v: 1, repo: 'o/r', pr: 17, at: T, how: 'skipped', why: `its check Deploy app was skipped on ${on('e')}` }),
    }
    const asked: string[] = []
    const github = { ...mergedPr(10, 'a', PASSED), ...mergedPr(11, 'b', RUNNING), ...mergedPr(12, 'c', PASSED), ...openPr(13), ...mergedPr(16, 'd', PASSED), ...mergedPr(20, 'd', PASSED, 'o/other') }
    expect(await nightReport(folder(files).store, apiOf(github, asked))).toEqual([
      { look: true, text: `o/r: the deploy of PR #12, let through at ${WHEN}, failed (its check Deploy app is failure on ${on('c')}). Held after it: PR #14, PR #15. Let past it: PR #16 as a revert.` },
      { look: true, text: `o/r: the deploy of PR #11, let through at ${WHEN}, is unconfirmed (its check Deploy app is in_progress on ${on('b')}).` },
      { look: false, text: `o/other: the deploy of PR #20, let through at ${WHEN}, is live (its check Deploy app passed on ${on('d')}).` },
      { look: false, text: `o/r: the deploy of PR #10, let through at ${WHEN}, is live (its check Deploy app passed on ${on('a')}).` },
      { look: false, text: `o/r: the deploy of PR #16, let through at ${WHEN}, is live (its check Deploy app passed on ${on('d')}). It was let past the deploy of PR #12 as a revert.` },
      { look: false, text: `o/r: PR #17, let through at ${WHEN}, merged and did not deploy (its check Deploy app was skipped on ${on('e')}).` },
      { look: false, text: `o/r: PR #13 was let through at ${WHEN} and GitHub shows it unmerged, so it deployed nothing.` },
    ])
    // A failure and an ending already kept are not asked of GitHub again.
    expect(asked.filter(e => e.includes('/pulls/12') || e.includes('/pulls/17'))).toEqual([])
  })

  test('each deploy is read by the checks its own entry was let through with', async () => {
    const files = entry(10, { checks: ['Ship it'] })
    expect(await nightReport(folder(files).store, apiOf(mergedPr(10, 'a', FAILED, 'o/r', 'Ship it')))).toEqual([
      { look: true, text: `o/r: the deploy of PR #10, let through at ${WHEN}, failed (its check Ship it is failure on ${on('a')}).` },
    ])
  })

  test('before wake nothing is asked of GitHub: a failure already recorded is said and put to Dan, and the rest wait for the reading at wake', async () => {
    const files = { ...entry(10), ...entry(12), ...failedMark(12, 'its check Deploy app is failure') }
    expect(await nightReport(folder(files).store, null)).toEqual([
      { look: true, text: `o/r: the deploy of PR #12, let through at ${WHEN}, failed (its check Deploy app is failure).` },
      { look: false, text: `o/r: PR #10 was let through at ${WHEN}; how its deploy ended is read from GitHub at wake.` },
    ])
  })

  test('a night with no such merge says nothing, and a record that cannot be read says so and is put to Dan', async () => {
    expect(await nightReport(folder().store, apiOf({}))).toEqual([])
    expect(await nightReport(folder({}, { list: 'EACCES: permission denied' }).store, apiOf({}))).toEqual([
      { look: true, text: "The record of tonight's deploys could not be read (its folder could not be listed (EACCES: permission denied)), so which merges deployed overnight and how each ended is not known." },
    ])
  })
})
