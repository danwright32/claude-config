import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { BASELINE_KEY, BASELINE_RETAKE_MS, baselineSaid, projectsIn } from '../hooks/baseline.ts'
import { passKey, seededKey } from '../hooks/passes.ts'
import { APP, HOME, KIT, T0, onBranch, start, treeWorld, type T$, type TW } from './world.ts'

type On = Parameters<typeof treeWorld>[1]
const FILE = `${APP}/src/report.ts`
const RAN = { result: 'ran beneath' }
const SITE = '/w/site'
const SHOP = `${HOME}/Apps/Shop`
const SCRATCH = '/private/tmp/claude-501/-w-app/0f0e0d0c/scratchpad/7-fixture/repo'
const FAILED = 'The bigger is better guard could not '

// A Mac whose baseline has not been seeded, with the invented app checked out on a branch.
const mac = ($: T$, on: On, branch = '12-faster-report', issues = [12]) => {
  const w = treeWorld($, on, { unseeded: true })
  w.trees[APP] = onBranch(branch, issues)
  return w
}
const passes = (w: TW) => w.kept('pass:')
const seededLines = (w: TW) => w.decisions().filter(l => l.kind === 'seeded')
const baselineLines = (w: TW) => w.events().filter(l => l.kind === 'baseline')
const said = (w: TW) => w.logs.filter(l => l.includes('now refuses a first change'))
const failures = (w: TW) => w.logs.filter(l => l.startsWith(FAILED))
const edit = (w: TW, $: T$, file = FILE) => w.call($, 'Edit', { file_path: file, old_string: 'a', new_string: 'b' })
const iso = (ms: number) => new Date(ms).toISOString()
const DAY = 24 * 60 * 60 * 1000

test('R14: at the first session start on a Mac every branch whose tip was committed in the last 14 days, and every branch with an open pull request, gets a pass of its own kind, an older branch gets none, one line says how many of each, and a change on a passed branch is not held', KIT, async ($, on) => {
  const w = mac($, on)
  w.tctl.aheadOf = {
    [APP]: ['12-faster-report', { branch: 'spike-layout', tip: T0 - 3 * DAY }, 'main', { branch: '3-old-idea', tip: T0 - 40 * DAY }, { branch: '5-old-with-pr', tip: T0 - 90 * DAY }, { branch: '6-merged-long-ago', tip: T0 - 15 * DAY }],
  }
  w.tctl.lists['*'] = [{ number: 40, headRefName: '31-export' }, { number: 41, headRefName: '12-faster-report' }, { number: 42, headRefName: '5-old-with-pr' }]
  await start($, w)
  expect(passes(w).map(p => p.subject).sort()).toEqual([`${APP}@12-faster-report`, `${APP}@31-export`, `${APP}@5-old-with-pr`, `${APP}@spike-layout`])
  for (const p of passes(w)) expect(p).toMatchObject({ v: 1, kind: 'predates-guard', from: 'tool', lasting: true, agent: null, session: 's1' })
  expect(seededLines(w).map(l => [l.subject, l.why]).sort()).toEqual([
    [`${APP}@12-faster-report`, 'recent-commit'],
    [`${APP}@31-export`, 'open-pull-request'],
    [`${APP}@5-old-with-pr`, 'open-pull-request'],
    [`${APP}@spike-layout`, 'recent-commit'],
  ])
  expect(baselineLines(w)).toHaveLength(1)
  expect(baselineLines(w)[0]).toMatchObject({ jobs: 4, old: 2, days: 14, repositories: 1, unread: 0, unlisted: 0 })
  expect(said(w)).toEqual([baselineSaid({ jobs: 4, old: 2, merged: 0, repositories: 1, unread: [], unlisted: [], unchecked: [] })])
  expect(said(w)[0]).toContain('gave a pass to the 4 jobs already under way here, in 1 repository')
  expect(said(w)[0]).toContain('each is a branch with an open pull request, or one whose newest commit is in the last 14 days and came after any pull request of its that merged')
  expect(said(w)[0]).toContain('It gave no pass to the 2 older branches')
  const listing = w.limits.find(l => l.argv.includes('for-each-ref'))?.argv
  expect(listing).toContain('--no-merged=refs/remotes/origin/main')
  expect(listing).toContain('--format=%(committerdate:unix) %(refname:short)')
  expect(w.store[BASELINE_KEY]).toMatchObject({ v: 1, done: true, jobs: 4, repositories: 1 })
  expect(await edit(w, $)).toEqual(RAN)
  expect(w.events().filter(l => l.kind === 'held')).toEqual([])
  expect(failures(w)).toEqual([])
})

test('an older branch with no open pull request gets no pass from the baseline: a first change there is refused, and the line names how to carry on', KIT, async ($, on) => {
  const w = mac($, on, '3-old-idea', [3])
  w.tctl.aheadOf = { [APP]: [{ branch: '3-old-idea', tip: T0 - 40 * DAY }] }
  await start($, w)
  expect(passes(w)).toEqual([])
  expect(seededLines(w)).toEqual([])
  expect(baselineLines(w)[0]).toMatchObject({ jobs: 0, old: 1 })
  expect(said(w)).toEqual([baselineSaid({ jobs: 0, old: 1, merged: 0, repositories: 1, unread: [], unlisted: [], unchecked: [] })])
  expect(said(w)[0]).toContain('found no job already under way here')
  expect(said(w)[0]).toContain('It gave no pass to the 1 older branch there, which has no commit in the last 14 days and no open pull request: work picked up again on it needs a pass first, like a job that starts now.')
  expect((await edit(w, $)).deny).toContain('3-old-idea in app, which has no pass')
})

// A session start that seeds a hundred passes or so: the clock settles only so much work at a
// time, so it is settled again until the seeding has written its line.
const startAll = async ($: T$, w: TW) => {
  await start($, w)
  for (let i = 0; i < 100 && baselineLines(w).length === 0; i += 1) await w.clock.settle()
}

