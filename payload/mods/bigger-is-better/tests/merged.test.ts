import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { HUNDRED } from './fixtures.ts'
import { earliestClaim } from '../hooks/merged.ts'
import { APP, KIT, KIT_SCOPE_LIVE, T0, answered, daysMeasured, onBranch, start, treeWorld, type R, type T$, type TW } from './world.ts'

daysMeasured()

const CLAIM = 'mcp__bigger-is-better__claim'
const COVER = 'mcp__bigger-is-better__cover'
const RESULT = 'mcp__bigger-is-better__result'
const FAILED = 'The bigger is better guard could not '
const FOUND = 'whose pull request merged with no result recorded'
const BRANCH = '12-faster-export'
const SUBJECT = `${APP}@${BRANCH}`
const FILE = `${APP}/src/export.ts`
const RAN = { result: 'ran beneath' }
const MINUTE = 60 * 1000
const HOUR = 60 * MINUTE
// The two limits the guard states for its looks: one look in ten minutes, and six questions of GitHub a look.
const EVERY = 10 * MINUTE
const BUDGET = 6
// A script whose line never says what it runs, and a merge through GitHub's API whose program and number the shell fills in.
const SCRIPT = 'bash ship.sh'
const FILLED_API = '$G api -X PUT repos/acme/app/pulls/$(cat n.txt)/merge'
const iso = (ms: number) => new Date(ms).toISOString()

type On = Parameters<typeof treeWorld>[1]
const tool = async ($: T$, name: string, input: object, extra: object = {}) => (await $.tool.call({ tool: name, tool_use_id: 't1', ...input, ...extra } as never)) as R
/** A world with the invented app checked out on a branch that names issue 12, and a session started. */
const app = async ($: T$, on: On) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch(BRANCH, [12])
  await start($, w)
  return w
}
/** A job claimed under Dan's pick of the bigger version of an offer. */
const built = async ($: T$, w: TW, id = 'o1', path = FILE) => {
  await answered($, w, id, HUNDRED, 'Bigger (Recommended)')
  expect((await tool($, CLAIM, { offer: id, path })).deny).toBeUndefined()
}
const bash = ($: T$, w: TW, command = SCRIPT) => w.call($, 'Bash', { command })
const of = (lines: Record<string, unknown>[], kind: string) => lines.filter(l => l.kind === kind)
const missing = (w: TW) => of(w.events(), 'result-missing').map(e => [e.offer, e.by, e.pr, e.subject])
const said = (w: TW) => w.logs.filter(l => l.includes(FOUND))
/** The branches GitHub was asked about, in the order it was asked. */
const heads = (w: TW) => w.counts.gh.filter(a => a[1] === 'pr' && a[2] === 'list' && a.includes('--head')).map(a => a[a.indexOf('--head') + 1])
/** The issues GitHub was asked about, in the order it was asked. */
const issues = (w: TW) => w.counts.gh.filter(a => a[1] === 'api' && a[2] === 'graphql').map(a => (a.find(x => x.startsWith('issue=')) ?? '').slice('issue='.length))
/** A later session in the same checkout and the same store. */
const again = async ($: T$, w: TW, session: string) => {
  w.tctl.session = session
  await start($, w)
}

test('a bigger pick whose pull request merged through a script that never says merge is written down and said to Dan after the next command, with no session start between', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await w.clock.advance(HOUR)
  w.tctl.lists[BRANCH] = [{ number: 34, mergedAt: iso(T0 + 30 * MINUTE) }]
  expect(await bash($, w)).toEqual(RAN)
  expect(missing(w)).toEqual([['o1', 'github', 34, SUBJECT]])
  expect(w.kept('result:').map(r => [r.offer, r.label, r.pr])).toEqual([['o1', 'unrecorded', 34]])
  expect(said(w)).toHaveLength(1)
  expect(said(w)[0]).toContain(`found 1 bigger pick in app ${FOUND}: ${BRANCH} in app (offer o1, pull request #34, promised the export writes 100 rows a second). Tell the session to measure each and record it with the result tool.`)
})

test("a merge through GitHub's API whose program and pull request number the shell fills in runs unheld, and is found after it", KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await w.clock.advance(HOUR)
  w.tctl.lists[BRANCH] = [{ number: 34, mergedAt: iso(T0 + 30 * MINUTE) }]
  expect(await bash($, w, FILLED_API)).toEqual(RAN)
  expect(of(w.events(), 'merge-held')).toEqual([])
  expect(missing(w)).toEqual([['o1', 'github', 34, SUBJECT]])
  expect(said(w)).toHaveLength(1)
})

