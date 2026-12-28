import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { GUARD } from '../hooks/feature.ts'
import { judgesAhead } from '../hooks/first-change.ts'
import { cutCall } from '../hooks/mod-kit/hold.ts'
import { PASS_IDLE_DAYS } from '../hooks/passes.ts'
import { STORE_VERSIONS_SINCE } from '../hooks/versions.ts'
import { TWO } from './fixtures.ts'
import { APP, KIT, KIT_SCOPE_LIVE, MADE, OLD_RELEASE, answered, offer, onBranch, start, treeWorld, type R, type T$, type TW } from './world.ts'

const OFFER = 'mcp__bigger-is-better__offer'
const CLAIM = 'mcp__bigger-is-better__claim'
const COVER = 'mcp__bigger-is-better__cover'
const EXEMPT = 'mcp__bigger-is-better__exempt'
const RELEASE = 'mcp__bigger-is-better__release'
const FAILED = 'The bigger is better guard could not '
const FILE = `${APP}/src/report.ts`
const RAN = { result: 'ran beneath' }
const SMALL = { reason: 'small mechanical edit', why: 'renaming one helper in two files', kindOfWork: 'upkeep', whatItIsFor: 'config and tooling', path: FILE }
const DOCS = { ...SMALL, reason: 'notes or docs only', why: 'two typos in the guide' }
// A linked worktree of the invented app on no branch, as a reviewer or a probe makes one.
const PROBE = `${APP}/.claude/worktrees/review-12-1`
const DETACHED = { head: '4f2a9c1d0e\n' }
// A fixture repository in a session's scratchpad, and one under each system temp folder.
const SCRATCH = '/private/tmp/claude-501/-w-app/0f0e0d0c/scratchpad/7-fixture/repo'

type On = Parameters<typeof treeWorld>[1]
const app = async ($: T$, on: On, branch = '12-faster-report', issues = [12], isInteractive = true) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch(branch, issues)
  await start($, w, isInteractive)
  return w
}
const own = async ($: T$, name: string, input: object, extra: object = {}) => (await $.tool.call({ tool: name, tool_use_id: 't1', ...input, ...extra } as never)) as R
const lines = (w: TW, kind: string) => w.events().filter(l => l.kind === kind)
const held = (w: TW) => lines(w, 'held')
const wouldHold = (w: TW) => lines(w, 'would-have-held')
const edit = (w: TW, $: T$, file = FILE, extra: object = {}) => w.call($, 'Edit', { file_path: file, old_string: 'a', new_string: 'b' }, extra)
const failures = (w: TW) => w.logs.filter(l => l.startsWith(FAILED))

// ---- The refusal ----

test('R1: a first change with no pass is refused before it runs, in words that say to make the offer, claim one already answered or declare an exemption', KIT, async ($, on) => {
  const w = await app($, on)
  const r = await edit(w, $)
  expect(r.deny).toContain('src/report.ts is in 12-faster-report in app, which has no pass')
  expect(r.deny).toContain('this Edit call did not run')
  expect(r.deny).toContain(`make the offer with ${OFFER}`)
  expect(r.deny).toContain(`claim an offer Dan already answered in this session with ${CLAIM}`)
  expect(r.deny).toContain(`${EXEMPT} (load it with ToolSearch first`)
  expect(r.deny).toContain('send this call again')
  expect(w.reached).not.toContain('Edit')
  expect(held(w)).toHaveLength(1)
  expect(held(w)[0]).toMatchObject({ subject: `${APP}@12-faster-report`, tool: 'Edit', file: 'src/report.ts', why: 'no-pass', agent: null })
  expect(typeof held(w)[0]?.ms).toBe('number')
  expect(wouldHold(w)).toEqual([])
  expect(failures(w)).toEqual([])
})

test('a second refused change to the same branch is refused again, and its line is written once a session for a subject, a reason and a tool', KIT, async ($, on) => {
  const w = await app($, on)
  let kept: { lines?: unknown[]; folders?: unknown } = {}
  w.ctl.stateWritten = { key: 'firstChange', change: v => (kept = v as typeof kept) }
  expect((await edit(w, $)).deny).toBeDefined()
  expect((await edit(w, $, `${APP}/src/other.ts`)).deny).toBeDefined()
  expect(held(w)).toHaveLength(1)
  expect((await w.call($, 'Write', { file_path: FILE, content: 'a\n' })).deny).toBeDefined()
  expect(held(w).map(l => l.tool)).toEqual(['Edit', 'Write'])
  expect(w.reached).toEqual([])
  expect(kept.lines).toHaveLength(1)
  expect(kept.folders).toBeUndefined()
})

test('#3811: the refusal is drawn as mod-kit\'s blocked card for the call it refused, so an answer Dan gave another guard for that call is given back', KIT, async ($, on) => {
  const w = await app($, on)
  const r = await edit(w, $)
  expect(r.deny).toBeDefined()
  expect(w.drawn).toHaveLength(1)
  expect(w.drawn[0]).toMatchObject({ toolUseId: 'c1', guard: 'Bigger is better guard' })
  expect(String(w.drawn[0]?.reason)).toContain('12-faster-report in app has no pass')
  expect(String(w.drawn[0]?.safeWay)).toContain('offers both versions')
})