// The questions gh was asked about which branches have a merged pull request: the branches each one names.
const mergedAsks = (w: TW) =>
  w.counts.gh.filter(a => a[1] === 'api' && a[2] === 'graphql' && a.some(x => x.includes('headRefName'))).map(a => a.filter((x, i) => a[i - 1] === '-f' && /^b\d+=/.test(x)).map(x => x.slice(x.indexOf('=') + 1)))

test('a branch with a commit in the last 14 days whose pull request has merged gets no pass from the baseline, one that also has an open pull request keeps its pass, the line says how many, and a first change on the merged branch is refused', KIT, async ($, on) => {
  const w = mac($, on, 'spike-layout', [])
  w.tctl.aheadOf = { [APP]: ['12-faster-report', { branch: 'spike-layout', tip: T0 - 3 * DAY }, '8-opened-again', 'main', 'probe-12-throwaway', { branch: '3-old-idea', tip: T0 - 40 * DAY }] }
  w.tctl.lists['*'] = [{ number: 44, headRefName: '8-opened-again' }]
  w.tctl.mergedHeads = ['spike-layout', '8-opened-again', '3-old-idea']
  await start($, w)
  expect(passes(w).map(p => p.subject).sort()).toEqual([`${APP}@12-faster-report`, `${APP}@8-opened-again`])
  expect(seededLines(w).map(l => l.subject).sort()).toEqual([`${APP}@12-faster-report`, `${APP}@8-opened-again`])
  // Asked once, of the branches a recent commit alone would pass: not the one with an open pull request, the older one, the default one or a reviewer's.
  expect(mergedAsks(w)).toEqual([['12-faster-report', 'spike-layout']])
  const ask = w.counts.gh.find(a => a[1] === 'api' && a.some(x => x.includes('headRefName'))) as string[]
  expect(ask.slice(0, 7)).toEqual(['gh', 'api', 'graphql', '-F', 'owner={owner}', '-F', 'name={repo}'])
  expect(ask[ask.length - 1]).toBe('query=query($owner:String!,$name:String!,$b0:String!,$b1:String!){repository(owner:$owner,name:$name){b0:pullRequests(headRefName:$b0,states:MERGED,last:1,orderBy:{field:CREATED_AT,direction:ASC}){totalCount nodes{mergedAt}} o0:pullRequests(headRefName:$b0,states:OPEN){totalCount} b1:pullRequests(headRefName:$b1,states:MERGED,last:1,orderBy:{field:CREATED_AT,direction:ASC}){totalCount nodes{mergedAt}} o1:pullRequests(headRefName:$b1,states:OPEN){totalCount}}}')
  expect(baselineLines(w)[0]).toMatchObject({ jobs: 2, old: 1, merged: 1, days: 14, repositories: 1, unread: 0, unlisted: 0, unchecked: 0 })
  expect(said(w)).toEqual([baselineSaid({ jobs: 2, old: 1, merged: 1, repositories: 1, unread: [], unlisted: [], unchecked: [] })])
  expect(said(w)[0]).toContain('each is a branch with an open pull request, or one whose newest commit is in the last 14 days and came after any pull request of its that merged')
  expect(said(w)[0]).toContain('It gave no pass to the 1 branch there whose pull request has merged and which has no commit since that merge, though it has a commit in the last 14 days: more work on it needs a pass first, like a job that starts now.')
  expect(failures(w)).toEqual([])
  expect((await edit(w, $)).deny).toContain('spike-layout in app, which has no pass')
})

test('R13: where GitHub does not say which branches have a merged pull request, the repository is said, every branch there with a commit in the last 14 days still gets a pass, and the baseline is not run again', KIT, async ($, on) => {
  const w = mac($, on)
  w.tctl.aheadOf = { [APP]: ['12-faster-report', { branch: 'spike-layout', tip: T0 - 3 * DAY }, { branch: '3-old-idea', tip: T0 - 40 * DAY }] }
  w.tctl.mergedHeads = 'gh: HTTP 502'
  await start($, w)
  expect(passes(w).map(p => p.subject).sort()).toEqual([`${APP}@12-faster-report`, `${APP}@spike-layout`])
  expect(baselineLines(w)[0]).toMatchObject({ jobs: 2, old: 1, merged: 0, unlisted: 0, unchecked: 1 })
  expect(said(w)).toEqual([baselineSaid({ jobs: 2, old: 1, merged: 0, repositories: 1, unread: [], unlisted: [], unchecked: ['app'] })])
  expect(said(w)[0]).toContain('GitHub did not say which branches of app have a merged pull request, so every branch there with a commit in the last 14 days got a pass, one whose pull request has merged included.')
  expect(said(w)[0]).not.toContain('whose pull request has merged and which')
  expect(said(w)[0]).toContain('or one whose newest commit is in the last 14 days. A job that starts from now on needs a pick.')
  expect(w.store[BASELINE_KEY]).toMatchObject({ done: true })
  expect(await edit(w, $)).toEqual(RAN)
})

