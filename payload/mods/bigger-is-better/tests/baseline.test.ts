import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { BASELINE_ASKS, BASELINE_KEY, BASELINE_RECENT_DAYS, BASELINE_RETAKE_MS, BASELINE_RULE, BASELINE_TRIES, againSaid, baselineSaid, projectsIn } from '../hooks/baseline.ts'
import { PASS_KINDS, passKey, seededKey } from '../hooks/passes.ts'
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
  expect(said(w)).toEqual([baselineSaid({ jobs: 4, old: 2, merged: 0, repositories: 1, unread: [], unlisted: [], unchecked: [], unasked: [] })])
  expect(said(w)[0]).toContain('gave a pass to the 4 jobs already under way here, in 1 repository')
  expect(said(w)[0]).toContain('each is a branch with an open pull request, or one whose newest commit is in the last 14 days and came after any pull request of its that merged')
  expect(said(w)[0]).toContain('It gave no pass to the 2 older branches')
  const listing = w.limits.find(l => l.argv.includes('for-each-ref'))?.argv
  expect(listing).toContain('--no-merged=refs/remotes/origin/main')
  expect(listing).toContain('--format=%(committerdate:unix) %(refname:short)')
  expect(w.store[BASELINE_KEY]).toMatchObject({ v: 1, done: true, jobs: 4, repositories: 1, rule: BASELINE_RULE, read: [APP], unread: [] })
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
  expect(said(w)).toEqual([baselineSaid({ jobs: 0, old: 1, merged: 0, repositories: 1, unread: [], unlisted: [], unchecked: [], unasked: [] })])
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
  expect(said(w)).toEqual([baselineSaid({ jobs: 2, old: 1, merged: 1, repositories: 1, unread: [], unlisted: [], unchecked: [], unasked: [] })])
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
  expect(said(w)).toEqual([baselineSaid({ jobs: 2, old: 1, merged: 0, repositories: 1, unread: [], unlisted: [], unchecked: ['app'], unasked: [] })])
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
  expect(said(w)).toEqual([baselineSaid({ jobs: 2, old: 0, merged: 1, repositories: 1, unread: [], unlisted: ['app'], unchecked: [], unasked: [] })])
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
  expect(said(w)[0]).toContain('GitHub said nothing of the open pull requests of app, so a branch there with no commit in the last 14 days got no pass, one with an open pull request included, until GitHub answers')
  expect((await edit(w, $)).deny).toContain('5-old-with-pr in app, which has no pass')
})

