import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { bash, call, closingChecks, CURRENT, MIN, type Opts, SLEEP, start, stop, T0, withDeps, world } from './engine-harness.tsx'
import { asleepWorker, BREAKER, kinds } from './register-shared.ts'
import { LIMITS } from '../hooks/driver.ts'
import { mayBeOwnWork, writtenOut } from '../hooks/ownwork.ts'

const NIGHT = { mayDeploy: [], mergeOnly: [{ repo: 'o/r', mergeDeploys: false }], closed: [] }
const DRIVER_FILE = `${SLEEP}/driver/g0/s1.json`
const goalNight = (o: Partial<Opts> = {}): Partial<Opts> => ({ files: { [CURRENT]: asleepWorker({ repos: NIGHT }) }, ...o })
const seconds = (ms: number) => ms / 1000
const pull = (pr: number, mergedAt: number | null, repo = 'o/r') => ({
  [`gh api repos/${repo}/pulls/${pr}`]: JSON.stringify({ state: mergedAt === null ? 'open' : 'closed', merged_at: mergedAt === null ? null : new Date(mergedAt).toISOString() }),
})
const asAgent = (command: string, agentId: string) => ({ ...(bash(command, `call-${agentId}`) as Record<string, unknown>), agentId }) as never
const stoppedWhy = (w: { files: Record<string, unknown> }) => (JSON.parse(w.files[DRIVER_FILE] as string) as { stopped: string | null }).stopped
const pullReads = (w: { runs: string[][] }) => w.runs.filter(r => r[0] === 'gh' && r[1] === 'api' && /\/pulls\/\d+$/.test(r[2] ?? '')).map(r => r[2])

const STOPS_BEFORE_THE_BREAKER = 1 + LIMITS.breakerBlocks
const almostIdle = async ($: unknown, clock: { advance: (ms: number) => Promise<void> }) => {
  for (let n = 0; n < STOPS_BEFORE_THE_BREAKER; n++) expect((await stop($ as never)).block).toBeDefined()
  await clock.advance(MIN)
}
const keptGoingThenStops = async ($: unknown, w: { files: Record<string, unknown> }) => {
  for (let n = 0; n < STOPS_BEFORE_THE_BREAKER; n++) expect((await stop($ as never)).block).toBeDefined()
  expect((await stop($ as never)).block).toBeUndefined()
  expect(stoppedWhy(w)).toBe(BREAKER)
}

test('a session with a goal and no claim is kept going by a commit in the worktree it works in, and stopped once nothing new follows (#5787)', withDeps, async ($, on) => {
  const { w, clock } = world(on, goalNight({ cwd: '/repo' }))
  await start($ as never, clock)
  await almostIdle($, clock)
  w.o.commits = { '/repo': seconds(T0 + MIN) }
  await keptGoingThenStops($, w)
  expect(kinds(w)).toContain('failed')
})

test('the control: the same session with nothing committed is stopped once its idle stops are used up (#5787)', withDeps, async ($, on) => {
  const { w, clock } = world(on, goalNight({ commits: { '/repo': seconds(T0 - MIN) } }))
  await start($ as never, clock)
  await almostIdle($, clock)
  expect((await stop($ as never)).block).toBeUndefined()
  expect(stoppedWhy(w)).toBe(BREAKER)
})

for (const [how, command] of [
  ['git -C', 'git -C /wt/b commit -m "one"'],
  ['a cd', 'cd /wt/b && git add a.ts && git commit -m "one"'],
  ['a variable set once', 'W=/wt/b; git -C "$W" add a.ts && git -C "$W" commit -m "one"'],
  ['a cherry pick', 'git -C /wt/b cherry-pick abc1234'],
] as const)
  test(`a commit the session makes in another worktree by ${how} keeps it going (#5787)`, withDeps, async ($, on) => {
    const { w, clock } = world(on, goalNight())
    await start($ as never, clock)
    expect(await call($ as never, bash(command))).toBe('ran')
    await almostIdle($, clock)
    w.o.commits = { '/wt/b': seconds(T0 + MIN) }
    await keptGoingThenStops($, w)
  })