// An answer that names no count for a branch is never read as that branch having no merged pull request.
const NONE = '{"totalCount":0,"nodes":[]}'
const NOT_OPEN = '{"totalCount":0}'
const UNREADABLE: [string, string][] = [
  ['is not JSON', 'upstream connect error'],
  ['names no repository', '{"data":{}}'],
  ['leaves a branch out', `{"data":{"repository":{"b0":${NONE},"o0":${NOT_OPEN}}}}`],
  ['gives a count that is not a number', `{"data":{"repository":{"b0":${NONE},"o0":${NOT_OPEN},"b1":{"totalCount":"1","nodes":[{"mergedAt":"2026-12-02T15:00:00Z"}]},"o1":${NOT_OPEN}}}}`],
  ['gives a count below zero', `{"data":{"repository":{"b0":${NONE},"o0":${NOT_OPEN},"b1":{"totalCount":-1,"nodes":[]},"o1":${NOT_OPEN}}}}`],
  ['leaves out whether a branch has an open pull request', `{"data":{"repository":{"b0":${NONE},"o0":${NOT_OPEN},"b1":{"totalCount":1,"nodes":[{"mergedAt":"2026-12-02T15:00:00Z"}]}}}}`],
  ['gives an open count that is not a number', `{"data":{"repository":{"b0":${NONE},"o0":${NOT_OPEN},"b1":{"totalCount":1,"nodes":[{"mergedAt":"2026-12-02T15:00:00Z"}]},"o1":{"totalCount":null}}}}`],
  ['does not say when a merged pull request merged', `{"data":{"repository":{"b0":${NONE},"o0":${NOT_OPEN},"b1":{"totalCount":1,"nodes":[]},"o1":${NOT_OPEN}}}}`],
  ['gives a merge time that is no time', `{"data":{"repository":{"b0":${NONE},"o0":${NOT_OPEN},"b1":{"totalCount":1,"nodes":[{"mergedAt":"soon"}]},"o1":${NOT_OPEN}}}}`],
]
for (const [name, answer] of UNREADABLE)
  test(`R13: an answer about merged pull requests that ${name} is said as GitHub not saying, never read as no branch having merged`, KIT, async ($, on) => {
    const w = mac($, on)
    w.tctl.aheadOf = { [APP]: ['12-faster-report', { branch: 'spike-layout', tip: T0 - 3 * DAY }] }
    w.tctl.mergedHeads = ['spike-layout']
    w.tctl.mergedAnswer = answer
    await start($, w)
    expect(passes(w).map(p => p.subject).sort()).toEqual([`${APP}@12-faster-report`, `${APP}@spike-layout`])
    expect(baselineLines(w)[0]).toMatchObject({ jobs: 2, merged: 0, unchecked: 1 })
    expect(said(w)[0]).toContain('GitHub did not say which branches of app have a merged pull request')
  })

test('more branches than one question holds are asked about in several, and a merged branch named in a later one still gets no pass', KIT, async ($, on) => {
  const w = mac($, on)
  const branches = Array.from({ length: 101 }, (_, i) => `${i + 100}-job`)
  w.tctl.aheadOf = { [APP]: branches }
  w.tctl.mergedHeads = ['100-job', '200-job']
  await startAll($, w)
  expect(mergedAsks(w).map(a => a.length)).toEqual([100, 1])
  expect(mergedAsks(w).flat()).toEqual(branches)
  expect(passes(w)).toHaveLength(99)
  expect(passes(w).map(p => p.subject)).not.toContain(`${APP}@100-job`)
  expect(passes(w).map(p => p.subject)).not.toContain(`${APP}@200-job`)
  expect(baselineLines(w)[0]).toMatchObject({ jobs: 99, merged: 2, unchecked: 0 })
  expect(said(w)[0]).toContain('It gave no pass to the 2 branches there whose pull request has merged and which have no commit since that merge, though each has a commit in the last 14 days: more work on one of them needs a pass first, like a job that starts now.')
})

test('where a later question about merged pull requests fails, no branch of the repository is taken as merged: all with a recent commit get a pass and the repository is said', KIT, async ($, on) => {
  const w = mac($, on)
  const branches = Array.from({ length: 101 }, (_, i) => `${i + 100}-job`)
  w.tctl.aheadOf = { [APP]: branches }
  w.tctl.mergedHeads = ['100-job']
  w.tctl.mergedFailsAfter = 1
  await startAll($, w)
  expect(mergedAsks(w)).toHaveLength(2)
  expect(passes(w)).toHaveLength(101)
  expect(baselineLines(w)[0]).toMatchObject({ jobs: 101, merged: 0, unchecked: 1 })
})

test('a branch whose open pull requests GitHub fails to list keeps its pass where the question says it has an open one, whatever merged from it before, and the line claims nothing false of it', KIT, async ($, on) => {
  const w = mac($, on, '8-opened-again', [8])
  w.tctl.aheadOf = { [APP]: ['12-faster-report', '8-opened-again', 'spike-layout'] }
  w.tctl.lists['*'] = 'gh: HTTP 502'
  w.tctl.openHeads = ['8-opened-again']
  w.tctl.mergedHeads = ['8-opened-again', 'spike-layout']
  await start($, w)
  expect(passes(w).map(p => p.subject).sort()).toEqual([`${APP}@12-faster-report`, `${APP}@8-opened-again`])
  expect(mergedAsks(w)).toEqual([['12-faster-report', '8-opened-again', 'spike-layout']])
  expect(baselineLines(w)[0]).toMatchObject({ jobs: 2, old: 0, merged: 1, unlisted: 1, unchecked: 0 })
  expect(said(w)).toEqual([baselineSaid({ jobs: 2, old: 0, merged: 1, repositories: 1, unread: [], unlisted: ['app'], unchecked: [] })])
  expect(said(w)[0]).toContain('GitHub did not list every open pull request of app, so a branch with an open pull request there got a pass only where this Mac holds the branch.')
  expect(said(w)[0]).not.toContain('so only the branches with a commit in the last 14 days got a pass there')
  expect(await edit(w, $)).toEqual(RAN)
})

test('where GitHub fails to list the open pull requests, an older branch is asked about too: one with an open pull request gets a pass, and one with none, or with only a merged one, gets none', KIT, async ($, on) => {
  const w = mac($, on, '5-old-with-pr', [5])
  w.tctl.aheadOf = { [APP]: ['12-faster-report', { branch: '5-old-with-pr', tip: T0 - 90 * DAY }, { branch: '3-old-idea', tip: T0 - 40 * DAY }, { branch: '6-merged-long-ago', tip: T0 - 15 * DAY }] }
  w.tctl.lists['*'] = 'gh: HTTP 502'
  w.tctl.openHeads = ['5-old-with-pr']
  w.tctl.mergedHeads = [{ branch: '6-merged-long-ago', at: T0 - 14 * DAY }]
  await start($, w)
  expect(passes(w).map(p => p.subject).sort()).toEqual([`${APP}@12-faster-report`, `${APP}@5-old-with-pr`])
  expect(seededLines(w).map(l => [l.subject, l.why]).sort()).toEqual([[`${APP}@12-faster-report`, 'recent-commit'], [`${APP}@5-old-with-pr`, 'open-pull-request']])
  expect(mergedAsks(w)).toEqual([['12-faster-report', '5-old-with-pr', '3-old-idea', '6-merged-long-ago']])
  expect(baselineLines(w)[0]).toMatchObject({ jobs: 2, old: 2, merged: 0, unlisted: 1, unchecked: 0 })
  expect(said(w)[0]).toContain('It gave no pass to the 2 older branches there, which have no commit in the last 14 days and no open pull request:')
  expect(await edit(w, $)).toEqual(RAN)
})