test('a bigger pick kept for another repository than the one the session started in is found after a command', KIT, async ($, on) => {
  const w = await app($, on)
  const TOOLS = '/w/tools'
  w.trees[TOOLS] = onBranch('faster-sync', [], { main: TOOLS, remote: 'git@github.com:acme/tools.git' })
  await built($, w, 'o1', `${TOOLS}/src/sync.ts`)
  await w.clock.advance(HOUR)
  w.tctl.lists['faster-sync'] = [{ number: 77, mergedAt: iso(T0 + 30 * MINUTE) }]
  // A session start in the app's checkout asks about the app alone.
  await again($, w, 's2')
  expect(missing(w)).toEqual([])
  await bash($, w)
  expect(missing(w)).toEqual([['o1', 'github', 77, `${TOOLS}@faster-sync`]])
  expect(said(w)).toHaveLength(1)
  expect(said(w)[0]).toContain(`found 1 bigger pick in tools ${FOUND}: faster-sync in tools (offer o1, pull request #77,`)
})

test('a bigger pick that covers an issue is found from a pull request merged since the claim that GitHub lists as closing the issue, and from no other', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED, 'Bigger (Recommended)')
  expect((await tool($, COVER, { offer: 'o1', issues: [13], path: APP })).deny).toBeUndefined()
  await w.clock.advance(HOUR)
  // One merged before the claim, and one still open: neither is the job shipping.
  w.tctl.closers = { '13': [{ number: 30, merged: true, mergedAt: iso(T0 - HOUR) }, { number: 41, merged: false, mergedAt: null }] }
  await bash($, w)
  expect(issues(w)).toEqual(['13'])
  expect(missing(w)).toEqual([])
  expect(said(w)).toEqual([])
  w.tctl.closers = { '13': [{ number: 30, merged: true, mergedAt: iso(T0 - HOUR) }, { number: 41, merged: true, mergedAt: iso(T0 + 30 * MINUTE) }] }
  await w.clock.advance(EVERY)
  await bash($, w)
  expect(missing(w)).toEqual([['o1', 'github', 41, `issue:${APP}#13`]])
  expect(said(w)).toHaveLength(1)
  expect(said(w)[0]).toContain('issue 13 in app (offer o1, pull request #41,')
})

test('a merge a session start has said is not said again after a command, and one said after a command is not said again by a later look', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await w.clock.advance(HOUR)
  w.tctl.lists[BRANCH] = [{ number: 34, mergedAt: iso(T0 + 30 * MINUTE) }]
  await again($, w, 's2')
  expect(said(w)).toHaveLength(1)
  await bash($, w)
  await w.clock.advance(EVERY)
  await bash($, w)
  expect(said(w)).toHaveLength(1)
  expect(missing(w)).toHaveLength(1)
  // A second pick, found after a command this time.
  const worktree = `${APP}/.claude/worktrees/14-faster-print`
  w.trees[worktree] = onBranch('14-faster-print', [], { gitdir: `${APP}/.git/worktrees/14-faster-print` })
  await built($, w, 'o2', `${worktree}/src/print.ts`)
  w.tctl.lists['14-faster-print'] = [{ number: 35, mergedAt: iso(T0 + 2 * HOUR) }]
  await w.clock.advance(EVERY)
  await bash($, w)
  expect(said(w)).toHaveLength(2)
  expect(said(w)[1]).toContain('found 1 bigger pick in app')
  expect(said(w)[1]).toContain('(offer o2, pull request #35,')
  expect(said(w)[1]).not.toContain('offer o1')
  await w.clock.advance(EVERY)
  await bash($, w)
  await w.clock.advance(HOUR)
  await bash($, w)
  expect(said(w)).toHaveLength(2)
  expect(missing(w)).toHaveLength(2)
})

test("GitHub is asked by one look in ten minutes of the guard's clock, however many commands run", KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await bash($, w)
  expect(heads(w)).toEqual([BRANCH])
  for (let i = 0; i < 5; i++) await bash($, w, `echo ${i}`)
  await w.clock.advance(EVERY - MINUTE)
  await bash($, w)
  expect(heads(w)).toEqual([BRANCH])
  await w.clock.advance(MINUTE)
  await bash($, w)
  expect(heads(w)).toEqual([BRANCH, BRANCH])
  expect(of(w.events(), 'merged-sought').map(e => [e.asked, e.budget, e.found, e.failed])).toEqual([
    [1, BUDGET, 0, 0],
    [1, BUDGET, 0, 0],
  ])
})