test('a commit a subagent makes in a worktree of its own keeps the session going, though its command names no folder (#5787)', withDeps, async ($, on) => {
  const { w, clock } = world(on, goalNight({ agents: [{ id: 'a1', status: 'completed', cwd: '/wt/a1' }] }))
  await start($ as never, clock)
  expect(await call($ as never, asAgent('git commit -m "one"', 'a1'))).toBe('ran')
  await almostIdle($, clock)
  w.o.commits = { '/wt/a1': seconds(T0 + MIN) }
  await keptGoingThenStops($, w)
})

test("another worker's commits never keep this session going, and their worktree is never read (#5787)", withDeps, async ($, on) => {
  const { w, clock } = world(on, goalNight({ commits: { '/wt/other': seconds(T0 + MIN) } }))
  await start($ as never, clock)
  expect(await call($ as never, bash('git -C /wt/other log --oneline'))).toBe('ran')
  await almostIdle($, clock)
  expect((await stop($ as never)).block).toBeUndefined()
  expect(stoppedWhy(w)).toBe(BREAKER)
  expect(w.commitsAsked.flat()).not.toContain('/wt/other')
})

test('a worktree committed in on an earlier night is not read on this one (#5787)', withDeps, async ($, on) => {
  const { w, clock } = world(on, goalNight())
  await start($ as never, clock)
  expect(await call($ as never, bash('git -C /wt/b commit -m "one"'))).toBe('ran')
  w.files[CURRENT] = asleepWorker({ repos: NIGHT, generation: 'g1' })
  await clock.advance(MIN)
  for (let n = 0; n < STOPS_BEFORE_THE_BREAKER; n++) await stop($ as never)
  expect(w.commitsAsked.length).toBeGreaterThan(0)
  expect(w.commitsAsked.flat()).not.toContain('/wt/b')
})

for (const [how, command] of [
  ['merge-when-ready', 'bash ~/.claude/hooks/lib/merge-when-ready.sh 31 --repo o/r --squash --delete-branch'],
  ['merge-when-ready naming no repository', 'bash ~/.claude/hooks/lib/merge-when-ready.sh 31 --squash'],
  ['gh pr merge', 'gh pr merge 31 --repo o/r --squash'],
  ['gh pr merge by link', 'gh pr merge https://github.com/o/r/pull/31 --squash'],
] as const)
  test(`a pull request the session merges by ${how} keeps it going once GitHub shows it merged (#5787)`, withDeps, async ($, on) => {
    const { w, clock } = world(on, goalNight({ night: pull(31, null) }))
    await start($ as never, clock)
    expect(await call($ as never, bash(command))).toBe('ran')
    await almostIdle($, clock)
    w.o.night = pull(31, T0 + MIN)
    await keptGoingThenStops($, w)
    expect(pullReads(w).filter(e => e === 'repos/o/r/pulls/31').length).toBe(STOPS_BEFORE_THE_BREAKER)
  })

test('a pull request the session opened keeps it going once merged, whoever ran the merge (#5787)', withDeps, async ($, on) => {
  const { w, clock } = world(on, goalNight({ created: 'https://github.com/o/r/pull/31\n', night: pull(31, null) }))
  await start($ as never, clock)
  await call($ as never, bash('gh pr create --fill'))
  await almostIdle($, clock)
  w.o.night = pull(31, T0 + MIN)
  await keptGoingThenStops($, w)
})

test('a merge only another signed in account can see still counts (#5787)', withDeps, async ($, on) => {
  const hidden = { 'gh api repos/o/r/pulls/31': { fails: 'gh: Not Found (HTTP 404)' } }
  const { w, clock } = world(on, goalNight({ githubRepos: { default: [], work: ['o/r'] }, night: hidden }))
  await start($ as never, clock)
  expect(await call($ as never, bash('gh pr merge 31 --repo o/r --squash'))).toBe('ran')
  await almostIdle($, clock)
  w.o.night = { ...hidden, 'GH_TOKEN=work gh api repos/o/r/pulls/31': JSON.stringify({ merged_at: new Date(T0 + MIN).toISOString() }) }
  await keptGoingThenStops($, w)
})