test('R13: where GitHub neither lists the open pull requests nor answers the question, the line does not say an older branch has no open pull request, and says one with an open pull request got no pass', KIT, async ($, on) => {
  const w = mac($, on, '5-old-with-pr', [5])
  w.tctl.aheadOf = { [APP]: ['12-faster-report', { branch: '5-old-with-pr', tip: T0 - 90 * DAY }] }
  w.tctl.lists['*'] = 'gh: HTTP 502'
  w.tctl.openHeads = ['5-old-with-pr']
  w.tctl.mergedHeads = 'gh: HTTP 502'
  await start($, w)
  expect(passes(w).map(p => p.subject)).toEqual([`${APP}@12-faster-report`])
  expect(baselineLines(w)[0]).toMatchObject({ jobs: 1, old: 1, merged: 0, unlisted: 1, unchecked: 1 })
  expect(said(w)[0]).toContain('It gave no pass to the 1 older branch there, which has no commit in the last 14 days: work picked up again on it needs a pass first, like a job that starts now.')
  expect(said(w)[0]).not.toContain('and no open pull request')
  expect(said(w)[0]).toContain('GitHub did not list every open pull request of app, so a branch there with no commit in the last 14 days got no pass, one with an open pull request included.')
  expect((await edit(w, $)).deny).toContain('5-old-with-pr in app, which has no pass')
})

// A list as long as gh was asked for may have been cut there, so it is not taken for the whole of it.
for (const [rows, isWhole] of [[200, false], [199, true]] as const)
  test(`a list of ${rows} open pull requests is ${isWhole ? 'taken as all of them: an older branch is not asked about' : 'not taken as all of them: the repository is said, and an older branch whose open pull request is past the list still gets its pass'}`, KIT, async ($, on) => {
    const w = mac($, on, '5-old-with-pr', [5])
    w.tctl.aheadOf = { [APP]: [{ branch: '5-old-with-pr', tip: T0 - 90 * DAY }, { branch: '3-old-idea', tip: T0 - 40 * DAY }] }
    w.tctl.lists['*'] = Array.from({ length: rows }, (_, i) => ({ number: 1000 + i, headRefName: `${i + 100}-listed` }))
    w.tctl.openHeads = ['5-old-with-pr']
    await startAll($, w)
    expect(w.counts.gh.find(a => a[1] === 'pr' && a[2] === 'list')).toContain('200')
    expect(mergedAsks(w)).toEqual(isWhole ? [] : [['5-old-with-pr', '3-old-idea']])
    expect(passes(w).map(p => p.subject).includes(`${APP}@5-old-with-pr`)).toBe(!isWhole)
    expect(passes(w)).toHaveLength(isWhole ? rows : rows + 1)
    expect(baselineLines(w)[0]).toMatchObject(isWhole ? { jobs: rows, old: 2, unlisted: 0, unchecked: 0 } : { jobs: rows + 1, old: 1, unlisted: 1, unchecked: 0 })
    expect((said(w)[0] ?? '').includes('GitHub did not list every open pull request of app')).toBe(!isWhole)
  })

test('where gh is cut off listing the open pull requests, GitHub is not asked the question as well: the seeding waits once, every branch with a recent commit gets a pass, and both are said', KIT, async ($, on) => {
  const w = mac($, on)
  w.tctl.aheadOf = { [APP]: ['12-faster-report', 'spike-layout', { branch: '3-old-idea', tip: T0 - 40 * DAY }] }
  w.tctl.hangs = argv => argv[0] === 'gh' && argv[1] !== 'auth'
  w.tctl.mergedHeads = ['spike-layout']
  await $.session.start({ cwd: APP, surface: 'cli', isInteractive: true } as never)
  // One wait at gh's limit ends the seeding: a second would leave it under way here.
  await w.clock.advance(21_000)
  await w.clock.settle()
  expect(w.store[BASELINE_KEY]).toMatchObject({ done: true, jobs: 2 })
  expect(mergedAsks(w)).toEqual([])
  expect(w.limits.filter(l => l.argv[0] === 'gh' && l.argv[1] !== 'auth')).toHaveLength(1)
  expect(passes(w).map(p => p.subject).sort()).toEqual([`${APP}@12-faster-report`, `${APP}@spike-layout`])
  expect(baselineLines(w)[0]).toMatchObject({ jobs: 2, old: 1, merged: 0, unlisted: 1, unchecked: 1 })
  expect(said(w)[0]).toContain('GitHub did not say which branches of app have a merged pull request')
})

// A branch is finished only where nothing was committed on it after its newest merge: both sides
// of that line, reached by moving the tip and by moving the merge.
const SINCE: [string, number, number, boolean][] = [
  ['a tip committed in the second its pull request merged', T0 - 3 * DAY, T0 - 3 * DAY, false],
  ['a tip committed a second before its pull request merged', T0 - 3 * DAY - 1000, T0 - 3 * DAY, false],
  ['a tip committed a second after its pull request merged', T0 - 3 * DAY + 1000, T0 - 3 * DAY, true],
  ['a tip committed today on a branch whose pull request merged a year ago', T0, T0 - 365 * DAY, true],
  ['a tip committed 3 days ago on a branch whose pull request merged 2 days ago', T0 - 3 * DAY, T0 - 2 * DAY, false],
]
for (const [name, tip, at, isPassed] of SINCE)
  test(`a branch whose pull request has merged is judged by whether it holds a commit since that merge: ${name} ${isPassed ? 'gets a pass' : 'gets none'}`, KIT, async ($, on) => {
    const w = mac($, on, 'staging', [])
    w.tctl.aheadOf = { [APP]: [{ branch: 'staging', tip }] }
    w.tctl.mergedHeads = [{ branch: 'staging', at }]
    await start($, w)
    expect(passes(w).map(p => p.subject)).toEqual(isPassed ? [`${APP}@staging`] : [])
    expect(baselineLines(w)[0]).toMatchObject(isPassed ? { jobs: 1, merged: 0, unchecked: 0 } : { jobs: 0, merged: 1, unchecked: 0 })
    const first = await edit(w, $)
    if (isPassed) expect(first).toEqual(RAN)
    else expect(first.deny).toContain('which has no pass')
  })

