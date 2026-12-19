import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { commitEndpoints, prEndpoint, type GhJson } from '../hooks/adminmerge.ts'
import { deployOutcome, deploysDirOf, fileOf, fixLine, getsPast, judgeDeployStop, nightReport, prOfPinned, readNight, revertLine, type DeployStore, type Stop } from '../hooks/deploynight.ts'
import { deploysPinned, pinnedMergesOf, policyOf, type Place } from '../hooks/mergedeploy.ts'
import { etWhen } from '../hooks/sleep.ts'
import { readCommands } from './read.ts'

// #4920: the record of each overnight merge that deploys, how its deploy ended as GitHub reports it,
// and the stop after a failed or unconfirmed one. GitHub's answers and the night's folder are stand
// ins, so each case says what GitHub and the record hold.
const sha = (c: string) => c.repeat(40)
const at12 = (c: string) => sha(c).slice(0, 12)
const T = 1_791_360_000_000

type Answers = Record<string, unknown>
const apiOf = (answers: Answers, asked: string[] = []): GhJson => async endpoint => {
  asked.push(endpoint)
  if (!Object.prototype.hasOwnProperty.call(answers, endpoint)) return { why: `HTTP 404: Not Found (${endpoint})` }
  const a = answers[endpoint]
  return a !== null && typeof a === 'object' && 'fails' in (a as Record<string, unknown>) ? { why: String((a as { fails: string }).fails) } : { json: a }
}
type Run = [name: string, status: string, conclusion?: string]
const runs = (...r: Run[]) => ({ total_count: r.length, check_runs: r.map(([name, status, conclusion]) => ({ name, status, conclusion: conclusion ?? null })) })
const NO_STATUS = { state: 'pending', total_count: 0, statuses: [] }
// What GitHub holds for one merged PR of o/r: the PR, and what reported on its merge commit.
const mergedPr = (pr: number, c: string, checks: unknown, statuses: unknown = NO_STATUS, repo = 'o/r'): Answers => {
  const [runsAt, statusAt] = commitEndpoints(repo, sha(c))
  return { [prEndpoint(repo, pr)]: { state: 'closed', merged: true, merge_commit_sha: sha(c), body: '' }, [runsAt]: checks, [statusAt]: statuses }
}
// An open PR. GitHub names a merge commit for it too, its trial merge, which is no deploy.
const openPr = (pr: number, body = '', repo = 'o/r'): Answers => ({ [prEndpoint(repo, pr)]: { state: 'open', merged: false, merge_commit_sha: sha('f'), body } })
const DEPLOYED = runs(['deploy', 'completed', 'success'], ['lint', 'completed', 'skipped'])
const FAILED = runs(['deploy', 'completed', 'failure'], ['lint', 'in_progress'])
const RUNNING = runs(['deploy', 'in_progress'], ['lint', 'completed', 'success'])

// The night's folder, in memory. `create` never replaces, as a hard link to a new name never does.
const folder = (files: Record<string, string> = {}, fails: { list?: string; read?: string; create?: string } = {}) => {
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
      return true
    },
  }
  return { store, files, made }
}
const entry = (pr: number, more: Record<string, unknown> = {}, repo = 'o/r') => ({ [fileOf(repo, pr, 'entry')]: JSON.stringify({ v: 1, repo, pr, at: T - 60_000, session: 's1', ...more }) })
const ask = (pr: number, repo = 'o/r') => ({ repo, pr, session: 's2', now: T })
const refused = (s: Stop) => {
  if (s.allow) throw new Error('let through')
  return s
}