test('hold and claim: the call refused with no pass goes through once the offer Dan picked is claimed', KIT, async ($, on) => {
  const w = await app($, on)
  expect((await edit(w, $)).deny).toBeDefined()
  await answered($, w, 'o1')
  expect((await own($, CLAIM, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  expect(await edit(w, $)).toEqual(RAN)
  // The picker Dan answered, then the change.
  expect(w.reached).toEqual(['AskUserQuestion', 'Edit'])
  expect(held(w)).toHaveLength(1)
  expect(w.drawn).toHaveLength(1)
})

test('hold and exempt: the call goes through under a small edit exemption, and one that takes it past its bar is logged as crossed and still runs', KIT, async ($, on) => {
  const w = await app($, on)
  expect((await edit(w, $)).deny).toBeDefined()
  expect((await own($, EXEMPT, SMALL)).deny).toBeUndefined()
  for (const n of [1, 2, 3, 4]) expect(await edit(w, $, `${APP}/src/f${n}.ts`)).toEqual(RAN)
  expect(lines(w, 'exemption-crossed')).toHaveLength(1)
  expect(await edit(w, $, `${APP}/src/f5.ts`)).toEqual(RAN)
  expect(held(w)).toHaveLength(1)
})

test('under a notes or docs exemption a docs file runs and a file that is neither is refused, in words that name the exemption', KIT, async ($, on) => {
  const w = await app($, on)
  expect((await own($, EXEMPT, DOCS)).deny).toBeUndefined()
  expect(await edit(w, $, `${APP}/docs/guide.md`)).toEqual(RAN)
  const r = await edit(w, $)
  expect(r.deny).toContain('which is exempt for notes or docs only, and this file is neither')
  expect(held(w)[0]).toMatchObject({ why: 'not-docs', file: 'src/report.ts' })
})

test('a change on a branch whose pass ended at its merge is refused as a new job', KIT, async ($, on) => {
  const w = await app($, on, 'main', [])
  await answered($, w, 'o1')
  expect((await own($, COVER, { offer: 'o1', issues: [12], path: APP })).deny).toBeUndefined()
  w.trees[APP] = onBranch('12-faster-report', [12])
  expect(await edit(w, $)).toEqual(RAN)
  w.tctl.prs['34'] = { number: 34, state: 'MERGED', headRefName: '12-faster-report', closingIssuesReferences: [{ number: 12 }] }
  await w.call($, 'Bash', { command: 'gh pr merge 34 --squash' })
  const r = await edit(w, $)
  expect(r.deny).toContain('src/report.ts is in 12-faster-report in app, whose pass has ended (its pull request merged, or its pairing is no longer exempt), so a change there now is a new job')
  expect(held(w)[0]).toMatchObject({ subject: `${APP}@12-faster-report`, why: 'pass-ended' })
})

const HOUR = 60 * 60 * 1000
const DAY = 24 * HOUR
const IDLE_HELD = 'src/report.ts is in 12-faster-report in app, whose pass ended after 14 days without use, so a change there now is a new job'

test('#4186: a pass ends 14 days after its last use, and a use inside those days keeps it', KIT, async ($, on) => {
  expect(PASS_IDLE_DAYS).toBe(14)
  const w = await app($, on)
  await answered($, w, 'o1')
  expect((await own($, CLAIM, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  await w.clock.advance(PASS_IDLE_DAYS * DAY - HOUR)
  expect(await edit(w, $)).toEqual(RAN)
  await w.clock.advance(PASS_IDLE_DAYS * DAY)
  expect(await edit(w, $)).toEqual(RAN)
  await w.clock.advance(PASS_IDLE_DAYS * DAY + 1)
  const r = await edit(w, $)
  expect(r.deny).toContain(IDLE_HELD)
  expect(r.deny).toContain(`make the offer with ${OFFER}`)
  expect(w.reached.filter(t => t === 'Edit')).toHaveLength(2)
  expect(held(w)).toHaveLength(1)
  expect(held(w)[0]).toMatchObject({ subject: `${APP}@12-faster-report`, tool: 'Edit', file: 'src/report.ts', why: 'pass-idle' })
  expect(w.drawn).toHaveLength(1)
  expect(String(w.drawn[0]?.reason)).toBe('This would change src/report.ts, and the pass of 12-faster-report in app ended after 14 days without use.')
  expect(failures(w)).toEqual([])
})

test('#4186: a pass that ended for its days without use stands in the way of no new pass, so an exemption or a claim under a new pick passes again', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  expect((await own($, CLAIM, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  await w.clock.advance(PASS_IDLE_DAYS * DAY + 1)
  expect((await edit(w, $)).deny).toContain(IDLE_HELD)
  expect((await own($, EXEMPT, SMALL)).deny).toBeUndefined()
  expect(await edit(w, $)).toEqual(RAN)
  await w.clock.advance(PASS_IDLE_DAYS * DAY + 1)
  expect((await edit(w, $)).deny).toContain(IDLE_HELD)
  await answered($, w, 'o2')
  expect((await own($, CLAIM, { offer: 'o2', path: FILE })).deny).toBeUndefined()
  expect(await edit(w, $)).toEqual(RAN)
})

test('#4186: a pass on an issue that ended for its days without use covers no branch that names the issue, while a pass used since still does', KIT, async ($, on) => {
  const w = await app($, on, 'main', [])
  await answered($, w, 'o1')
  expect((await own($, COVER, { offer: 'o1', issues: [12, 13], path: APP })).deny).toBeUndefined()
  await w.clock.advance(PASS_IDLE_DAYS * DAY - HOUR)
  w.trees[APP] = onBranch('12-faster-report', [12])
  expect(await edit(w, $)).toEqual(RAN)
  await w.clock.advance(2 * HOUR)
  expect(await edit(w, $)).toEqual(RAN)
  w.trees[APP] = onBranch('13-export-rows', [13])
  const r = await edit(w, $)
  expect(r.deny).toContain('src/report.ts is in 13-export-rows in app, whose pass ended after 14 days without use, so a change there now is a new job')
  expect(held(w).map(l => [l.subject, l.why])).toEqual([[`${APP}@13-export-rows`, 'pass-idle']])
})

test('a command mod-kit reads as writing a file with no pass is refused, and one that names no write runs', KIT, async ($, on) => {
  const w = await app($, on)
  const command = 'echo x > src/a.ts'
  w.tctl.writes[command] = { files: [{ word: 'src/a.ts', path: `${APP}/src/a.ts` }], changes: [], unnamed: [] }
  const r = await w.call($, 'Bash', { command })
  expect(r.deny).toContain('src/a.ts is in 12-faster-report in app, which has no pass')
  expect(r.deny).toContain('this Bash call did not run')
  expect(held(w)[0]).toMatchObject({ tool: 'Bash', file: 'src/a.ts', why: 'no-pass' })
  expect(await w.call($, 'Bash', { command: 'ls -la' })).toEqual(RAN)
  expect(w.reached).toEqual(['Bash'])
})

test('a file in no checkout, one git ignores and a working file under .claude are let through with nothing written', KIT, async ($, on) => {
  const w = await app($, on)
  w.trees[APP] = onBranch('12-faster-report', [12], { ignored: [`${APP}/dist/out.js`] })
  for (const file of ['/elsewhere/notes.txt', `${APP}/dist/out.js`, `${APP}/.claude/notes/plan.md`]) expect(await edit(w, $, file)).toEqual(RAN)
  expect(held(w)).toEqual([])
  expect(w.drawn).toEqual([])
})

test('a subagent with no pass is refused in words of its own: claim under its dispatch with the issue of its brief, or build nothing and hand both versions back', KIT, async ($, on) => {
  const w = await app($, on)
  const r = await edit(w, $, FILE, { agentId: 'a1' })
  expect(r.deny).toContain('which has no pass')
  expect(r.deny).toContain(`${CLAIM} with "issue"`)
  expect(r.deny).toContain('build nothing and hand both versions of the job back')
  expect(r.deny).not.toContain(OFFER)
  expect(held(w)[0]).toMatchObject({ agent: 'a1', why: 'no-pass' })
})

// ---- Which changes are not judged, let through or still refused, each test named by its rule ----

test('rule 1: an agent in a linked worktree on no branch is let through and logged not-judged once, and the main session there is still refused', KIT, async ($, on) => {
  const w = await app($, on)
  w.trees[PROBE] = onBranch('x', [], { ...DETACHED, gitdir: `${APP}/.git/worktrees/review-12-1` })
  expect(await edit(w, $, `${PROBE}/test/zz-probe.test.ts`, { agentId: 'a1' })).toEqual(RAN)
  expect(await edit(w, $, `${PROBE}/test/zz-other.test.ts`, { agentId: 'a1' })).toEqual(RAN)
  expect(held(w)).toEqual([])
  expect(wouldHold(w)).toEqual([])
  expect(lines(w, 'not-judged')).toHaveLength(1)
  expect(lines(w, 'not-judged')[0]).toMatchObject({ subject: `tree:${PROBE}`, why: 'worktree-on-no-branch', tool: 'Edit', agent: 'a1' })
  const main = await edit(w, $, `${PROBE}/test/zz-probe.test.ts`)
  expect(main.deny).toContain('the detached checkout review-12-1, which has no pass')
  expect(held(w)).toHaveLength(1)
})

test('rule 1 covers only a linked worktree: an agent in the main working tree on no branch is refused', KIT, async ($, on) => {
  const w = await app($, on)
  w.trees[APP] = onBranch('x', [], DETACHED)
  expect((await edit(w, $, FILE, { agentId: 'a1' })).deny).toContain('which has no pass')
  expect(lines(w, 'not-judged')).toEqual([])
})

// ---- Rule 1's second half: what was built there is not pushed with no pass ----

const probeAt = () => onBranch('x', [], { ...DETACHED, gitdir: `${APP}/.git/worktrees/review-12-1` })
const pushFrom = (w: TW, $: T$, root: string, to = 'HEAD:refs/heads/quick-fix', extra: object = {}) => w.call($, 'Bash', { command: `git -C ${root} push origin ${to}` }, extra)
const builtMarks = (w: TW) => w.kept('built-on-no-branch:')

test('rule 1, the push: what an agent built in a linked worktree on no branch is not pushed with no pass, by the agent or by the main session', KIT, async ($, on) => {
  const w = await app($, on)
  w.trees[PROBE] = probeAt()
  expect(await edit(w, $, `${PROBE}/src/report.ts`, { agentId: 'a1' })).toEqual(RAN)
  expect(builtMarks(w)).toHaveLength(1)
  expect(builtMarks(w)[0]).toMatchObject({ v: 1, root: PROBE, main: APP, agent: 'a1', session: 's1' })
  const agent = await pushFrom(w, $, PROBE, 'HEAD:refs/heads/quick-fix', { agentId: 'a1' })
  expect(agent.deny).toContain("this pushes from the detached checkout review-12-1, where an agent's changes were let through with no pass while it was a linked worktree on no branch, and it still has no pass")
  expect(agent.deny).toContain('this Bash call did not run')
  expect(agent.deny).toContain(`${CLAIM} with "issue"`)
  expect(held(w)).toHaveLength(1)
  expect(held(w)[0]).toMatchObject({ subject: `tree:${PROBE}`, tool: 'Bash', why: 'push-unpassed', built: true, agent: 'a1' })
  const main = await pushFrom(w, $, PROBE)
  expect(main.deny).toContain('it still has no pass')
  expect(main.deny).toContain(`make the offer with ${OFFER}`)
  expect(w.reached).toEqual(['Edit'])
  expect(w.drawn).toHaveLength(2)
  expect(String(w.drawn[0]?.reason)).toContain('This would push what was built in the detached checkout review-12-1, which has no pass.')
})

test('rule 1, the push: put on a branch afterwards, the worktree an agent built in on no branch still pushes nothing with no pass', KIT, async ($, on) => {
  const w = await app($, on)
  w.trees[PROBE] = probeAt()
  const command = 'echo x > src/report.ts'
  w.tctl.writes[command] = { files: [{ word: 'src/report.ts', path: `${PROBE}/src/report.ts` }], changes: [], unnamed: [] }
  expect(await w.call($, 'Bash', { command }, { agentId: 'a1' })).toEqual(RAN)
  w.trees[PROBE] = onBranch('quick-fix', [], { gitdir: `${APP}/.git/worktrees/review-12-1` })
  const r = await pushFrom(w, $, PROBE, 'quick-fix', { agentId: 'a1' })
  expect(r.deny).toContain("this pushes from quick-fix in app, where an agent's changes were let through with no pass while it was a linked worktree on no branch, and it still has no pass")
  expect(held(w)[0]).toMatchObject({ subject: `${APP}@quick-fix`, why: 'push-unpassed', built: true })
  expect(w.reached).toEqual(['Bash'])
})

const GITDIR = `${APP}/.git/worktrees/review-12-1`

test('rule 1, the push: a worktree made again at the path of one an agent built in on no branch pushes with no pass, and the one built in is still held', KIT, async ($, on) => {
  const w = await app($, on)
  w.trees[PROBE] = probeAt()
  expect(await edit(w, $, `${PROBE}/src/report.ts`, { agentId: 'a1' })).toEqual(RAN)
  // The worktree removed, and another made at its path on a branch: nothing was let through in this one.
  w.trees[PROBE] = onBranch('quick-fix', [], { gitdir: GITDIR, made: MADE + 60_000 })
  expect(await pushFrom(w, $, PROBE, 'quick-fix')).toEqual(RAN)
  expect(held(w)).toEqual([])
  expect(failures(w)).toEqual([])
  expect(builtMarks(w)[0]).toMatchObject({ root: PROBE, made: MADE })
  // The worktree the agent built in, put on that branch, is the one still held.
  w.trees[PROBE] = onBranch('quick-fix', [], { gitdir: GITDIR })
  expect((await pushFrom(w, $, PROBE, 'quick-fix')).deny).toContain("where an agent's changes were let through with no pass while it was a linked worktree on no branch, and it still has no pass")
  expect(held(w)).toHaveLength(1)
  expect(held(w)[0]).toMatchObject({ subject: `${APP}@quick-fix`, why: 'push-unpassed', built: true })
})

test('rule 1, the push: an agent building on no branch in a worktree made again at a marked path is kept as that worktree, which is then the one held', KIT, async ($, on) => {
  const w = await app($, on)
  w.trees[PROBE] = probeAt()
  expect(await edit(w, $, `${PROBE}/src/report.ts`, { agentId: 'a1' })).toEqual(RAN)
  w.trees[PROBE] = { ...probeAt(), made: MADE + 60_000 }
  expect(await edit(w, $, `${PROBE}/src/other.ts`, { agentId: 'a2' })).toEqual(RAN)
  expect(builtMarks(w)).toHaveLength(1)
  expect(builtMarks(w)[0]).toMatchObject({ root: PROBE, made: MADE + 60_000, agent: 'a2' })
  w.trees[PROBE] = onBranch('quick-fix', [], { gitdir: GITDIR, made: MADE + 60_000 })
  expect((await pushFrom(w, $, PROBE, 'quick-fix')).deny).toContain('it still has no pass')
  w.trees[PROBE] = onBranch('quick-fix', [], { gitdir: GITDIR })
  expect(await pushFrom(w, $, PROBE, 'quick-fix')).toEqual(RAN)
})

test('rule 1, the push: a change git status finds in a worktree made again at a marked path, in the session that saw the first, is kept as that worktree', KIT, async ($, on) => {
  const w = await app($, on)
  const command = `git -C ${PROBE} checkout main -- src`
  w.trees[PROBE] = { ...probeAt(), status: ' M src/report.ts\n' }
  expect(await w.call($, 'Bash', { command }, { agentId: 'a1' })).toEqual(RAN)
  expect(builtMarks(w)).toHaveLength(1)
  expect(builtMarks(w)[0]).toMatchObject({ root: PROBE, made: MADE, agent: 'a1' })
  w.trees[PROBE] = { ...probeAt(), made: MADE + 60_000, status: ' M src/other.ts\n' }
  expect(await w.call($, 'Bash', { command }, { agentId: 'a2' })).toEqual(RAN)
  expect(builtMarks(w)).toHaveLength(1)
  expect(builtMarks(w)[0]).toMatchObject({ root: PROBE, made: MADE + 60_000, agent: 'a2' })
  expect(lines(w, 'not-judged')).toHaveLength(1)
  expect(failures(w)).toEqual([])
  w.trees[PROBE] = onBranch('quick-fix', [], { gitdir: GITDIR, made: MADE + 60_000 })
  expect((await pushFrom(w, $, PROBE, 'quick-fix')).deny).toContain("where an agent's changes were let through with no pass while it was a linked worktree on no branch, and it still has no pass")
})

test('rule 1, the push, R13: where git\'s record of when the worktree was made cannot be read, the mark is not kept and the failure is said, and at a push it is the guard\'s own failure, said once the call has returned', KIT, async ($, on) => {
  const w = await app($, on)
  w.trees[PROBE] = probeAt()
  w.tctl.statFails = [`${GITDIR}/commondir`]
  expect(await edit(w, $, `${PROBE}/src/report.ts`, { agentId: 'a1' })).toEqual(RAN)
  expect(builtMarks(w)).toEqual([])
  expect(failures(w).some(l => l.includes('keep that a change was let through with no pass in review-12-1'))).toBe(true)
  // A worktree still on no branch is refused with no mark read.
  expect((await pushFrom(w, $, PROBE, 'HEAD:refs/heads/quick-fix', { agentId: 'a1' })).deny).toContain('a linked worktree on no branch that has no pass')
  w.tctl.statFails = []
  expect(await edit(w, $, `${PROBE}/src/again.ts`, { agentId: 'a1' })).toEqual(RAN)
  expect(builtMarks(w)).toHaveLength(1)
  w.trees[PROBE] = onBranch('quick-fix', [], { gitdir: GITDIR })
  w.tctl.statFails = [`${GITDIR}/commondir`]
  const before = failures(w).length
  expect(await pushFrom(w, $, PROBE, 'quick-fix')).toEqual(RAN)
  expect(lines(w, 'unjudged').some(l => l.when === 'ahead' && JSON.stringify(l).includes('when git made the worktree'))).toBe(true)
  expect(failures(w).length).toBe(before + 1)
})

test('rule 1, the push: a linked worktree on no branch with no pass pushes nothing, whether or not a change was seen there', KIT, async ($, on) => {
  const w = await app($, on)
  w.trees[PROBE] = probeAt()
  const r = await pushFrom(w, $, PROBE, 'HEAD:main', { agentId: 'a1' })
  expect(r.deny).toContain("this pushes from the detached checkout review-12-1, a linked worktree on no branch that has no pass: an agent's changes there are let through unjudged, so nothing is pushed from it with no pass")
  expect(held(w)[0]).toMatchObject({ subject: `tree:${PROBE}`, why: 'push-unpassed', built: false })
  expect(builtMarks(w)).toEqual([])
  expect(w.reached).toEqual([])
})

test('rule 1, the push: once the checkout has a pass its push runs', KIT, async ($, on) => {
  const w = await app($, on)
  w.trees[PROBE] = probeAt()
  expect(await edit(w, $, `${PROBE}/src/report.ts`, { agentId: 'a1' })).toEqual(RAN)
  expect((await pushFrom(w, $, PROBE)).deny).toBeDefined()
  expect((await own($, EXEMPT, { ...SMALL, path: `${PROBE}/src/report.ts` })).deny).toBeUndefined()
  expect(await pushFrom(w, $, PROBE)).toEqual(RAN)
  expect(held(w)).toHaveLength(1)
})

test('rule 1, the push is refused nowhere else: the main working tree, a linked worktree on a branch nothing was let through in, a reviewer\'s throwaway branch and a scratch repository all push', KIT, async ($, on) => {
  const w = await app($, on)
  const side = `${APP}/.claude/worktrees/side`
  w.trees[side] = onBranch('13-side-job', [13], { gitdir: `${APP}/.git/worktrees/side` })
  w.trees[SCRATCH] = onBranch('x', [], { ...DETACHED, main: SCRATCH })
  for (const root of [APP, side, SCRATCH]) expect(await pushFrom(w, $, root, 'HEAD', { agentId: 'a1' })).toEqual(RAN)
  expect(await w.call($, 'Bash', { command: 'git push' })).toEqual(RAN)
  w.trees[PROBE] = probeAt()
  expect(await edit(w, $, `${PROBE}/src/report.ts`, { agentId: 'a1' })).toEqual(RAN)
  w.trees[PROBE] = onBranch('review/12-1-throwaway', [], { gitdir: `${APP}/.git/worktrees/review-12-1` })
  expect(await pushFrom(w, $, PROBE, 'HEAD', { agentId: 'a1' })).toEqual(RAN)
  expect(await w.call($, 'Bash', { command: `git -C ${PROBE} status` })).toEqual(RAN)
  expect(held(w)).toEqual([])
  expect(failures(w)).toEqual([])
})

test('rule 1, the push, rule 5: a push behind a cd mod-kit could not follow is let through, and the failure is said once the call has returned', KIT, async ($, on) => {
  const w = await app($, on)
  const command = 'cd "$WHERE" && git push origin HEAD:refs/heads/quick-fix'
  w.tctl.pipeline[command] = [{ words: ['cd', '$WHERE'] }, { words: ['git', 'push', 'origin', 'HEAD:refs/heads/quick-fix'], folder: null }]
  expect(await w.call($, 'Bash', { command })).toEqual(RAN)
  expect(held(w)).toEqual([])
  expect(lines(w, 'unjudged')).toHaveLength(1)
  expect(lines(w, 'unjudged')[0]).toMatchObject({ tool: 'Bash', when: 'ahead' })
  expect(JSON.stringify(lines(w, 'unjudged')[0])).toContain('mod-kit could not follow the folder a git push runs in')
  expect(failures(w)).toHaveLength(1)
  expect(failures(w)[0]).toContain(`${FAILED}judge a Bash call before it ran`)
})

test('rule 1, the push, R13: where the mark that a change was let through cannot be kept the failure is said, the change still runs, and a push from the worktree on no branch is still refused', KIT, async ($, on) => {
  const w = await app($, on)
  w.trees[PROBE] = probeAt()
  w.tctl.faultsOn = 'built-on-no-branch:'
  w.tctl.writesLeft = 0
  expect(await edit(w, $, `${PROBE}/src/report.ts`, { agentId: 'a1' })).toEqual(RAN)
  expect(builtMarks(w)).toEqual([])
  expect(failures(w).some(l => l.includes('keep that a change was let through with no pass in review-12-1'))).toBe(true)
  expect((await pushFrom(w, $, PROBE, 'HEAD:refs/heads/quick-fix', { agentId: 'a1' })).deny).toContain('a linked worktree on no branch that has no pass')
})

test('rule 2: every branch under review/ and any branch ending -throwaway is a reviewer\'s branch, and one that only holds either word is not', KIT, async ($, on) => {
  const w = await app($, on, 'check/7-widget-throwaway', [])
  const reviewers = ['check/7-widget-throwaway', 'review/item3-throwaway', 'review/41-throwaway', 'inv/cache-throwaway', 'review/4246-2-throwaway', 'review/41-2-lab-clean', 'review/4246-2-throwaway-more', 'review/notes']
  for (const branch of reviewers) {
    w.trees[APP] = onBranch(branch, [])
    expect(await edit(w, $, FILE, { agentId: 'a1' })).toEqual(RAN)
  }
  expect(held(w)).toEqual([])
  expect(lines(w, 'not-judged').map(l => l.why)).toEqual(reviewers.map(() => 'reviewer-branch'))
  for (const branch of ['throwaway/41', 'my-review/41-2-lab-clean', 'feat/review/41', 'reviews/41', 'review-41-2']) {
    w.trees[APP] = onBranch(branch, [])
    expect((await edit(w, $, FILE, { agentId: 'a1' })).deny).toContain('which has no pass')
  }
})

for (const main of [SCRATCH, '/tmp/fixture-repo', '/private/tmp/probe/repo', '/var/folders/3z/g1qn46g5/T/tmp.Jx3/clone1', '/private/var/folders/3z/g1qn46g5/T/tmp.Jx3/clone1'])
  test(`rule 3: a repository whose main working tree is ${main} is logged and never refused`, KIT, async ($, on) => {
    const w = await app($, on)
    w.trees[main] = onBranch('main', [], { main })
    expect(await edit(w, $, `${main}/a.txt`)).toEqual(RAN)
    expect(await edit(w, $, `${main}/b.txt`, { agentId: 'a1' })).toEqual(RAN)
    expect(held(w)).toEqual([])
    expect(wouldHold(w)).toEqual([])
    expect(lines(w, 'not-judged')).toHaveLength(1)
    expect(lines(w, 'not-judged')[0]).toMatchObject({ subject: `${main}@main`, why: 'scratch-repository' })
  })

test('rule 3 reads the main working tree: a linked worktree under a temp folder of a repository kept elsewhere is refused, and so is a folder that only has tmp in its name', KIT, async ($, on) => {
  const w = await app($, on)
  w.trees['/tmp/side'] = onBranch('side', [], { gitdir: `${APP}/.git/worktrees/side` })
  expect((await edit(w, $, '/tmp/side/a.txt')).deny).toContain('which has no pass')
  for (const main of ['/srv/work/tmp/repo','/var/folders/3z/g1qn46g5/C/cache/repo', '/tmpx/repo']) {
    w.trees[main] = onBranch('main', [], { main })
    expect((await edit(w, $, `${main}/a.txt`)).deny).toContain('which has no pass')
  }
  expect(lines(w, 'not-judged')).toEqual([])
})

test('rule 4: a tool that names a path and is not known to write runs, and is judged once it has returned as before', KIT, async ($, on) => {
  const w = await app($, on, 'main', [])
  expect(await w.call($, 'mcp__some-server__read_file', { path: FILE })).toEqual(RAN)
  expect(await w.call($, 'mcp__some-server__deploy', { config_path: FILE })).toEqual(RAN)
  expect(held(w)).toEqual([])
  expect(w.drawn).toEqual([])
  expect(wouldHold(w)).toHaveLength(2)
  expect(wouldHold(w).map(l => l.tool)).toEqual(['mcp__some-server__read_file', 'mcp__some-server__deploy'])
})

test('rule 4: each tool known to write is refused with no pass', KIT, async ($, on) => {
  const w = await app($, on)
  expect((await w.call($, 'Write', { file_path: FILE, content: 'a\n' })).deny).toBeDefined()
  expect((await w.call($, 'NotebookEdit', { notebook_path: `${APP}/a.ipynb`, new_source: 'a' })).deny).toBeDefined()
  expect((await w.call($, 'MultiEdit', { file_path: FILE, edits: [{ old_string: 'a', new_string: 'b' }] })).deny).toBeDefined()
  expect(w.reached).toEqual([])
})

for (const [name, breakIt, words] of [
  ['mod-kit cannot find the checkout', (w: TW) => void w.tctl.kitFails.push('workingTree'), 'mod-kit could not read it (workingTree)'],
  ['git cannot say which branch', (w: TW) => void w.tctl.unreadable.push(APP), 'git could not say which branch'],
  ['the store cannot be read', (w: TW) => void (w.ctl.getFails = true), 'the store could not be read'],
] as const)
  test(`rule 5, R13: when ${name}, the call is let through, logged as not judged once and said to Dan once, every time`, KIT, async ($, on) => {
    const w = await app($, on)
    breakIt(w)
    for (const n of [1, 2]) {
      expect(await edit(w, $)).toEqual(RAN)
      expect(lines(w, 'unjudged')).toHaveLength(n)
      expect(failures(w)).toHaveLength(n)
    }
    expect(JSON.stringify(lines(w, 'unjudged')[0])).toContain(words)
    expect(failures(w)[0]).toContain('nothing was held')
    expect(held(w)).toEqual([])
    expect(w.drawn).toEqual([])
  })

test('rule 5: a failure only the judgment ahead of the call met is still said, once, with a line that says when', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  expect((await own($, CLAIM, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  w.logs.length = 0
  // The branch cannot be read ahead of the call, and reads again by the time the call has returned.
  w.tctl.unreadable.push(APP)
  const r = (await $.tool.call({ tool: 'Edit', tool_use_id: 'c7', file_path: FILE, old_string: 'a', new_string: 'b' } as never)) as R
  w.tctl.unreadable.length = 0
  await w.clock.settle()
  expect(r).toEqual(RAN)
  expect(failures(w)).toHaveLength(1)
  expect(failures(w)[0]).toContain(`${FAILED}judge an Edit call before it ran`)
  expect(failures(w)[0]).toContain('the call was let through')
  expect(lines(w, 'unjudged')).toHaveLength(1)
  expect(lines(w, 'unjudged')[0]).toMatchObject({ tool: 'Edit', call: 'c7', when: 'ahead' })
})

test('rule 5, R13: a failure ahead of a call another guard then refuses is still written and said, though the call never returned to be judged', KIT, async ($, on) => {
  const w = await app($, on)
  w.tctl.unreadable.push(APP)
  w.tctl.denied = 'Blocked by another guard.'
  expect((await edit(w, $)).deny).toBe('Blocked by another guard.')
  expect(lines(w, 'unjudged')).toHaveLength(1)
  expect(lines(w, 'unjudged')[0]).toMatchObject({ tool: 'Edit', call: 'c1', when: 'ahead', ran: false })
  expect(failures(w)).toHaveLength(1)
  expect(failures(w)[0]).toContain(`${FAILED}judge an Edit call before it ran`)
  expect(failures(w)[0]).toContain('the call was let through to the guards beneath, and did not run')
  expect(held(w)).toEqual([])
})

test('rule 5: a command that may change files behind a cd mod-kit could not follow is let through, and once the call has returned it is logged as not judged and said to Dan', KIT, async ($, on) => {
  const w = await app($, on)
  const command = 'cd "$WHERE" && make > build.log'
  // A program no reader knows, run in a folder mod-kit could not follow, writing a file no path places.
  w.tctl.notKnown = ['make']
  w.tctl.writes[command] = { files: [{ word: 'build.log' }], changes: [], unnamed: [] }
  w.tctl.pipeline[command] = [{ words: ['cd', '$WHERE'], folder: APP }, { words: ['make'], folder: null }]
  expect(await w.call($, 'Bash', { command })).toEqual(RAN)
  expect(held(w)).toEqual([])
  expect(lines(w, 'unjudged')).toHaveLength(1)
  expect(lines(w, 'unjudged')[0]).toMatchObject({ tool: 'Bash', why: 'unfollowed-folder', commands: 1, agent: null })
  expect(failures(w)).toHaveLength(1)
  expect(failures(w)[0]).toContain(`${FAILED}judge 1 command of a Bash call it watched (mod-kit could not follow the folder it ran in), so what it changed is not known, and nothing was held`)
})

test('rule 6: a session asleep is not refused: the call runs, one let-through line says why, and the watcher still writes what it would have held', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  w.tctl.asleep = true
  expect(await edit(w, $)).toEqual(RAN)
  expect(await edit(w, $, `${APP}/src/other.ts`)).toEqual(RAN)
  expect(held(w)).toEqual([])
  expect(lines(w, 'let-through')).toHaveLength(1)
  expect(lines(w, 'let-through')[0]).toMatchObject({ subject: `${APP}@12-faster-report`, tool: 'Edit', why: 'asleep', held: 'no-pass' })
  expect(wouldHold(w)).toHaveLength(1)
  w.tctl.asleep = false
  expect((await edit(w, $)).deny).toContain('which has no pass')
})

test('rule 6 under rule 5: where scope modes cannot say whether the Mac is asleep, the hook cannot judge the call, so it is let through and the failure is said once the call has returned', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  w.tctl.scopeFails = true
  expect(await edit(w, $)).toEqual(RAN)
  expect(held(w)).toEqual([])
  expect(w.drawn).toEqual([])
  expect(lines(w, 'scope-unread')).toHaveLength(1)
  expect(lines(w, 'unjudged')).toHaveLength(1)
  expect(lines(w, 'unjudged')[0]).toMatchObject({ tool: 'Edit', when: 'ahead' })
  expect(JSON.stringify(lines(w, 'unjudged')[0])).toContain('scope modes could not say whether the Mac is asleep')
  expect(failures(w)).toHaveLength(1)
  expect(failures(w)[0]).toContain(`${FAILED}judge an Edit call before it ran`)
  expect(failures(w)[0]).toContain('the call was let through')
  expect(wouldHold(w)).toHaveLength(1)
  w.tctl.scopeFails = false
  expect((await edit(w, $)).deny).toContain('which has no pass')
})

test('rule 6: where scope modes is not loaded the session reads as awake, and a first change with no pass is refused with nothing said as failed', KIT, async ($, on) => {
  const w = await app($, on)
  expect((await edit(w, $)).deny).toContain('which has no pass')
  expect(lines(w, 'scope-unread')).toEqual([])
  expect(failures(w)).toEqual([])
})

test('rule 7: a session at the prompt that scope modes says is away gets no release, in words that say only a session with nobody at the prompt counts as away', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on)
  w.tctl.place = 'away'
  expect((await offer($, TWO, 'o1')).deny).toBeUndefined()
  const r = await own($, RELEASE, { offer: 'o1', path: FILE })
  expect(r.deny).toContain('only a session with nobody at the prompt counts as away')
  expect(r.deny).toContain('#5019')
  expect(w.kept('pass:')).toEqual([])
  expect(lines(w, 'release-refused').map(l => l.why)).toEqual(['away-at-the-prompt'])
  expect((await edit(w, $)).deny).toContain('which has no pass')
})

test('rule 7, the away release: a headless session refused at its first change is told to offer and release, and the release lets the change run', KIT_SCOPE_LIVE, async ($, on) => {
  const w = await app($, on, '12-faster-report', [12], false)
  const r = await edit(w, $)
  expect(r.deny).toContain('Nobody is at the prompt in this session')
  expect(r.deny).toContain(`${RELEASE} (load it with ToolSearch first`)
  expect((await offer($, TWO, 'o1')).deny).toBeUndefined()
  expect((await own($, RELEASE, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  expect(await edit(w, $)).toEqual(RAN)
  expect(w.decisions().filter(l => l.kind === 'released')[0]).toMatchObject({ absent: 'headless' })
})

// ---- The off switch, and a hook Claude Code cut ----

const offWorld = async ($: T$, on: On, value: string | undefined) => {
  const w = treeWorld($, on, value === undefined ? {} : { env: { CLAUDE_BIGGER_IS_BETTER_OFF: value } })
  w.trees[APP] = onBranch('12-faster-report', [12])
  await start($, w)
  return w
}
const SWITCHED_OFF = 'The bigger is better guard is switched off for this session, because CLAUDE_BIGGER_IS_BETTER_OFF is set: it refuses no first change here, and still writes down what it would have held.'

test('the off switch: with CLAUDE_BIGGER_IS_BETTER_OFF set the session start logs that the guard is off and says so, a first change with no pass runs, and the watcher still writes what it would have held', KIT, async ($, on) => {
  const w = await offWorld($, on, '1')
  expect(lines(w, 'switched-off')).toHaveLength(1)
  expect(lines(w, 'switched-off')[0]).toMatchObject({ by: 'CLAUDE_BIGGER_IS_BETTER_OFF' })
  expect(w.logs.filter(l => l.includes('switched off'))).toEqual([SWITCHED_OFF])
  expect(await edit(w, $)).toEqual(RAN)
  expect(await edit(w, $, FILE, { agentId: 'a1' })).toEqual(RAN)
  expect(held(w)).toEqual([])
  expect(w.drawn).toEqual([])
  expect(wouldHold(w)).toHaveLength(1)
  expect(lines(w, 'switched-off')).toHaveLength(1)
})

for (const value of [undefined, '', '0'])
  test(`the off switch is off only when set: with CLAUDE_BIGGER_IS_BETTER_OFF ${value === undefined ? 'unset' : `set to "${value}"`} a first change with no pass is refused and no line says the guard is off`, KIT, async ($, on) => {
    const w = await offWorld($, on, value)
    expect((await edit(w, $)).deny).toContain('which has no pass')
    expect(lines(w, 'switched-off')).toEqual([])
    expect(w.logs.filter(l => l.includes('switched off'))).toEqual([])
  })

test('the off switch is read where the session starts: set after the start it switches nothing off for that session', KIT, async ($, on) => {
  const env: Record<string, string> = {}
  const w = treeWorld($, on, { env })
  w.trees[APP] = onBranch('12-faster-report', [12])
  await start($, w)
  env.CLAUDE_BIGGER_IS_BETTER_OFF = '1'
  expect((await edit(w, $)).deny).toContain('which has no pass')
  expect((await edit(w, $, FILE, { agentId: 'a1' })).deny).toContain('which has no pass')
  expect(lines(w, 'switched-off')).toEqual([])
  expect(w.logs.filter(l => l.includes('switched off'))).toEqual([])
})

test('the off switch is read where the session starts: taken away after the start, the session stays off under the one line its start wrote and said', KIT, async ($, on) => {
  const env: Record<string, string> = { CLAUDE_BIGGER_IS_BETTER_OFF: '1' }
  const w = treeWorld($, on, { env })
  w.trees[APP] = onBranch('12-faster-report', [12])
  await start($, w)
  delete env.CLAUDE_BIGGER_IS_BETTER_OFF
  expect(await edit(w, $)).toEqual(RAN)
  expect(held(w)).toEqual([])
  expect(lines(w, 'switched-off')).toHaveLength(1)
  expect(w.logs.filter(l => l.includes('switched off'))).toEqual([SWITCHED_OFF])
})

test('a session whose start did not read the off switch reads it at its first change, and writes and says that the guard is off before it lets anything through, once', KIT, async ($, on) => {
  const w = await offWorld($, on, '1')
  w.logs.length = 0
  // A session no start of this load of the mod was heard for, as after the mod is loaded again mid session.
  w.tctl.session = 's2'
  expect(await edit(w, $)).toEqual(RAN)
  expect(lines(w, 'switched-off')).toHaveLength(2)
  expect(w.logs.filter(l => l.includes('switched off'))).toEqual([SWITCHED_OFF])
  expect(await edit(w, $, `${APP}/src/other.ts`)).toEqual(RAN)
  expect(lines(w, 'switched-off')).toHaveLength(2)
  expect(w.logs.filter(l => l.includes('switched off'))).toEqual([SWITCHED_OFF])
})

test('R13: a hook Claude Code cut before the call ran refuses a call of each tool known to write, in the guard\'s name, and answers nothing for any other tool', async () => {
  const cut = Object.assign(() => ({ result: 'ran' }), { called: false, error: { kind: 'timeout' } })
  for (const tool of ['Edit', 'Write', 'NotebookEdit', 'MultiEdit', 'Bash']) {
    const e = { tool }
    for (const isOff of [false, undefined])
      expect(await cutCall(GUARD, e, cut, { mine: () => judgesAhead(e, isOff) })).toEqual({
      deny: 'Blocked: the bigger is better guard could not check this call (it ran out of time), so the call was refused and did not run. This is not a judgement of what the call does: send the same call again. If it keeps happening, tell Dan.',
      })
  }
  for (const tool of ['Read', 'mcp__some-server__read_file', 'AskUserQuestion', '']) expect(cutCall(GUARD, { tool }, cut, { mine: () => judgesAhead({ tool }, false) })).toBeUndefined()
})

test('R13: with the off switch read as set a cut hook refuses nothing, since the guard judges no call ahead of its run in that session', async () => {
  const cut = Object.assign(() => ({ result: 'ran' }), { called: false, error: { kind: 'timeout' } })
  for (const tool of ['Edit', 'Write', 'NotebookEdit', 'MultiEdit', 'Bash']) expect(cutCall(GUARD, { tool }, cut, { mine: () => judgesAhead({ tool }, true) })).toBeUndefined()
})

// ---- A Claude Code too old for passes ----

test('on a Claude Code too old for passes every change is let through and Dan is told once a session, as before', KIT, async ($, on) => {
  const w = await app($, on)
  w.ctl.release = OLD_RELEASE
  for (const n of [1, 2, 3]) expect(await edit(w, $, `${APP}/src/f${n}.ts`)).toEqual(RAN)
  expect(w.logs.filter(l => l.includes('too old for it'))).toHaveLength(1)
  expect(w.logs[0]).toContain(`needs ${STORE_VERSIONS_SINCE} or newer`)
  expect(lines(w, 'unjudged')).toHaveLength(3)
  expect(held(w)).toEqual([])
})

// ---- The misread shapes of the record ----

// The shapes of first change the guard's record showed as would have held when they should not,
// here by shape and labels only, so each rule that lets one through is tested against a shape that
// really occurred. Every repository, branch and file is invented. `lines` is how many recorded
// lines had the shape, and `now` what the guard does with it: let through under the rule named, or
// still held because no rule covers it.
type Shape = { name: string; lines: number; root: string; tree: ReturnType<typeof onBranch>; tool: 'Edit' | 'Write' | 'Bash'; agent: boolean; now: 'reviewer-branch' | 'scratch-repository' | 'worktree-on-no-branch' | 'held' }
const probeTree = onBranch('x', [], { ...DETACHED, gitdir: `${APP}/.git/worktrees/review-12-1` })
const scratchTree = onBranch('main', [], { main: SCRATCH })
const MISREADS: Shape[] = [
  { name: 'an agent in a linked worktree on no branch, by a command', lines: 24, root: PROBE, tree: probeTree, tool: 'Bash', agent: true, now: 'worktree-on-no-branch' },
  { name: 'an agent in a linked worktree on no branch, writing a file', lines: 6, root: PROBE, tree: probeTree, tool: 'Write', agent: true, now: 'worktree-on-no-branch' },
  { name: 'an agent in a linked worktree on no branch, editing a file', lines: 2, root: PROBE, tree: probeTree, tool: 'Edit', agent: true, now: 'worktree-on-no-branch' },
  { name: 'a main session in a linked worktree on no branch, by a command', lines: 4, root: PROBE, tree: probeTree, tool: 'Bash', agent: false, now: 'held' },
  { name: 'a main session in a linked worktree on no branch, editing a file', lines: 2, root: PROBE, tree: probeTree, tool: 'Edit', agent: false, now: 'held' },
  { name: 'an agent in a scratch repository, by a command', lines: 21, root: SCRATCH, tree: scratchTree, tool: 'Bash', agent: true, now: 'scratch-repository' },
  { name: 'an agent in a scratch repository, writing a file', lines: 5, root: SCRATCH, tree: scratchTree, tool: 'Write', agent: true, now: 'scratch-repository' },
  { name: 'an agent in a scratch repository, editing a file', lines: 4, root: SCRATCH, tree: scratchTree, tool: 'Edit', agent: true, now: 'scratch-repository' },
  { name: 'a main session in a scratch repository, editing a file', lines: 7, root: SCRATCH, tree: scratchTree, tool: 'Edit', agent: false, now: 'scratch-repository' },
  { name: 'a main session in a scratch repository, by a command', lines: 6, root: SCRATCH, tree: scratchTree, tool: 'Bash', agent: false, now: 'scratch-repository' },
  { name: 'a main session in a scratch repository, writing a file', lines: 1, root: SCRATCH, tree: scratchTree, tool: 'Write', agent: false, now: 'scratch-repository' },
  { name: 'an agent in a scratch repository on no branch, by a command', lines: 1, root: SCRATCH, tree: onBranch('x', [], { ...DETACHED, main: SCRATCH }), tool: 'Bash', agent: true, now: 'scratch-repository' },
  { name: 'an agent on review/<number>-<round>-throwaway', lines: 5, root: APP, tree: onBranch('review/12-1-throwaway'), tool: 'Edit', agent: true, now: 'reviewer-branch' },
  { name: 'an agent on <word>/<word>-throwaway', lines: 2, root: APP, tree: onBranch('inv/cache-throwaway'), tool: 'Edit', agent: true, now: 'reviewer-branch' },
  { name: 'an agent on review/item<number>-throwaway', lines: 1, root: APP, tree: onBranch('review/item3-throwaway'), tool: 'Edit', agent: true, now: 'reviewer-branch' },
  { name: 'an agent on review/<words>-<number>-throwaway', lines: 1, root: APP, tree: onBranch('review/slow-list-12-throwaway'), tool: 'Edit', agent: true, now: 'reviewer-branch' },
  { name: 'an agent on check/<number>-<word>-throwaway', lines: 1, root: APP, tree: onBranch('check/7-widget-throwaway'), tool: 'Edit', agent: true, now: 'reviewer-branch' },
  { name: 'an agent on review/<number>-throwaway', lines: 1, root: APP, tree: onBranch('review/12-throwaway'), tool: 'Edit', agent: true, now: 'reviewer-branch' },
  { name: 'an agent on review/<number>-<round>-lab-<word>', lines: 3, root: APP, tree: onBranch('review/12-1-lab-clean'), tool: 'Bash', agent: true, now: 'reviewer-branch' },
]

test('the record\'s 97 misread lines are all here, 91 of them in a shape now let through and 6 still held, each a main session\'s in a linked worktree on no branch', () => {
  const count = (now: (s: Shape) => boolean) => MISREADS.filter(now).reduce((sum, s) => sum + s.lines, 0)
  expect(count(() => true)).toBe(97)
  expect(count(s => s.agent)).toBe(77)
  expect(count(s => s.now !== 'held')).toBe(91)
  expect(count(s => s.now === 'held' && s.agent)).toBe(0)
  expect(MISREADS.filter(s => s.now === 'held').map(s => [s.name, s.lines])).toEqual([
    ['a main session in a linked worktree on no branch, by a command', 4],
    ['a main session in a linked worktree on no branch, editing a file', 2],
  ])
})

for (const shape of MISREADS)
  test(`a misread shape of the record, ${shape.name} (${shape.lines} of the 97 lines), is ${shape.now === 'held' ? 'still held: no rule covers it' : `let through and logged not-judged as ${shape.now}`}`, KIT, async ($, on) => {
    const w = await app($, on, 'main', [])
    w.trees[shape.root] = shape.tree
    const file = `${shape.root}/test/zz-probe.test.ts`
    const extra = shape.agent ? { agentId: 'a1' } : {}
    const command = 'echo x > test/zz-probe.test.ts'
    w.tctl.writes[command] = { files: [{ word: 'test/zz-probe.test.ts', path: file }], changes: [], unnamed: [] }
    const r = shape.tool === 'Bash' ? await w.call($, 'Bash', { command }, extra) : shape.tool === 'Write' ? await w.call($, 'Write', { file_path: file, content: 'a\n' }, extra) : await edit(w, $, file, extra)
    if (shape.now === 'held') {
      expect(r.deny).toContain('which has no pass')
      expect(held(w)).toHaveLength(1)
      return
    }
    expect(r).toEqual(RAN)
    expect(held(w)).toEqual([])
    expect(wouldHold(w)).toEqual([])
    expect(lines(w, 'not-judged').map(l => l.why)).toEqual([shape.now])
  })