test('GitHub is not asked which branches have a merged pull request where no branch would get a pass for a recent commit alone', KIT, async ($, on) => {
  const w = mac($, on)
  w.tctl.aheadOf = { [APP]: ['12-faster-report', { branch: '3-old-idea', tip: T0 - 40 * DAY }] }
  w.tctl.lists['*'] = [{ number: 41, headRefName: '12-faster-report' }]
  w.tctl.mergedHeads = 'gh must not be asked'
  await start($, w)
  expect(mergedAsks(w)).toEqual([])
  expect(baselineLines(w)[0]).toMatchObject({ jobs: 1, old: 1, merged: 0, unchecked: 0 })
})

test('a repository with no remote is not asked about pull requests, open or merged, and its branches with a recent commit get a pass', KIT, async ($, on) => {
  const w = mac($, on)
  w.trees[APP] = onBranch('12-faster-report', [12], { remote: null })
  w.tctl.aheadOf = { [APP]: ['12-faster-report'] }
  w.tctl.mergedHeads = 'gh must not be asked'
  await start($, w)
  expect(w.counts.gh.filter(a => a[1] !== 'auth')).toEqual([])
  expect(baselineLines(w)[0]).toMatchObject({ jobs: 1, merged: 0, unlisted: 0, unchecked: 0 })
})

// The 14 days run from the tip's commit time to the clock's reading when the baseline is seeded,
// so each side of the line is reached by moving the tip and by moving the clock.
const EDGE: [string, number, number, boolean][] = [
  ['a tip committed 14 days to the second before the seeding', T0 - 14 * DAY, 0, true],
  ['a tip committed a second inside the 14 days', T0 - 14 * DAY + 1000, 0, true],
  ['a tip committed a second past the 14 days', T0 - 14 * DAY - 1000, 0, false],
  ['a tip committed 13 days before a seeding that runs 2 days late', T0 - 13 * DAY, 2 * DAY, false],
  ['a tip committed 13 days before a seeding that runs half a day late', T0 - 13 * DAY, DAY / 2, true],
  ['a tip committed after the seeding by this Mac\'s clock', T0 + 5 * 60 * 1000, 0, true],
]
for (const [name, tip, late, isPassed] of EDGE)
  test(`the 14 days are measured from the branch tip's commit time to when the baseline is seeded: ${name} ${isPassed ? 'gets a pass' : 'gets none'}`, KIT, async ($, on) => {
    const w = mac($, on, 'spike-layout', [])
    w.tctl.aheadOf = { [APP]: [{ branch: 'spike-layout', tip }] }
    if (late > 0) await w.clock.advance(late)
    await start($, w)
    expect(passes(w).map(p => p.subject)).toEqual(isPassed ? [`${APP}@spike-layout`] : [])
    expect(baselineLines(w)[0]).toMatchObject(isPassed ? { jobs: 1, old: 0 } : { jobs: 0, old: 1 })
    const first = await edit(w, $)
    if (isPassed) expect(first).toEqual(RAN)
    else expect(first.deny).toContain('which has no pass')
  })

for (const tip of ['', 'soon', '-5', '1.5', '17e9', '0x10'])
  test(`R13: a branch whose tip git gives no commit time for (${JSON.stringify(tip)}) is never taken for a recent one: the repository is said as one whose branches could not be read, and no branch there gets a pass`, KIT, async ($, on) => {
    const w = mac($, on)
    w.tctl.aheadOf = { [APP]: ['12-faster-report', { branch: 'spike-layout', tip }] }
    await start($, w)
    expect(passes(w)).toEqual([])
    expect(baselineLines(w)[0]).toMatchObject({ jobs: 0, old: 0, unread: 1 })
    expect(said(w)[0]).toContain('It could not read the branches of app, so a job already under way there has no pass')
    expect(failures(w).filter(l => l.includes('list the branches under way in app'))).toHaveLength(1)
    expect(failures(w)[0]).toContain('spike-layout')
    expect((await edit(w, $)).deny).toContain('which has no pass')
  })

test('a Mac whose baseline was seeded under the older rule is not seeded again and keeps the passes it gave: an old branch passed then is still passed, and git is not asked for the branches', KIT, async ($, on) => {
  const w = mac($, on, '3-old-idea', [3])
  const subject = `${APP}@3-old-idea`
  w.land(BASELINE_KEY, { v: 1, at: iso(T0 - DAY), session: 's0', done: true, jobs: 1, repositories: 1 })
  w.land(await seededKey(subject), { v: 1, subject, kind: 'predates-guard', from: 'tool', at: iso(T0 - DAY), session: 's0', headless: false, agent: null, lasting: true, used: iso(T0 - DAY) })
  w.tctl.aheadOf = { [APP]: [{ branch: '3-old-idea', tip: T0 - 40 * DAY }] }
  await start($, w)
  expect(await edit(w, $)).toEqual(RAN)
  expect(passes(w)).toHaveLength(1)
  expect(baselineLines(w)).toEqual([])
  expect(said(w)).toEqual([])
  expect(w.limits.filter(l => l.argv.includes('for-each-ref'))).toEqual([])
})

test('a seeded pass is its branch\'s alone: a branch that names no issue is passed in a later session too, and no pick is counted for it', KIT, async ($, on) => {
  const w = mac($, on, 'spike-layout', [])
  w.tctl.aheadOf = { [APP]: ['spike-layout'] }
  await start($, w)
  expect(Object.keys(w.store).filter(k => k.startsWith('pass:'))).toEqual([await seededKey(`${APP}@spike-layout`)])
  w.tctl.session = 's2'
  expect(await edit(w, $)).toEqual(RAN)
  expect(w.decisions().filter(l => l.kind === 'picked' || l.kind === 'claimed')).toEqual([])
})