for (const command of ['gh pr merge --squash', 'gh pr merge my-branch --squash', 'gh pr merge "$(cat number)" --squash'])
  test(`a merge that names no pull request by number is said as one that could not be told: ${command} (#5787)`, withDeps, async ($, on) => {
    const { w, clock } = world(on, goalNight())
    await start($ as never, clock)
    expect(await call($ as never, bash(command))).toBe('ran')
    await almostIdle($, clock)
    expect((await stop($ as never)).block).toBeUndefined()
    expect(stoppedWhy(w)).toBe(`${BREAKER} (this session committed or merged somewhere that could not be told)`)
  })

test('GitHub is not asked while a commit already shows progress (#5787)', withDeps, async ($, on) => {
  const { w, clock } = world(on, goalNight({ night: pull(31, null) }))
  await start($ as never, clock)
  expect(await call($ as never, bash('gh pr merge 31 --repo o/r --squash'))).toBe('ran')
  await stop($ as never)
  for (let n = 1; n <= 3; n++) {
    await clock.advance(MIN)
    w.o.commits = { '/repo': seconds(T0 + n * MIN) }
    expect((await stop($ as never)).block).toBeDefined()
  }
  expect(pullReads(w)).toEqual([])
})

test('the breaker says what of its work it could not read: a worktree, a merge, and a folder nobody can tell (#5787)', withDeps, async ($, on) => {
  const { w, clock } = world(on, goalNight({ commits: { '/repo': 'unread' }, night: { 'gh api repos/o/r/pulls/31': { fails: 'HTTP 502' } } }))
  await start($ as never, clock)
  expect(await call($ as never, bash('gh pr merge 31 --repo o/r --squash'))).toBe('ran')
  expect(await call($ as never, bash('git -C "$(cat where)" commit -m "one"', 'c2'))).toBe('ran')
  await almostIdle($, clock)
  expect((await stop($ as never)).block).toBeUndefined()
  expect(stoppedWhy(w)).toBe(`${BREAKER} (the commits in /repo could not be read; whether PR #31 in o/r merged could not be read: HTTP 502; this session committed or merged somewhere that could not be told)`)
})

test('a commit reader that fails counts as no progress and is said, and a merge still counts (#5787)', withDeps, async ($, on) => {
  const { w, clock } = world(on, goalNight({ commitsFail: 'usage: sleep-queue.sh next', night: pull(31, null) }))
  await start($ as never, clock)
  expect(await call($ as never, bash('gh pr merge 31 --repo o/r --squash'))).toBe('ran')
  await almostIdle($, clock)
  w.o.night = pull(31, T0 + MIN)
  for (let n = 0; n < STOPS_BEFORE_THE_BREAKER; n++) expect((await stop($ as never)).block).toBeDefined()
  expect((await stop($ as never)).block).toBeUndefined()
  expect(stoppedWhy(w)).toBe(`${BREAKER} (the commits of this session could not be read: usage: sleep-queue.sh next)`)
})

test('a variable is written out only where its one plain value is certain (#5787)', () => {
  expect(writtenOut('W="/a/b c"; git -C "$W" commit', '/h')).toBe('W="/a/b c"; git -C "/a/b c" commit')
  expect(writtenOut('W=$HOME/x && git -C ${W} commit', '/h')).toBe('W=/h/x && git -C /h/x commit')
  expect(writtenOut('export W=/a; for f in "$W"; do git -C "$W" commit; done', '/h')).toBe('export W=/a; for f in "/a"; do git -C "/a" commit; done')
  for (const raw of ['W=/a; W=/b; git -C "$W" commit', 'for W in /a /b; do git -C "$W" commit; done', 'W=$(pwd); git -C "$W" commit', 'git -C "$W" commit', 'W=/a; git -C "$WX" commit', 'W=/a; ls | while read -r W; do git -C "$W" commit; done', 'W=/a; read -r A W; git -C "$W" commit', 'W=/a; unset W; git -C "$W" commit', 'W=/a; printf -v W %s /b; git -C "$W" commit']) expect(writtenOut(raw, '/h')).toBe(raw)
})

test('a call that neither commits nor merges is never read for its folder (#5787)', () => {
  for (const raw of ['git status', 'ls', 'gh pr view 31', 'git log --oneline']) expect(mayBeOwnWork(raw)).toBe(false)
  for (const raw of ['git -C /a commit -m x', 'git rebase main', 'gh pr merge 3', 'bash lib/merge-when-ready.sh 3']) expect(mayBeOwnWork(raw)).toBe(true)
})

closingChecks({ holds: [] })