test('a look asks GitHub about no more branches than its budget, and the next look starts with the ones left waiting', KIT, async ($, on) => {
  const w = await app($, on)
  const all: string[] = []
  for (let n = 1; n <= BUDGET + 2; n++) {
    const branch = `job-${n}`
    const root = `${APP}/.claude/worktrees/${branch}`
    w.trees[root] = onBranch(branch, [], { gitdir: `${APP}/.git/worktrees/${branch}` })
    await built($, w, `o${n}`, `${root}/src/export.ts`)
    await w.clock.advance(MINUTE)
    all.push(branch)
  }
  await bash($, w)
  expect(heads(w)).toHaveLength(BUDGET)
  expect(of(w.events(), 'merged-sought').at(-1)).toMatchObject({ asked: BUDGET, budget: BUDGET, waiting: 2 })
  const first = heads(w)
  const left = all.filter(b => !first.includes(b))
  expect(left).toHaveLength(2)
  await w.clock.advance(EVERY)
  await bash($, w)
  expect(heads(w)).toHaveLength(2 * BUDGET)
  expect(heads(w).slice(BUDGET, BUDGET + 2).sort()).toEqual(left.sort())
  expect([...new Set(heads(w))].sort()).toEqual(all.sort())
})

test('a read of GitHub that fails is said once, writes nothing down as merged or as unmerged, and the pick is found by a later look once GitHub answers', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await w.clock.advance(HOUR)
  w.tctl.lists[BRANCH] = 'HTTP 502: bad gateway'
  await bash($, w)
  const failures = () => w.logs.filter(l => l.startsWith(FAILED) && l.includes('ask GitHub whether the bigger pick'))
  expect(failures()).toHaveLength(1)
  expect(failures()[0]).toContain('HTTP 502: bad gateway')
  expect(failures()[0]).toContain('it is asked again at a later look')
  expect(w.kept('result:')).toEqual([])
  expect(of(w.events(), 'merged-sought').at(-1)).toMatchObject({ asked: 1, found: 0, failed: 1 })
  // Still failing: asked again, and the same failure is not said twice.
  await w.clock.advance(EVERY)
  await bash($, w)
  expect(heads(w)).toEqual([BRANCH, BRANCH])
  expect(failures()).toHaveLength(1)
  expect(w.kept('result:')).toEqual([])
  w.tctl.lists[BRANCH] = [{ number: 34, mergedAt: iso(T0 + 30 * MINUTE) }]
  await w.clock.advance(EVERY)
  await bash($, w)
  expect(missing(w)).toEqual([['o1', 'github', 34, SUBJECT]])
  expect(said(w)).toHaveLength(1)
  // A failure after a read that worked is a new one, and is said.
  await built($, w, 'o2')
  w.tctl.lists[BRANCH] = 'HTTP 502: bad gateway'
  await w.clock.advance(EVERY)
  await bash($, w)
  expect(failures()).toHaveLength(2)
})

test('a command returns before GitHub is asked anything about a merge it may have run', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  w.tctl.lists[BRANCH] = [{ number: 34, mergedAt: iso(T0 + MINUTE) }]
  await w.clock.advance(HOUR)
  const r = (await $.tool.call({ tool: 'Bash', tool_use_id: 'c1', command: SCRIPT } as never)) as R
  expect(r).toEqual(RAN)
  expect(heads(w)).toEqual([])
  expect(missing(w)).toEqual([])
  await w.clock.settle()
  expect(heads(w)).toEqual([BRANCH])
  expect(missing(w)).toHaveLength(1)
})

// Whether a merge said once is said again is asked by the tests of that rule, which start from a
// record written here and never from Dan being away, so neither rule's tests rest on the other's.
test('a merge found while Dan is away is written down then, and said once he is back', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await w.clock.advance(HOUR)
  w.tctl.lists[BRANCH] = [{ number: 34, mergedAt: iso(T0 + 30 * MINUTE) }]
  w.tctl.place = 'away'
  await bash($, w)
  expect(missing(w)).toHaveLength(1)
  expect(said(w)).toEqual([])
  await w.clock.advance(EVERY)
  await bash($, w)
  expect(said(w)).toEqual([])
  w.tctl.place = undefined
  await w.clock.advance(EVERY)
  await bash($, w)
  expect(said(w)).toHaveLength(1)
  expect(said(w)[0]).toContain('(offer o1, pull request #34,')
})