test('the baseline is seeded once on a Mac: a second session start seeds and says nothing, and a job that starts afterwards is refused', KIT, async ($, on) => {
  const w = mac($, on)
  w.tctl.aheadOf = { [APP]: ['12-faster-report'] }
  await start($, w)
  expect(passes(w)).toHaveLength(1)
  w.tctl.aheadOf = { [APP]: ['12-faster-report', '13-new-job'] }
  w.trees[APP] = onBranch('13-new-job', [13])
  w.tctl.session = 's2'
  await start($, w)
  expect(passes(w)).toHaveLength(1)
  expect(said(w)).toHaveLength(1)
  expect(baselineLines(w)).toHaveLength(1)
  expect((await edit(w, $)).deny).toContain('13-new-job in app, which has no pass')
})

test('the default branch, a branch with nothing ahead, a branch ending -throwaway and every branch under review/ get no pass: the line says no job was found, and a first change is still refused', KIT, async ($, on) => {
  const w = mac($, on)
  w.tctl.aheadOf = { [APP]: ['main', 'review-12-1-throwaway', 'review/12-1-lab-clean'] }
  w.tctl.lists['*'] = [{ number: 43, headRefName: 'review/12-2-lab-clean' }]
  await start($, w)
  expect(passes(w)).toEqual([])
  expect(seededLines(w)).toEqual([])
  expect(said(w)).toEqual([baselineSaid({ jobs: 0, old: 0, merged: 0, repositories: 1, unread: [], unlisted: [], unchecked: [] })])
  expect(said(w)[0]).toContain('found no job already under way here')
  expect((await edit(w, $)).deny).toContain('which has no pass')
  expect(w.store[BASELINE_KEY]).toMatchObject({ done: true, jobs: 0 })
})

test('the repositories looked in are the folders the events file says sessions started in, the projects of the Mac\'s list and this session\'s folder, and one under a temp folder is left out', KIT, async ($, on) => {
  const w = treeWorld($, on, { unseeded: true })
  w.trees[APP] = onBranch('main', [])
  w.trees[SITE] = onBranch('7-nav', [7], { main: SITE })
  w.trees[SHOP] = onBranch('main', [], { main: SHOP, remote: null })
  w.trees[SCRATCH] = onBranch('x', [], { main: SCRATCH })
  w.tctl.aheadOf = { [SITE]: ['7-nav'], [SHOP]: ['9-cart'], [SCRATCH]: ['x'] }
  w.tctl.projects = ['This Mac\'s projects.', '', '- `~/Apps/Shop`: an invented shop.', '- `~/Apps/Gone`: a project that is not on disk.'].join('\n')
  w.appended[`${w.dir}/events.jsonl`] = [{ v: 1, kind: 'loaded', cwd: `${SITE}/src` }, { v: 1, kind: 'loaded', cwd: SCRATCH }, { v: 1, kind: 'loaded', cwd: `${SITE}/src` }].map(l => `${JSON.stringify(l)}\n`).join('')
  await start($, w)
  expect(passes(w).map(p => p.subject).sort()).toEqual([`${SHOP}@9-cart`, `${SITE}@7-nav`].sort())
  expect(baselineLines(w)[0]).toMatchObject({ jobs: 2, repositories: 3 })
  // A repository with no remote has no pull request to list.
  expect(w.counts.gh.filter(argv => argv.includes('list')).length).toBe(2)
  expect(failures(w)).toEqual([])
})

test('a folder under a system temp folder and a folder no longer on disk are left out before mod-kit is asked where they are', KIT, async ($, on) => {
  const w = treeWorld($, on, { unseeded: true })
  w.trees[APP] = onBranch('main', [])
  w.trees[SITE] = onBranch('7-nav', [7], { main: SITE })
  w.trees[SCRATCH] = onBranch('x', [], { main: SCRATCH })
  w.tctl.aheadOf = { [SITE]: ['7-nav'], [SCRATCH]: ['x'] }
  w.tctl.projects = '- `~/Apps/Gone`: a project that is not on disk.'
  const loaded = [`${SITE}/src`, SCRATCH, '/private/var/folders/3z/g1qn46g5/T/tmp.Jx3/clone1', '/w/removed/src', '/tmp/claude-suite/7/run']
  w.appended[`${w.dir}/events.jsonl`] = loaded.map(cwd => `${JSON.stringify({ v: 1, kind: 'loaded', cwd })}\n`).join('')
  await start($, w)
  expect(w.reads.branch).toContain(`${SITE}/src`)
  for (const left of [SCRATCH, '/private/var/folders/3z/g1qn46g5/T/tmp.Jx3/clone1', '/w/removed/src', '/tmp/claude-suite/7/run', `${HOME}/Apps/Gone`]) expect(w.reads.branch).not.toContain(left)
  expect(passes(w).map(p => p.subject)).toEqual([`${SITE}@7-nav`])
  expect(baselineLines(w)[0]).toMatchObject({ jobs: 1, repositories: 2 })
  expect(failures(w)).toEqual([])
})