describe("a deploy's outcome, read from GitHub", () => {
  test('live when the pull request merged and every check on its merge commit finished, none failed and one reported', async () => {
    const asked: string[] = []
    expect(await deployOutcome('o/r', 10, apiOf(mergedPr(10, 'a', DEPLOYED), asked))).toEqual({ kind: 'live', commit: sha('a') })
    expect(asked).toEqual([prEndpoint('o/r', 10), ...commitEndpoints('o/r', sha('a'))])
  })

  test('failed when one check failed, whatever else is still running', async () => {
    expect(await deployOutcome('o/r', 10, apiOf(mergedPr(10, 'a', FAILED)))).toEqual({ kind: 'failed', why: `its check deploy is failure on its merge commit ${at12('a')}` })
    for (const conclusion of ['cancelled', 'timed_out', 'action_required', 'startup_failure', 'stale'])
      expect((await deployOutcome('o/r', 10, apiOf(mergedPr(10, 'a', runs(['deploy', 'completed', conclusion]))))).kind).toBe('failed')
  })

  test('failed when a commit status failed, where no check run did', async () => {
    const statuses = { state: 'failure', total_count: 1, statuses: [{ context: 'ci/deploy', state: 'error' }] }
    expect(await deployOutcome('o/r', 10, apiOf(mergedPr(10, 'a', DEPLOYED, statuses)))).toEqual({ kind: 'failed', why: `its check ci/deploy is error on its merge commit ${at12('a')}` })
  })

  test('a failed check is failed even where the statuses beside it could not be read', async () => {
    expect((await deployOutcome('o/r', 10, apiOf(mergedPr(10, 'a', FAILED, { fails: 'HTTP 502' })))).kind).toBe('failed')
  })

  test('unconfirmed while a check is still running, and while a status is pending', async () => {
    expect(await deployOutcome('o/r', 10, apiOf(mergedPr(10, 'a', RUNNING)))).toEqual({ kind: 'unconfirmed', why: `its check deploy is in_progress on its merge commit ${at12('a')}` })
    const pending = { state: 'pending', total_count: 1, statuses: [{ context: 'ci/deploy', state: 'pending' }] }
    expect(await deployOutcome('o/r', 10, apiOf(mergedPr(10, 'a', DEPLOYED, pending)))).toEqual({ kind: 'unconfirmed', why: `its check ci/deploy is pending on its merge commit ${at12('a')}` })
  })

  test('unconfirmed when no check has reported on the merge commit', async () => {
    expect(await deployOutcome('o/r', 10, apiOf(mergedPr(10, 'a', runs())))).toEqual({ kind: 'unconfirmed', why: `no check has reported on its merge commit ${at12('a')}` })
  })

  test('unconfirmed when GitHub could not be asked, answered something unreadable, or cut its list short', async () => {
    expect(await deployOutcome('o/r', 10, apiOf({}))).toEqual({ kind: 'unconfirmed', why: 'GitHub could not be asked about it (HTTP 404: Not Found (repos/o/r/pulls/10))' })
    expect(await deployOutcome('o/r', 10, apiOf({ [prEndpoint('o/r', 10)]: ['not a PR'] }))).toEqual({ kind: 'unconfirmed', why: "GitHub's answer about it could not be read" })
    expect(await deployOutcome('o/r', 10, apiOf({ [prEndpoint('o/r', 10)]: { merged: true, merge_commit_sha: null } }))).toEqual({ kind: 'unconfirmed', why: 'GitHub named no merge commit for it' })
    expect(await deployOutcome('o/r', 10, apiOf(mergedPr(10, 'a', { fails: 'HTTP 502' })))).toEqual({ kind: 'unconfirmed', why: `GitHub could not be asked about the checks on its merge commit ${at12('a')} (HTTP 502)` })
    expect(await deployOutcome('o/r', 10, apiOf(mergedPr(10, 'a', { total_count: 'many' })))).toEqual({ kind: 'unconfirmed', why: `GitHub's answer about the checks on its merge commit ${at12('a')} could not be read` })
    const cut = { total_count: 140, check_runs: [{ name: 'deploy', status: 'completed', conclusion: 'success' }] }
    expect(await deployOutcome('o/r', 10, apiOf(mergedPr(10, 'a', cut)))).toEqual({ kind: 'unconfirmed', why: `GitHub did not list the checks on its merge commit ${at12('a')} in full` })
  })

  test('a pull request GitHub shows unmerged deployed nothing, and the trial merge commit GitHub names for it is never read', async () => {
    const asked: string[] = []
    expect(await deployOutcome('o/r', 10, apiOf(openPr(10), asked))).toEqual({ kind: 'unmerged' })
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

  test('no folder yet is an empty night; entries, failures and held merges are read back as written', async () => {
    expect(await readNight(folder().store)).toEqual({ entries: [], failed: [], held: [] })
    const files = {
      ...entry(10),
      [fileOf('o/r', 10, 'failed')]: JSON.stringify({ v: 1, repo: 'o/r', pr: 10, at: T, why: 'its check deploy is failure' }),
      [fileOf('o/r', 12, 'held')]: JSON.stringify({ v: 1, repo: 'o/r', pr: 12, at: T, session: 's2', past: 10 }),
      'o@r@10.entry.json.ab12.tmp': 'half written',
    }
    expect(await readNight(folder(files).store)).toEqual({
      entries: [{ v: 1, repo: 'o/r', pr: 10, at: T - 60_000, session: 's1' }],
      failed: [{ v: 1, repo: 'o/r', pr: 10, at: T, why: 'its check deploy is failure' }],
      held: [{ v: 1, repo: 'o/r', pr: 12, at: T, session: 's2', past: 10 }],
    })
  })

  test('a record that cannot be listed or read, or holds an entry that is not one, is unreadable and never an empty night', async () => {
    expect(await readNight(folder({}, { list: 'EACCES: permission denied' }).store)).toEqual({ why: 'its folder could not be listed (EACCES: permission denied)' })
    expect(await readNight(folder(entry(10), { read: 'EIO: i/o error' }).store)).toEqual({ why: `${fileOf('o/r', 10, 'entry')} could not be read (EIO: i/o error)` })
    expect(await readNight(folder({ [fileOf('o/r', 10, 'entry')]: '{"v":1,"repo":"o/r"' }).store)).toEqual({ why: `${fileOf('o/r', 10, 'entry')} is not JSON` })
    expect(await readNight(folder({ [fileOf('o/r', 10, 'entry')]: JSON.stringify({ v: 1, repo: 'o/r', pr: '10', at: T, session: 's1' }) }).store)).toEqual({ why: `${fileOf('o/r', 10, 'entry')} is not a record this reader knows` })
    // An entry under another pull request's name answers for neither.
    expect(await readNight(folder({ [fileOf('o/r', 11, 'entry')]: JSON.stringify({ v: 1, repo: 'o/r', pr: 10, at: T, session: 's1' }) }).store)).toEqual({ why: `${fileOf('o/r', 11, 'entry')} holds the record of another pull request` })
  })
})

describe('the stop after a failed or unconfirmed overnight deploy', () => {
  test('the first merge of the night is let through, and written to the record before it is', async () => {
    const f = folder()
    expect(await judgeDeployStop(ask(12), f.store, apiOf(openPr(12)))).toEqual({ allow: true, recorded: true, past: [] })
    expect(JSON.parse(f.files[fileOf('o/r', 12, 'entry')] as string)).toEqual({ v: 1, repo: 'o/r', pr: 12, at: T, session: 's2' })
  })

  test('a write repeated, or made by two sessions at once, leaves one entry: the first', async () => {
    const f = folder()
    const api = apiOf(openPr(12))
    await Promise.all([judgeDeployStop(ask(12), f.store, api), judgeDeployStop({ ...ask(12), session: 's3', now: T + 5 }, f.store, api)])
    expect(await judgeDeployStop({ ...ask(12), now: T + 9 }, f.store, api)).toEqual({ allow: true, recorded: true, past: [] })
    expect(Object.keys(f.files)).toEqual([fileOf('o/r', 12, 'entry')])
    expect(f.made).toEqual([fileOf('o/r', 12, 'entry')])
  })

  test('an earlier deploy that is live holds nothing', async () => {
    const f = folder(entry(10))
    expect(await judgeDeployStop(ask(12), f.store, apiOf({ ...mergedPr(10, 'a', DEPLOYED), ...openPr(12) }))).toEqual({ allow: true, recorded: true, past: [] })
  })

  test('an earlier pull request GitHub shows unmerged deployed nothing and holds nothing', async () => {
    const f = folder(entry(10))
    expect(await judgeDeployStop(ask(12), f.store, apiOf({ ...openPr(10), ...openPr(12) }))).toEqual({ allow: true, recorded: true, past: [] })
  })

  test('while an earlier deploy is unconfirmed the merge is refused, in words that name it and say the same command may be sent again', async () => {
    const f = folder(entry(10))
    const s = refused(await judgeDeployStop(ask(12), f.store, apiOf({ ...mergedPr(10, 'a', RUNNING), ...openPr(12) })))
    expect(s).toMatchObject({ cause: 'unconfirmed', again: true, blocker: 10 })
    expect(s.why).toBe(`the deploy of PR #10, merged there earlier tonight, is still unconfirmed (its check deploy is in_progress on its merge commit ${at12('a')})`)
    expect(s.next).toBe(
      'This refusal is not final: send the same command again once that deploy has finished. A pull request that reverts #10 or fixes it says so in its body, on a line of its own, and may merge now: "Reverts o/r#10", as GitHub\'s Revert button writes it, or "Fixes the overnight deploy of #10".',
    )
    // Nothing was let through, so nothing was written.
    expect(Object.keys(f.files)).toEqual([fileOf('o/r', 10, 'entry')])
    // Once it has finished, the same ask is let through.
    expect((await judgeDeployStop(ask(12), f.store, apiOf({ ...mergedPr(10, 'a', DEPLOYED), ...openPr(12) }))).allow).toBe(true)
  })

  test('a failed deploy refuses the next merge in that repository, in its own words, and the held merge is kept for the morning', async () => {
    const f = folder(entry(10))
    const s = refused(await judgeDeployStop(ask(12), f.store, apiOf({ ...mergedPr(10, 'a', FAILED), ...openPr(12) })))
    expect(s).toMatchObject({ cause: 'failed', again: false, blocker: 10 })
    expect(s.why).toBe(`the deploy of PR #10, merged there earlier tonight, failed (its check deploy is failure on its merge commit ${at12('a')}), so nothing more merges in o/r tonight except a pull request that reverts #10 or fixes it`)
    expect(s.next).toBe(
      'A pull request that reverts #10 or fixes it says so in its body, on a line of its own, and may merge now: "Reverts o/r#10", as GitHub\'s Revert button writes it, or "Fixes the overnight deploy of #10". Any other pull request stays open: write a note for the morning report saying what is waiting and why, and carry on with other work.',
    )
    expect(fileOf('o/r', 12, 'entry') in f.files).toBe(false)
    expect(JSON.parse(f.files[fileOf('o/r', 10, 'failed')] as string)).toEqual({ v: 1, repo: 'o/r', pr: 10, at: T, why: `its check deploy is failure on its merge commit ${at12('a')}` })
    expect(JSON.parse(f.files[fileOf('o/r', 12, 'held')] as string)).toEqual({ v: 1, repo: 'o/r', pr: 12, at: T, session: 's2', past: 10 })
  })

  test('once a deploy has failed the stop holds for the rest of the night, whatever GitHub shows later', async () => {
    const f = folder(entry(10))
    await judgeDeployStop(ask(12), f.store, apiOf({ ...mergedPr(10, 'a', FAILED), ...openPr(12) }))
    // The failed check was run again and passed, and GitHub cannot even be asked about it now.
    const asked: string[] = []
    const later = refused(await judgeDeployStop(ask(13), f.store, apiOf({ ...mergedPr(10, 'a', DEPLOYED), ...openPr(13) }, asked)))
    expect(later).toMatchObject({ cause: 'failed', again: false, blocker: 10 })
    expect(asked).toEqual([prEndpoint('o/r', 13)])
  })

  test('past a failed deploy, a revert of that pull request or one naming it as the failure it fixes is let through and recorded like any other', async () => {
    const f = folder(entry(10))
    const failed = mergedPr(10, 'a', FAILED)
    expect(await judgeDeployStop(ask(14), f.store, apiOf({ ...failed, ...openPr(14, 'Reverts o/r#10\r\n') }))).toEqual({ allow: true, recorded: true, past: [10] })
    // Neither of the two has merged yet, so neither holds the other.
    const waiting = { ...failed, ...openPr(14), ...openPr(15) }
    expect(await judgeDeployStop(ask(15), f.store, apiOf({ ...waiting, ...openPr(15, 'One guard was missing.\n\nFixes the overnight deploy of #10') }))).toMatchObject({ allow: true, past: [10] })
    expect(fileOf('o/r', 14, 'entry') in f.files && fileOf('o/r', 15, 'entry') in f.files).toBe(true)
    // One that reverts or fixes some other pull request is held like any other.
    expect(refused(await judgeDeployStop(ask(16), f.store, apiOf({ ...waiting, ...openPr(16, 'Reverts o/r#9\nFixes the overnight deploy of #11') }))).cause).toBe('failed')
  })

  test('past an unconfirmed deploy, a revert or a fix naming it is let through too', async () => {
    const f = folder(entry(10))
    expect(await judgeDeployStop(ask(14), f.store, apiOf({ ...mergedPr(10, 'a', RUNNING), ...openPr(14, 'Fixes the overnight deploy of #10') }))).toEqual({ allow: true, recorded: true, past: [10] })
  })

  test('with two deploys in the way, a pull request gets past only by naming each, and the failed one is said first', async () => {
    const f = folder({ ...entry(10, { at: T - 90_000 }), ...entry(11) })
    const github = { ...mergedPr(10, 'a', RUNNING), ...mergedPr(11, 'b', FAILED) }
    expect(refused(await judgeDeployStop(ask(14), f.store, apiOf({ ...github, ...openPr(14) }))).blocker).toBe(11)
    expect(refused(await judgeDeployStop(ask(14), f.store, apiOf({ ...github, ...openPr(14, 'Fixes the overnight deploy of #11') })))).toMatchObject({ cause: 'unconfirmed', blocker: 10, again: true })
    expect(await judgeDeployStop(ask(14), f.store, apiOf({ ...github, ...openPr(14, 'Reverts o/r#11\nFixes the overnight deploy of #10') }))).toEqual({ allow: true, recorded: true, past: [11, 10] })
  })

  test('a pull request is never held by its own entry, so the last ask before its merge passes after the first', async () => {
    const f = folder()
    const api = apiOf(openPr(12))
    await judgeDeployStop(ask(12), f.store, api)
    expect(await judgeDeployStop({ ...ask(12), now: T + 600_000 }, f.store, api)).toEqual({ allow: true, recorded: true, past: [] })
  })

  test('a deploy that failed while a run was waiting refuses that run at its last ask', async () => {
    const f = folder()
    // Two runs are let through while nothing has deployed.
    await judgeDeployStop(ask(12), f.store, apiOf({ ...openPr(12), ...openPr(13) }))
    await judgeDeployStop(ask(13), f.store, apiOf({ ...openPr(12), ...openPr(13) }))
    // The first merged and its deploy failed before the second asked again.
    expect(refused(await judgeDeployStop(ask(13), f.store, apiOf({ ...mergedPr(12, 'c', FAILED), ...openPr(13) })))).toMatchObject({ cause: 'failed', blocker: 12 })
  })

  test("another repository's failed deploy holds nothing here", async () => {
    const f = folder(entry(10, {}, 'o/other'))
    expect((await judgeDeployStop(ask(12), f.store, apiOf({ ...mergedPr(10, 'a', FAILED, NO_STATUS, 'o/other'), ...openPr(12) }))).allow).toBe(true)
    expect(Object.keys(f.files).sort()).toEqual([fileOf('o/other', 10, 'entry'), fileOf('o/r', 12, 'entry')].sort())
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
  const night = {
    mayDeploy: ['o/free'],
    mergeOnly: [{ repo: 'o/r', mergeDeploys: true, deployingMerge: 'green-pinned' }, { repo: 'o/held', mergeDeploys: true }, { repo: 'o/quiet', mergeDeploys: false, adminMerge: 'green-pinned' }],
    closed: [],
  }
  const place = (own: string): Place => ({ defaultBranch: 'main', currentBranch: 'feature', scripts: null, own })
  const HELPER = 'bash ~/.claude/hooks/lib/merge-when-ready.sh 12 --squash'
  const ADMIN = `gh pr merge 13 --admin --squash --match-head-commit ${sha('a')}`

  test('only a repository that is merge only, whose merge deploys, with deployingMerge', () => {
    expect(deploysPinned(policyOf(night, 'o/r'))).toBe(true)
    for (const repo of ['o/held', 'o/quiet', 'o/free', 'o/unlisted']) expect(deploysPinned(policyOf(night, repo))).toBe(false)
  })

  test('the merges a call makes there in a pinned form, and none anywhere else', () => {
    const both = readCommands(`${HELPER} && ${ADMIN}`)
    expect(pinnedMergesOf(night, both, both.map(() => place('o/r'))).map(m => [m.repo, m.form])).toEqual([['o/r', 'helper'], ['o/r', 'admin']])
    for (const own of ['o/held', 'o/quiet', 'o/free', 'o/unlisted']) expect(pinnedMergesOf(night, both, both.map(() => place(own)))).toEqual([])
    const other = readCommands('git status && gh pr view 12')
    expect(pinnedMergesOf(night, other, other.map(() => place('o/r')))).toEqual([])
  })

  test('a merge there names its pull request by number: the helper by its argument, an admin merge by number or link', () => {
    const one = (command: string) => readCommands(command)[0] as ReturnType<typeof readCommands>[number]
    expect(prOfPinned(one(HELPER), 'helper', 'o/r')).toEqual({ pr: 12 })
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
  const WHEN = etWhen(T - 60_000)

  test('each deploy with how it ended, read from GitHub: failed first with what was held after it, then unconfirmed, live and unmerged', async () => {
    const files = {
      ...entry(10),
      ...entry(11),
      ...entry(12),
      ...entry(13),
      ...entry(20, {}, 'o/other'),
      [fileOf('o/r', 12, 'failed')]: JSON.stringify({ v: 1, repo: 'o/r', pr: 12, at: T, why: `its check deploy is failure on its merge commit ${at12('c')}` }),
      [fileOf('o/r', 15, 'held')]: JSON.stringify({ v: 1, repo: 'o/r', pr: 15, at: T, session: 's2', past: 12 }),
      [fileOf('o/r', 14, 'held')]: JSON.stringify({ v: 1, repo: 'o/r', pr: 14, at: T, session: 's3', past: 12 }),
    }
    const github = { ...mergedPr(10, 'a', DEPLOYED), ...mergedPr(11, 'b', RUNNING), ...mergedPr(12, 'c', DEPLOYED), ...openPr(13), ...mergedPr(20, 'd', DEPLOYED, NO_STATUS, 'o/other') }
    expect(await nightReport(folder(files).store, apiOf(github))).toEqual([
      `o/r: the deploy of PR #12, let through at ${WHEN}, failed (its check deploy is failure on its merge commit ${at12('c')}). Held after it: PR #14, PR #15.`,
      `o/r: the deploy of PR #11, let through at ${WHEN}, is unconfirmed (its check deploy is in_progress on its merge commit ${at12('b')}).`,
      `o/other: the deploy of PR #20, let through at ${WHEN}, is live (every check on its merge commit ${at12('d')} finished and none failed).`,
      `o/r: the deploy of PR #10, let through at ${WHEN}, is live (every check on its merge commit ${at12('a')} finished and none failed).`,
      `o/r: PR #13 was let through at ${WHEN} and GitHub shows it unmerged, so it deployed nothing.`,
    ])
  })

  test('before wake nothing is asked of GitHub: a failure already recorded is said, and the rest wait for the reading at wake', async () => {
    const files = { ...entry(10), ...entry(12), [fileOf('o/r', 12, 'failed')]: JSON.stringify({ v: 1, repo: 'o/r', pr: 12, at: T, why: 'its check deploy is failure' }) }
    expect(await nightReport(folder(files).store, null)).toEqual([
      `o/r: the deploy of PR #12, let through at ${WHEN}, failed (its check deploy is failure).`,
      `o/r: PR #10 was let through at ${WHEN}; how its deploy ended is read from GitHub at wake.`,
    ])
  })

  test('a night with no such merge says nothing, and a record that cannot be read says so', async () => {
    expect(await nightReport(folder().store, apiOf({}))).toEqual([])
    expect(await nightReport(folder({}, { list: 'EACCES: permission denied' }).store, apiOf({}))).toEqual([
      "The record of tonight's deploys could not be read (its folder could not be listed (EACCES: permission denied)), so which merges deployed overnight and how each ended is not known.",
    ])
  })
})