test('a merge found while Dan was away whose result the session has since recorded is not said when he is back', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await w.clock.advance(HOUR)
  w.tctl.lists[BRANCH] = [{ number: 34, mergedAt: iso(T0 + 30 * MINUTE) }]
  w.tctl.place = 'away'
  await bash($, w)
  expect(w.kept('result:').map(r => r.label)).toEqual(['unrecorded'])
  expect((await tool($, RESULT, { offer: 'o1', path: FILE, label: 'measured', measured: 'the export wrote 110 rows a second', number: 110, basis: 'timed over 20 runs of the export on the test file' })).deny).toBeUndefined()
  w.tctl.place = undefined
  await w.clock.advance(EVERY)
  await bash($, w)
  expect(said(w)).toEqual([])
})

test('a look where the guard keeps no bigger pick asks GitHub nothing and keeps nothing', KIT, async ($, on) => {
  const w = await app($, on)
  await bash($, w)
  await w.clock.advance(EVERY)
  await bash($, w)
  expect(w.counts.gh).toEqual([])
  expect(Object.keys(w.store).filter(k => k.startsWith('merged'))).toEqual([])
  expect(of(w.events(), 'merged-sought')).toEqual([])
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
})

test('what the guard keeps of its looks, once it no longer reads, is said once and started again, and the look goes on', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await bash($, w)
  expect(Object.keys(w.store)).toContain('merged-sought')
  w.store['merged-sought'] = { v: 1, at: 'yesterday', asked: 7 }
  await w.clock.advance(HOUR)
  w.tctl.lists[BRANCH] = [{ number: 34, mergedAt: iso(T0 + 30 * MINUTE) }]
  await bash($, w)
  const unread = () => w.logs.filter(l => l.startsWith(FAILED) && l.includes('read what it keeps of its looks for merged picks'))
  expect(unread()).toHaveLength(1)
  expect(missing(w)).toHaveLength(1)
  await w.clock.advance(EVERY)
  await bash($, w)
  expect(unread()).toHaveLength(1)
})

test('a session start asks GitHub about an issue a bigger pick covers, as a look does, and finds the pull request that closed it', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED, 'Bigger (Recommended)')
  expect((await tool($, COVER, { offer: 'o1', issues: [13], path: APP })).deny).toBeUndefined()
  await w.clock.advance(HOUR)
  w.tctl.closers = { '13': [{ number: 41, merged: true, mergedAt: iso(T0 + 30 * MINUTE) }] }
  await again($, w, 's2')
  expect(issues(w)).toEqual(['13'])
  expect(missing(w)).toEqual([['o1', 'github', 41, `issue:${APP}#13`]])
  expect(said(w)).toHaveLength(1)
})

/** What the guard keeps of its looks as a look leaves it at `at` with `offers` found merged and nobody there to read it: kept as still to say. */
const leftUnsaid = (at: number, offers: string[]) => ({ v: 1, at: iso(at), asked: {}, failing: [], unsaid: offers })
const failedLines = (w: TW) => w.logs.filter(l => l.startsWith(FAILED))

test('a merge a look kept as still to say that the next session start lists is not said again by a look after it', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await w.clock.advance(HOUR)
  w.tctl.lists[BRANCH] = [{ number: 34, mergedAt: iso(T0 + 30 * MINUTE) }]
  // A look writes the merge down, and the record is then as one leaves it that could not say it.
  await bash($, w)
  expect(missing(w)).toHaveLength(1)
  w.store['merged-sought'] = leftUnsaid(T0 + HOUR, ['o1'])
  const before = said(w).length
  await again($, w, 's2')
  expect(said(w)).toHaveLength(before + 1)
  expect(said(w).at(-1)).toContain('(offer o1, pull request #34,')
  await w.clock.advance(EVERY)
  await bash($, w)
  expect(said(w)).toHaveLength(before + 1)
})