test('work in flight is not held while the baseline is being seeded: a first change with no pass sent before the seeding ends runs with a let-through line saying why, and gets its pass when the seeding ends', KIT, async ($, on) => {
  const w = mac($, on)
  w.tctl.aheadOf = { [APP]: ['12-faster-report'] }
  // GitHub is slow to list the pull requests, so the seeding is still under way when the change is sent.
  w.tctl.hangs = argv => argv[0] === 'gh' && argv.includes('list')
  await $.session.start({ cwd: APP, surface: 'cli', isInteractive: true } as never)
  await w.clock.advance(1_000)
  expect(w.store[BASELINE_KEY]).toMatchObject({ done: false })
  expect(passes(w)).toEqual([])
  expect(await $.tool.call({ tool: 'Edit', tool_use_id: 'c1', file_path: FILE, old_string: 'a', new_string: 'b' } as never)).toEqual(RAN)
  await w.clock.settle()
  const through = w.events().filter(l => l.kind === 'let-through')
  expect(through).toHaveLength(1)
  expect(through[0]).toMatchObject({ subject: `${APP}@12-faster-report`, tool: 'Edit', file: 'src/report.ts', why: 'baseline-seeding', held: 'no-pass', agent: null })
  expect(w.events().filter(l => l.kind === 'held')).toEqual([])
  // gh is given up on at its own limit, for each account asked, and the seeding ends.
  await w.clock.advance(120_000)
  await w.clock.settle()
  expect(w.store[BASELINE_KEY]).toMatchObject({ done: true, jobs: 1 })
  expect(passes(w)).toHaveLength(1)
  expect(await edit(w, $)).toEqual(RAN)
  expect(w.events().filter(l => l.kind === 'let-through')).toHaveLength(1)
})

test('a seeding another session left unfinished lets a first change with no pass through only until its retake time, and one held for any other reason is refused throughout', KIT, async ($, on) => {
  const w = mac($, on)
  w.land(BASELINE_KEY, { v: 1, at: iso(T0 - 1000), session: 's0', done: false })
  await start($, w)
  expect(await edit(w, $)).toEqual(RAN)
  expect(await edit(w, $, `${APP}/src/other.ts`)).toEqual(RAN)
  expect(w.events().filter(l => l.kind === 'let-through').map(l => [l.why, l.held])).toEqual([['baseline-seeding', 'no-pass']])
  expect(w.events().filter(l => l.kind === 'would-have-held')).toHaveLength(1)
  // A pass that ended is a job that finished, which no baseline passes again.
  const ended = { v: 1, subject: `${APP}@8-old-job`, kind: 'released', from: 'tool', at: iso(T0 - 5000), session: 's0', headless: true, agent: null, lasting: true, used: iso(T0 - 5000), ended: { at: iso(T0 - 2000), why: 'merged', pr: 30 } }
  w.land(await passKey(ended.subject, true, 's1'), ended)
  w.trees[APP] = onBranch('8-old-job', [8])
  expect((await edit(w, $)).deny).toContain('whose pass has ended')
  w.trees[APP] = onBranch('12-faster-report', [12])
  await w.clock.advance(BASELINE_RETAKE_MS)
  expect((await edit(w, $)).deny).toContain('which has no pass')
  expect(w.events().filter(l => l.kind === 'held').map(l => l.why)).toEqual(['pass-ended', 'no-pass'])
})

test('projectsIn reads each project the list names by its path, from the home folder or the root, and nothing else', () => {
  const text = ['- `~/Apps/Shop`: Next.js.', '- `/w/site`: a site.', 'On this Mac: `~/not-a-row`', '- no path here', '- `relative/path`: no'].join('\n')
  expect(projectsIn(text, HOME)).toEqual([`${HOME}/Apps/Shop`, '/w/site'])
})

test('a branch that already holds a live pass keeps it, and one whose pass ended at its merge gets none', KIT, async ($, on) => {
  const w = mac($, on)
  const exempt = { v: 1, subject: `${APP}@12-faster-report`, kind: 'exempt', from: 'tool', at: iso(T0 - 1000), session: 's0', headless: false, agent: null, lasting: true, used: iso(T0 - 1000), exempt: { reason: 'small mechanical edit', why: 'renaming one helper', files: [], lines: 0 } }
  const merged = { v: 1, subject: `${APP}@8-old-job`, kind: 'released', from: 'tool', at: iso(T0 - 5000), session: 's0', headless: true, agent: null, lasting: true, used: iso(T0 - 5000), ended: { at: iso(T0 - 2000), why: 'merged', pr: 30 } }
  w.land(await passKey(exempt.subject, true, 's1'), exempt)
  w.land(await passKey(merged.subject, true, 's1'), merged)
  w.tctl.aheadOf = { [APP]: ['12-faster-report', '8-old-job'] }
  await start($, w)
  expect(passes(w).map(p => [p.subject, p.kind]).sort()).toEqual([
    [`${APP}@12-faster-report`, 'exempt'],
    [`${APP}@8-old-job`, 'released'],
  ])
  expect(seededLines(w)).toEqual([])
  expect(baselineLines(w)[0]).toMatchObject({ jobs: 0, standing: 1, ended: 1 })
})

test('only a seeded pass passes a branch that names no issue from its branch\'s own key: another kind kept there passes nothing', KIT, async ($, on) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('spike-layout', [])
  const subject = `${APP}@spike-layout`
  w.land(await seededKey(subject), { v: 1, subject, kind: 'released', from: 'tool', at: iso(T0), session: 's0', headless: true, agent: null, lasting: true, used: iso(T0) })
  await start($, w)
  expect((await edit(w, $)).deny).toContain('spike-layout in app, which has no pass')
})

test('R13: a repository whose branches git cannot list and one whose pull requests GitHub does not list are each said, the rest is seeded, and the baseline is not run again', KIT, async ($, on) => {
  const w = mac($, on)
  w.trees[SITE] = onBranch('7-nav', [7], { main: SITE })
  w.tctl.aheadOf = { [APP]: 'fatal: bad object refs/remotes/origin/main', [SITE]: ['7-nav'] }
  w.tctl.lists['*'] = 'gh: not signed in'
  w.tctl.mergedHeads = 'gh: not signed in'
  w.appended[`${w.dir}/events.jsonl`] = `${JSON.stringify({ v: 1, kind: 'loaded', cwd: SITE })}\n`
  await start($, w)
  expect(passes(w).map(p => p.subject)).toEqual([`${SITE}@7-nav`])
  expect(baselineLines(w)[0]).toMatchObject({ jobs: 1, repositories: 2, unread: 1, unlisted: 1, unchecked: 1 })
  expect(said(w)).toEqual([baselineSaid({ jobs: 1, old: 0, merged: 0, repositories: 2, unread: ['app'], unlisted: ['site'], unchecked: ['site'] })])
  expect(said(w)[0]).toContain('It could not read the branches of app, so a job already under way there has no pass')
  expect(said(w)[0]).toContain('GitHub did not list every open pull request of site, so a branch there with no commit in the last 14 days got no pass, one with an open pull request included.')
  expect(said(w)[0]).toContain('GitHub did not say which branches of site have a merged pull request')
  expect(w.store[BASELINE_KEY]).toMatchObject({ done: true })
  expect((await edit(w, $)).deny).toContain('which has no pass')
})