test('#5051: where GitHub neither lists the open pull requests nor answers the question at the first seeding, the repository is owed in the record and said, a start ten minutes on asks GitHub again, and once it answers the older branch whose pull request was opened by the first seeding gets its pass while one opened since gets none, and the pass it gave a branch GitHub then says merged with nothing committed since is ended', KIT, async ($, on) => {
  const w = mac($, on, '5-old-with-pr', [5])
  w.tctl.aheadOf = { [APP]: ['12-faster-report', { branch: '5-old-with-pr', tip: T0 - 90 * DAY }, { branch: '3-old-idea', tip: T0 - 40 * DAY }, { branch: '7-old-opened-since', tip: T0 - 60 * DAY }, { branch: '6-merged-since', tip: T0 - 2 * DAY }] }
  w.tctl.lists['*'] = 'gh: not signed in'
  w.tctl.mergedHeads = 'gh: not signed in'
  await start($, w)
  expect(passes(w).map(p => p.subject).sort()).toEqual([`${APP}@12-faster-report`, `${APP}@6-merged-since`])
  expect(w.store[BASELINE_KEY]).toMatchObject({ done: true, rule: BASELINE_RULE, read: [APP], unread: [], unasked: [APP] })
  expect(baselineLines(w)[0]).toMatchObject({ jobs: 2, old: 3, unlisted: 1, unchecked: 1, unaskedIn: 1 })
  expect(said(w)).toEqual([baselineSaid({ jobs: 2, old: 3, merged: 0, repositories: 1, unread: [], unlisted: ['app'], unchecked: ['app'], unasked: ['app'] })])
  expect(said(w)[0]).toContain('GitHub said nothing of the open pull requests of app, so a branch there with no commit in the last 14 days got no pass, one with an open pull request included, until GitHub answers: a session start ten minutes on asks again.')
  expect(said(w)[0]).not.toContain('GitHub did not list every open pull request of app')
  expect((await edit(w, $)).deny).toContain('5-old-with-pr in app, which has no pass')
  // Inside ten minutes of the first seeding GitHub is not asked again.
  const asked = w.counts.gh.filter(a => a[1] === 'pr' && a[2] === 'list').length
  w.tctl.session = 's2'
  await start($, w)
  expect(w.counts.gh.filter(a => a[1] === 'pr' && a[2] === 'list')).toHaveLength(asked)
  // Ten minutes on GitHub answers, dating each open pull request.
  w.tctl.lists['*'] = [
    { number: 51, headRefName: '5-old-with-pr', createdAt: iso(T0 - 30 * DAY).replace('.000Z', 'Z') },
    { number: 77, headRefName: '7-old-opened-since', createdAt: iso(T0 + 60_000).replace('.000Z', 'Z') },
  ]
  w.tctl.mergedHeads = [{ branch: '6-merged-since', at: T0 - DAY }]
  await w.clock.advance(BASELINE_RETAKE_MS)
  w.tctl.session = 's3'
  await start($, w)
  expect(w.counts.gh.filter(a => a[1] === 'pr' && a[2] === 'list')).toHaveLength(asked + 1)
  expect(passes(w).map(p => p.subject).sort()).toEqual([`${APP}@12-faster-report`, `${APP}@5-old-with-pr`])
  const again = w.events().filter(l => l.kind === 'baseline-again')
  expect(again).toHaveLength(1)
  expect(again[0]).toMatchObject({ whole: false, added: 1, since: 1, ended: 1, kept: 1, unasked: 0, unaskedIn: 0 })
  expect(w.events().filter(l => l.kind === 'pass-ended').map(l => l.subject)).toEqual([`${APP}@6-merged-since`])
  expect(w.store[BASELINE_KEY]).toMatchObject({ rule: BASELINE_RULE, read: [APP], unread: [], unasked: [] })
  expect(w.logs.filter(l => l.includes('under the rule it has now'))[0]).toContain('asked GitHub again about the open pull requests of app, which GitHub said nothing of when it last seeded this Mac\'s baseline')
  expect(await edit(w, $)).toEqual(RAN)
  // Answered once, GitHub is not asked again.
  await w.clock.advance(BASELINE_RETAKE_MS)
  w.tctl.session = 's4'
  await start($, w)
  expect(w.counts.gh.filter(a => a[1] === 'pr' && a[2] === 'list')).toHaveLength(asked + 1)
  expect(failures(w)).toEqual([])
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

test('a Mac whose baseline was seeded under the rule the guard has now, with every repository read, is not seeded again: an old branch that holds a seeded pass is still passed, and git is not asked for the branches', KIT, async ($, on) => {
  const w = mac($, on, '3-old-idea', [3])
  const subject = `${APP}@3-old-idea`
  w.land(BASELINE_KEY, { v: 1, at: iso(T0 - DAY), session: 's0', done: true, jobs: 1, repositories: 1, rule: BASELINE_RULE, read: [APP], unread: [] })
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
  expect(said(w)).toEqual([baselineSaid({ jobs: 0, old: 0, merged: 0, repositories: 1, unread: [], unlisted: [], unchecked: [], unasked: [] })])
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

// Two passes moved out of the store to the archive file, as the clearing out writes them: one that
// had ended on 8-old-job, and one for a single session, left unused, on 12-faster-report.
const moved = async (w: TW) => {
  const ended = { v: 1, subject: `${APP}@8-old-job`, kind: 'released', from: 'tool', at: iso(T0 - 40 * DAY), session: 's0', headless: true, agent: null, lasting: true, used: iso(T0 - 40 * DAY), ended: { at: iso(T0 - 30 * DAY), why: 'released' } }
  const unused = { v: 1, subject: `${APP}@12-faster-report`, kind: 'exempt', from: 'tool', at: iso(T0 - 40 * DAY), session: 's0', headless: false, agent: null, lasting: false, used: iso(T0 - 40 * DAY), exempt: { reason: 'small mechanical edit', why: 'renaming one helper' } }
  const line = (key: string, value: object) => `${JSON.stringify({ v: 1, kind: 'archived', at: iso(T0 - 10 * DAY), session: 's0', headless: false, key, value })}\n`
  w.appended[`${w.dir}/archive.jsonl`] = line(await passKey(ended.subject, true, 's0'), ended) + line(await passKey(unused.subject, false, 's0'), unused)
  w.tctl.aheadOf = { [APP]: ['12-faster-report', '8-old-job'] }
}

test('#5555: a branch whose ended pass was moved out to the archive gets no fresh pass from the baseline, and one whose archived pass had not ended does', KIT, async ($, on) => {
  const w = mac($, on)
  await moved(w)
  await start($, w)
  expect(passes(w).map(p => [p.subject, p.kind])).toEqual([[`${APP}@12-faster-report`, 'predates-guard']])
  expect(seededLines(w).map(l => l.subject)).toEqual([`${APP}@12-faster-report`])
  expect(baselineLines(w)[0]).toMatchObject({ jobs: 1, standing: 0, ended: 1 })
  expect(failures(w)).toEqual([])
})

test('#5555: a branch whose ended pass is in the archive file a pruning moved aside, with no archive file beside it, gets no fresh pass from the baseline', KIT, async ($, on) => {
  const w = mac($, on)
  await moved(w)
  w.appended[`${w.dir}/archive.jsonl.pruning`] = w.appended[`${w.dir}/archive.jsonl`] as string
  delete w.appended[`${w.dir}/archive.jsonl`]
  await start($, w)
  expect(passes(w).map(p => [p.subject, p.kind])).toEqual([[`${APP}@12-faster-report`, 'predates-guard']])
  expect(baselineLines(w)[0]).toMatchObject({ jobs: 1, standing: 0, ended: 1 })
  expect(failures(w)).toEqual([])
})

test('#5555: where the archive cannot be searched for ended passes, no branch without a pass gets one from the baseline, it is said, and a first change there is refused', KIT, async ($, on) => {
  const shut = mac($, on, '8-old-job', [8])
  await moved(shut)
  shut.ctl.archiveSearchFails = 'grep: archive.jsonl: Permission denied'
  await start($, shut)
  expect(passes(shut)).toEqual([])
  expect(failures(shut).join(' ')).toContain('keep a pass for 2 jobs already under way (archive.jsonl could not be searched: grep: archive.jsonl: Permission denied)')
  expect((await edit(shut, $, `${APP}/src/old.ts`)).deny).toContain('8-old-job in app, which has no pass')
})

test('only a seeded pass passes a branch that names no issue from its branch\'s own key: another kind kept there passes nothing', KIT, async ($, on) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('spike-layout', [])
  const subject = `${APP}@spike-layout`
  w.land(await seededKey(subject), { v: 1, subject, kind: 'released', from: 'tool', at: iso(T0), session: 's0', headless: true, agent: null, lasting: true, used: iso(T0) })
  await start($, w)
  expect((await edit(w, $)).deny).toContain('spike-layout in app, which has no pass')
})

test('R13: a repository whose branches git cannot list and one whose pull requests GitHub does not list are each said, the rest is seeded, and the record names the one read and the one not read', KIT, async ($, on) => {
  const w = mac($, on)
  w.trees[SITE] = onBranch('7-nav', [7], { main: SITE })
  w.tctl.aheadOf = { [APP]: 'fatal: bad object refs/remotes/origin/main', [SITE]: ['7-nav'] }
  w.tctl.lists['*'] = 'gh: not signed in'
  w.tctl.mergedHeads = 'gh: not signed in'
  w.appended[`${w.dir}/events.jsonl`] = `${JSON.stringify({ v: 1, kind: 'loaded', cwd: SITE })}\n`
  await start($, w)
  expect(passes(w).map(p => p.subject)).toEqual([`${SITE}@7-nav`])
  expect(baselineLines(w)[0]).toMatchObject({ jobs: 1, repositories: 2, unread: 1, unlisted: 1, unchecked: 1 })
  expect(said(w)).toEqual([baselineSaid({ jobs: 1, old: 0, merged: 0, repositories: 2, unread: ['app'], unlisted: ['site'], unchecked: ['site'], unasked: [] })])
  expect(said(w)[0]).toContain('It could not read the branches of app, so a job already under way there has no pass')
  expect(said(w)[0]).toContain('GitHub did not list every open pull request of site, so a branch there with no commit in the last 14 days got no pass, one with an open pull request included.')
  expect(said(w)[0]).toContain('GitHub did not say which branches of site have a merged pull request')
  expect(said(w)[0]).toContain('is held until it is claimed or declared exempt, or until a later session start reads them.')
  expect(w.store[BASELINE_KEY]).toMatchObject({ done: true, rule: BASELINE_RULE, read: [SITE], unread: [APP] })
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
  expect(said(w)).toEqual([baselineSaid({ jobs: 1, old: 0, merged: 0, repositories: 1, unread: ['site'], unlisted: [], unchecked: [], unasked: [] })])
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

// ---- Seeding again: a Mac seeded under an older rule, and a repository that could not be read ----

const SEEDED_AT = T0 - DAY
const OLD = T0 - 40 * DAY
// The record of a Mac seeded a day ago by a guard that kept no rule in it.
const OLDER = { v: 1, at: iso(SEEDED_AT), session: 's0', done: true, jobs: 3, repositories: 1 }
const seededPass = (subject: string) => ({ v: 1, subject, kind: 'predates-guard', from: 'tool', at: iso(SEEDED_AT), session: 's0', headless: false, agent: null, lasting: true, used: iso(SEEDED_AT) })
const landSeeded = async (w: TW, ...subjects: string[]) => {
  for (const subject of subjects) w.land(await seededKey(subject), seededPass(subject))
}
// A pass of each kind a session or Dan writes, as the store keeps it.
const keptPass = (subject: string, kind: string, over: Record<string, unknown> = {}) => ({
  v: 1,
  subject,
  kind,
  from: kind === 'claimed' ? 'dan' : 'tool',
  at: iso(T0 - 1000),
  session: 's5',
  headless: false,
  agent: null,
  lasting: true,
  used: iso(T0 - 1000),
  ...(kind === 'claimed' ? { offer: 'o1', picked: 'bigger', kindOfWork: 'number goal', whatItIsFor: 'internal tool screen' } : {}),
  ...(kind === 'exempt' ? { exempt: { reason: 'small mechanical edit', why: 'renaming one helper', files: [], lines: 0 } } : {}),
  ...over,
})
const againLines = (w: TW) => w.events().filter(l => l.kind === 'baseline-again')
const endedLines = (w: TW) => w.events().filter(l => l.kind === 'pass-ended')
const saidAgain = (w: TW) => w.logs.filter(l => l.includes('under the rule it has now'))
const listings = (w: TW, main = APP) => w.limits.filter(l => l.argv.includes('for-each-ref') && l.argv.includes(main))
const NONE_LEFT = { unended: 0, left: 0, since: 0, asked: [], unread: [], unlisted: [], unchecked: [], unasked: [], unaskedBare: [], unaskedPasses: 0, stoppedUnread: [], stoppedUnasked: [], stoppedBare: [], stoppedPasses: 0, isLast: false }
// A job under way on the day the baseline was first seeded that the baseline gave no pass.
const MISSED = { branch: '14-missed-job', tip: SEEDED_AT - DAY }
const ghLists = (w: TW) => w.counts.gh.filter(a => a[1] === 'pr' && a[2] === 'list')

test('#5051: a Mac whose baseline record names no rule is seeded again under the rule the guard has now: the seeded passes this rule does not give are ended, a job under way on the day the baseline was first seeded that had no pass gets one, a branch begun since gets none, the line says how many of each, and the record names the rule and the repository read', KIT, async ($, on) => {
  const w = mac($, on, '3-old-idea', [3])
  w.land(BASELINE_KEY, OLDER)
  await landSeeded(w, `${APP}@3-old-idea`, `${APP}@spike-layout`, `${APP}@6-merged`, `${APP}@9-deleted`)
  w.tctl.aheadOf = { [APP]: [{ branch: '3-old-idea', tip: OLD }, { branch: 'spike-layout', tip: T0 - 3 * DAY }, { branch: '6-merged', tip: T0 - 2 * DAY }, MISSED, '15-begun-since', 'main'] }
  w.tctl.mergedHeads = ['6-merged']
  await start($, w)
  expect(passes(w).map(p => p.subject).sort()).toEqual([`${APP}@14-missed-job`, `${APP}@spike-layout`])
  for (const p of passes(w)) expect(p).toMatchObject({ kind: 'predates-guard', lasting: true })
  expect(endedLines(w).map(l => l.subject).sort()).toEqual([`${APP}@3-old-idea`, `${APP}@6-merged`, `${APP}@9-deleted`])
  for (const l of endedLines(w)) expect(l).toMatchObject({ why: 'baseline-rule', pass: 'predates-guard', rule: BASELINE_RULE })
  expect(seededLines(w).map(l => [l.subject, l.why])).toEqual([[`${APP}@14-missed-job`, 'recent-commit']])
  expect(againLines(w)).toHaveLength(1)
  expect(againLines(w)[0]).toMatchObject({ whole: true, rule: BASELINE_RULE, was: null, added: 1, since: 1, ended: 3, kept: 1, left: 0, old: 1, merged: 1, days: 14, repositories: 1, read: 1, unread: 0 })
  expect(saidAgain(w)).toEqual([againSaid({ whole: true, reread: [], repositories: 1, added: 1, ended: 3, kept: 1, ...NONE_LEFT, since: 1 })])
  expect(saidAgain(w)[0]).toContain('It gave no pass to the 1 branch there that had none and that it could not place on or before that day: that branch has a commit newer than that day, became a branch here after that day or at a time git does not tell, or has an open pull request it could not date to that day or before. A job begun since the baseline was first seeded needs a pick, like a job that starts now.')
  expect(saidAgain(w)[0]).toContain("seeded this Mac's baseline again, in 1 repository, under the rule it has now")
  expect(saidAgain(w)[0]).toContain('It ended the 3 passes it had given there that this rule does not give: work picked up again on one of those branches needs a pass first, like a job that starts now.')
  expect(saidAgain(w)[0]).toContain('It gave a pass to the 1 job already under way there that had none.')
  expect(saidAgain(w)[0]).toContain('The 1 other pass it had given there stands.')
  expect(saidAgain(w)[0]).toContain('Only a pass the baseline itself gave is ever ended this way')
  // The first seeding's line and its events line are that seeding's alone.
  expect(said(w)).toEqual([])
  expect(baselineLines(w)).toEqual([])
  expect(w.store[BASELINE_KEY]).toMatchObject({ v: 1, at: OLDER.at, session: 's0', done: true, rule: BASELINE_RULE, read: [APP], unread: [] })
  expect(failures(w)).toEqual([])
  expect((await edit(w, $)).deny).toContain('3-old-idea in app, which has no pass')
  expect(w.events().filter(l => l.kind === 'let-through')).toEqual([])
})

const RULES: [string, unknown, boolean][] = [
  ['no rule', undefined, true],
  ['rule 1', 1, true],
  ['a rule that is no number', 'two', true],
  ['the rule the guard has now', BASELINE_RULE, false],
  ['a rule newer than the guard has', BASELINE_RULE + 1, false],
]
for (const [name, rule, isSeededAgain] of RULES)
  test(`#5051: a Mac is seeded again only where its record names an older rule than the guard has, or none: one that names ${name} ${isSeededAgain ? 'is' : 'is not'}`, KIT, async ($, on) => {
    const w = mac($, on, '3-old-idea', [3])
    w.land(BASELINE_KEY, { ...OLDER, ...(rule !== undefined ? { rule } : {}), read: [APP], unread: [] })
    await landSeeded(w, `${APP}@3-old-idea`)
    w.tctl.aheadOf = { [APP]: [{ branch: '3-old-idea', tip: OLD }] }
    await start($, w)
    expect(passes(w)).toHaveLength(isSeededAgain ? 0 : 1)
    expect(saidAgain(w)).toHaveLength(isSeededAgain ? 1 : 0)
    expect(listings(w)).toHaveLength(isSeededAgain ? 1 : 0)
    expect((w.store[BASELINE_KEY] as { rule?: unknown }).rule).toBe(isSeededAgain ? BASELINE_RULE : rule)
  })

test('#5051: only a pass the baseline gave is ended when a Mac is seeded again: a pass of every other kind stands on a branch this rule gives no pass, in the key the seeded pass was kept under and in a session\'s own, while the seeded pass beside each is ended', KIT, async ($, on) => {
  const w = mac($, on, '3-old-idea', [3])
  w.land(BASELINE_KEY, OLDER)
  const others = PASS_KINDS.filter(kind => kind !== 'predates-guard')
  expect(others.length).toBeGreaterThan(3)
  // Each kind written over the seeded pass of its branch, as a lasting pass is.
  for (const kind of others) w.land(await seededKey(`${APP}@4-${kind}`), keptPass(`${APP}@4-${kind}`, kind))
  // A claim kept for one session, on a branch that names no issue, beside the pass seeded for that branch.
  const own = keptPass(`${APP}@spike-old`, 'claimed', { lasting: false })
  w.land(await passKey(own.subject, false, 's5'), own)
  await landSeeded(w, `${APP}@3-old-idea`, `${APP}@spike-old`)
  w.tctl.aheadOf = { [APP]: ['3-old-idea', 'spike-old', ...others.map(kind => `4-${kind}`)].map(branch => ({ branch, tip: OLD })) }
  await start($, w)
  expect(passes(w).map(p => [p.subject, p.kind]).sort()).toEqual([...others.map(kind => [`${APP}@4-${kind}`, kind]), [`${APP}@spike-old`, 'claimed']].sort())
  expect(endedLines(w).map(l => l.subject).sort()).toEqual([`${APP}@3-old-idea`, `${APP}@spike-old`])
  expect(againLines(w)[0]).toMatchObject({ ended: 2, added: 0, kept: 0 })
  expect(saidAgain(w)[0]).toContain('Only a pass the baseline itself gave is ever ended this way: a claimed pass, an exemption and every other pass stand as they were.')
  expect(failures(w)).toEqual([])
})

test('#5051: a claim that lands on a seeded pass just as the seeding again ends it stands: the removal is sent on the version the pass was read at, and the claim is not counted as ended', KIT, async ($, on) => {
  const w = mac($, on, '3-old-idea', [3])
  w.land(BASELINE_KEY, OLDER)
  const subject = `${APP}@3-old-idea`
  await landSeeded(w, subject, `${APP}@4-other-old`)
  w.tctl.raceAtDelete = { key: await seededKey(subject), value: keptPass(subject, 'claimed') }
  w.tctl.aheadOf = { [APP]: [{ branch: '3-old-idea', tip: OLD }, { branch: '4-other-old', tip: OLD }] }
  await start($, w)
  expect(passes(w).map(p => [p.subject, p.kind])).toEqual([[subject, 'claimed']])
  expect(endedLines(w).map(l => l.subject)).toEqual([`${APP}@4-other-old`])
  expect(againLines(w)[0]).toMatchObject({ ended: 1, changedSince: 1, unended: 0 })
  expect(failures(w)).toEqual([])
  expect(await edit(w, $)).toEqual(RAN)
})

test('#5051: a claim that lands on a seeded pass after the seeding again found it and before it reads it to end it stands: the pass is read again for its kind, not only its version, and the claim is not counted as ended', KIT, async ($, on) => {
  const w = mac($, on, '3-old-idea', [3])
  w.land(BASELINE_KEY, OLDER)
  const subject = `${APP}@3-old-idea`
  await landSeeded(w, subject, `${APP}@4-other-old`)
  w.tctl.raceAtRead = { key: await seededKey(subject), value: keptPass(subject, 'claimed') }
  w.tctl.aheadOf = { [APP]: [{ branch: '3-old-idea', tip: OLD }, { branch: '4-other-old', tip: OLD }] }
  await start($, w)
  expect(passes(w).map(p => [p.subject, p.kind])).toEqual([[subject, 'claimed']])
  expect(endedLines(w).map(l => l.subject)).toEqual([`${APP}@4-other-old`])
  expect(againLines(w)[0]).toMatchObject({ ended: 1, changedSince: 1, unended: 0 })
  expect(failures(w)).toEqual([])
  expect(await edit(w, $)).toEqual(RAN)
})

test('#5051: seeding again under the same rule changes nothing: a later start asks git for no branch and says nothing, and a seeding again run a second time over the same passes ends none and gives none', KIT, async ($, on) => {
  const w = mac($, on, '3-old-idea', [3])
  w.land(BASELINE_KEY, OLDER)
  await landSeeded(w, `${APP}@3-old-idea`, `${APP}@spike-layout`)
  w.tctl.aheadOf = { [APP]: [{ branch: '3-old-idea', tip: OLD }, { branch: 'spike-layout', tip: T0 - 3 * DAY }, MISSED] }
  await start($, w)
  const after = JSON.stringify(passes(w))
  expect(passes(w).map(p => p.subject).sort()).toEqual([`${APP}@14-missed-job`, `${APP}@spike-layout`])
  // A start once the record names the rule: one read of the record, and nothing else.
  await w.clock.advance(BASELINE_RETAKE_MS)
  w.tctl.session = 's2'
  await start($, w)
  expect(listings(w)).toHaveLength(1)
  expect(againLines(w)).toHaveLength(1)
  expect(saidAgain(w)).toHaveLength(1)
  expect(JSON.stringify(passes(w))).toBe(after)
  // The same seeding again, run a second time: the record is as it was before the first run.
  w.land(BASELINE_KEY, OLDER)
  w.tctl.session = 's3'
  await start($, w)
  expect(listings(w)).toHaveLength(2)
  expect(JSON.stringify(passes(w))).toBe(after)
  expect(endedLines(w)).toHaveLength(1)
  expect(seededLines(w)).toHaveLength(1)
  expect(againLines(w)[1]).toMatchObject({ whole: true, added: 0, ended: 0, kept: 2 })
  expect(saidAgain(w)[1]).toContain('Every pass it had given there is one this rule gives, so it ended none.')
  expect(saidAgain(w)[1]).toContain('It found no job already under way there without a pass, so it gave none.')
  expect(failures(w)).toEqual([])
})

test('#5051 assume it runs twice: of two session starts that find a Mac seeded under an older rule together, the one that loses the record to the other ends and gives nothing and says nothing', KIT, async ($, on) => {
  const w = mac($, on, '3-old-idea', [3])
  w.land(BASELINE_KEY, OLDER)
  await landSeeded(w, `${APP}@3-old-idea`)
  w.tctl.aheadOf = { [APP]: [{ branch: '3-old-idea', tip: OLD }, MISSED] }
  // Another start's take lands between this start's read of the record and its own take.
  w.tctl.race = { key: BASELINE_KEY, value: { ...OLDER, again: { at: iso(T0), session: 's9' } } }
  await start($, w)
  expect(passes(w).map(p => p.subject)).toEqual([`${APP}@3-old-idea`])
  expect(listings(w)).toEqual([])
  expect(againLines(w)).toEqual([])
  expect(saidAgain(w)).toEqual([])
  expect(w.store[BASELINE_KEY]).toMatchObject({ again: { session: 's9' } })
  expect((w.store[BASELINE_KEY] as { rule?: unknown }).rule).toBeUndefined()
  // A start while the other is at it does nothing either, and one ten minutes on takes it over.
  w.tctl.session = 's2'
  await start($, w)
  expect(listings(w)).toEqual([])
  await w.clock.advance(BASELINE_RETAKE_MS)
  w.tctl.session = 's3'
  await start($, w)
  expect(passes(w).map(p => p.subject)).toEqual([`${APP}@14-missed-job`])
  expect(w.store[BASELINE_KEY]).toMatchObject({ rule: BASELINE_RULE, again: { session: 's3', done: true } })
  expect(saidAgain(w)).toHaveLength(1)
  expect(failures(w)).toEqual([])
})

test('#5051 assume it runs twice: a seeding again another start took over is finished by that start alone, so this one writes no line of it and says nothing', KIT, async ($, on) => {
  const w = mac($, on, '3-old-idea', [3])
  w.land(BASELINE_KEY, OLDER)
  await landSeeded(w, `${APP}@3-old-idea`)
  w.tctl.aheadOf = { [APP]: [{ branch: '3-old-idea', tip: OLD }] }
  w.tctl.faultsOn = BASELINE_KEY
  w.tctl.over = { value: { ...OLDER, again: { at: iso(T0 + 1), session: 's9' } } }
  await start($, w)
  expect(w.store[BASELINE_KEY]).toMatchObject({ again: { session: 's9' } })
  expect((w.store[BASELINE_KEY] as { rule?: unknown }).rule).toBeUndefined()
  expect(againLines(w)).toEqual([])
  expect(saidAgain(w)).toEqual([])
  expect(failures(w)).toEqual([])
})

// A Mac whose sessions also started in `n` more repositories, each with no branch under way, and
// a gh that is waited on to its 20 seconds in every one: a seeding again there takes 20 seconds a repository.
const slowMac = async ($: T$, on: On, n: number) => {
  const w = mac($, on, '3-old-idea', [3])
  w.land(BASELINE_KEY, OLDER)
  await landSeeded(w, `${APP}@3-old-idea`)
  w.tctl.aheadOf = { [APP]: [{ branch: '3-old-idea', tip: OLD }] }
  const more = Array.from({ length: n }, (_, i) => `/w/r${i}`)
  for (const main of more) w.trees[main] = onBranch('main', [], { main })
  w.appended[`${w.dir}/events.jsonl`] = more.map(cwd => `${JSON.stringify({ v: 1, kind: 'loaded', cwd })}\n`).join('')
  w.tctl.hangs = argv => argv[0] === 'gh' && argv[1] !== 'auth'
  return w
}
const waits = async (w: TW, n: number) => {
  for (let i = 0; i < n; i += 1) {
    await w.clock.advance(20_000)
    await w.clock.settle()
  }
}
const listsAsked = (w: TW) => w.limits.filter(l => l.argv[0] === 'gh' && l.argv[1] === 'pr')

test('#5051 assume it runs twice: a seeding again that works for longer than ten minutes writes its hold on the record afresh as it goes, so a session start in that time does not take it over, and it finishes with one line; GitHub answered nothing in that time, so the older branch keeps its pass and its repository is owed', KIT, async ($, on) => {
  const w = await slowMac($, on, 31)
  await $.session.start({ cwd: APP, surface: 'cli', isInteractive: true } as never)
  await waits(w, 30)
  expect(w.clock.now() - T0).toBe(BASELINE_RETAKE_MS)
  expect(w.store[BASELINE_KEY]).toMatchObject({ again: { session: 's1', at: iso(T0 + BASELINE_RETAKE_MS) } })
  expect((w.store[BASELINE_KEY] as { again: { done?: unknown } }).again.done).toBeUndefined()
  w.tctl.session = 's2'
  await $.session.start({ cwd: APP, surface: 'cli', isInteractive: true } as never)
  await waits(w, 3)
  expect(listsAsked(w)).toHaveLength(32)
  expect(w.store[BASELINE_KEY]).toMatchObject({ rule: BASELINE_RULE, unasked: [APP], again: { session: 's1', done: true, ended: 0 } })
  expect(againLines(w)).toHaveLength(1)
  expect(againLines(w)[0]).toMatchObject({ ended: 0, unasked: 1 })
  expect(saidAgain(w)).toHaveLength(1)
  expect(passes(w).map(p => p.subject)).toEqual([`${APP}@3-old-idea`])
  expect(failures(w)).toEqual([])
})

test('#5051 assume it runs twice: a seeding again that finds another start has taken the record stops there: it reads no further repository, ends no pass and says nothing', KIT, async ($, on) => {
  const w = await slowMac($, on, 12)
  await $.session.start({ cwd: APP, surface: 'cli', isInteractive: true } as never)
  await waits(w, 2)
  w.land(BASELINE_KEY, { ...OLDER, again: { at: iso(w.clock.now()), session: 's9' } })
  await waits(w, 14)
  // The hold is read again two minutes in, before the seventh repository.
  expect(listsAsked(w)).toHaveLength(6)
  expect(passes(w).map(p => p.subject)).toEqual([`${APP}@3-old-idea`])
  expect(endedLines(w)).toEqual([])
  expect(againLines(w)).toEqual([])
  expect(saidAgain(w)).toEqual([])
  expect(w.store[BASELINE_KEY]).toMatchObject({ again: { session: 's9' } })
  expect(failures(w)).toEqual([])
})

test('#5052: a repository the baseline could not read is tried again at a later session start until it is read once: no branch there gets a pass while it cannot be read, nothing more is said to Dan until it is read, a try that reads nothing reads no pass from the store, a branch begun since the baseline gets no pass when it is read, and once read it is not asked about again', KIT, async ($, on) => {
  const w = mac($, on)
  w.trees[SITE] = onBranch('7-nav', [7], { main: SITE })
  w.tctl.aheadOf = { [APP]: 'fatal: bad object refs/remotes/origin/main', [SITE]: ['7-nav'] }
  w.appended[`${w.dir}/events.jsonl`] = `${JSON.stringify({ v: 1, kind: 'loaded', cwd: SITE })}\n`
  await start($, w)
  expect(passes(w).map(p => p.subject)).toEqual([`${SITE}@7-nav`])
  expect(w.store[BASELINE_KEY]).toMatchObject({ done: true, rule: BASELINE_RULE, read: [SITE], unread: [APP] })
  expect(failures(w)).toHaveLength(1)
  // A start inside ten minutes of the last try asks nothing. What it reads of the passes in the
  // store is what any session start reads of them.
  const passReads = () => Object.entries(w.storeAsks.gets).reduce((sum, [key, n]) => sum + (key.startsWith('pass:') ? n : 0), 0)
  const readBefore = passReads()
  w.tctl.session = 's2'
  await start($, w)
  const readByAnyStart = passReads() - readBefore
  expect(listings(w)).toHaveLength(1)
  // Ten minutes on it is tried again, and still cannot be read: no pass, and no line to Dan.
  await w.clock.advance(BASELINE_RETAKE_MS)
  w.tctl.session = 's3'
  const readBeforeTry = passReads()
  await start($, w)
  expect(passReads() - readBeforeTry).toBe(readByAnyStart)
  expect(listings(w)).toHaveLength(2)
  expect(listings(w, SITE)).toHaveLength(1)
  expect(passes(w).map(p => p.subject)).toEqual([`${SITE}@7-nav`])
  expect(againLines(w)).toHaveLength(1)
  expect(againLines(w)[0]).toMatchObject({ whole: false, read: 0, unread: 1, added: 0, ended: 0, why: ['fatal: bad object refs/remotes/origin/main'] })
  expect(saidAgain(w)).toEqual([])
  expect(failures(w)).toHaveLength(1)
  expect(w.store[BASELINE_KEY]).toMatchObject({ rule: BASELINE_RULE, read: [SITE], unread: [APP], again: { session: 's3', done: true } })
  expect((await edit(w, $)).deny).toContain('which has no pass')
  // Once git lists its branches it is read, the job under way there gets its pass, and Dan is told.
  w.tctl.aheadOf = { [APP]: ['12-faster-report', { branch: '3-old-idea', tip: OLD }, { branch: '15-begun-since', tip: T0 + BASELINE_RETAKE_MS }], [SITE]: ['7-nav'] }
  await w.clock.advance(BASELINE_RETAKE_MS)
  w.tctl.session = 's4'
  await start($, w)
  expect(passes(w).map(p => p.subject).sort()).toEqual([`${APP}@12-faster-report`, `${SITE}@7-nav`])
  expect(listings(w, SITE)).toHaveLength(1)
  expect(againLines(w)[1]).toMatchObject({ whole: false, read: 1, unread: 0, added: 1, since: 1, ended: 0, old: 1 })
  expect(saidAgain(w)).toEqual([againSaid({ whole: false, reread: ['app'], repositories: 1, added: 1, ended: 0, kept: 0, ...NONE_LEFT, since: 1 })])
  expect(saidAgain(w)[0]).toContain("read the branches of app, which it could not read when it last seeded this Mac's baseline, and seeded them under the rule it has now")
  expect(saidAgain(w)[0]).toContain('It gave a pass to the 1 job already under way there that had none.')
  expect(w.store[BASELINE_KEY]).toMatchObject({ rule: BASELINE_RULE, read: [SITE, APP], unread: [] })
  expect(await edit(w, $)).toEqual(RAN)
  // Read once, it is not asked about again.
  await w.clock.advance(BASELINE_RETAKE_MS)
  w.tctl.session = 's5'
  await start($, w)
  expect(listings(w)).toHaveLength(3)
  expect(againLines(w)).toHaveLength(2)
  expect(saidAgain(w)).toHaveLength(1)
})

test('#5052: a checkout git could not place is tried again too: once git names its repository the branches there are read and the job under way gets its pass', KIT, async ($, on) => {
  const w = mac($, on)
  w.trees[SITE] = onBranch('7-nav', [7], { main: SITE })
  w.tctl.unplaced = [SITE]
  w.tctl.aheadOf = { [APP]: ['12-faster-report'], [SITE]: ['7-nav'] }
  w.appended[`${w.dir}/events.jsonl`] = `${JSON.stringify({ v: 1, kind: 'loaded', cwd: SITE })}\n`
  await start($, w)
  expect(passes(w).map(p => p.subject)).toEqual([`${APP}@12-faster-report`])
  expect(w.store[BASELINE_KEY]).toMatchObject({ read: [APP], unread: [SITE] })
  await w.clock.advance(BASELINE_RETAKE_MS)
  w.tctl.session = 's2'
  await start($, w)
  expect(passes(w)).toHaveLength(1)
  expect(againLines(w)[0]).toMatchObject({ whole: false, read: 0, unread: 1, why: ['git could not list its worktrees: fatal: unable to read the worktree list'] })
  expect(saidAgain(w)).toEqual([])
  w.tctl.unplaced = []
  await w.clock.advance(BASELINE_RETAKE_MS)
  w.tctl.session = 's3'
  await start($, w)
  expect(passes(w).map(p => p.subject).sort()).toEqual([`${APP}@12-faster-report`, `${SITE}@7-nav`])
  expect(listings(w)).toHaveLength(1)
  expect(saidAgain(w)).toEqual([againSaid({ whole: false, reread: ['site'], repositories: 1, added: 1, ended: 0, kept: 0, ...NONE_LEFT })])
  expect(w.store[BASELINE_KEY]).toMatchObject({ read: [APP, SITE], unread: [] })
})

test('#5052: a checkout git could not place that turns out to be a worktree of a repository already read is not read a second time, and one no longer on disk is no longer tried', KIT, async ($, on) => {
  const w = mac($, on)
  const WORKTREE = '/w/app-worktree'
  w.trees[WORKTREE] = onBranch('9-in-worktree', [9])
  w.trees[SITE] = onBranch('7-nav', [7], { main: SITE })
  w.tctl.unplaced = [WORKTREE, SITE]
  w.tctl.aheadOf = { [APP]: ['12-faster-report', '9-in-worktree'] }
  w.appended[`${w.dir}/events.jsonl`] = [WORKTREE, SITE].map(cwd => `${JSON.stringify({ v: 1, kind: 'loaded', cwd })}\n`).join('')
  await start($, w)
  expect(passes(w)).toHaveLength(2)
  expect(w.store[BASELINE_KEY]).toMatchObject({ read: [APP], unread: [WORKTREE, SITE] })
  w.tctl.unplaced = []
  delete w.trees[SITE]
  await w.clock.advance(BASELINE_RETAKE_MS)
  w.tctl.session = 's2'
  await start($, w)
  expect(listings(w)).toHaveLength(1)
  expect(passes(w)).toHaveLength(2)
  expect(againLines(w)[0]).toMatchObject({ whole: false, read: 0, unread: 0, known: 1, gone: 1 })
  expect(saidAgain(w)).toEqual([])
  expect(w.store[BASELINE_KEY]).toMatchObject({ read: [APP], unread: [] })
})

test('#5051: a Mac seeded again counts a branch by the day its baseline was first seeded: one committed in the 14 days before that day keeps its pass though the commit is older than 14 days now, one committed since keeps it, and one older than that loses it', KIT, async ($, on) => {
  const w = mac($, on, '3-old-idea', [3])
  const first = T0 - 30 * DAY
  w.land(BASELINE_KEY, { ...OLDER, at: iso(first) })
  const branches: [string, number, boolean][] = [
    ['a-ten-days-before', first - 10 * DAY, true],
    ['b-fourteen-days-before', first - 14 * DAY, true],
    ['c-a-second-past-fourteen', first - 14 * DAY - 1000, false],
    ['d-committed-since', T0 - 2 * DAY, true],
  ]
  await landSeeded(w, ...branches.map(([branch]) => `${APP}@${branch}`))
  w.tctl.aheadOf = { [APP]: branches.map(([branch, tip]) => ({ branch, tip })) }
  await start($, w)
  expect(passes(w).map(p => p.subject).sort()).toEqual(branches.filter(b => b[2]).map(([branch]) => `${APP}@${branch}`))
  expect(againLines(w)[0]).toMatchObject({ ended: 1, kept: 3, added: 0, old: 1 })
  expect(saidAgain(w)[0]).toContain('one whose newest commit is no more than 14 days older than the day the baseline was first seeded here')
})

test('#5051: with the off switch set a Mac seeded under an older rule is still seeded again, and the switch still turns off only the refusal: a change on a branch whose pass was ended runs, and what would have been held is still written down', KIT, async ($, on) => {
  const w = treeWorld($, on, { unseeded: true, env: { CLAUDE_BIGGER_IS_BETTER_OFF: '1' } })
  w.trees[APP] = onBranch('3-old-idea', [3])
  w.land(BASELINE_KEY, OLDER)
  await landSeeded(w, `${APP}@3-old-idea`)
  w.tctl.aheadOf = { [APP]: [{ branch: '3-old-idea', tip: OLD }, MISSED] }
  await start($, w)
  expect(passes(w).map(p => p.subject)).toEqual([`${APP}@14-missed-job`])
  expect(againLines(w)[0]).toMatchObject({ added: 1, ended: 1 })
  expect(saidAgain(w)).toHaveLength(1)
  expect(w.events().filter(l => l.kind === 'switched-off')).toHaveLength(1)
  expect(await edit(w, $)).toEqual(RAN)
  expect(w.events().filter(l => l.kind === 'held')).toEqual([])
  expect(w.events().filter(l => l.kind === 'would-have-held').map(l => l.why)).toEqual(['no-pass'])
})

const NOT_SIGNED_IN = 'gh: not signed in'
// What gh itself says of a checkout none of whose remotes is on a GitHub it knows (gh 2.88.1).
const NO_GITHUB_HOST = 'none of the git remotes configured for this repository point to a known GitHub host. To tell gh about a new GitHub host, please use `gh auth login`'
// A Mac seeded under the older rule whose app holds a seeded pass on an older branch with no pull
// request, on an older branch with an open one, on a recent branch, and on the branch of an open
// pull request this Mac does not hold.
const silentMac = async ($: T$, on: On, gh: string) => {
  const w = mac($, on, '3-old-idea', [3])
  w.land(BASELINE_KEY, OLDER)
  await landSeeded(w, `${APP}@3-old-idea`, `${APP}@5-old-with-pr`, `${APP}@spike-layout`, `${APP}@8-not-held-here`)
  w.tctl.aheadOf = { [APP]: [{ branch: '3-old-idea', tip: OLD }, { branch: '5-old-with-pr', tip: OLD }, { branch: 'spike-layout', tip: T0 - 3 * DAY }] }
  w.tctl.lists['*'] = gh
  w.tctl.mergedHeads = gh
  return w
}
const ALL_FOUR = [`${APP}@3-old-idea`, `${APP}@5-old-with-pr`, `${APP}@8-not-held-here`, `${APP}@spike-layout`]

test('#5051: where GitHub neither lists the open pull requests nor answers the question as a Mac is seeded again, no pass the baseline gave there is ended on its silence, on an older branch or on one this Mac does not hold: they are counted and said, the repository stays owed in the record, and a start ten minutes on asks GitHub again and ends only what GitHub then says the rule does not give', KIT, async ($, on) => {
  const w = await silentMac($, on, NOT_SIGNED_IN)
  await start($, w)
  expect(passes(w).map(p => p.subject).sort()).toEqual(ALL_FOUR)
  expect(endedLines(w)).toEqual([])
  expect(againLines(w)[0]).toMatchObject({ whole: true, ended: 0, kept: 1, unasked: 3, unaskedIn: 1, unlisted: 1, unchecked: 1 })
  expect(w.store[BASELINE_KEY]).toMatchObject({ rule: BASELINE_RULE, read: [APP], unread: [], unasked: [APP] })
  expect(saidAgain(w)).toEqual([againSaid({ whole: true, reread: [], repositories: 1, added: 0, ended: 0, kept: 1, ...NONE_LEFT, unlisted: ['app'], unchecked: ['app'], unasked: ['app'], unaskedPasses: 3 })])
  expect(saidAgain(w)[0]).toContain('GitHub said nothing of the open pull requests of app, so the 3 passes it had given there on branches with no commit that recent stand until GitHub answers: a session start ten minutes on asks again.')
  expect(saidAgain(w)[0]).not.toContain('holds no pass, one with an open pull request included')
  expect(saidAgain(w)[0]).toContain('GitHub did not say which branches of app have a merged pull request, so every branch there with a commit that recent holds a pass, one whose pull request has merged included.')
  expect(await edit(w, $)).toEqual(RAN)
  // Inside ten minutes of that try GitHub is not asked.
  const asked = ghLists(w).length
  w.tctl.session = 's2'
  await start($, w)
  expect(ghLists(w)).toHaveLength(asked)
  // Ten minutes on GitHub answers: the two branches with an open pull request keep their passes, and the older one with none loses its.
  w.tctl.lists['*'] = [{ number: 41, headRefName: '5-old-with-pr' }, { number: 42, headRefName: '8-not-held-here' }]
  w.tctl.mergedHeads = []
  await w.clock.advance(BASELINE_RETAKE_MS)
  w.tctl.session = 's3'
  await start($, w)
  expect(ghLists(w)).toHaveLength(asked + 1)
  expect(passes(w).map(p => p.subject).sort()).toEqual(ALL_FOUR.filter(subject => subject !== `${APP}@3-old-idea`))
  expect(endedLines(w).map(l => l.subject)).toEqual([`${APP}@3-old-idea`])
  expect(againLines(w)[1]).toMatchObject({ whole: false, ended: 1, kept: 3, unasked: 0, unaskedIn: 0, read: 1 })
  expect(w.store[BASELINE_KEY]).toMatchObject({ rule: BASELINE_RULE, read: [APP], unread: [], unasked: [] })
  expect(saidAgain(w)[1]).toBe(againSaid({ whole: false, reread: [], repositories: 1, added: 0, ended: 1, kept: 3, ...NONE_LEFT, asked: ['app'] }))
  expect(saidAgain(w)[1]).toContain('asked GitHub again about the open pull requests of app, which GitHub said nothing of when it last seeded this Mac\'s baseline, and seeded them under the rule it has now')
  expect((await edit(w, $)).deny).toContain('3-old-idea in app, which has no pass')
  // Answered once, GitHub is not asked again.
  await w.clock.advance(BASELINE_RETAKE_MS)
  w.tctl.session = 's4'
  await start($, w)
  expect(ghLists(w)).toHaveLength(asked + 1)
  expect(failures(w)).toEqual([])
})

test('#5051: where GitHub does not list the open pull requests as a Mac is seeded again and answers the question, it is asked by name about each branch a seeded pass stands on, one this Mac does not hold too: the one with an open pull request keeps its pass, the ones with none lose theirs, and nothing is owed', KIT, async ($, on) => {
  const w = mac($, on, '3-old-idea', [3])
  w.land(BASELINE_KEY, OLDER)
  await landSeeded(w, `${APP}@3-old-idea`, `${APP}@8-not-held-here`, `${APP}@9-deleted`)
  w.tctl.aheadOf = { [APP]: [{ branch: '3-old-idea', tip: OLD }] }
  w.tctl.lists['*'] = 'gh: HTTP 502'
  w.tctl.openHeads = ['8-not-held-here']
  await start($, w)
  expect(mergedAsks(w)).toEqual([['3-old-idea', '8-not-held-here', '9-deleted']])
  expect(passes(w).map(p => p.subject)).toEqual([`${APP}@8-not-held-here`])
  expect(endedLines(w).map(l => l.subject).sort()).toEqual([`${APP}@3-old-idea`, `${APP}@9-deleted`])
  expect(againLines(w)[0]).toMatchObject({ ended: 2, kept: 1, unasked: 0, unaskedIn: 0, unlisted: 1, unchecked: 0 })
  expect(w.store[BASELINE_KEY]).toMatchObject({ rule: BASELINE_RULE, unasked: [] })
})

test('#5051: where gh says none of a repository\'s remotes is on a GitHub it knows, there is no GitHub to ask as a Mac is seeded again: an older branch\'s seeded pass is ended as a first seeding would have given it none, and the repository is not owed', KIT, async ($, on) => {
  const w = await silentMac($, on, NO_GITHUB_HOST)
  w.trees[APP] = onBranch('3-old-idea', [3], { remote: 'git@git.example.com:sam/app.git' })
  await start($, w)
  expect(passes(w).map(p => p.subject)).toEqual([`${APP}@spike-layout`])
  expect(againLines(w)[0]).toMatchObject({ ended: 3, kept: 1, unasked: 0, unaskedIn: 0, unlisted: 1, unchecked: 1 })
  expect(w.store[BASELINE_KEY]).toMatchObject({ rule: BASELINE_RULE, unasked: [] })
  expect(saidAgain(w)).toEqual([againSaid({ whole: true, reread: [], repositories: 1, added: 0, ended: 3, kept: 1, ...NONE_LEFT, unlisted: ['app'], unchecked: ['app'] })])
  expect(saidAgain(w)[0]).toContain('GitHub did not list every open pull request of app, so a branch there with no commit that recent holds no pass, one with an open pull request included.')
  const asked = ghLists(w).length
  await w.clock.advance(BASELINE_RETAKE_MS)
  w.tctl.session = 's2'
  await start($, w)
  expect(ghLists(w)).toHaveLength(asked)
})

test('#5051: a repository GitHub goes on saying nothing of is asked about at no more than BASELINE_ASKS later starts: nothing is said of it again until the last of them, which says once that it asks no more, its passes stand, the record names it as stopped, and no start after that asks', KIT, async ($, on) => {
  const w = await silentMac($, on, NOT_SIGNED_IN)
  await start($, w)
  expect(w.store[BASELINE_KEY]).toMatchObject({ unasked: [APP] })
  const stopLines = () => w.logs.filter(l => l.includes('so it asks no more'))
  for (let i = 1; i <= BASELINE_ASKS; i += 1) {
    expect(stopLines()).toEqual([])
    expect(w.store[BASELINE_KEY]).toMatchObject({ unasked: [APP] })
    await w.clock.advance(BASELINE_RETAKE_MS)
    w.tctl.session = `t${i}`
    await start($, w)
    expect(againLines(w)).toHaveLength(1 + i)
  }
  expect(saidAgain(w)).toHaveLength(1)
  expect(stopLines()).toHaveLength(1)
  expect(stopLines()[0]).toContain(`GitHub has said nothing of the open pull requests of app at ${BASELINE_ASKS} session starts since, so it asks no more: the 3 passes it had given there on branches with no commit that recent stand as they were.`)
  expect(againLines(w)[BASELINE_ASKS]).toMatchObject({ whole: false, tries: BASELINE_ASKS, stopped: 1, unasked: 3, ended: 0 })
  expect(w.store[BASELINE_KEY]).toMatchObject({ rule: BASELINE_RULE, unread: [], unasked: [], stopped: [APP] })
  expect(passes(w).map(p => p.subject).sort()).toEqual(ALL_FOUR)
  const asked = ghLists(w).length
  await w.clock.advance(BASELINE_RETAKE_MS)
  w.tctl.session = 'after'
  await start($, w)
  expect(ghLists(w)).toHaveLength(asked)
  expect(againLines(w)).toHaveLength(1 + BASELINE_ASKS)
  expect(stopLines()).toHaveLength(1)
})

// A Mac never seeded whose app holds a job under way and an older branch, with GitHub saying nothing.
const firstSilentMac = ($: T$, on: On) => {
  const w = mac($, on, '5-old-with-pr', [5])
  w.tctl.aheadOf = { [APP]: ['12-faster-report', { branch: '5-old-with-pr', tip: T0 - 90 * DAY }] }
  w.tctl.lists['*'] = NOT_SIGNED_IN
  w.tctl.mergedHeads = NOT_SIGNED_IN
  return w
}
const later = async ($: T$, w: TW, session: string) => {
  await w.clock.advance(BASELINE_RETAKE_MS)
  w.tctl.session = session
  await start($, w)
}
const triedOf = (w: TW) => (w.store[BASELINE_KEY] as { tried?: unknown }).tried
const askedAgain = (w: TW) => w.logs.filter(l => l.includes('asked GitHub again'))
const asksNoMore = (w: TW) => w.logs.filter(l => l.includes('so it asks no more'))

test('#5051: a repository owed from a first seeding stays owed through a second silence of GitHub and each later one: nothing is said to Dan of it, never that GitHub was asked and the repository seeded, and when GitHub answers at last the older branch whose pull request was opened by the first seeding gets its pass and Dan is told once', KIT, async ($, on) => {
  const w = firstSilentMac($, on)
  await start($, w)
  expect(w.store[BASELINE_KEY]).toMatchObject({ unasked: [APP] })
  const told = w.logs.length
  for (const session of ['s2', 's3', 's4']) {
    const asked = ghLists(w).length
    await later($, w, session)
    expect(ghLists(w).length).toBeGreaterThan(asked)
    expect(w.store[BASELINE_KEY]).toMatchObject({ rule: BASELINE_RULE, read: [APP], unread: [], unasked: [APP] })
    expect(w.logs).toHaveLength(told)
    expect(passes(w).map(p => p.subject)).toEqual([`${APP}@12-faster-report`])
  }
  expect(againLines(w)).toHaveLength(3)
  for (const line of againLines(w)) expect(line).toMatchObject({ whole: false, added: 0, ended: 0, unasked: 0, unaskedIn: 1, stopped: 0 })
  expect(askedAgain(w)).toEqual([])
  expect((await edit(w, $)).deny).toContain('5-old-with-pr in app, which has no pass')
  w.tctl.lists['*'] = [{ number: 51, headRefName: '5-old-with-pr', createdAt: iso(T0 - 30 * DAY).replace('.000Z', 'Z') }]
  w.tctl.mergedHeads = []
  await later($, w, 's5')
  expect(passes(w).map(p => p.subject).sort()).toEqual([`${APP}@12-faster-report`, `${APP}@5-old-with-pr`])
  expect(w.store[BASELINE_KEY]).toMatchObject({ unread: [], unasked: [] })
  expect(triedOf(w)).toEqual({})
  expect(askedAgain(w)).toHaveLength(1)
  expect(saidAgain(w)).toEqual([againSaid({ whole: false, reread: [], repositories: 1, added: 1, ended: 0, kept: 1, ...NONE_LEFT, asked: ['app'] })])
  expect(await edit(w, $)).toEqual(RAN)
  expect(failures(w)).toEqual([])
})

test('#5051: a repository owed from a first seeding that GitHub goes on saying nothing of is asked about at BASELINE_ASKS later starts and no more: the last of them says once that it asks no more and that an older branch there holds no pass, the record names it as stopped, and no start after that asks', KIT, async ($, on) => {
  const w = firstSilentMac($, on)
  await start($, w)
  for (let i = 1; i <= BASELINE_ASKS; i += 1) {
    expect(asksNoMore(w)).toEqual([])
    expect(w.store[BASELINE_KEY]).toMatchObject({ unasked: [APP] })
    await later($, w, `t${i}`)
    expect(againLines(w)).toHaveLength(i)
  }
  expect(askedAgain(w)).toEqual([])
  expect(saidAgain(w)).toEqual([])
  expect(asksNoMore(w)).toEqual([againSaid({ whole: false, reread: [], repositories: 1, added: 0, ended: 0, kept: 1, ...NONE_LEFT, stoppedBare: ['app'] })])
  expect(asksNoMore(w)[0]).toContain(`GitHub has said nothing of the open pull requests of app at ${BASELINE_ASKS} session starts since, so it asks no more: a branch there with no commit in the ${BASELINE_RECENT_DAYS} days before the baseline was first seeded holds no pass from it, one with an open pull request included, and work on one needs a pass first, like a job that starts now.`)
  expect(againLines(w)[BASELINE_ASKS - 1]).toMatchObject({ whole: false, tries: BASELINE_ASKS, stopped: 1, unasked: 0, unaskedIn: 1, ended: 0 })
  expect(w.store[BASELINE_KEY]).toMatchObject({ rule: BASELINE_RULE, unread: [], unasked: [], stopped: [APP] })
  expect(passes(w).map(p => p.subject)).toEqual([`${APP}@12-faster-report`])
  const asked = ghLists(w).length
  await later($, w, 'after')
  expect(ghLists(w)).toHaveLength(asked)
  expect(againLines(w)).toHaveLength(BASELINE_ASKS)
  expect((await edit(w, $)).deny).toContain('5-old-with-pr in app, which has no pass')
})

test('#5051: a Mac seeded again owes a repository GitHub says nothing of where the older branch there holds no pass, as a first seeding does: the record names it, the line says a branch there got none until GitHub answers, and a later start that hears from GitHub gives the pass', KIT, async ($, on) => {
  const w = mac($, on, '5-old-with-pr', [5])
  w.land(BASELINE_KEY, OLDER)
  w.tctl.aheadOf = { [APP]: [{ branch: '5-old-with-pr', tip: OLD }] }
  w.tctl.lists['*'] = NOT_SIGNED_IN
  w.tctl.mergedHeads = NOT_SIGNED_IN
  await start($, w)
  expect(passes(w)).toEqual([])
  expect(w.store[BASELINE_KEY]).toMatchObject({ rule: BASELINE_RULE, read: [APP], unread: [], unasked: [APP] })
  expect(againLines(w)[0]).toMatchObject({ whole: true, unasked: 0, unaskedIn: 1 })
  expect(saidAgain(w)).toEqual([againSaid({ whole: true, reread: [], repositories: 1, added: 0, ended: 0, kept: 0, ...NONE_LEFT, unlisted: ['app'], unchecked: ['app'], unaskedBare: ['app'] })])
  expect(saidAgain(w)[0]).toContain('GitHub said nothing of the open pull requests of app, so a branch there with no commit that recent got no pass, one with an open pull request included, until GitHub answers: a session start ten minutes on asks again.')
  expect(saidAgain(w)[0]).not.toContain('GitHub did not list every open pull request of app')
  w.tctl.lists['*'] = [{ number: 51, headRefName: '5-old-with-pr', createdAt: iso(SEEDED_AT - 30 * DAY).replace('.000Z', 'Z') }]
  w.tctl.mergedHeads = []
  await later($, w, 's2')
  expect(passes(w).map(p => p.subject)).toEqual([`${APP}@5-old-with-pr`])
  expect(w.store[BASELINE_KEY]).toMatchObject({ unasked: [] })
  expect(askedAgain(w)).toHaveLength(1)
})

test('#5052: each place the record owes is tried at BASELINE_ASKS later starts of its own: a repository read at last where GitHub then says nothing is asked about at that many starts more, however many starts were spent failing to read it', KIT, async ($, on) => {
  const w = firstSilentMac($, on)
  const branches = w.tctl.aheadOf
  w.tctl.aheadOf = { [APP]: 'fatal: bad object refs/remotes/origin/main' }
  await start($, w)
  expect(w.store[BASELINE_KEY]).toMatchObject({ unread: [APP], unasked: [] })
  for (let i = 1; i <= BASELINE_ASKS - 2; i += 1) await later($, w, `u${i}`)
  expect(w.store[BASELINE_KEY]).toMatchObject({ unread: [APP], unasked: [] })
  expect(triedOf(w)).toEqual({ [APP]: { unread: BASELINE_ASKS - 2 } })
  // git lists its branches at last, and GitHub says nothing of them.
  w.tctl.aheadOf = branches
  await later($, w, 'read')
  expect(w.store[BASELINE_KEY]).toMatchObject({ read: [APP], unread: [], unasked: [APP] })
  expect(triedOf(w)).toEqual({ [APP]: { unread: BASELINE_ASKS - 2, unasked: 0 } })
  expect(passes(w).map(p => p.subject)).toEqual([`${APP}@12-faster-report`])
  expect(saidAgain(w)).toHaveLength(1)
  for (let i = 1; i <= BASELINE_ASKS; i += 1) {
    expect(asksNoMore(w)).toEqual([])
    expect(w.store[BASELINE_KEY]).toMatchObject({ unasked: [APP] })
    await later($, w, `a${i}`)
  }
  expect(asksNoMore(w)).toHaveLength(1)
  expect(w.store[BASELINE_KEY]).toMatchObject({ unread: [], unasked: [], stopped: [APP] })
  expect(triedOf(w)).toEqual({})
})

test('#5052: of two places the record owes, the one tried at BASELINE_ASKS later starts is tried no more while the one owed later goes on being tried, and each is said once when it stops', KIT, async ($, on) => {
  const w = mac($, on)
  w.trees[SITE] = onBranch('7-nav', [7], { main: SITE })
  w.tctl.aheadOf = { [APP]: 'fatal: bad object refs/remotes/origin/main', [SITE]: ['7-nav'] }
  w.appended[`${w.dir}/events.jsonl`] = `${JSON.stringify({ v: 1, kind: 'loaded', cwd: SITE })}\n`
  await start($, w)
  expect(w.store[BASELINE_KEY]).toMatchObject({ read: [SITE], unread: [APP] })
  // The site joins the places owed five starts in, as a record written by hand would hold it.
  for (let i = 1; i <= 5; i += 1) await later($, w, `u${i}`)
  const kept = w.store[BASELINE_KEY] as Record<string, unknown>
  expect(kept).toMatchObject({ unread: [APP] })
  expect(triedOf(w)).toEqual({ [APP]: { unread: 5 } })
  w.tctl.aheadOf = { [APP]: 'fatal: bad object refs/remotes/origin/main', [SITE]: 'fatal: bad object refs/remotes/origin/main' }
  w.land(BASELINE_KEY, { ...kept, read: [], unread: [APP, SITE] })
  const stops = () => w.logs.filter(l => l.includes('and tries no more'))
  for (let i = 6; i <= BASELINE_ASKS; i += 1) {
    expect(stops()).toEqual([])
    await later($, w, `u${i}`)
  }
  expect(stops()).toHaveLength(1)
  expect(stops()[0]).toContain('to read the branches of app, and tries no more')
  expect(stops()[0]).not.toContain('site')
  expect(w.store[BASELINE_KEY]).toMatchObject({ unread: [SITE], stopped: [APP] })
  expect(triedOf(w)).toEqual({ [SITE]: { unread: BASELINE_ASKS - 5 } })
  const listed = listings(w).length
  for (let i = 1; i <= 5; i += 1) {
    expect(stops()).toHaveLength(1)
    await later($, w, `v${i}`)
  }
  expect(listings(w)).toHaveLength(listed)
  expect(stops()).toHaveLength(2)
  expect(stops()[1]).toContain('to read the branches of site, and tries no more')
  expect(w.store[BASELINE_KEY]).toMatchObject({ unread: [], stopped: [APP, SITE] })
  expect(triedOf(w)).toEqual({})
})

test('#5052: a repository GitHub says nothing of that git cannot read at the next later start, and so on in turn, is tried at every one of them, never dropped as one already read, and keeps a count each way: once GitHub has said nothing of it at BASELINE_ASKS later starts it is tried no more, which is said once, the record names it as stopped, and no start after that asks git or GitHub about it', KIT, async ($, on) => {
  const w = firstSilentMac($, on)
  const branches = w.tctl.aheadOf
  await start($, w)
  expect(w.store[BASELINE_KEY]).toMatchObject({ read: [APP], unread: [], unasked: [APP] })
  const stopped = () => (w.store[BASELINE_KEY] as { stopped?: string[] }).stopped ?? []
  const counts: unknown[] = []
  let starts = 0
  while (stopped().length === 0 && starts < 4 * BASELINE_ASKS) {
    starts += 1
    const isUnread = starts % 2 === 1
    w.tctl.aheadOf = isUnread ? { [APP]: 'fatal: bad object refs/remotes/origin/main' } : branches
    const listed = listings(w).length
    await later($, w, `f${starts}`)
    expect(listings(w)).toHaveLength(listed + 1)
    counts.push(triedOf(w))
    if (stopped().length === 0) expect(w.store[BASELINE_KEY]).toMatchObject(isUnread ? { read: [], unread: [APP], unasked: [] } : { read: [APP], unread: [], unasked: [APP] })
  }
  expect(starts).toBe(2 * BASELINE_ASKS)
  expect(counts.slice(0, 4)).toEqual([{ [APP]: { unread: 0, unasked: 0 } }, { [APP]: { unread: 0, unasked: 1 } }, { [APP]: { unread: 1, unasked: 1 } }, { [APP]: { unread: 1, unasked: 2 } }])
  expect(counts.slice(-2)).toEqual([{ [APP]: { unread: BASELINE_ASKS - 1, unasked: BASELINE_ASKS - 1 } }, {}])
  expect(w.store[BASELINE_KEY]).toMatchObject({ read: [APP], unread: [], unasked: [], stopped: [APP] })
  expect(w.logs.filter(l => l.includes('and tries no more'))).toEqual([])
  expect(asksNoMore(w)).toHaveLength(1)
  expect(asksNoMore(w)[0]).toContain(`GitHub has said nothing of the open pull requests of app at ${BASELINE_ASKS} session starts since, so it asks no more`)
  expect(passes(w).map(p => p.subject)).toEqual([`${APP}@12-faster-report`])
  const listed = listings(w).length
  const asked = ghLists(w).length
  await later($, w, 'after')
  expect(listings(w)).toHaveLength(listed)
  expect(ghLists(w)).toHaveLength(asked)
  expect(asksNoMore(w)).toHaveLength(1)
})

// What a remote's address and ssh's settings say of whether the repository is on GitHub, where gh
// says none of its remotes is on a GitHub it knows. gh 2.88.1 asks ssh about a remote's ssh host
// itself, so it says those words of a repository on GitHub only where ssh did not answer it for
// the host, and ssh then answers the guard no better: the first rows are that state. Where git or
// ssh does not say where a remote is, it cannot be told, which is GitHub saying nothing.
type Remote = { name: string; remote: string; sshHosts?: Record<string, string | null>; set?: (w: TW) => void; ssh?: string[]; isSilent: boolean }
const REMOTES: Remote[] = [
  { name: 'is at an ssh host alias ssh does not answer for', remote: 'git@github-work:sam/app.git', sshHosts: { 'github-work': null }, isSilent: true },
  { name: 'is an ssh:// address whose host ssh does not answer for', remote: 'ssh://git@gh-443:443/sam/app.git', sshHosts: { 'gh-443': null }, isSilent: true },
  { name: 'is at an ssh host alias ssh is cut off answering for', remote: 'git@github-work:sam/app.git', set: w => (w.tctl.hangs = argv => argv[0] === 'ssh'), ssh: ['github-work'], isSilent: true },
  { name: 'is at an ssh host alias ssh answers for with no host name', remote: 'git@github-work:sam/app.git', sshHosts: { 'github-work': '' }, isSilent: true },
  { name: 'is at an ssh host that begins with a dash, which ssh is not asked about', remote: 'git@-oProxyCommand=x:sam/app.git', isSilent: true },
  { name: 'has an address git does not give', remote: 'git@git.example.com:sam/app.git', set: w => (w.tctl.remoteUrlFails = true), isSilent: true },
  { name: 'is one of a list of remotes git does not give', remote: 'git@git.example.com:sam/app.git', set: w => (w.tctl.remotesFail = true), isSilent: true },
  // Not states gh 2.88.1 leaves: it would have listed these. Held so that a gh that says the
  // words of one, or an ssh that answers the guard a moment after it failed gh, costs no pass.
  { name: 'is at an ssh host alias that ssh resolves to github.com', remote: 'git@github-work:sam/app.git', sshHosts: { 'github-work': 'github.com' }, isSilent: true },
  { name: 'is an ssh:// address whose host ssh resolves to ssh.github.com', remote: 'ssh://git@gh-443:443/sam/app.git', sshHosts: { 'gh-443': 'ssh.github.com' }, isSilent: true },
  { name: 'is on github.com itself', remote: 'git@github.com:sam/app.git', isSilent: true },
  { name: 'is an https address on github.com', remote: 'https://github.com/sam/app.git', isSilent: true },
  { name: 'is at an ssh host ssh resolves to no GitHub host', remote: 'git@work:sam/app.git', sshHosts: { work: 'git.example.com' }, isSilent: false },
  { name: 'is an https address on another host', remote: 'https://git.example.com/sam/app.git', isSilent: false },
]
for (const { name, remote, sshHosts = {}, set, ssh = Object.keys(sshHosts), isSilent } of REMOTES)
  test(`#5051: where gh says none of a repository's remotes is on a GitHub it knows and its remote ${name}, ${isSilent ? 'GitHub is only silent: no pass the baseline gave is ended on that, and the repository is owed' : 'there is no GitHub to ask: an older branch\'s seeded pass is ended, and the repository is not owed'}`, KIT, async ($, on) => {
    const w = await silentMac($, on, NO_GITHUB_HOST)
    w.trees[APP] = onBranch('3-old-idea', [3], { remote })
    w.tctl.sshHosts = sshHosts
    set?.(w)
    await $.session.start({ cwd: APP, surface: 'cli', isInteractive: true } as never)
    // Past the limit a program that does not answer is waited on to.
    await w.clock.advance(11_000)
    await w.clock.settle()
    expect(passes(w).map(p => p.subject).sort()).toEqual(isSilent ? ALL_FOUR : [`${APP}@spike-layout`])
    expect(endedLines(w)).toHaveLength(isSilent ? 0 : 3)
    expect(againLines(w)[0]).toMatchObject(isSilent ? { ended: 0, kept: 1, unasked: 3, unaskedIn: 1 } : { ended: 3, kept: 1, unasked: 0, unaskedIn: 0 })
    expect(w.store[BASELINE_KEY]).toMatchObject({ rule: BASELINE_RULE, unasked: isSilent ? [APP] : [] })
    expect(w.limits.filter(l => l.argv[0] === 'ssh').map(l => l.argv)).toEqual(ssh.map(host => ['ssh', '-G', host]))
  })

test('#5051: at a first seeding too, a repository at an ssh host alias that neither gh nor the guard gets an answer from ssh about is one GitHub said nothing of: it is owed in the record and said, never taken for a repository with no GitHub to ask', KIT, async ($, on) => {
  const w = firstSilentMac($, on)
  w.trees[APP] = onBranch('5-old-with-pr', [5], { remote: 'git@github-work:sam/app.git' })
  w.tctl.sshHosts = { 'github-work': null }
  w.tctl.lists['*'] = NO_GITHUB_HOST
  w.tctl.mergedHeads = NO_GITHUB_HOST
  await start($, w)
  expect(w.store[BASELINE_KEY]).toMatchObject({ done: true, unasked: [APP] })
  expect(said(w)[0]).toContain('GitHub said nothing of the open pull requests of app')
})

test('#5051: a seeding again, and a later read of a repository, give no pass to a branch begun after the baseline was first seeded: a branch with no pass gets one only where its newest commit is from the 14 days up to that day, or its open pull request was opened by that day; one committed to since, or whose open pull request was opened since or cannot be dated, gets none, and a pass the baseline had given a branch committed to since stands', KIT, async ($, on) => {
  const w = mac($, on, 'b-begun-since', [])
  w.land(BASELINE_KEY, OLDER)
  await landSeeded(w, `${APP}@c-kept-since`)
  w.tctl.aheadOf = {
    [APP]: [
      { branch: 'a-under-way-then', tip: SEEDED_AT - DAY },
      'b-begun-since',
      'c-kept-since',
      { branch: 'd-old-opened-before', tip: OLD },
      { branch: 'e-old-opened-since', tip: OLD },
      { branch: 'f-old-undated', tip: OLD },
      'g-since-opened-before',
      { branch: 'h-at-that-moment', tip: SEEDED_AT },
    ],
  }
  w.tctl.lists['*'] = [
    { number: 60, headRefName: 'd-old-opened-before', createdAt: iso(SEEDED_AT - 5 * DAY).replace('.000Z', 'Z') },
    { number: 61, headRefName: 'e-old-opened-since', createdAt: iso(SEEDED_AT + 1000).replace('.000Z', 'Z') },
    { number: 62, headRefName: 'f-old-undated' },
    { number: 63, headRefName: 'g-since-opened-before', createdAt: iso(SEEDED_AT).replace('.000Z', 'Z') },
  ]
  await start($, w)
  expect(passes(w).map(p => p.subject).sort()).toEqual(['a-under-way-then', 'c-kept-since', 'd-old-opened-before', 'g-since-opened-before', 'h-at-that-moment'].map(branch => `${APP}@${branch}`))
  expect(seededLines(w).map(l => [String(l.subject).slice(APP.length + 1), l.why]).sort()).toEqual([['a-under-way-then', 'recent-commit'], ['d-old-opened-before', 'open-pull-request'], ['g-since-opened-before', 'recent-commit'], ['h-at-that-moment', 'recent-commit']])
  expect(againLines(w)[0]).toMatchObject({ added: 4, since: 3, kept: 1, ended: 0 })
  expect(ghLists(w)[0]).toContain('number,headRefName,createdAt')
  expect(saidAgain(w)).toEqual([againSaid({ whole: true, reread: [], repositories: 1, added: 4, ended: 0, kept: 1, ...NONE_LEFT, since: 3 })])
  expect(saidAgain(w)[0]).toContain('It gave no pass to the 3 branches there that had none and that it could not place on or before that day: each has a commit newer than that day, became a branch here after that day or at a time git does not tell, or has an open pull request it could not date to that day or before. A job begun since the baseline was first seeded needs a pick, like a job that starts now.')
  expect((await edit(w, $)).deny).toContain('b-begun-since in app, which has no pass')
  expect(failures(w)).toEqual([])
})

const reflogsAsked = (w: TW) => w.limits.filter(l => l.argv.includes('reflog')).map(l => (l.argv[l.argv.length - 1] as string).replace('refs/heads/', '')).sort()

test('#5051: a later seeding gives no pass to a branch made after the baseline was first seeded on a commit from before it: a branch with no pass whose newest commit is from the 14 days up to that day gets one only where its reflog says it was a branch here by that day, one whose oldest reflog entry is from after that day, whose reflog holds nothing or cannot be read gets none, one whose open pull request was opened by that day gets its pass whenever the branch was made, and a pass the baseline gave stands without the reflog being read', KIT, async ($, on) => {
  const w = mac($, on, 'b-cut-since', [])
  w.land(BASELINE_KEY, OLDER)
  await landSeeded(w, `${APP}@g-kept`)
  const tip = SEEDED_AT - DAY
  w.tctl.aheadOf = { [APP]: ['a-here-then', 'b-cut-since', 'c-no-reflog', 'd-reflog-fails', 'e-cut-since-opened-before', 'f-made-at-that-moment', 'g-kept'].map(branch => ({ branch, tip })) }
  w.tctl.reflogFirst = {
    'a-here-then': SEEDED_AT - 3 * DAY,
    'b-cut-since': SEEDED_AT + 60_000,
    'c-no-reflog': null,
    'd-reflog-fails': 'fatal: unable to read the reflog',
    'e-cut-since-opened-before': SEEDED_AT + 60_000,
    'f-made-at-that-moment': SEEDED_AT,
    'g-kept': null,
  }
  w.tctl.lists['*'] = [{ number: 70, headRefName: 'e-cut-since-opened-before', createdAt: iso(SEEDED_AT - DAY).replace('.000Z', 'Z') }]
  await start($, w)
  expect(passes(w).map(p => p.subject).sort()).toEqual(['a-here-then', 'e-cut-since-opened-before', 'f-made-at-that-moment', 'g-kept'].map(branch => `${APP}@${branch}`))
  expect(againLines(w)[0]).toMatchObject({ added: 3, since: 3, kept: 1, ended: 0 })
  expect(reflogsAsked(w)).toEqual(['a-here-then', 'b-cut-since', 'c-no-reflog', 'd-reflog-fails', 'f-made-at-that-moment'])
  expect(w.limits.find(l => l.argv.includes('reflog'))?.argv.slice(-5)).toEqual(['reflog', 'show', '--date=unix', '--format=%gd', 'refs/heads/a-here-then'])
  expect(saidAgain(w)).toEqual([againSaid({ whole: true, reread: [], repositories: 1, added: 3, ended: 0, kept: 1, ...NONE_LEFT, since: 3 })])
  expect((await edit(w, $)).deny).toContain('b-cut-since in app, which has no pass')
  expect(failures(w)).toEqual([])
})

test('a first seeding gives every job under way its pass without asking when its branch was made: one made today on a commit from last week, whose reflog holds nothing, gets a pass, and git is not asked for a reflog', KIT, async ($, on) => {
  const w = mac($, on, 'b-cut-today', [])
  w.tctl.aheadOf = { [APP]: [{ branch: 'b-cut-today', tip: T0 - 7 * DAY }] }
  w.tctl.reflogFirst = { 'b-cut-today': null }
  await start($, w)
  expect(passes(w).map(p => p.subject)).toEqual([`${APP}@b-cut-today`])
  expect(reflogsAsked(w)).toEqual([])
  expect(await edit(w, $)).toEqual(RAN)
})

test('#5051: a repository that cannot be read as a Mac is seeded again keeps the passes it was given, is said, and is tried again later under the rule the guard has now; a seeded pass in a repository not found is left and counted', KIT, async ($, on) => {
  const w = mac($, on, '3-old-idea', [3])
  w.trees[SITE] = onBranch('7-nav', [7], { main: SITE })
  w.land(BASELINE_KEY, OLDER)
  await landSeeded(w, `${APP}@3-old-idea`, `${SITE}@2-old-site`, '/w/gone@1-old')
  w.tctl.aheadOf = { [APP]: 'fatal: bad object refs/remotes/origin/main', [SITE]: [{ branch: '2-old-site', tip: OLD }] }
  w.appended[`${w.dir}/events.jsonl`] = `${JSON.stringify({ v: 1, kind: 'loaded', cwd: SITE })}\n`
  await start($, w)
  expect(passes(w).map(p => p.subject).sort()).toEqual([`${APP}@3-old-idea`, '/w/gone@1-old'].sort())
  expect(againLines(w)[0]).toMatchObject({ whole: true, ended: 1, left: 2, read: 1, unread: 1 })
  expect(saidAgain(w)).toEqual([againSaid({ whole: true, reread: [], repositories: 1, added: 0, ended: 1, kept: 0, ...NONE_LEFT, left: 2, unread: ['app'] })])
  expect(saidAgain(w)[0]).toContain('It could not read the branches of app, so the passes it had given there stand as they were and no job there got one: a later session start tries again.')
  expect(saidAgain(w)[0]).toContain('It left the 2 passes it had given in a repository it could not read or did not find here.')
  expect(failures(w).filter(l => l.includes('list the branches under way in app'))).toHaveLength(1)
  expect(w.store[BASELINE_KEY]).toMatchObject({ rule: BASELINE_RULE, read: [SITE], unread: [APP] })
  expect(await edit(w, $)).toEqual(RAN)
  // Read at last, the repository is seeded under the rule the guard has now: its old pass is ended.
  w.tctl.aheadOf = { [APP]: [{ branch: '3-old-idea', tip: OLD }], [SITE]: [{ branch: '2-old-site', tip: OLD }] }
  await w.clock.advance(BASELINE_RETAKE_MS)
  w.tctl.session = 's2'
  await start($, w)
  expect(passes(w).map(p => p.subject)).toEqual(['/w/gone@1-old'])
  expect(againLines(w)[1]).toMatchObject({ whole: false, read: 1, unread: 0, ended: 1 })
  expect(saidAgain(w)[1]).toContain('It ended the 1 pass it had given there that this rule does not give: work picked up again on that branch needs a pass first, like a job that starts now.')
  expect((await edit(w, $)).deny).toContain('3-old-idea in app, which has no pass')
})

test('#5051 R13: where the store cannot remove a seeded pass as a Mac is seeded again, the failure is said, the pass still passes, and the record keeps its older rule so a session start ten minutes on does it again', KIT, async ($, on) => {
  const w = mac($, on, '3-old-idea', [3])
  w.land(BASELINE_KEY, OLDER)
  await landSeeded(w, `${APP}@3-old-idea`)
  w.tctl.aheadOf = { [APP]: [{ branch: '3-old-idea', tip: OLD }] }
  w.tctl.faultsOn = 'pass:'
  w.tctl.deleteFails = true
  await start($, w)
  expect(passes(w)).toHaveLength(1)
  expect(failures(w)).toHaveLength(1)
  expect(failures(w)[0]).toContain(`${FAILED}end 1 pass its baseline gave that the rule it has now does not give`)
  expect(failures(w)[0]).toContain('each still passes, and a session start ten minutes on tries again')
  expect(againLines(w)[0]).toMatchObject({ ended: 0, unended: 1 })
  expect(saidAgain(w)).toEqual([againSaid({ whole: true, reread: [], repositories: 1, added: 0, ended: 0, kept: 0, ...NONE_LEFT, unended: 1 })])
  expect(saidAgain(w)[0]).toContain('It could not end 1 pass it had given there that this rule does not give, so that one still passes: a session start ten minutes on tries again.')
  expect(saidAgain(w)[0]).not.toContain('so it ended none')
  expect((w.store[BASELINE_KEY] as { rule?: unknown }).rule).toBeUndefined()
  expect(await edit(w, $)).toEqual(RAN)
  w.tctl.deleteFails = false
  await w.clock.advance(BASELINE_RETAKE_MS)
  w.tctl.session = 's2'
  await start($, w)
  expect(passes(w)).toEqual([])
  expect(w.store[BASELINE_KEY]).toMatchObject({ rule: BASELINE_RULE })
})

test('#5051 R13: where the record cannot be written once a Mac is seeded again, the failure says the passes stand as the seeding left them, and no line says it is done', KIT, async ($, on) => {
  const w = mac($, on, '3-old-idea', [3])
  w.land(BASELINE_KEY, OLDER)
  await landSeeded(w, `${APP}@3-old-idea`)
  w.tctl.aheadOf = { [APP]: [{ branch: '3-old-idea', tip: OLD }, MISSED] }
  w.tctl.faultsOn = BASELINE_KEY
  w.tctl.writeFailsAt = 2
  await start($, w)
  expect(passes(w).map(p => p.subject)).toEqual([`${APP}@14-missed-job`])
  expect(failures(w)).toHaveLength(1)
  expect(failures(w)[0]).toContain(`${FAILED}record that its baseline was seeded again`)
  expect(failures(w)[0]).toContain('the 1 pass it ended and the 1 it gave stand as they are now, and a session start ten minutes on looks again')
  expect(againLines(w)).toEqual([])
  expect(saidAgain(w)).toEqual([])
  expect((w.store[BASELINE_KEY] as { rule?: unknown }).rule).toBeUndefined()
})

test('#5051: a Mac seeded again where a pass can never be ended is seeded again no more than BASELINE_TRIES times: the last of them records the rule all the same, names the pass in the record and in its line, says once that it tries no more, and no start after that seeds the Mac again', KIT, async ($, on) => {
  const w = mac($, on, '3-old-idea', [3])
  w.land(BASELINE_KEY, OLDER)
  const subject = `${APP}@3-old-idea`
  // What the store holds under the branch's key no longer reads as a pass: it names no session.
  w.land(await seededKey(subject), { ...seededPass(subject), session: '' })
  w.tctl.aheadOf = { [APP]: [{ branch: '3-old-idea', tip: OLD }] }
  for (let i = 1; i <= BASELINE_TRIES; i += 1) {
    expect((w.store[BASELINE_KEY] as { rule?: unknown }).rule).toBeUndefined()
    if (i > 1) await w.clock.advance(BASELINE_RETAKE_MS)
    w.tctl.session = `t${i}`
    await start($, w)
    expect(listings(w)).toHaveLength(i)
    expect(againLines(w)[i - 1]).toMatchObject({ whole: true, ended: 0, unended: 1, tries: i })
  }
  expect(failures(w)).toHaveLength(BASELINE_TRIES)
  expect(failures(w)[0]).toContain('each still passes, and a session start ten minutes on tries again')
  expect(failures(w)[BASELINE_TRIES - 1]).toContain('each still passes, and it tries no more: its record names each')
  expect(saidAgain(w)[0]).toContain('so that one still passes: a session start ten minutes on tries again.')
  expect(saidAgain(w)[BASELINE_TRIES - 1]).toContain('It could not end 1 pass it had given there that this rule does not give, so that one still passes, and it tries no more: its record names it.')
  expect(againLines(w)[BASELINE_TRIES - 1]).toMatchObject({ unsettled: [subject] })
  expect(w.store[BASELINE_KEY]).toMatchObject({ rule: BASELINE_RULE, read: [APP], unread: [], unsettled: [subject] })
  await w.clock.advance(BASELINE_RETAKE_MS)
  w.tctl.session = 'after'
  await start($, w)
  expect(listings(w)).toHaveLength(BASELINE_TRIES)
  expect(againLines(w)).toHaveLength(BASELINE_TRIES)
  expect(saidAgain(w)).toHaveLength(BASELINE_TRIES)
})

test('#5051: a removal lost to a write that is no claim is sent again: a seeded pass a session marks as used just as the seeding again ends it is read again, is still the baseline\'s own, and is ended', KIT, async ($, on) => {
  const w = mac($, on, '3-old-idea', [3])
  w.land(BASELINE_KEY, OLDER)
  const subject = `${APP}@3-old-idea`
  await landSeeded(w, subject)
  w.tctl.raceAtDelete = { key: await seededKey(subject), value: { ...seededPass(subject), used: iso(T0) } }
  w.tctl.aheadOf = { [APP]: [{ branch: '3-old-idea', tip: OLD }] }
  await start($, w)
  expect(passes(w)).toEqual([])
  expect(endedLines(w).map(l => l.subject)).toEqual([subject])
  expect(againLines(w)[0]).toMatchObject({ ended: 1, changedSince: 0, unended: 0 })
  expect(w.store[BASELINE_KEY]).toMatchObject({ rule: BASELINE_RULE })
  expect(failures(w)).toEqual([])
})

test('#5051 R13: a seeded pass whose removal is lost to such a write every time is counted as one that could not be ended, never as one changed since: the failure is said, the pass still passes, and the record keeps its older rule', KIT, async ($, on) => {
  const w = mac($, on, '3-old-idea', [3])
  w.land(BASELINE_KEY, OLDER)
  const subject = `${APP}@3-old-idea`
  await landSeeded(w, subject)
  w.tctl.raceAtDelete = { key: await seededKey(subject), value: { ...seededPass(subject), used: iso(T0) }, always: true }
  w.tctl.aheadOf = { [APP]: [{ branch: '3-old-idea', tip: OLD }] }
  await start($, w)
  expect(passes(w).map(p => p.subject)).toEqual([subject])
  expect(endedLines(w)).toEqual([])
  expect(againLines(w)[0]).toMatchObject({ ended: 0, changedSince: 0, unended: 1 })
  expect(failures(w)).toHaveLength(1)
  expect(failures(w)[0]).toContain(`${FAILED}end 1 pass its baseline gave that the rule it has now does not give`)
  expect(failures(w)[0]).toContain('another write landed on it each time')
  expect((w.store[BASELINE_KEY] as { rule?: unknown }).rule).toBeUndefined()
})

test('#5052: a repository that can never be read is tried at no more than BASELINE_ASKS later starts: nothing is said of it again until the last of them, which says once that it tries no more, the record names it as stopped, and no start after that asks git about it', KIT, async ($, on) => {
  const w = mac($, on)
  w.tctl.aheadOf = { [APP]: 'fatal: bad object refs/remotes/origin/main' }
  await start($, w)
  expect(w.store[BASELINE_KEY]).toMatchObject({ unread: [APP] })
  expect(listings(w)).toHaveLength(1)
  const stopLines = () => w.logs.filter(l => l.includes('and tries no more'))
  for (let i = 1; i <= BASELINE_ASKS; i += 1) {
    expect(stopLines()).toEqual([])
    expect(w.store[BASELINE_KEY]).toMatchObject({ unread: [APP] })
    await w.clock.advance(BASELINE_RETAKE_MS)
    w.tctl.session = `t${i}`
    await start($, w)
    expect(listings(w)).toHaveLength(1 + i)
  }
  expect(stopLines()).toHaveLength(1)
  expect(stopLines()[0]).toContain(`It has tried at ${BASELINE_ASKS} session starts since to read the branches of app, and tries no more: a job already under way there has no pass from the baseline, and is held until it is claimed or declared exempt.`)
  expect(againLines(w)[BASELINE_ASKS - 1]).toMatchObject({ whole: false, tries: BASELINE_ASKS, stopped: 1, read: 0, unread: 1 })
  expect(w.store[BASELINE_KEY]).toMatchObject({ rule: BASELINE_RULE, unread: [], unasked: [], stopped: [APP] })
  expect(failures(w)).toHaveLength(1)
  await w.clock.advance(BASELINE_RETAKE_MS)
  w.tctl.session = 'after'
  await start($, w)
  expect(listings(w)).toHaveLength(1 + BASELINE_ASKS)
  expect(againLines(w)).toHaveLength(BASELINE_ASKS)
  expect(stopLines()).toHaveLength(1)
  expect((await edit(w, $)).deny).toContain('which has no pass')
})

test('#5051: each pass ended as a Mac is seeded again is written whole into its pass-ended line, with the key it was kept under, so an ended pass can be put back from that line', KIT, async ($, on) => {
  const w = mac($, on, '3-old-idea', [3])
  w.land(BASELINE_KEY, OLDER)
  const subject = `${APP}@3-old-idea`
  // A field this guard does not read is written back out with the rest.
  const held = { ...seededPass(subject), used: iso(T0 - 5000), note: 'kept by a later guard' }
  w.land(await seededKey(subject), held)
  w.tctl.aheadOf = { [APP]: [{ branch: '3-old-idea', tip: OLD }] }
  await start($, w)
  expect(passes(w)).toEqual([])
  expect(endedLines(w)).toHaveLength(1)
  expect(endedLines(w)[0]).toMatchObject({ subject, why: 'baseline-rule', pass: 'predates-guard', key: await seededKey(subject) })
  expect(endedLines(w)[0]?.removed).toEqual(held)
})

test('#5051: a seeded pass whose subject splits at more than one @ is ended only in the repository that holds its branch: one that names a branch with an @ in this repository is ended, and one of a repository at a path with an @ that was not found here is left and counted, though its subject starts with this repository\'s path', KIT, async ($, on) => {
  const w = mac($, on, '3-old-idea', [3])
  w.land(BASELINE_KEY, OLDER)
  // The pass of branch 1-old in a repository at /w/app@x/c, and the pass of this repository's own branch feat@2.
  await landSeeded(w, `${APP}@x/c@1-old`, `${APP}@feat@2`)
  w.tctl.aheadOf = { [APP]: [{ branch: 'feat@2', tip: OLD }] }
  await start($, w)
  expect(passes(w).map(p => p.subject)).toEqual([`${APP}@x/c@1-old`])
  expect(endedLines(w).map(l => l.subject)).toEqual([`${APP}@feat@2`])
  expect(againLines(w)[0]).toMatchObject({ ended: 1, left: 1, kept: 0 })
  expect(saidAgain(w)[0]).toContain('It left the 1 pass it had given in a repository it could not read or did not find here.')
})

// What each rule the baseline has seeded under gives, over one set of branches. A Mac's record
// keeps the number of the rule it was seeded under, so an entry here is never edited once a Mac
// may hold its number: a change to which branches get a pass raises BASELINE_RULE and adds an
// entry under the new number, and every Mac seeded under a lower one is then seeded again.
const GIVEN: Record<number, { days: number; passed: string[] }> = {
  2: { days: 14, passed: ['a-today', 'b-fourteen-days', 'd-old-with-open', 'f-committed-after-merge', 'g-open-and-merged', 'h-open-not-held-here'] },
}
test('the rule the baseline seeds under is pinned to its number: over one set of branches it gives exactly the passes recorded for BASELINE_RULE, so a change to what it gives fails here until the number is raised and a new entry added', KIT, async ($, on) => {
  const w = mac($, on)
  w.tctl.aheadOf = {
    [APP]: [
      'a-today',
      { branch: 'b-fourteen-days', tip: T0 - 14 * DAY },
      { branch: 'c-a-second-past', tip: T0 - 14 * DAY - 1000 },
      { branch: 'd-old-with-open', tip: T0 - 90 * DAY },
      { branch: 'e-merged', tip: T0 - 3 * DAY },
      { branch: 'f-committed-after-merge', tip: T0 - DAY },
      { branch: 'g-open-and-merged', tip: T0 - 3 * DAY },
      'main',
      'review/7-1-throwaway',
      'probe-throwaway',
    ],
  }
  w.tctl.lists['*'] = [{ number: 50, headRefName: 'd-old-with-open' }, { number: 51, headRefName: 'g-open-and-merged' }, { number: 52, headRefName: 'h-open-not-held-here' }]
  w.tctl.mergedHeads = [{ branch: 'e-merged', at: T0 - 2 * DAY }, { branch: 'f-committed-after-merge', at: T0 - 2 * DAY }, { branch: 'g-open-and-merged', at: T0 - 2 * DAY }]
  await start($, w)
  expect(GIVEN[BASELINE_RULE]).toEqual({ days: BASELINE_RECENT_DAYS, passed: passes(w).map(p => String(p.subject).slice(APP.length + 1)).sort() })
  expect(w.store[BASELINE_KEY]).toMatchObject({ rule: BASELINE_RULE })
})