test("a merge another session's look takes to say first is not said by this one", KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await w.clock.advance(HOUR)
  w.tctl.lists[BRANCH] = [{ number: 34, mergedAt: iso(T0 + 30 * MINUTE) }]
  await bash($, w)
  expect(missing(w)).toHaveLength(1)
  await w.clock.advance(EVERY)
  // Two sessions read the merge as still to say, and the other takes it off the record first.
  const theirs = leftUnsaid(T0 + HOUR + EVERY, ['o1'])
  w.store['merged-sought'] = theirs
  w.tctl.race = { key: 'merged-sought', value: { ...theirs, unsaid: [] } }
  const before = said(w).length
  await bash($, w)
  expect(w.tctl.race).toBeUndefined()
  expect(said(w)).toHaveLength(before)
  expect(failedLines(w)).toEqual([])
})

test("what another session wrote of its looks while a session start was asking GitHub is kept, and the start's own goes in over it", KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await w.clock.advance(HOUR)
  w.tctl.lists[BRANCH] = [{ number: 34, mergedAt: iso(T0 + 30 * MINUTE) }]
  // The other session's record lands between this start's read of the record and its write.
  const other = `${APP}@15-other-job`
  const theirs = { v: 1, at: iso(T0 + 50 * MINUTE), asked: { [other]: iso(T0 + 50 * MINUTE) }, failing: [other], unsaid: ['o7'] }
  w.tctl.race = { key: 'merged-sought', value: theirs }
  await again($, w, 's2')
  expect(w.tctl.race).toBeUndefined()
  expect(missing(w)).toEqual([['o1', 'github', 34, SUBJECT]])
  expect(failedLines(w)).toEqual([])
  const kept = w.store['merged-sought'] as typeof theirs
  expect(Object.keys(kept.asked).sort()).toEqual([other, SUBJECT].sort())
  expect({ ...kept, asked: { [other]: kept.asked[other] } }).toEqual(theirs)
})

test('a look whose claim of the ten minutes loses to another session asks GitHub nothing, and that session is left to ask', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await w.clock.advance(HOUR)
  w.tctl.lists[BRANCH] = [{ number: 34, mergedAt: iso(T0 + 30 * MINUTE) }]
  // Another session's look writes its time first, so this one's write, made over the version it read, does not land.
  w.tctl.race = { key: 'merged-sought', value: { v: 1, at: iso(T0 + HOUR), asked: {}, failing: [], unsaid: [] } }
  await bash($, w)
  expect(heads(w)).toEqual([])
  expect(missing(w)).toEqual([])
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
  await w.clock.advance(EVERY)
  await bash($, w)
  expect(heads(w)).toEqual([BRANCH])
  expect(missing(w)).toHaveLength(1)
})

const unreadLooks = (w: TW) => w.logs.filter(l => l.startsWith(FAILED) && l.includes('read when it last asked GitHub about the bigger picks'))

test('a session start that cannot read what the guard keeps of its looks says so, and still asks GitHub and lists the pick that merged', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await w.clock.advance(HOUR)
  w.tctl.lists[BRANCH] = [{ number: 34, mergedAt: iso(T0 + 30 * MINUTE) }]
  // The store refuses every read of that record, and of no other.
  w.tctl.faultsOn = 'merged-sought'
  w.tctl.readsLeft = 0
  await again($, w, 's2')
  expect(heads(w)).toEqual([BRANCH])
  expect(missing(w)).toEqual([['o1', 'github', 34, SUBJECT]])
  expect(said(w)).toHaveLength(1)
  expect(said(w)[0]).toContain(`${BRANCH} in app (offer o1, pull request #34,`)
  expect(unreadLooks(w)).toHaveLength(1)
  expect(unreadLooks(w)[0]).toContain('the store could not be read')
  expect(unreadLooks(w)[0]).toContain('as if none had been asked about before')
})

test('a look that cannot read when the picks were last asked about says so, and still asks GitHub and says the pick that merged', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await w.clock.advance(HOUR)
  w.tctl.lists[BRANCH] = [{ number: 34, mergedAt: iso(T0 + 30 * MINUTE) }]
  // The look's own read of the record is the first, and the seek's the second.
  w.tctl.faultsOn = 'merged-sought'
  w.tctl.readFailsAt = 2
  await bash($, w)
  expect(heads(w)).toEqual([BRANCH])
  expect(missing(w)).toEqual([['o1', 'github', 34, SUBJECT]])
  expect(said(w)).toHaveLength(1)
  expect(unreadLooks(w)).toHaveLength(1)
  expect(of(w.events(), 'merged-sought').at(-1)).toMatchObject({ asked: 1, found: 1, failed: 0 })
})