test('R13: a checkout git cannot place is said as one whose branches could not be read, never left out without a word, and the rest is seeded', KIT, async ($, on) => {
  const w = mac($, on)
  w.trees[SITE] = onBranch('7-nav', [7], { main: SITE })
  w.tctl.unplaced = [SITE]
  w.tctl.aheadOf = { [APP]: ['12-faster-report'], [SITE]: ['7-nav'] }
  w.appended[`${w.dir}/events.jsonl`] = [`${SITE}/src`, SITE].map(cwd => `${JSON.stringify({ v: 1, kind: 'loaded', cwd })}\n`).join('')
  await start($, w)
  expect(passes(w).map(p => p.subject)).toEqual([`${APP}@12-faster-report`])
  expect(baselineLines(w)[0]).toMatchObject({ jobs: 1, repositories: 1, unread: 1 })
  expect(said(w)).toEqual([baselineSaid({ jobs: 1, old: 0, merged: 0, repositories: 1, unread: ['site'], unlisted: [], unchecked: [] })])
  expect(said(w)[0]).toContain('It could not read the branches of site, so a job already under way there has no pass')
  expect(failures(w).filter(l => l.includes('find the repository of site'))).toHaveLength(1)
  expect(failures(w)[0]).toContain('git could not list its worktrees')
})

test('assume it runs twice: a seeding another start took over is finished by that start alone, so this one writes no baseline line and says nothing, and the passes it gave stand', KIT, async ($, on) => {
  const w = mac($, on)
  w.tctl.aheadOf = { [APP]: ['12-faster-report'] }
  // Another session start takes the seeding over just after this one took it.
  w.tctl.faultsOn = BASELINE_KEY
  w.tctl.over = { value: { v: 1, at: iso(T0 + 1), session: 's9', done: false } }
  await start($, w)
  expect(passes(w)).toHaveLength(1)
  expect(w.store[BASELINE_KEY]).toMatchObject({ session: 's9', done: false })
  expect(baselineLines(w)).toEqual([])
  expect(said(w)).toEqual([])
  expect(failures(w)).toEqual([])
})

test('R13: where the record that the baseline was seeded cannot be written, the failure says the passes it gave stand, and no line says the baseline is done', KIT, async ($, on) => {
  const w = mac($, on)
  w.tctl.aheadOf = { [APP]: ['12-faster-report'] }
  w.tctl.faultsOn = BASELINE_KEY
  w.tctl.writeFailsAt = 2
  await start($, w)
  expect(passes(w)).toHaveLength(1)
  expect(failures(w)).toHaveLength(1)
  expect(failures(w)[0]).toContain(`${FAILED}record that its baseline was seeded`)
  expect(failures(w)[0]).toContain('the 1 pass it gave stands')
  expect(failures(w)[0]).not.toContain('no job already under way was given a pass')
  expect(baselineLines(w)).toEqual([])
  expect(said(w)).toEqual([])
  expect(w.store[BASELINE_KEY]).toMatchObject({ done: false })
})

test('assume it runs twice: a start that finds another session seeding does nothing, and one that finds a seeding left unfinished takes it over', KIT, async ($, on) => {
  const w = mac($, on)
  w.tctl.aheadOf = { [APP]: ['12-faster-report'] }
  w.land(BASELINE_KEY, { v: 1, at: iso(T0 - 1000), session: 's0', done: false })
  await start($, w)
  expect(passes(w)).toEqual([])
  expect(said(w)).toEqual([])
  await w.clock.advance(BASELINE_RETAKE_MS)
  w.tctl.session = 's2'
  await start($, w)
  expect(passes(w)).toHaveLength(1)
  expect(w.store[BASELINE_KEY]).toMatchObject({ done: true, session: 's2', jobs: 1 })
})

test('a seeding left unfinished whose time cannot be read is taken as left long ago: the next start takes it over at once', KIT, async ($, on) => {
  const w = mac($, on)
  w.tctl.aheadOf = { [APP]: ['12-faster-report'] }
  w.land(BASELINE_KEY, { v: 1, at: 'not a time', session: 's0', done: false })
  w.tctl.session = 's2'
  await start($, w)
  expect(passes(w)).toHaveLength(1)
  expect(w.store[BASELINE_KEY]).toMatchObject({ done: true, session: 's2', jobs: 1 })
})

test('a seeding left unfinished whose time cannot be read lets no first change with no pass through: it is held', KIT, async ($, on) => {
  const w = mac($, on)
  w.land(BASELINE_KEY, { v: 1, at: 'not a time', session: 's0', done: false })
  // The store refuses the take, so the unreadable seeding is still the one the edit meets.
  w.tctl.faultsOn = BASELINE_KEY
  w.tctl.writeFailsAt = 1
  await start($, w)
  expect(w.store[BASELINE_KEY]).toMatchObject({ at: 'not a time', done: false })
  expect((await edit(w, $)).deny).toContain('which has no pass')
  expect(w.events().filter(l => l.kind === 'let-through')).toEqual([])
})

test('R13: where the store cannot keep the baseline\'s record the failure is said and nothing is seeded', KIT, async ($, on) => {
  const w = mac($, on)
  w.tctl.aheadOf = { [APP]: ['12-faster-report'] }
  w.tctl.faultsOn = BASELINE_KEY
  w.tctl.writeFailsAt = 1
  await start($, w)
  expect(passes(w)).toEqual([])
  expect(failures(w).filter(l => l.includes('seed its baseline'))).toHaveLength(1)
  expect(said(w)).toEqual([])
})