const UNKEPT = 'keep that the merged picks it found are still to say'
const AT_NEXT_START = 'listed at the next session start in its repository'

test('a merge a look found is said by that look where the guard could not keep it as still to say, and the look is not said to have failed', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await w.clock.advance(HOUR)
  w.tctl.lists[BRANCH] = [{ number: 34, mergedAt: iso(T0 + 30 * MINUTE) }]
  // Of the look's writes of the record, the third adds what it found to the merges still to say.
  w.tctl.faultsOn = 'merged-sought'
  w.tctl.writeFailsAt = 3
  await bash($, w)
  expect(missing(w)).toEqual([['o1', 'github', 34, SUBJECT]])
  expect(said(w)).toHaveLength(1)
  expect(said(w)[0]).toContain('(offer o1, pull request #34,')
  expect(failedLines(w)).toHaveLength(1)
  expect(failedLines(w)[0]).toContain(UNKEPT)
  expect(failedLines(w)[0]).toContain('the store could not be written')
  expect(of(w.events(), 'merged-sought').at(-1)).toMatchObject({ asked: 1, found: 1, failed: 0 })
  await w.clock.advance(EVERY)
  await bash($, w)
  expect(said(w)).toHaveLength(1)
  expect(failedLines(w)).toHaveLength(1)
})

test('a merge a look found with Dan away and could not keep as still to say is listed at the next session start in its repository, as the failure said', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await w.clock.advance(HOUR)
  w.tctl.lists[BRANCH] = [{ number: 34, mergedAt: iso(T0 + 30 * MINUTE) }]
  w.tctl.place = 'away'
  w.tctl.faultsOn = 'merged-sought'
  w.tctl.writeFailsAt = 3
  await bash($, w)
  expect(missing(w)).toHaveLength(1)
  expect(said(w)).toEqual([])
  expect(failedLines(w)).toHaveLength(1)
  expect(failedLines(w)[0]).toContain(UNKEPT)
  expect(failedLines(w)[0]).toContain(AT_NEXT_START)
  w.tctl.place = undefined
  await w.clock.advance(EVERY)
  await bash($, w)
  expect(said(w)).toEqual([])
  await again($, w, 's2')
  expect(said(w)).toHaveLength(1)
  expect(said(w)[0]).toContain('(offer o1, pull request #34,')
})

const RESAID = 'a look after a command may say once more a pick this start lists as merged'

test('a session start that cannot read what the guard keeps of its looks says so in one line, with what that costs', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await w.clock.advance(HOUR)
  w.tctl.lists[BRANCH] = [{ number: 34, mergedAt: iso(T0 + 30 * MINUTE) }]
  w.tctl.faultsOn = 'merged-sought'
  w.tctl.readsLeft = 0
  await again($, w, 's2')
  expect(said(w)).toHaveLength(1)
  expect(failedLines(w)).toHaveLength(1)
  expect(failedLines(w)[0]).toContain('read when it last asked GitHub about the bigger picks')
  expect(failedLines(w)[0]).toContain('the same ones may be asked about again before the others')
  expect(failedLines(w)[0]).toContain(RESAID)
})

test('a session start that cannot write what the guard keeps of its looks says so in one line, with what that costs', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await w.clock.advance(HOUR)
  w.tctl.lists[BRANCH] = [{ number: 34, mergedAt: iso(T0 + 30 * MINUTE) }]
  // One pick a look wrote down and kept as still to say, and a second no look has asked about.
  await bash($, w)
  expect(missing(w)).toHaveLength(1)
  w.store['merged-sought'] = leftUnsaid(T0 + HOUR, ['o1'])
  const worktree = `${APP}/.claude/worktrees/14-faster-print`
  w.trees[worktree] = onBranch('14-faster-print', [], { gitdir: `${APP}/.git/worktrees/14-faster-print` })
  await built($, w, 'o2', `${worktree}/src/print.ts`)
  w.tctl.lists['14-faster-print'] = [{ number: 35, mergedAt: iso(T0 + 2 * HOUR) }]
  await w.clock.advance(2 * HOUR)
  w.tctl.faultsOn = 'merged-sought'
  w.tctl.writesLeft = 0
  await again($, w, 's2')
  expect(missing(w)).toHaveLength(2)
  expect(said(w).at(-1)).toContain('found 2 bigger picks in app')
  expect(failedLines(w)).toHaveLength(1)
  expect(failedLines(w)[0]).toContain('keep when it asked GitHub about the bigger picks')
  expect(failedLines(w)[0]).toContain('the store could not be written')
  expect(failedLines(w)[0]).toContain(RESAID)
})

test('a look that loses what the guard keeps of its looks once it has begun says so in one line, and still says the pick that merged', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await w.clock.advance(HOUR)
  w.tctl.lists[BRANCH] = [{ number: 34, mergedAt: iso(T0 + 30 * MINUTE) }]
  // The look's own read of the record is answered, and every read after it refused.
  w.tctl.faultsOn = 'merged-sought'
  w.tctl.readsLeft = 1
  await bash($, w)
  expect(missing(w)).toEqual([['o1', 'github', 34, SUBJECT]])
  expect(said(w)).toHaveLength(1)
  expect(failedLines(w)).toHaveLength(1)
  expect(failedLines(w)[0]).toContain('read when it last asked GitHub about the bigger picks')
  expect(failedLines(w)[0]).toContain('the store could not be read')
  expect(failedLines(w)[0]).toContain(AT_NEXT_START)
  w.tctl.readsLeft = undefined
  await w.clock.advance(EVERY)
  await bash($, w)
  expect(said(w)).toHaveLength(1)
  expect(failedLines(w)).toHaveLength(1)
})

const failures = (w: TW) => w.logs.filter(l => l.startsWith(FAILED) && l.includes('ask GitHub whether the bigger pick'))

test('a merged pull request GitHub lists with no time it merged at is a read that failed, never one merged before the claim', KIT, async ($, on) => {
  const w = await app($, on)
  await built($, w)
  await w.clock.advance(HOUR)
  w.tctl.lists[BRANCH] = [{ number: 34, mergedAt: 'soon' }]
  await bash($, w)
  expect(failures(w)).toHaveLength(1)
  expect(failures(w)[0]).toContain('without saying whether or when it merged')
  expect(w.kept('result:')).toEqual([])
  expect(of(w.events(), 'merged-sought').at(-1)).toMatchObject({ asked: 1, found: 0, failed: 1 })
  w.tctl.lists[BRANCH] = [{ number: 34, mergedAt: iso(T0 + 30 * MINUTE) }]
  await w.clock.advance(EVERY)
  await bash($, w)
  expect(missing(w)).toEqual([['o1', 'github', 34, SUBJECT]])
})

test('a pull request GitHub lists as closing an issue without saying whether or when it merged is a read that failed, and one it says is open is not', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED, 'Bigger (Recommended)')
  expect((await tool($, COVER, { offer: 'o1', issues: [13], path: APP })).deny).toBeUndefined()
  await w.clock.advance(HOUR)
  w.tctl.closers = { '13': [{ number: 41, merged: false, mergedAt: null }] }
  await bash($, w)
  expect(failures(w)).toEqual([])
  for (const unread of [{ number: 41, merged: true, mergedAt: null }, { number: 41, mergedAt: iso(T0 + 30 * MINUTE) }, null]) {
    w.tctl.closers = { '13': [unread as never] }
    await w.clock.advance(EVERY)
    await bash($, w)
    expect(of(w.events(), 'merged-sought').at(-1)).toMatchObject({ asked: 1, found: 0, failed: 1 })
  }
  // The same failure, said once.
  expect(failures(w)).toHaveLength(1)
  expect(missing(w)).toEqual([])
  w.tctl.closers = { '13': [{ number: 41, merged: true, mergedAt: iso(T0 + 30 * MINUTE) }] }
  await w.clock.advance(EVERY)
  await bash($, w)
  expect(missing(w)).toEqual([['o1', 'github', 41, `issue:${APP}#13`]])
})

test('the claim a subject is asked about from is the earliest of its picks, and a pick that does not say when it was claimed is a read that failed, never a claim no merge comes after', () => {
  expect(earliestClaim([{ at: iso(T0 + HOUR) }, { at: iso(T0) }, { at: iso(T0 + MINUTE) }])).toBe(T0)
  for (const at of ['never', '', 'yesterday']) expect(() => earliestClaim([{ at: iso(T0) }, { at }])).toThrow('does not say when it was claimed')
})
