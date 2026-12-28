import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { SMALL_EDIT_FILES_KEPT, SMALL_EDIT_TEST_BAR, tidy } from '../hooks/passes.ts'
import { STORE_VERSIONS_SINCE } from '../hooks/versions.ts'
import { MERGE_ASK_AGAIN_MS, SESSION_END_HOLD_MS, SESSION_END_KEPT_MS, TURN_END_HOLD_MS, TURN_END_KEPT_MS, behind, pathsOf, sessionEndLimit, turnEndLimit } from '../hooks/watcher.ts'
import { TWO } from './fixtures.ts'
import { API_MERGE_FIXTURES } from './mod-kit/tests/api-merge-fixtures.ts'
import { APP, KIT, OLD_RELEASE, REFUSAL_OFF, T0, answered, onBranch, start, treeWorld, type R, type T$, type TW } from './world.ts'

const CLAIM = 'mcp__bigger-is-better__claim'
const COVER = 'mcp__bigger-is-better__cover'
const EXEMPT = 'mcp__bigger-is-better__exempt'
const RESULT = 'mcp__bigger-is-better__result'
const FAILED = 'The bigger is better guard could not '
const FILE = `${APP}/src/report.ts`
const HOUR = 60 * 60 * 1000
const SMALL = { reason: 'small mechanical edit', why: 'renaming one helper in two files', kindOfWork: 'upkeep', whatItIsFor: 'config and tooling', path: FILE }
const DOCS = { ...SMALL, reason: 'notes or docs only', why: 'two typos in the guide' }

const app = async ($: T$, on: Parameters<typeof treeWorld>[1], branch = '12-faster-report', issues = [12]) => {
  const w = treeWorld($, on, REFUSAL_OFF)
  w.trees[APP] = onBranch(branch, issues)
  await start($, w)
  // The start's line saying the refusal is off is first-change.test.ts's to read.
  w.logs.length = 0
  return w
}
const own = async ($: T$, name: string, input: object) => (await $.tool.call({ tool: name, tool_use_id: 't1', ...input } as never)) as R
const claimed = async ($: T$, w: TW, id = 'o1') => {
  await answered($, w, id)
  expect((await own($, CLAIM, { offer: id, path: FILE })).deny).toBeUndefined()
}
const lines = (w: TW, kind: string) => w.events().filter(l => l.kind === kind)
const held = (w: TW) => lines(w, 'would-have-held')
const edit = (w: TW, $: T$, file = FILE, extra: object = {}) => w.call($, 'Edit', { file_path: file, old_string: 'a', new_string: 'b' }, extra)

test('a first change with no pass logs one would have held line, and the call still runs', KIT, async ($, on) => {
  const w = await app($, on)
  const r = await edit(w, $)
  expect(r).toEqual({ result: 'ran beneath' })
  expect(held(w)).toHaveLength(1)
  expect(held(w)[0]).toMatchObject({ subject: `${APP}@12-faster-report`, tool: 'Edit', file: 'src/report.ts', why: 'no-pass', agent: null })
  expect(typeof held(w)[0]?.ms).toBe('number')
  await edit(w, $, `${APP}/src/other.ts`)
  expect(held(w)).toHaveLength(1)
  expect(w.logs).toEqual([])
})

test('the line is written once the call has returned, never on its way', KIT, async ($, on) => {
  const w = await app($, on)
  const r = (await $.tool.call({ tool: 'Edit', tool_use_id: 'c1', file_path: FILE, old_string: 'a', new_string: 'b' } as never)) as R
  expect(r).toEqual({ result: 'ran beneath' })
  expect(held(w)).toHaveLength(0)
  expect(w.counts.head).toBe(0)
  await w.clock.settle()
  expect(held(w)).toHaveLength(1)
})

test('#4743 R1: a change made while a rebase is in progress is judged under the pass of the branch being rebased, as one on the branch is', KIT, async ($, on) => {
  const w = await app($, on)
  await claimed($, w)
  await edit(w, $)
  expect(held(w)).toEqual([])
  // The rebase leaves HEAD holding a commit until it ends.
  w.trees[APP] = onBranch('x', [], { head: '4f2a9c1d0e\n', rebasing: '12-faster-report', issues: [12] })
  await edit(w, $, `${APP}/src/conflict.ts`)
  expect(held(w)).toEqual([])
  w.trees[APP] = onBranch('12-faster-report', [12])
  await edit(w, $, `${APP}/src/after.ts`)
  expect(held(w)).toEqual([])
})

test('#4743 R5: a change in a checkout on no branch is judged for that checkout, and under an exemption kept for it', KIT, async ($, on) => {
  const w = await app($, on)
  const SIDE = `${APP}/.claude/worktrees/side`
  w.trees[SIDE] = onBranch('x', [], { head: '4f2a9c1d0e\n', gitdir: `${APP}/.git/worktrees/side` })
  await edit(w, $, `${SIDE}/src/report.ts`)
  expect(held(w).map(l => [l.subject, l.why])).toEqual([[`tree:${SIDE}`, 'no-pass']])
  expect((await own($, EXEMPT, { ...SMALL, path: `${SIDE}/src/report.ts` })).deny).toBeUndefined()
  await edit(w, $, `${SIDE}/src/other.ts`)
  expect(held(w)).toHaveLength(1)
})

test('no would have held line after a claim, and one again for a branch the claim is not for', KIT, async ($, on) => {
  const w = await app($, on)
  await claimed($, w)
  await edit(w, $)
  await w.call($, 'Write', { file_path: `${APP}/src/new.ts`, content: 'a\n' })
  expect(held(w)).toEqual([])
  w.trees[APP] = onBranch('13-export-retry', [13])
  await edit(w, $)
  expect(held(w).map(l => l.subject)).toEqual([`${APP}@13-export-retry`])
})

test('a subagent’s change is judged like any other, and its line names the agent'.replace('’', "'"), KIT, async ($, on) => {
  const w = await app($, on)
  await edit(w, $, FILE, { agentId: 'a1' })
  expect(held(w)[0]).toMatchObject({ agent: 'a1', why: 'no-pass' })
})

test('a path that is not absolute is read against the folder the session is in', KIT, async ($, on) => {
  const w = await app($, on)
  await edit(w, $, 'src/report.ts')
  expect(held(w)[0]).toMatchObject({ subject: `${APP}@12-faster-report`, file: 'src/report.ts' })
})

test('a path is read as the file it names, with each . and .. in it followed', KIT, async ($, on) => {
  const w = await app($, on)
  await edit(w, $, `${APP}/docs/./../src/report.ts`)
  expect(held(w)[0]).toMatchObject({ subject: `${APP}@12-faster-report`, file: 'src/report.ts' })
  expect(tidy('/a/b/../c/./d')).toBe('/a/c/d')
  expect(tidy('/a/../../b')).toBe('/b')
  expect(tidy('/a//b/')).toBe('/a/b')
  expect(tidy('/')).toBe('/')
})

for (const [name, tool, input, extra] of [
  ['a file outside any checkout', 'Edit', { file_path: '/tmp/notes.txt', old_string: 'a', new_string: 'b' }, {}],
  ['a path that climbs out of its checkout', 'Write', { file_path: `${APP}/../notes.txt`, content: 'x' }, {}],
  ['a file git ignores', 'Write', { file_path: `${APP}/ignored/out.txt`, content: 'x' }, {}],
  ['a working file under .claude', 'Write', { file_path: `${APP}/.claude/notes/plan.md`, content: 'x' }, {}],
  ['a file in the folder git keeps for itself', 'Write', { file_path: `${APP}/.git/info/exclude`, content: 'x' }, {}],
  ['a tool that only reads', 'Read', { file_path: FILE }, {}],
  ['a tool whose input names no file', 'WebSearch', { query: 'slow report page' }, {}],
  ["the guard's own tool", EXEMPT, { ...SMALL, reason: 'nothing' }, {}],
  ['a command that writes nothing its words name', 'Bash', { command: 'ls src' }, {}],
] as const)
  test(`${name} is not judged, and a tracked file beside it is`, KIT, async ($, on) => {
    const w = await app($, on)
    w.trees[APP] = onBranch('12-faster-report', [12], { ignored: ['/ignored/'] })
    await w.call($, tool, input, extra)
    expect(held(w)).toEqual([])
    expect(lines(w, 'unjudged')).toEqual([])
    expect(lines(w, 'unseen-change')).toEqual([])
    await edit(w, $)
    expect(held(w)).toHaveLength(1)
  })

test('a call another guard refused changed nothing, so it is not logged', KIT, async ($, on) => {
  const w = await app($, on)
  w.tctl.denied = 'Blocked by another guard.'
  const r = await edit(w, $)
  expect(r.deny).toBe('Blocked by another guard.')
  expect(held(w)).toEqual([])
  expect(w.counts.head).toBe(0)
  w.tctl.denied = undefined
  await edit(w, $)
  expect(held(w)).toHaveLength(1)
})

test('a linked worktree under .claude is a checkout of its own, judged under its own branch', KIT, async ($, on) => {
  const w = await app($, on)
  const tree = `${APP}/.claude/worktrees/14-labels`
  w.trees[tree] = onBranch('14-labels', [14], { gitdir: `${APP}/.git/worktrees/14-labels` })
  await edit(w, $, `${tree}/src/labels.ts`)
  expect(held(w)[0]).toMatchObject({ subject: `${APP}@14-labels`, file: 'src/labels.ts' })
})

test('what a tool names as its files: a path, or a list of them, under a key ending in path', () => {
  expect(pathsOf({ file_path: '/w/app/a.ts', content: 'x' })).toEqual(['/w/app/a.ts'])
  expect(pathsOf({ notebook_path: '/w/app/n.ipynb', paths: ['/w/app/b.ts', '/w/app/c.ts'], count: 2 })).toEqual(['/w/app/n.ipynb', '/w/app/b.ts', '/w/app/c.ts'])
  expect(pathsOf({ target: '/w/app/a.ts', pathology: 'x', nested: { path: '/w/app/d.ts' } })).toEqual([])
})

test('a command is judged by the files mod-kit reads its words as writing', KIT, async ($, on) => {
  const w = await app($, on)
  const command = 'cp a.ts src/a.ts && rm src/old.ts'
  w.tctl.writes[command] = { files: [{ word: 'src/a.ts', path: `${APP}/src/a.ts` }], changes: [{ word: 'src/old.ts', path: `${APP}/src/old.ts`, does: 'remove' }], unnamed: [], byGit: [{ word: 'x', path: `${APP}/src/moved.ts`, does: 'write' }] }
  await w.call($, 'Bash', { command })
  expect(held(w)).toHaveLength(1)
  expect(held(w)[0]).toMatchObject({ tool: 'Bash', file: 'src/a.ts', why: 'no-pass' })
  expect(w.counts.status).toBe(0)
})

test('after a git command the tracked changes with no pass are logged from git status, once', KIT, async ($, on) => {
  const w = await app($, on)
  w.trees[APP] = onBranch('12-faster-report', [12], { status: ' M src/a.ts\nR  src/old.ts -> src/new.ts\n' })
  await w.call($, 'Bash', { command: 'git log --oneline' })
  expect(w.counts.status).toBe(0)
  await w.call($, 'Bash', { command: 'git checkout main -- src/a.ts' })
  expect(w.counts.status).toBe(1)
  expect(lines(w, 'unseen-change')).toHaveLength(1)
  expect(lines(w, 'unseen-change')[0]).toMatchObject({ subject: `${APP}@12-faster-report`, tool: 'Bash', why: 'no-pass', count: 2, files: ['src/a.ts', 'src/new.ts'] })
  await w.call($, 'Bash', { command: 'git checkout main -- src/a.ts' })
  expect(w.counts.status).toBe(2)
  expect(lines(w, 'unseen-change')).toHaveLength(1)
  expect(held(w)).toEqual([])
})

test('a program mod-kit reads as run with an argument, and an inline one, is followed by the same reading of git status', KIT, async ($, on) => {
  const w = await app($, on)
  w.trees[APP] = onBranch('12-faster-report', [12], { status: ' M src/generated.ts\n' })
  // The reader asked about the command alone reads the same run as the reader asked about the whole call.
  w.tctl.notKnown = ['python3']
  w.tctl.writes['python3 gen.py src'] = { files: [], changes: [], unnamed: [], runs: [{ script: 'gen.py', args: [{ word: 'src' }] }] }
  w.tctl.writes['python3 - <<EOF'] = { files: [], changes: [], unnamed: [{ what: 'an inline python3 script', words: [], inputs: [] }] }
  await w.call($, 'Bash', { command: 'python3 gen.py src' })
  expect(lines(w, 'unseen-change').map(l => l.files)).toEqual([['src/generated.ts']])
  w.trees[APP] = onBranch('12-faster-report', [12], { status: ' M src/generated.ts\n M src/second.ts\n' })
  await w.call($, 'Bash', { command: 'python3 - <<EOF' })
  expect(lines(w, 'unseen-change').map(l => l.files)).toEqual([['src/generated.ts'], ['src/second.ts']])
})

test('a file already judged as a named write is not logged again from git status, and a claim leaves nothing to log', KIT, async ($, on) => {
  const w = await app($, on)
  w.trees[APP] = onBranch('12-faster-report', [12], { status: ' M src/report.ts\n' })
  await edit(w, $)
  await w.call($, 'Bash', { command: 'git stash' })
  expect(w.counts.status).toBe(1)
  expect(lines(w, 'unseen-change')).toEqual([])
  await claimed($, w)
  w.trees[APP] = onBranch('12-faster-report', [12], { status: ' M src/report.ts\n M src/more.ts\n' })
  await w.call($, 'Bash', { command: 'git stash pop' })
  expect(w.counts.status).toBe(2)
  expect(lines(w, 'unseen-change')).toEqual([])
})

test('a small edit exemption counts the files written under it and logs the crossing of its bar once, and still passes', KIT, async ($, on) => {
  const w = await app($, on)
  expect((await own($, EXEMPT, SMALL)).deny).toBeUndefined()
  for (let i = 1; i <= SMALL_EDIT_TEST_BAR.files; i++) await edit(w, $, `${APP}/src/f${i}.ts`)
  await edit(w, $, `${APP}/src/f1.ts`)
  expect(lines(w, 'exemption-crossed')).toEqual([])
  expect(w.kept('pass:')[0]).toMatchObject({ exempt: { files: ['src/f1.ts', 'src/f2.ts', 'src/f3.ts'], lines: 4 } })
  await edit(w, $, `${APP}/src/f4.ts`)
  expect(lines(w, 'exemption-crossed')).toHaveLength(1)
  expect(lines(w, 'exemption-crossed')[0]).toMatchObject({ subject: `${APP}@12-faster-report`, reason: 'small mechanical edit', files: 4, lines: 5, bar: { files: 3, lines: 30 } })
  await edit(w, $, `${APP}/src/f5.ts`)
  expect(lines(w, 'exemption-crossed')).toHaveLength(1)
  expect(held(w)).toEqual([])
  expect(w.logs).toHaveLength(1)
})

test('a small edit exemption counts changed lines too, and a write of more than its bar crosses it in one file', KIT, async ($, on) => {
  const w = await app($, on)
  await own($, EXEMPT, SMALL)
  await w.call($, 'Write', { file_path: FILE, content: 'x\n'.repeat(SMALL_EDIT_TEST_BAR.lines) })
  expect(lines(w, 'exemption-crossed')).toEqual([])
  await w.call($, 'Write', { file_path: FILE, content: 'x\n' })
  expect(lines(w, 'exemption-crossed')).toHaveLength(1)
  expect(lines(w, 'exemption-crossed')[0]).toMatchObject({ files: 1, lines: SMALL_EDIT_TEST_BAR.lines + 1 })
})

type Sized = { exempt: { files: string[]; lines: number; crossed?: string } }

test('#4186: a small edit exemption goes on counting past its bar, so its pass holds its full size, and the crossing is logged once with the size it had then', KIT, async ($, on) => {
  const w = await app($, on)
  await own($, EXEMPT, SMALL)
  const past = SMALL_EDIT_TEST_BAR.files + 3
  for (let i = 1; i <= past; i++) await edit(w, $, `${APP}/src/f${i}.ts`)
  await w.call($, 'Write', { file_path: `${APP}/src/f1.ts`, content: 'x\n'.repeat(SMALL_EDIT_TEST_BAR.lines + 10) })
  expect(lines(w, 'exemption-crossed')).toHaveLength(1)
  expect(lines(w, 'exemption-crossed')[0]).toMatchObject({ files: SMALL_EDIT_TEST_BAR.files + 1, lines: SMALL_EDIT_TEST_BAR.files + 1, bar: { files: 3, lines: 30 } })
  const kept = w.kept('pass:')[0] as unknown as Sized
  expect(kept.exempt.files).toEqual(Array.from({ length: past }, (_, i) => `src/f${i + 1}.ts`))
  expect(kept.exempt.lines).toBe(past + SMALL_EDIT_TEST_BAR.lines + 10)
  expect(typeof kept.exempt.crossed).toBe('string')
  expect(held(w)).toEqual([])
})

test('#4186: the files one command changed under a small edit exemption are all counted in one write of its pass, and the paths kept stop at their cap', KIT, async ($, on) => {
  const w = await app($, on)
  await own($, EXEMPT, SMALL)
  const status = (n: number) => Array.from({ length: n }, (_, i) => ` M src/s${i}.ts\n`).join('')
  w.trees[APP] = onBranch('12-faster-report', [12], { status: status(7) })
  await w.call($, 'Bash', { command: 'git apply rename.patch' })
  expect(lines(w, 'exemption-crossed')).toHaveLength(1)
  expect(lines(w, 'exemption-crossed')[0]).toMatchObject({ files: 7, lines: 0 })
  expect((w.kept('pass:')[0] as unknown as Sized).exempt.files).toHaveLength(7)
  w.trees[APP] = onBranch('12-faster-report', [12], { status: status(SMALL_EDIT_FILES_KEPT + 50) })
  await w.call($, 'Bash', { command: 'git apply more.patch' })
  expect(lines(w, 'exemption-crossed')).toHaveLength(1)
  expect((w.kept('pass:')[0] as unknown as Sized).exempt.files).toHaveLength(SMALL_EDIT_FILES_KEPT)
  expect(SMALL_EDIT_FILES_KEPT).toBe(200)
})

test('a small edit exemption counts the tracked files a script changed, from git status', KIT, async ($, on) => {
  const w = await app($, on)
  await own($, EXEMPT, SMALL)
  w.trees[APP] = onBranch('12-faster-report', [12], { status: ' M src/a.ts\n M src/b.ts\n M src/c.ts\n M src/d.ts\n' })
  await w.call($, 'Bash', { command: 'git apply rename.patch' })
  expect(lines(w, 'exemption-crossed')).toHaveLength(1)
  expect(lines(w, 'unseen-change')).toEqual([])
})

test('a notes or docs exemption passes only files the guard reads as docs', KIT, async ($, on) => {
  const w = await app($, on)
  expect((await own($, EXEMPT, DOCS)).deny).toBeUndefined()
  await edit(w, $, `${APP}/docs/guide.md`)
  await edit(w, $, `${APP}/README.md`)
  expect(held(w)).toEqual([])
  await edit(w, $)
  expect(held(w)).toHaveLength(1)
  expect(held(w)[0]).toMatchObject({ file: 'src/report.ts', why: 'not-docs' })
  expect(lines(w, 'exemption-crossed')).toEqual([])
})

test('a small edit exemption declared again for the same reason keeps its count, so declaring one again starts no new count', KIT, async ($, on) => {
  const w = await app($, on)
  await own($, EXEMPT, SMALL)
  await edit(w, $, `${APP}/src/f1.ts`)
  await edit(w, $, `${APP}/src/f2.ts`)
  expect((await own($, EXEMPT, { ...SMALL, why: 'two more files of the same rename' })).deny).toBeUndefined()
  await edit(w, $, `${APP}/src/f3.ts`)
  expect(lines(w, 'exemption-crossed')).toEqual([])
  await edit(w, $, `${APP}/src/f4.ts`)
  expect(lines(w, 'exemption-crossed')).toHaveLength(1)
  expect(lines(w, 'exemption-crossed')[0]).toMatchObject({ files: 4 })
})

test('a claim outranks an exemption: a change under both is built under the claim', KIT, async ($, on) => {
  const w = await app($, on)
  await own($, EXEMPT, DOCS)
  await edit(w, $)
  expect(held(w).map(l => l.why)).toEqual(['not-docs'])
  await answered($, w, 'o1')
  expect((await own($, COVER, { offer: 'o1', issues: [12], path: FILE })).deny).toBeUndefined()
  await w.call($, 'Write', { file_path: FILE, content: 'a\n' })
  expect(held(w)).toHaveLength(1)
})

test('the tools of the guard itself are not judged as writes, though each names a path', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  expect((await w.call($, COVER, { offer: 'o1', issues: [13], path: FILE })).deny).toBeUndefined()
  expect(held(w)).toEqual([])
  expect(w.counts.ignore).toBe(0)
  await edit(w, $)
  expect(held(w)).toHaveLength(1)
})

const SIZE = { additions: 10, deletions: 2, changedFiles: 1, files: [{ path: 'src/report.ts', additions: 10, deletions: 2, changeType: 'MODIFIED' }] }
const MERGED = { number: 34, state: 'MERGED', headRefName: '12-faster-report', closingIssuesReferences: [{ number: 12 }], ...SIZE }
/** The watcher's own reads of a pull request: the one after a merge, which asks for no counts. */
const views = (w: TW) => w.counts.gh.filter(a => a[1] === 'pr' && a[2] === 'view' && !a.join(' ').includes('additions'))

test('a merge ends the pass of each issue the pull request closes, and of each its branch names where this session read that branch', KIT, async ($, on) => {
  const w = await app($, on, 'main', [])
  await answered($, w, 'o1')
  expect((await own($, COVER, { offer: 'o1', issues: [12, 13, 14], path: APP })).deny).toBeUndefined()
  w.trees[APP] = onBranch('12-faster-report', [12])
  await edit(w, $)
  w.tctl.prs['34'] = { ...MERGED, closingIssuesReferences: [{ number: 13 }] }
  await w.call($, 'Bash', { command: 'gh pr merge 34 --squash' })
  expect(lines(w, 'pass-ended').map(l => l.subject).sort()).toEqual([`issue:${APP}#12`, `issue:${APP}#13`])
  expect(lines(w, 'merge-seen')[0]).toMatchObject({ pr: 34, branch: '12-faster-report', issues: [13, 12], ended: 2 })
})

test('a pass for issue 12 stops passing once its pull request is seen to merge', KIT, async ($, on) => {
  const w = await app($, on, 'main', [])
  await answered($, w, 'o1')
  expect((await own($, COVER, { offer: 'o1', issues: [12, 13], path: APP })).deny).toBeUndefined()
  w.trees[APP] = onBranch('12-faster-report', [12])
  await edit(w, $)
  expect(held(w)).toEqual([])
  w.tctl.prs['34'] = MERGED
  await w.call($, 'Bash', { command: 'gh pr merge 34 --squash' })
  expect(views(w)).toEqual([['gh', 'pr', 'view', '34', '--repo', 'sam/app', '--json', 'number,state,headRefName,closingIssuesReferences']])
  expect(lines(w, 'pass-ended')).toHaveLength(1)
  expect(lines(w, 'pass-ended')[0]).toMatchObject({ subject: `issue:${APP}#12`, why: 'merged', pr: 34 })
  expect(w.kept('pass:').map(p => [p.subject, (p.ended as { why?: string } | undefined)?.why])).toEqual([[`issue:${APP}#12`, 'merged'], [`issue:${APP}#13`, undefined]])
  await edit(w, $)
  expect(held(w)).toHaveLength(1)
  expect(held(w)[0]).toMatchObject({ subject: `${APP}@12-faster-report`, why: 'pass-ended' })
})

test('a merge ends the claim on the branch that merged, through the merge helper too', KIT, async ($, on) => {
  const w = await app($, on)
  await claimed($, w)
  const command = 'bash merge-when-ready.sh 34 --squash'
  w.tctl.helper[command] = { sub: 'pr', act: 'merge', flags: [], positionals: ['34'], unreadable: false }
  w.tctl.prs['34'] = { ...MERGED, closingIssuesReferences: [] }
  await w.call($, 'Bash', { command })
  expect(lines(w, 'pass-ended').map(l => l.subject)).toEqual([`${APP}@12-faster-report`])
  await edit(w, $)
  expect(held(w)[0]).toMatchObject({ why: 'pass-ended' })
})

test("#4788: a merge sent to a pull request through GitHub's API ends the claim on the branch that merged, and one sent as a GraphQL document, which names no pull request to ask about, ends none and is logged", KIT, async ($, on) => {
  const w = await app($, on)
  await claimed($, w)
  const sent = (why: string): string => {
    const words = API_MERGE_FIXTURES.find(f => f.why === why)?.words ?? []
    w.tctl.pipeline[words.join(' ')] = [{ words: [...words] }]
    return words.join(' ')
  }
  w.tctl.prs['34'] = { ...MERGED, closingIssuesReferences: [] }
  await w.call($, 'Bash', { command: sent('a GraphQL document whose mutation merges a pull request') })
  expect(lines(w, 'pass-ended')).toEqual([])
  expect(lines(w, 'merge-unread').at(-1)).toMatchObject({ why: 'no-pull-named', by: 'graphql' })
  // A call to the same address that sends nothing is no merge to follow.
  const asked = views(w).length
  await w.call($, 'Bash', { command: sent('the same address read, not written') })
  expect(views(w)).toHaveLength(asked)
  await w.call($, 'Bash', { command: sent('the REST merge of a pull request, its repository in the address') })
  expect(views(w).at(-1)).toEqual(['gh', 'pr', 'view', '34', '--repo', 'sam/app', '--json', 'number,state,headRefName,closingIssuesReferences'])
  expect(lines(w, 'pass-ended').map(l => l.subject)).toEqual([`${APP}@12-faster-report`])
})

test('a pull request still open after its merge command is asked about again at a later command, and ends its pass once merged', KIT, async ($, on) => {
  const w = await app($, on)
  await claimed($, w)
  // The claim is of a bigger pick, whose merge is held until its result is recorded.
  expect((await own($, RESULT, { offer: 'o1', path: FILE, label: 'measured', measured: 'the page loads in 0.4 seconds', number: 0.4, basis: 'timed over 20 loads' })).deny).toBeUndefined()
  w.tctl.prs['34'] = { ...MERGED, state: 'OPEN' }
  expect((await w.call($, 'Bash', { command: 'gh pr merge 34 --auto --squash' })).deny).toBeUndefined()
  expect(lines(w, 'pass-ended')).toEqual([])
  expect(lines(w, 'merge-waiting')).toHaveLength(1)
  await w.call($, 'Bash', { command: 'ls' })
  expect(views(w)).toHaveLength(1)
  await edit(w, $)
  expect(held(w)).toEqual([])
  w.tctl.prs['34'] = MERGED
  await w.clock.advance(MERGE_ASK_AGAIN_MS + 1)
  await w.call($, 'Bash', { command: 'ls' })
  expect(views(w)).toHaveLength(2)
  expect(lines(w, 'pass-ended').map(l => l.subject)).toEqual([`${APP}@12-faster-report`])
  await w.clock.advance(MERGE_ASK_AGAIN_MS + 1)
  await w.call($, 'Bash', { command: 'ls' })
  expect(views(w)).toHaveLength(2)
})

test('a merge in another repository, or one gh cannot answer for, ends no pass and says what was not read', KIT, async ($, on) => {
  const w = await app($, on)
  await claimed($, w)
  w.tctl.prs['34'] = MERGED
  await w.call($, 'Bash', { command: 'gh pr merge 34 --repo other/thing --squash' })
  expect(w.counts.gh.filter(a => a[2] === 'view')).toEqual([])
  expect(lines(w, 'merge-unread')).toHaveLength(1)
  expect(lines(w, 'merge-unread')[0]).toMatchObject({ why: 'another-repository' })
  await w.call($, 'Bash', { command: 'gh pr merge 35 --squash' })
  expect(lines(w, 'merge-unread')).toHaveLength(2)
  expect(lines(w, 'merge-unread')[1]).toMatchObject({ why: 'gh-failed' })
  expect(w.logs.filter(l => l.startsWith(`${FAILED}read whether pull request 35 merged`))).toHaveLength(1)
  expect(lines(w, 'pass-ended')).toEqual([])
  await w.call($, 'Bash', { command: 'gh pr merge 34 --repo sam/app --squash' })
  expect(lines(w, 'pass-ended')).toHaveLength(1)
})

const TREE = `${APP}/.claude/worktrees/12-faster-report`
const VIEW_FIELDS = 'number,state,headRefName,closingIssuesReferences'
/** A merge waited on as a build of the guard that kept no repository kept it, put in the next write of what the watcher keeps. */
const keptBefore = (w: TW, entry: Record<string, unknown>) => {
  w.ctl.stateWritten = { key: 'watch', change: v => ({ ...(v as Record<string, unknown>), waiting: [entry] }) }
}
/** Issue 12 covered under the version asked for, which holds no merge, on the default branch. */
const covered = async ($: T$, w: TW) => {
  await answered($, w, 'o1', TWO, 'As asked')
  expect((await own($, COVER, { offer: 'o1', issues: [12], path: APP })).deny).toBeUndefined()
}
/** A checkout taken off the disk, as a worktree is once its branch has merged. */
const removed = (w: TW, root: string) => {
  delete w.trees[root]
  w.tctl.gone = [...(w.tctl.gone ?? []), root]
}
/** Commands after a minute each, so every merge waited on is due at each. */
const later = async (w: TW, $: T$, times: number, command = 'ls') => {
  for (let i = 0; i < times; i++) {
    await w.clock.advance(MERGE_ASK_AGAIN_MS + 1)
    await w.call($, 'Bash', { command })
  }
}
const judgeFailed = (w: TW) => w.logs.filter(l => l.startsWith(`${FAILED}judge`))
/** Issue 12 covered on the default branch, then changed and merged from a worktree on its branch, its pull request still open. */
const mergedInTree = async ($: T$, on: Parameters<typeof treeWorld>[1]) => {
  const w = await app($, on, 'main', [])
  await covered($, w)
  w.trees[TREE] = onBranch('12-faster-report', [12], { gitdir: `${APP}/.git/worktrees/12-faster-report` })
  await edit(w, $, `${TREE}/src/report.ts`)
  w.tctl.prs['34'] = { ...MERGED, state: 'OPEN' }
  const command = 'gh pr merge 34 --auto --squash'
  w.tctl.pipeline[command] = [{ words: command.split(' '), folder: TREE }]
  await w.call($, 'Bash', { command })
  expect(lines(w, 'merge-waiting')).toHaveLength(1)
  return w
}

test('a merge waited on whose folder is then removed is still read after every command, each command is judged, and its merge ends the pass', KIT, async ($, on) => {
  const w = await mergedInTree($, on)
  removed(w, TREE)
  w.tctl.writes['touch src/notes.ts'] = { files: [{ path: `${APP}/src/notes.ts` }], changes: [], unnamed: [] }
  await later(w, $, 3)
  await later(w, $, 3, 'touch src/notes.ts')
  expect(judgeFailed(w)).toEqual([])
  expect(lines(w, 'unjudged')).toEqual([])
  expect(views(w)).toHaveLength(7)
  expect(views(w).slice(1)).toEqual(Array(6).fill(['gh', 'pr', 'view', '34', '--repo', 'sam/app', '--json', VIEW_FIELDS]))
  w.tctl.prs['34'] = MERGED
  await later(w, $, 1)
  expect(lines(w, 'pass-ended').map(l => l.subject)).toEqual([`issue:${APP}#12`])
  expect(lines(w, 'merge-seen')[0]).toMatchObject({ pr: 34, branch: '12-faster-report', issues: [12] })
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
})

test('a merge that cannot be read is said once, in words about that merge, asked again a minute on, and the other merge waited on is still read', KIT, async ($, on) => {
  const w = await app($, on, 'main', [])
  await covered($, w)
  w.trees[APP] = onBranch('12-faster-report', [12])
  await edit(w, $)
  w.tctl.prs['34'] = { ...MERGED, state: 'OPEN' }
  w.tctl.prs['35'] = { ...MERGED, number: 35, state: 'OPEN' }
  await w.call($, 'Bash', { command: 'gh pr merge 35 --auto --squash' })
  await w.call($, 'Bash', { command: 'gh pr merge 34 --auto --squash' })
  expect(lines(w, 'merge-waiting')).toHaveLength(2)
  // An answer that does not read as a pull request, so reading it throws.
  w.tctl.prs['35'] = { number: 35 }
  await later(w, $, 1)
  const asked35 = () => views(w).filter(a => a[3] === '35').length
  expect(asked35()).toBe(2)
  await w.call($, 'Bash', { command: 'ls' })
  expect(asked35()).toBe(2)
  await later(w, $, 4)
  expect(asked35()).toBe(6)
  w.tctl.prs['34'] = MERGED
  await later(w, $, 1)
  expect(lines(w, 'pass-ended').map(l => l.subject)).toEqual([`issue:${APP}#12`])
  expect(judgeFailed(w)).toEqual([])
  expect(lines(w, 'unjudged')).toEqual([])
  const said = w.logs.filter(l => l.startsWith(FAILED))
  expect(said).toHaveLength(1)
  expect(said[0]?.slice(0, 120)).toBe(`${FAILED}read whether pull request 35 merged (gh's answer for pull request 35 does not read as one)`.slice(0, 120))
  expect(lines(w, 'merge-unread').filter(l => l.why === 'read-failed' && l.pr === '35')).toHaveLength(6)
})

test('a merge waited on from before the repository was kept is read with the repository of the checkout this session read there, once its folder is gone', KIT, async ($, on) => {
  const w = await app($, on, 'main', [])
  await covered($, w)
  w.trees[TREE] = onBranch('12-faster-report', [12], { gitdir: `${APP}/.git/worktrees/12-faster-report` })
  keptBefore(w, { root: TREE, args: ['pr', 'view', '34', '--json', VIEW_FIELDS], pr: '34', next: T0, until: T0 + 24 * HOUR })
  await edit(w, $, `${TREE}/src/report.ts`)
  removed(w, TREE)
  w.tctl.prs['34'] = MERGED
  await later(w, $, 1)
  expect(views(w)).toEqual([['gh', 'pr', 'view', '34', '--repo', 'sam/app', '--json', VIEW_FIELDS]])
  expect(lines(w, 'pass-ended').map(l => l.subject)).toEqual([`issue:${APP}#12`])
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
})

test('a merge waited on from before the repository was kept, whose folder is gone and whose repository cannot be found, is dropped with its line once', KIT, async ($, on) => {
  const w = await app($, on)
  const gone = '/w/removed'
  keptBefore(w, { root: gone, args: ['pr', 'view', '--json', VIEW_FIELDS], pr: 'of this branch', next: T0, until: T0 + 24 * HOUR })
  await edit(w, $)
  w.tctl.gone = [gone]
  await later(w, $, 4)
  expect(views(w)).toEqual([])
  expect(judgeFailed(w)).toEqual([])
  expect(lines(w, 'unjudged')).toEqual([])
  expect(lines(w, 'merge-unread').map(l => [l.why, l.pr, l.root])).toEqual([['folder-gone', 'of this branch', gone]])
  const said = w.logs.filter(l => l.startsWith(FAILED))
  expect(said).toHaveLength(1)
  expect(said[0]?.slice(0, 80)).toBe(`${FAILED}read whether pull request of this branch merged`.slice(0, 80))
})

test('a pass on the default branch ends with its session: another session finds none', KIT, async ($, on) => {
  const w = await app($, on, 'main', [])
  await claimed($, w)
  await edit(w, $)
  expect(held(w)).toEqual([])
  w.tctl.session = 's2'
  await edit(w, $)
  expect(held(w)).toHaveLength(1)
  expect(held(w)[0]).toMatchObject({ subject: `${APP}@main`, why: 'no-pass', session: 's2' })
})

test('a claim on a branch naming an issue is found by another session', KIT, async ($, on) => {
  const w = await app($, on)
  await claimed($, w)
  w.tctl.session = 's2'
  await edit(w, $)
  expect(held(w)).toEqual([])
  w.trees[APP] = onBranch('13-export-retry', [13])
  await edit(w, $)
  expect(held(w).map(l => [l.subject, l.session])).toEqual([[`${APP}@13-export-retry`, 's2']])
})

test('a pass in use is marked used again only once it was last marked hours ago', KIT, async ($, on) => {
  const w = await app($, on)
  await claimed($, w)
  const at = w.kept('pass:')[0]?.used
  await w.clock.advance(HOUR)
  await edit(w, $)
  expect(w.kept('pass:')[0]?.used).toBe(at)
  await w.clock.advance(6 * HOUR)
  await edit(w, $)
  expect(w.kept('pass:')[0]?.used).not.toBe(at)
})

for (const [name, breakIt, words] of [
  ['mod-kit cannot find the checkout', (w: TW) => void w.tctl.kitFails.push('workingTree'), 'mod-kit could not read it (workingTree)'],
  ['git cannot say which branch', (w: TW) => void (w.tctl.unreadable.push(APP), (w.trees[APP] = onBranch('13-export-retry', [13]))), 'git could not say which branch'],
  ['git cannot say whether the file is ignored', (w: TW) => void (w.tctl.gitFails = true), 'git could not say whether'],
  ['git cannot say where the checkout keeps its HEAD', (w: TW) => void (w.tctl.headFails.push(`${APP}/.git/HEAD`), (w.tctl.gitFails = true)), 'git could not say where'],
  ['the store cannot be read', (w: TW) => void (w.ctl.getFails = true), 'the store could not be read'],
  ['the stored pass no longer reads as one', (w: TW) => void Object.keys(w.store).filter(k => k.startsWith('pass:')).forEach(k => (w.store[k] = { v: 7 })), 'no longer reads as one'],
] as const)
  test(`R13: when ${name}, the change is logged as not judged and Dan is told, every time, and the call still runs`, KIT, async ($, on) => {
    const w = await app($, on)
    await claimed($, w)
    w.logs.length = 0
    breakIt(w)
    for (const n of [1, 2]) {
      const r = await edit(w, $)
      expect(r).toEqual({ result: 'ran beneath' })
      expect(lines(w, 'unjudged')).toHaveLength(n)
      expect(w.logs.filter(l => l.startsWith(`${FAILED}judge an Edit call it watched`))).toHaveLength(n)
    }
    expect(JSON.stringify(lines(w, 'unjudged')[0])).toContain(words)
    expect(lines(w, 'unjudged')[0]).toMatchObject({ tool: 'Edit', call: 'c1', agent: null })
    expect(held(w)).toEqual([])
  })

test('R13: a command mod-kit cannot read is logged as not judged', KIT, async ($, on) => {
  const w = await app($, on)
  w.tctl.kitFails.push('writes')
  await w.call($, 'Bash', { command: 'echo x > src/a.ts' })
  expect(lines(w, 'unjudged')).toHaveLength(1)
  expect(w.logs.filter(l => l.startsWith(`${FAILED}judge a Bash call it watched`))).toHaveLength(1)
})

// ---- Calls judged at the same moment ----

type Sent = [tool: string, input: object]
const EDIT = (file: string): Sent => ['Edit', { file_path: file, old_string: 'a', new_string: 'b' }]
const BASH = (command: string): Sent => ['Bash', { command }]
// One turn of everything that is ready to run, on the runtime's own timer, which the types a mod is checked against do not declare.
const turn = () => new Promise<void>(done => void (globalThis as unknown as { setTimeout: (f: () => void, ms: number) => unknown }).setTimeout(done, 0))
// Waits on the watcher itself and on no length of time: until git, gh and mod-kit have been asked nothing more, and no line was written, for a run of turns.
const quiet = async (w: TW) => {
  let was = ''
  for (let still = 0, i = 0; still < 20 && i < 5000; i++) {
    await turn()
    const now = JSON.stringify([w.counts, w.events().length])
    still = now === was ? still + 1 : 0
    was = now
  }
}
/**
 * The calls of one message: each has returned before the first is judged. The first one's `nth`
 * read of what the watcher keeps is answered late, with what was kept when it asked, after every
 * call that could run beside it has had its turn.
 */
const together = (nth: number) => async (w: TW, $: T$, calls: Sent[]) => {
  let open = () => {}
  w.ctl.stateLate = { key: 'watch', nth, until: new Promise<void>(r => (open = r)) }
  await Promise.all(calls.map(([tool, input], i) => $.tool.call({ tool, tool_use_id: `c${i}`, ...input } as never)))
  const settled = w.clock.settle()
  await quiet(w)
  // The late read was asked for and is still waiting, or these calls were never judged side by side.
  const asked = w.ctl.stateLate === undefined
  open()
  expect(asked).toBe(true)
  await settled
  await quiet(w)
  await w.clock.settle()
}
/** The same calls, each judged before the next is sent. */
const inTurn = async (w: TW, $: T$, calls: Sent[]) => {
  for (const [tool, input] of calls) await w.call($, tool, input)
}
type Way = readonly [how: string, send: (w: TW, $: T$, calls: Sent[]) => Promise<void>]
/** One after the other, and at the same moment with the first call late at each of these reads of what the watcher keeps. */
const ways = (...lateAt: number[]): Way[] => [['one after the other', inTurn], ...lateAt.map((n): Way => [`at the same moment, the first late at read ${n}`, together(n)])]

for (const [how, send] of ways(1, 2, 3))
  test(`three changes to one branch judged ${how} leave one would have held line, and each file as seen`, KIT, async ($, on) => {
    const w = await app($, on)
    w.trees[APP] = onBranch('12-faster-report', [12], { status: ' M src/a.ts\n M src/b.ts\n M src/c.ts\n' })
    await send(w, $, [EDIT(`${APP}/src/a.ts`), EDIT(`${APP}/src/b.ts`), EDIT(`${APP}/src/c.ts`)])
    expect(held(w).map(l => [l.subject, l.tool, l.file, l.why])).toEqual([[`${APP}@12-faster-report`, 'Edit', 'src/a.ts', 'no-pass']])
    await w.call($, 'Bash', { command: 'git stash' })
    expect(w.counts.status).toBe(1)
    expect(lines(w, 'unseen-change')).toEqual([])
    expect(lines(w, 'unjudged')).toEqual([])
  })

for (const [how, send] of ways(1, 2, 3))
  test(`calls judged ${how} that change files of different checkouts, or with different tools, each log their own line`, KIT, async ($, on) => {
    const w = await app($, on)
    w.trees['/w/site'] = onBranch('13-export-retry', [13], { main: '/w/site' })
    await send(w, $, [EDIT(FILE), EDIT('/w/site/index.html'), ['Write', { file_path: `${APP}/src/new.ts`, content: 'a\n' }]])
    expect(held(w).map(l => [l.subject, l.tool, l.file])).toEqual([
      [`${APP}@12-faster-report`, 'Edit', 'src/report.ts'],
      ['/w/site@13-export-retry', 'Edit', 'index.html'],
      [`${APP}@12-faster-report`, 'Write', 'src/new.ts'],
    ])
  })

for (const [how, send] of ways(1))
  test(`two pull requests found open after merge commands judged ${how} are both asked about again`, KIT, async ($, on) => {
    const w = await app($, on)
    w.tctl.prs['34'] = { ...MERGED, state: 'OPEN' }
    w.tctl.prs['35'] = { ...MERGED, number: 35, state: 'OPEN', headRefName: '13-export-retry' }
    await send(w, $, [BASH('gh pr merge 34 --auto --squash'), BASH('gh pr merge 35 --auto --squash')])
    expect(lines(w, 'merge-waiting').map(l => l.pr)).toEqual(['34', '35'])
    await w.clock.advance(MERGE_ASK_AGAIN_MS + 1)
    await w.call($, 'Bash', { command: 'ls' })
    expect(w.counts.gh.filter(a => a[2] === 'view').map(a => a[3])).toEqual(['34', '35', '34', '35'])
    expect(lines(w, 'unjudged')).toEqual([])
  })

test('a link of the chain that rejects does not stop the one behind it, which runs once it has ended', async () => {
  const ran: string[] = []
  let open = () => {}
  const gate = new Promise<void>(done => (open = done))
  const first = behind(Promise.resolve(), async () => {
    await gate
    ran.push('first')
    throw new Error('lost')
  })
  const second = behind(first, async () => void ran.push('second'))
  await Promise.resolve()
  expect(ran).toEqual([])
  open()
  await second
  expect(ran).toEqual(['first', 'second'])
})

test('a call the watcher could not judge does not stop the calls behind it from being judged', KIT, async ($, on) => {
  const w = await app($, on)
  w.tctl.kitFails.push('writes')
  await Promise.all([BASH('echo x > src/a.ts'), EDIT(FILE)].map(([tool, input], i) => $.tool.call({ tool, tool_use_id: `c${i}`, ...input } as never)))
  await w.clock.settle()
  await quiet(w)
  await w.clock.settle()
  expect(lines(w, 'unjudged').map(l => l.tool)).toEqual(['Bash'])
  expect(held(w).map(l => [l.tool, l.file])).toEqual([['Edit', 'src/report.ts']])
})

// ---- A merge read while the branches this session read cannot be ----

test('a merge read while the branches this session read cannot be read ends the passes the pull request closes, and says the branch was not looked up', KIT, async ($, on) => {
  const w = await app($, on, 'main', [])
  await answered($, w, 'o1')
  expect((await own($, COVER, { offer: 'o1', issues: [12, 13], path: APP })).deny).toBeUndefined()
  w.trees[APP] = onBranch('12-faster-report', [12])
  await edit(w, $)
  w.tctl.prs['34'] = { ...MERGED, closingIssuesReferences: [{ number: 13 }] }
  w.logs.length = 0
  w.ctl.stateUnread = ['subjects']
  await w.call($, 'Bash', { command: 'gh pr merge 34 --squash' })
  expect(lines(w, 'pass-ended').map(l => l.subject)).toEqual([`issue:${APP}#13`])
  expect(lines(w, 'merge-seen')[0]).toMatchObject({ pr: 34, branch: '12-faster-report', issues: [13], ended: 1 })
  expect(lines(w, 'branch-issues-unread')).toHaveLength(1)
  expect(lines(w, 'branch-issues-unread')[0]).toMatchObject({ pr: 34, branch: '12-faster-report' })
  expect(JSON.stringify(lines(w, 'branch-issues-unread')[0])).toContain('the state could not be read')
  expect(w.logs.filter(l => l.startsWith(`${FAILED}read which issues the branch of pull request 34 names (`))).toHaveLength(1)
  expect(w.logs.filter(l => l.startsWith(FAILED))).toHaveLength(1)
  expect(lines(w, 'unjudged')).toEqual([])
})

test('a branch read while one of the guard\'s tools is reading another checkout is still known at its merge, so the pass of each issue it names ends', KIT, async ($, on) => {
  const w = await app($, on, 'main', [])
  await answered($, w, 'o1')
  expect((await own($, COVER, { offer: 'o1', issues: [12, 13], path: APP })).deny).toBeUndefined()
  w.trees['/w/site'] = onBranch('main', [], { main: '/w/site' })
  w.trees[APP] = onBranch('12-faster-report', [12])
  // The tool's read of what the session keeps is answered late, with what was kept when it asked.
  let open = () => {}
  w.ctl.stateLate = { key: 'subjects', nth: 1, until: new Promise<void>(done => (open = done)) }
  const exempting = own($, EXEMPT, { ...SMALL, path: '/w/site/index.html' })
  await quiet(w)
  const asked = w.ctl.stateLate === undefined
  await $.tool.call({ tool: 'Edit', tool_use_id: 'e1', file_path: FILE, old_string: 'a', new_string: 'b' } as never)
  const settled = w.clock.settle()
  await quiet(w)
  open()
  expect(asked).toBe(true)
  expect((await exempting).deny).toBeUndefined()
  await settled
  await quiet(w)
  w.tctl.prs['34'] = { ...MERGED, closingIssuesReferences: [{ number: 13 }] }
  await w.call($, 'Bash', { command: 'gh pr merge 34 --squash' })
  expect(lines(w, 'pass-ended').map(l => l.subject).sort()).toEqual([`issue:${APP}#12`, `issue:${APP}#13`])
  expect(lines(w, 'unjudged')).toEqual([])
})

test('a branch whose subject could not be kept at the first try, because a tool kept another checkout\'s meanwhile, is kept at the next, and the other checkout is still kept', KIT, async ($, on) => {
  const w = await app($, on, 'main', [])
  await answered($, w, 'o1')
  expect((await own($, COVER, { offer: 'o1', issues: [12, 13], path: APP })).deny).toBeUndefined()
  w.trees['/w/site'] = onBranch('main', [], { main: '/w/site' })
  w.trees[APP] = onBranch('12-faster-report', [12])
  // The read the branch's subject is kept from is answered late, with what was kept when it asked.
  let open = () => {}
  w.ctl.stateLate = { key: 'subjects', nth: 2, until: new Promise<void>(done => (open = done)) }
  await $.tool.call({ tool: 'Edit', tool_use_id: 'e1', file_path: FILE, old_string: 'a', new_string: 'b' } as never)
  const settled = w.clock.settle()
  await quiet(w)
  const asked = w.ctl.stateLate === undefined
  const exempted = await own($, EXEMPT, { ...SMALL, path: '/w/site/index.html' })
  open()
  await settled
  await quiet(w)
  expect(asked).toBe(true)
  expect(exempted.deny).toBeUndefined()
  // The other checkout's subject is still kept, so its next change writes nothing: a write would take this.
  const unwritten = { key: 'subjects', change: (value: unknown) => value }
  w.ctl.stateWritten = unwritten
  await w.call($, 'Edit', { file_path: '/w/site/index.html', old_string: 'a', new_string: 'b' })
  expect(w.ctl.stateWritten).toBe(unwritten)
  w.ctl.stateWritten = undefined
  w.tctl.prs['34'] = { ...MERGED, closingIssuesReferences: [{ number: 13 }] }
  await w.call($, 'Bash', { command: 'gh pr merge 34 --squash' })
  expect(lines(w, 'pass-ended').map(l => l.subject).sort()).toEqual([`issue:${APP}#12`, `issue:${APP}#13`])
  expect(lines(w, 'unjudged')).toEqual([])
})

test('a merge of a branch this session read no checkout on ends what the pull request closes, with no line about a branch not looked up', KIT, async ($, on) => {
  const w = await app($, on, 'main', [])
  await answered($, w, 'o1')
  expect((await own($, COVER, { offer: 'o1', issues: [12, 13], path: APP })).deny).toBeUndefined()
  w.tctl.prs['34'] = { ...MERGED, closingIssuesReferences: [{ number: 13 }] }
  w.logs.length = 0
  await w.call($, 'Bash', { command: 'gh pr merge 34 --squash' })
  expect(lines(w, 'pass-ended').map(l => l.subject)).toEqual([`issue:${APP}#13`])
  expect(lines(w, 'branch-issues-unread')).toEqual([])
  expect(w.logs).toEqual([])
})

test("a merge run in another folder than the session's is read in that folder's checkout, and the passes of its pull request are ended", KIT, async ($, on) => {
  const w = treeWorld($, on, REFUSAL_OFF)
  const OTHER = '/w/billing'
  w.trees[APP] = onBranch('main')
  w.trees[OTHER] = onBranch('12-faster-report', [12], { main: OTHER, remote: 'git@github.com:sam/billing.git' })
  await start($, w)
  w.logs.length = 0
  await answered($, w, 'o1')
  expect((await own($, CLAIM, { offer: 'o1', path: `${OTHER}/src/report.ts` })).deny).toBeUndefined()
  w.tctl.prs['34'] = { ...MERGED, closingIssuesReferences: [] }
  const there = `( cd ${OTHER} && exec gh pr merge 34 --squash --repo sam/billing )`
  w.tctl.pipeline[there] = [{ words: ['gh', 'pr', 'merge', '34', '--squash', '--repo', 'sam/billing'], folder: OTHER }]
  await w.call($, 'Bash', { command: there })
  expect(lines(w, 'merge-unread')).toEqual([])
  expect(lines(w, 'merge-seen')).toMatchObject([{ pr: 34, branch: '12-faster-report', ended: 1 }])
  expect(w.kept('pass:')[0]).toMatchObject({ ended: { why: 'merged', pr: 34 } })
})

// ---- A merge, and the reading of git status after it ----

// What mod-kit's readers answer for a merge, trimmed to what the watcher reads of it. The real
// readers are held to these answers by tests/test-bigger-is-better-unseen.sh.
const BILLING = '/w/billing'
const HELPER = '~/.claude/hooks/lib/merge-when-ready.sh'
const GH_RUN = { what: 'a program the write reader does not know', script: 'gh', tool: true, unknown: true }
const HELPER_RUN = { what: 'a bash script file', script: HELPER }
const OVER_THE_BAR = ' M src/a.ts\n M src/b.ts\n M src/c.ts\n M src/d.ts\n'
/** The lines a reading under an exemption and a merge leave, in the order they were written. */
const crossedAndEnded = (w: TW) => w.events().flatMap(l => (l.kind === 'exemption-crossed' || l.kind === 'pass-ended' ? [[l.kind, l.subject]] : []))

for (const [form, merge, run] of [
  ['gh itself', ['gh', 'pr', 'merge', '34', '--squash'], GH_RUN],
  ['the merge helper', ['bash', HELPER, '34', '--repo', 'sam/billing', '--squash', '--delete-branch'], HELPER_RUN],
] as const)
  test(`a merge run in another checkout by ${form} is followed by a reading of git status there and in the session's checkout, each judged against its own checkout's pass, and only then is the merged pass ended`, KIT, async ($, on) => {
    const w = treeWorld($, on, REFUSAL_OFF)
    w.trees[APP] = onBranch('main', [], { status: ' M src/local.ts\n' })
    w.trees[BILLING] = onBranch('12-faster-report', [12], { main: BILLING, remote: 'git@github.com:sam/billing.git', status: OVER_THE_BAR })
    w.tctl.notKnown = ['(', 'gh', 'bash']
    await start($, w)
    w.logs.length = 0
    expect((await own($, EXEMPT, { ...SMALL, path: `${BILLING}/src/report.ts` })).deny).toBeUndefined()
    w.tctl.prs['34'] = { ...MERGED, closingIssuesReferences: [] }
    const command = `( cd ${BILLING} && ${merge.join(' ')} )`
    w.tctl.writes[command] = { files: [], changes: [], unnamed: [], runs: [run] }
    w.tctl.pipeline[command] = [{ words: ['('], folder: APP }, { words: ['cd', BILLING], folder: APP }, { words: [...merge], folder: BILLING }, { words: [')'], folder: BILLING }]
    if (merge[0] === 'bash') w.tctl.helper[merge.join(' ')] = { sub: 'pr', act: 'merge', flags: [], positionals: ['34'], named: 'sam/billing', unreadable: false }
    await w.call($, 'Bash', { command })
    expect(w.counts.status).toBe(2)
    expect(lines(w, 'merge-unread')).toEqual([])
    // The session's own checkout has no pass, so what was found there is logged against it. The
    // billing checkout's files are under its exemption, so none of them is logged as unseen.
    expect(lines(w, 'unseen-change').map(l => [l.subject, l.why, l.files])).toEqual([[`${APP}@main`, 'no-pass', ['src/local.ts']]])
    // Only a reading in the billing checkout counts its files under the exemption made there, and
    // only one made ahead of the merge finds that exemption still passing.
    expect(crossedAndEnded(w)).toEqual([
      ['exemption-crossed', `${BILLING}@12-faster-report`],
      ['pass-ended', `${BILLING}@12-faster-report`],
    ])
    expect(lines(w, 'merge-seen')).toMatchObject([{ pr: 34, branch: '12-faster-report', ended: 1 }])
  })

test("what git status lists after a merge in the session's own checkout is judged against the pass that merge then ends, never as a change made after it", KIT, async ($, on) => {
  const w = await app($, on)
  expect((await own($, EXEMPT, SMALL)).deny).toBeUndefined()
  w.trees[APP] = onBranch('12-faster-report', [12], { status: OVER_THE_BAR })
  w.tctl.notKnown = ['gh']
  const command = 'gh pr merge 34 --squash'
  w.tctl.writes[command] = { files: [], changes: [], unnamed: [], runs: [GH_RUN] }
  w.tctl.prs['34'] = { ...MERGED, closingIssuesReferences: [] }
  await w.call($, 'Bash', { command })
  expect(w.counts.status).toBe(1)
  expect(lines(w, 'unseen-change')).toEqual([])
  expect(crossedAndEnded(w)).toEqual([
    ['exemption-crossed', `${APP}@12-faster-report`],
    ['pass-ended', `${APP}@12-faster-report`],
  ])
})

// ---- A Claude Code older than the store's versions ----

const TOO_OLD =
  'The bigger is better guard cannot judge changes in this session: this Claude Code is 2.1.328, too old for it, and the guard needs 2.1.333 or newer. No claim, cover or exemption is kept, and nothing is held. This is said once a session; the error is kept in ~/.claude-bigger-is-better/errors.jsonl.'
const TOLD_BEFORE = 'The bigger is better guard recorded nothing: this Claude Code is too old for it, as its earlier line in this session says.'
const tooOld = (w: TW) => w.logs.filter(l => l.includes('too old for it'))
const onRelease = async ($: T$, on: Parameters<typeof treeWorld>[1], release: string | null) => {
  const w = await app($, on)
  w.ctl.release = release
  return w
}

test('on a Claude Code older than the store versions, the first watched change says once that the guard cannot judge changes and names the release it needs, and each change after it is logged as not judged and said to nobody', KIT, async ($, on) => {
  const w = await onRelease($, on, OLD_RELEASE)
  const asked = w.counts.storeGets
  for (const n of [1, 2, 3]) {
    expect(await edit(w, $, `${APP}/src/f${n}.ts`)).toEqual({ result: 'ran beneath' })
    expect(w.logs).toEqual([TOO_OLD])
    expect(lines(w, 'unjudged')).toHaveLength(n)
  }
  const command = 'echo x > src/a.ts'
  w.tctl.writes[command] = { files: [{ word: 'src/a.ts', path: `${APP}/src/a.ts` }], changes: [], unnamed: [] }
  await w.call($, 'Bash', { command })
  await w.call($, 'Write', { file_path: `${APP}/src/new.ts`, content: 'a\n' })
  expect(w.logs).toEqual([TOO_OLD])
  expect(TOO_OLD).toContain(`needs ${STORE_VERSIONS_SINCE} or newer`)
  expect(lines(w, 'unjudged').map(l => l.tool)).toEqual(['Edit', 'Edit', 'Edit', 'Bash', 'Write'])
  for (const l of lines(w, 'unjudged')) expect(String(l.error)).toContain(`this Claude Code is ${OLD_RELEASE}, older than the ${STORE_VERSIONS_SINCE} the guard needs`)
  expect(lines(w, 'too-old')).toHaveLength(1)
  expect(lines(w, 'too-old')[0]).toMatchObject({ running: OLD_RELEASE, needs: STORE_VERSIONS_SINCE })
  expect(w.errors()).toHaveLength(1)
  expect(w.errors()[0]).toMatchObject({ doing: 'judge changes on this Claude Code' })
  expect(held(w)).toEqual([])
  expect(w.counts.storeGets).toBe(asked)
  expect(w.counts.atVersion).toBe(0)
})

test('a new session on the same old Claude Code is told once again, and the first session is not told again after it', KIT, async ($, on) => {
  const w = await onRelease($, on, OLD_RELEASE)
  await edit(w, $)
  await edit(w, $)
  expect(tooOld(w)).toHaveLength(1)
  w.tctl.session = 's2'
  await edit(w, $)
  await edit(w, $)
  expect(tooOld(w)).toHaveLength(2)
  expect(lines(w, 'too-old').map(l => l.session)).toEqual(['s1', 's2'])
  expect(w.errors()).toHaveLength(2)
  // This world's sessions run with the refusal switched off, and the second one, which no start
  // was heard for, is told so at its first change.
  expect(w.logs.filter(l => !l.includes('is switched off for this session'))).toHaveLength(2)
  expect(w.logs.filter(l => l.includes('is switched off for this session'))).toHaveLength(1)
})

for (const [release, isOld] of [
  ['2.1.332', true],
  ['2.1.99', true],
  ['2.0.999', true],
  ['1.9.999', true],
  ['2.1.333', false],
  ['2.1.1000', false],
  ['2.2.0', false],
  ['3.0.1', false],
  ['2.1.333-beta.2', false],
] as const)
  test(`Claude Code ${release} is ${isOld ? 'too old for the guard, and is told so' : 'new enough, so its change is judged and nothing is said'}`, KIT, async ($, on) => {
    const w = await onRelease($, on, release)
    await edit(w, $)
    expect(tooOld(w)).toHaveLength(isOld ? 1 : 0)
    expect(lines(w, 'too-old')).toHaveLength(isOld ? 1 : 0)
    expect(lines(w, 'unjudged')).toHaveLength(isOld ? 1 : 0)
    expect(held(w)).toHaveLength(isOld ? 0 : 1)
    expect(w.logs).toHaveLength(isOld ? 1 : 0)
    if (isOld) expect(w.logs[0]).toContain(`this Claude Code is ${release}, too old for it`)
  })

for (const [name, release] of [
  ['that has them', '2.1.335'],
  ['that cannot say which release it is', null],
  ['whose release does not read as one', 'next'],
] as const)
  test(`a store that gives no version on a Claude Code ${name} is the guard's own failure, said every time and never as a Claude Code too old`, KIT, async ($, on) => {
    const w = await onRelease($, on, release)
    w.tctl.noVersions = true
    for (const n of [1, 2, 3]) {
      await edit(w, $)
      expect(w.logs.filter(l => l.startsWith(`${FAILED}judge an Edit call it watched`))).toHaveLength(n)
      expect(lines(w, 'unjudged')).toHaveLength(n)
      expect(w.errors()).toHaveLength(n)
    }
    expect(w.logs[0]).toContain('no version')
    expect(tooOld(w)).toEqual([])
    expect(lines(w, 'too-old')).toEqual([])
  })

test('on a Claude Code too old for the guard, a failure of another cause is still said every time, beside the one line about the release', KIT, async ($, on) => {
  const w = await onRelease($, on, OLD_RELEASE)
  await edit(w, $)
  expect(w.logs).toEqual([TOO_OLD])
  w.tctl.gitFails = true
  for (const n of [1, 2]) {
    await edit(w, $, `${APP}/src/g${n}.ts`)
    expect(w.logs.filter(l => l.startsWith(`${FAILED}judge an Edit call it watched (git could not say whether`))).toHaveLength(n)
    expect(lines(w, 'unjudged').filter(l => String(l.error).includes('git could not say whether'))).toHaveLength(n)
  }
  w.tctl.gitFails = false
  await edit(w, $, `${APP}/src/h.ts`)
  expect(w.logs).toHaveLength(3)
  expect(tooOld(w)).toHaveLength(1)
  expect(w.errors()).toHaveLength(3)
})

test('on a Claude Code too old for the guard, a merge the watcher sees says nothing more once the session was told', KIT, async ($, on) => {
  const w = await onRelease($, on, OLD_RELEASE)
  await edit(w, $)
  expect(w.logs).toEqual([TOO_OLD])
  w.tctl.prs['34'] = MERGED
  await w.call($, 'Bash', { command: 'gh pr merge 34 --squash' })
  expect(lines(w, 'merge-seen')).toHaveLength(1)
  expect(lines(w, 'merge-seen')[0]).toMatchObject({ pr: 34, ended: 0 })
  expect(w.logs).toEqual([TOO_OLD])
  expect(w.errors()).toHaveLength(1)
})

test('two failures at the same moment on a Claude Code too old tell Dan one line between them', KIT, async ($, on) => {
  const w = await onRelease($, on, OLD_RELEASE)
  // The tool's read of whether this session was told is answered late, with what was kept when it asked.
  let open = () => {}
  w.ctl.stateLate = { key: 'tooOldTold', nth: 1, until: new Promise<void>(done => (open = done)) }
  const exempting = own($, EXEMPT, SMALL)
  await quiet(w)
  const asked = w.ctl.stateLate === undefined
  await edit(w, $)
  expect(w.logs).toEqual([TOO_OLD])
  open()
  expect(asked).toBe(true)
  expect((await exempting).deny).toBe(TOLD_BEFORE)
  expect(w.logs).toEqual([TOO_OLD])
  expect(w.errors()).toHaveLength(1)
  expect(lines(w, 'too-old')).toHaveLength(1)
})

test('where the session cannot read whether it was told, a Claude Code too old is said again and never left unsaid', KIT, async ($, on) => {
  const w = await onRelease($, on, OLD_RELEASE)
  w.ctl.stateUnread = ['tooOldTold']
  await edit(w, $)
  await edit(w, $)
  expect(tooOld(w)).toHaveLength(2)
  expect(lines(w, 'unjudged')).toHaveLength(2)
})

// ---- A program the engine cannot start, and one step failing among others ----

const GH_AT = '/opt/homebrew/bin/gh'
const GIT_AT = '/usr/bin/git'
/** Issue 12 covered on the default branch, then the app checked out on its branch with a change made under the cover. */
const onIssue12 = async ($: T$, on: Parameters<typeof treeWorld>[1]) => {
  const w = await app($, on, 'main', [])
  await covered($, w)
  w.trees[APP] = onBranch('12-faster-report', [12])
  await edit(w, $)
  return w
}

test("gh found where the Bash tool finds it: a merge read where the engine cannot start gh is read with the gh the session's shell finds, kept for the session", KIT, async ($, on) => {
  const w = await onIssue12($, on)
  w.tctl.notOnPath = ['gh']
  w.tctl.bashFinds = { gh: GH_AT }
  w.tctl.prs['34'] = MERGED
  await w.call($, 'Bash', { command: 'gh pr merge 34 --squash' })
  expect(lines(w, 'pass-ended').map(l => l.subject)).toEqual([`issue:${APP}#12`])
  expect(w.counts.found).toEqual(['gh'])
  w.tctl.prs['35'] = { ...MERGED, number: 35 }
  await w.call($, 'Bash', { command: 'gh pr merge 35 --squash' })
  expect(lines(w, 'merge-seen')).toHaveLength(2)
  expect(w.counts.found).toEqual(['gh'])
  expect(w.counts.byPath.length).toBeGreaterThanOrEqual(2)
  expect([...new Set(w.counts.byPath)]).toEqual([GH_AT])
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
  expect(lines(w, 'unjudged')).toEqual([])
})

test("R27: git the engine cannot start is started where the Bash tool's shell finds it, so the call is judged whole", KIT, async ($, on) => {
  const w = await onIssue12($, on)
  w.tctl.notOnPath = ['git']
  w.tctl.bashFinds = { git: GIT_AT }
  await edit(w, $, `${APP}/src/other.ts`)
  expect(lines(w, 'unjudged')).toEqual([])
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
  expect(w.counts.found).toEqual(['git'])
  expect(held(w)).toEqual([])
})

test("R26: gh that neither the engine nor the Bash tool's shell can start is logged and said as the guard's own, naming both, and the call is still judged", KIT, async ($, on) => {
  const w = await onIssue12($, on)
  w.tctl.notOnPath = ['gh']
  w.tctl.prs['34'] = MERGED
  const command = 'touch src/notes.ts && gh pr merge 34 --squash'
  w.tctl.writes[command] = { files: [{ path: `${APP}/src/notes.ts` }], changes: [], unnamed: [] }
  w.tctl.pipeline[command] = [{ words: ['touch', 'src/notes.ts'], folder: APP }, { words: ['gh', 'pr', 'merge', '34', '--squash'], folder: APP }]
  await w.call($, 'Bash', { command })
  expect(lines(w, 'unjudged')).toEqual([])
  expect(w.logs.filter(l => l.startsWith(`${FAILED}judge`))).toEqual([])
  expect(lines(w, 'merge-unread').map(l => l.why)).toEqual(['read-failed'])
  // The results feature asks gh about the same merge and says its own failure; the watcher says one.
  const said = w.logs.filter(l => l.startsWith(`${FAILED}read whether pull request 34 merged`))
  expect(said).toHaveLength(1)
  expect(said[0]).toContain(`${FAILED}read whether pull request 34 merged (gh could not be started`)
  expect(said[0]).toContain("the Bash tool's shell was asked where it is: its shell does not find it either")
  // The call's own change was judged: it is under the cover, so nothing would have been held.
  expect(held(w)).toEqual([])
  expect(lines(w, 'merge-waiting')).toHaveLength(1)
})

test('R28: a reading of one checkout that fails ends neither the reading of the others nor a merge in the same call', KIT, async ($, on) => {
  const w = await onIssue12($, on)
  w.trees[APP] = onBranch('12-faster-report', [12], { status: ' M src/a.ts\n' })
  w.trees[BILLING] = { ...onBranch('7-other-job', [7], { status: ' M lib/x.ts\n' }), main: BILLING }
  w.tctl.statusFailsIn = [APP]
  w.tctl.notKnown = ['make']
  w.tctl.prs['34'] = MERGED
  const command = `make && cd ${BILLING} && make && cd ${APP} && gh pr merge 34 --squash`
  w.tctl.pipeline[command] = [
    { words: ['make'], folder: APP },
    { words: ['cd', BILLING], folder: APP },
    { words: ['make'], folder: BILLING },
    { words: ['cd', APP], folder: BILLING },
    { words: ['gh', 'pr', 'merge', '34', '--squash'], folder: APP },
  ]
  await w.call($, 'Bash', { command })
  expect(w.reads.status.map(a => a[3])).toEqual([APP, BILLING])
  expect(lines(w, 'unseen-change').map(l => [l.subject, l.files])).toEqual([[`${BILLING}@7-other-job`, ['lib/x.ts']]])
  expect(lines(w, 'pass-ended').map(l => l.subject)).toEqual([`issue:${APP}#12`])
  expect(lines(w, 'unjudged')).toHaveLength(1)
  expect(lines(w, 'unjudged')[0]).toMatchObject({ tool: 'Bash', call: 'c1', root: APP })
  const said = w.logs.filter(l => l.startsWith(FAILED))
  expect(said).toHaveLength(1)
  expect(said[0]).toContain(`${FAILED}judge a Bash call it watched in ${APP} (git could not read the status of ${APP}: fatal: index file corrupt)`)
})

test('R28: a checkout whose branch cannot be read ends neither the reading of the others nor a merge in the same call', KIT, async ($, on) => {
  const w = await onIssue12($, on)
  w.trees[APP] = onBranch('12-faster-report', [12], { status: ' M src/a.ts\n' })
  w.trees[BILLING] = { ...onBranch('7-other-job', [7], { status: ' M lib/x.ts\n' }), main: BILLING }
  w.tctl.unreadable.push(BILLING)
  w.tctl.notKnown = ['make']
  w.tctl.prs['34'] = MERGED
  const command = `make && cd ${BILLING} && make && cd ${APP} && gh pr merge 34 --squash`
  w.tctl.pipeline[command] = [
    { words: ['make'], folder: APP },
    { words: ['cd', BILLING], folder: APP },
    { words: ['make'], folder: BILLING },
    { words: ['cd', APP], folder: BILLING },
    { words: ['gh', 'pr', 'merge', '34', '--squash'], folder: APP },
  ]
  await w.call($, 'Bash', { command })
  expect(w.reads.status.map(a => a[3])).toEqual([APP])
  expect(lines(w, 'pass-ended').map(l => l.subject)).toEqual([`issue:${APP}#12`])
  expect(lines(w, 'unjudged')).toMatchObject([{ tool: 'Bash', call: 'c1', root: BILLING }])
  const said = w.logs.filter(l => l.startsWith(FAILED))
  expect(said).toHaveLength(1)
  expect(said[0]).toContain(`${FAILED}judge a Bash call it watched in ${BILLING} (git could not say which branch ${BILLING} is on`)
})

test("where gh was found is kept for its session only: a later session asks the Bash tool's shell again and starts the gh it finds then", KIT, async ($, on) => {
  const w = await onIssue12($, on)
  w.tctl.notOnPath = ['gh']
  w.tctl.bashFinds = { gh: GH_AT }
  w.tctl.prs['34'] = MERGED
  await w.call($, 'Bash', { command: 'gh pr merge 34 --squash' })
  expect(w.counts.found).toEqual(['gh'])
  w.tctl.session = 's2'
  await start($, w)
  const found = w.counts.found.length
  w.tctl.bashFinds = { gh: '/usr/local/bin/gh' }
  w.tctl.prs['35'] = { ...MERGED, number: 35 }
  await w.call($, 'Bash', { command: 'gh pr merge 35 --squash' })
  expect(w.counts.found.slice(found)).toEqual(['gh'])
  expect(w.counts.byPath.at(-1)).toBe('/usr/local/bin/gh')
  expect(lines(w, 'merge-seen')).toHaveLength(2)
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
})

test("where what was found of gh cannot be read from the session's state, gh is still looked for and run, and the failure to keep it is said", KIT, async ($, on) => {
  const w = await onIssue12($, on)
  w.tctl.notOnPath = ['gh']
  w.tctl.bashFinds = { gh: GH_AT }
  w.ctl.stateUnread = ['programsFound']
  w.tctl.prs['34'] = MERGED
  await w.call($, 'Bash', { command: 'gh pr merge 34 --squash' })
  expect(lines(w, 'pass-ended').map(l => l.subject)).toEqual([`issue:${APP}#12`])
  expect([...new Set(w.counts.byPath)]).toEqual([GH_AT])
  const said = w.logs.filter(l => l.startsWith(FAILED))
  expect(said.length).toBeGreaterThan(0)
  expect(said.filter(l => !l.startsWith(`${FAILED}keep where it found gh (the state could not be read), so the Bash tool's shell is asked where gh is again the next time`))).toEqual([])
})

test("where what was found of git cannot be read from the session's state, a checkout's status is still read, and the failure to keep it is said each time the shell is asked where git is, the status reading included", KIT, async ($, on) => {
  const w = await onIssue12($, on)
  w.trees[APP] = onBranch('12-faster-report', [12], { status: ' M src/a.ts\n' })
  w.tctl.notOnPath = ['git']
  w.tctl.bashFinds = { git: GIT_AT }
  w.ctl.stateUnread = ['programsFound']
  w.tctl.notKnown = ['make']
  await w.call($, 'Bash', { command: 'make' })
  expect(w.reads.status.map(a => a[3])).toEqual([APP])
  const asked = w.counts.found.filter(p => p === 'git').length
  expect(asked).toBeGreaterThan(0)
  const said = w.logs.filter(l => l.startsWith(FAILED))
  expect(said.filter(l => !l.startsWith(`${FAILED}keep where it found git (the state could not be read), so the Bash tool's shell is asked where git is again the next time`))).toEqual([])
  expect(said).toHaveLength(asked)
})

test("a command run in a folder mod-kit cannot follow is never read as run in the session's folder: no checkout is read for it, and it is logged and said as not judged", KIT, async ($, on) => {
  const w = await onIssue12($, on)
  w.trees[APP] = onBranch('12-faster-report', [12], { status: ' M src/a.ts\n' })
  w.tctl.notKnown = ['make']
  const command = 'cd "$WHERE" && make'
  w.tctl.pipeline[command] = [
    { words: ['cd', '$WHERE'], folder: APP },
    { words: ['make'], folder: null },
  ]
  await w.call($, 'Bash', { command })
  expect(w.reads.status).toEqual([])
  expect(lines(w, 'unjudged')).toMatchObject([{ tool: 'Bash', call: 'c1', why: 'unfollowed-folder', commands: 1 }])
  const said = w.logs.filter(l => l.startsWith(FAILED))
  expect(said).toHaveLength(1)
  expect(said[0]).toContain(`${FAILED}judge 1 command of a Bash call it watched (mod-kit could not follow the folder it ran in), so what it changed is not known, and nothing was held`)
})

test('a merge whose folder mod-kit cannot follow is logged as unread and never read in the folder the session is in', KIT, async ($, on) => {
  const w = await onIssue12($, on)
  w.tctl.prs['34'] = MERGED
  const command = 'cd "$(pick)" && gh pr merge 34 --squash'
  w.tctl.pipeline[command] = [{ words: ['cd', '$(pick)'], folder: APP }, { words: ['gh', 'pr', 'merge', '34', '--squash'], folder: null }]
  await w.call($, 'Bash', { command })
  expect(views(w)).toEqual([])
  expect(lines(w, 'pass-ended')).toEqual([])
  expect(lines(w, 'merge-unread')).toMatchObject([{ why: 'unfollowed-folder', pr: '34' }])
  expect(lines(w, 'unjudged')).toEqual([])
})

// ---- The end of a turn and of a session ----

type Ends = { session: { end: (e: never) => Promise<unknown> }; turn: { complete: (e: never) => Promise<unknown> } }
const sessionEnd = ($: T$, reason = 'other') => ($ as unknown as Ends).session.end({ reason, sessionId: 's1', resume: { id: 's1' } } as never)
const turnEnd = ($: T$, extra: object = {}) => ($ as unknown as Ends).turn.complete({ reason: 'answer', answer: 'done', durationMs: 5, isAborted: false, turnId: 't1', ...extra } as never)
// A session with nobody at the prompt, or with somebody there.
const appAt = async ($: T$, on: Parameters<typeof treeWorld>[1], isInteractive: boolean) => {
  const w = treeWorld($, on, REFUSAL_OFF)
  w.trees[APP] = onBranch('12-faster-report', [12])
  on('session.end', ($e, e) => ({ sessionId: (e as { sessionId: string }).sessionId }) as never)
  on('turn.complete', () => ({ text: 'done' }) as never)
  await start($, w, isInteractive)
  w.logs.length = 0
  return w
}
// A call that has returned and is not judged: the timer behind it has not fired.
const unsettled = async ($: T$, id = 'c1', file = FILE) => (await $.tool.call({ tool: 'Edit', tool_use_id: id, file_path: file, old_string: 'a', new_string: 'b' } as never)) as R
// The judgment of the next call stops at its first read of what the watcher keeps until `open` is called.
const stuck = (w: TW) => {
  let open = () => {}
  w.ctl.stateLate = { key: 'watch', nth: 1, until: new Promise<void>(r => (open = r)) }
  return () => open()
}
const settledFlag = (p: Promise<unknown>) => {
  const flag = { done: false }
  void p.then(() => (flag.done = true))
  return flag
}
const END_FAILED = `${FAILED}judge an Edit call it watched before the `

for (const [name, isInteractive, end] of [
  ['the end of a session with nobody at the prompt', false, ($: T$) => sessionEnd($)],
  ['the end of a session with somebody at the prompt', true, ($: T$) => sessionEnd($, 'prompt_input_exit')],
  ['the end of a turn with nobody at the prompt', false, ($: T$) => turnEnd($)],
] as const)
  test(`R24: ${name} judges a call not yet judged itself, before the timer behind the call fires, and the timer then judges nothing more`, KIT, async ($, on) => {
    const w = await appAt($, on, isInteractive)
    expect(await unsettled($)).toEqual({ result: 'ran beneath' })
    expect(held(w)).toHaveLength(0)
    await end($)
    expect(held(w)).toHaveLength(1)
    expect(held(w)[0]).toMatchObject({ subject: `${APP}@12-faster-report`, tool: 'Edit', file: 'src/report.ts', why: 'no-pass' })
    expect(w.counts.ignore).toBe(1)
    await w.clock.settle()
    expect(w.counts.ignore).toBe(1)
    expect(held(w)).toHaveLength(1)
    expect(lines(w, 'unjudged')).toEqual([])
    expect(w.logs).toEqual([])
  })

test('R24: every call not yet judged is judged at the end, in the order the calls returned', KIT, async ($, on) => {
  const w = await appAt($, on, false)
  await unsettled($, 'c1', `${APP}/src/one.ts`)
  await $.tool.call({ tool: 'Write', tool_use_id: 'c2', file_path: `${APP}/src/two.ts`, content: 'x' } as never)
  await sessionEnd($)
  expect(held(w).map(l => [l.tool, l.file])).toEqual([
    ['Edit', 'src/one.ts'],
    ['Write', 'src/two.ts'],
  ])
  await w.clock.settle()
  expect(w.counts.ignore).toBe(2)
})

test('a call whose timer fired and whose judgment is under way when the session ends is judged once: the end waits for it and starts no second judgment', KIT, async ($, on) => {
  const w = await appAt($, on, false)
  const open = stuck(w)
  await unsettled($)
  const settled = w.clock.settle()
  await quiet(w)
  // The timer has fired and the judgment is waiting on its read.
  expect(w.ctl.stateLate).toBeUndefined()
  const ended = settledFlag(sessionEnd($))
  await quiet(w)
  expect(ended.done).toBe(false)
  open()
  await settled
  await quiet(w)
  await w.clock.settle()
  expect(ended.done).toBe(true)
  expect(w.counts.ignore).toBe(1)
  expect(held(w)).toHaveLength(1)
  expect(lines(w, 'unjudged')).toEqual([])
})

test('a timer that fires while the end is judging its call starts no second judgment', KIT, async ($, on) => {
  const w = await appAt($, on, false)
  const open = stuck(w)
  await unsettled($)
  const ended = settledFlag(sessionEnd($))
  await quiet(w)
  // The end has started the judgment, which is waiting on its read, and now the timer fires.
  expect(w.ctl.stateLate).toBeUndefined()
  expect(ended.done).toBe(false)
  const settled = w.clock.settle()
  await quiet(w)
  open()
  await settled
  await quiet(w)
  await w.clock.settle()
  expect(ended.done).toBe(true)
  expect(w.counts.ignore).toBe(1)
  expect(held(w)).toHaveLength(1)
})

for (const [name, end, limit, where] of [
  ['a session', ($: T$) => sessionEnd($), SESSION_END_HOLD_MS, 'session'],
  ['a turn with nobody at the prompt', ($: T$) => turnEnd($), TURN_END_HOLD_MS, 'turn'],
] as const)
  test(`R13, R24: the end of ${name} waits no longer than its limit for a judgment, then writes one line naming the call left unjudged and tells Dan`, KIT, async ($, on) => {
    const w = await appAt($, on, false)
    const open = stuck(w)
    await unsettled($, 'c7')
    const ended = settledFlag(end($))
    await quiet(w)
    await w.clock.advance(limit - 1)
    await quiet(w)
    expect(ended.done).toBe(false)
    expect(lines(w, 'unjudged')).toEqual([])
    await w.clock.advance(1)
    await quiet(w)
    expect(ended.done).toBe(true)
    expect(lines(w, 'unjudged')).toMatchObject([{ tool: 'Edit', call: 'c7', agent: null, why: 'end-wait-ran-out', end: where, waited: limit, files: [FILE] }])
    expect(w.logs.filter(l => l.startsWith(`${END_FAILED}${where} ended`))).toHaveLength(1)
    expect(held(w)).toEqual([])
    // The same call is said once: a second end finds it still unjudged and writes no second line.
    const again = settledFlag(sessionEnd($))
    await quiet(w)
    await w.clock.advance(SESSION_END_HOLD_MS)
    await quiet(w)
    expect(again.done).toBe(true)
    expect(lines(w, 'unjudged')).toHaveLength(1)
    // The one program this judgment needed was already running when the wait began, so it keeps
    // its own limit (#5009), and once it answers the judgment finishes and writes its own line.
    open()
    await quiet(w)
    await w.clock.settle()
    expect(held(w)).toHaveLength(1)
    expect(w.counts.ignore).toBe(1)
  })

// ---- A program an end waits on (#5005) ----

const stoppedLine = (where: string, ms: number) => `git was stopped after ${ms} ms, when the wait at the end of the ${where} ran out`
const unstartedLine = (where: string) => `git was not started, since the wait at the end of the ${where} had run out`

for (const [name, end, limit, where] of [
  ['a turn with nobody at the prompt', ($: T$) => turnEnd($), TURN_END_HOLD_MS, 'turn'],
  ['a session', ($: T$) => sessionEnd($), SESSION_END_HOLD_MS, 'session'],
] as const)
  test(`R13, R24: a program the end of ${name} waits on that never returns is stopped when the wait runs out, logged as cut off with how long it ran, and the end settles with it`, KIT, async ($, on) => {
    const w = await appAt($, on, false)
    w.tctl.hangs = argv => argv.includes('check-ignore')
    await unsettled($, 'c7')
    const ended = settledFlag(end($))
    await quiet(w)
    expect(w.hung).toHaveLength(1)
    await w.clock.advance(limit)
    await quiet(w)
    expect(ended.done).toBe(true)
    // The program has ended with the wait, not at its own limit after it: nothing the end started is left running.
    expect(w.hung[0]?.to).toBe((w.hung[0]?.from ?? 0) + limit)
    expect(w.hung.every(h => h.to !== undefined && h.to <= T0 + limit)).toBe(true)
    expect(lines(w, 'program-cut-off')).toMatchObject([{ program: 'git', ms: limit, waiting: `the wait at the end of the ${where}` }])
    expect(lines(w, 'unjudged')).toMatchObject([
      { call: 'c7', why: 'end-wait-ran-out', end: where, waited: limit },
      { call: 'c7', error: expect.stringContaining(stoppedLine(where, limit)) },
    ])
    expect(w.logs.filter(l => l.startsWith(`${FAILED}judge an Edit call it watched (${stoppedLine(where, limit)})`))).toHaveLength(1)
    // Never read as a pass, or as a change judged.
    expect(held(w)).toEqual([])
  })

test('R13, R24: a call the end waited on whose turn came after the wait ran out starts no program, and says so', KIT, async ($, on) => {
  const w = await appAt($, on, false)
  w.tctl.hangs = argv => argv.includes('check-ignore')
  await unsettled($, 'c1', `${APP}/src/one.ts`)
  await unsettled($, 'c2', `${APP}/src/two.ts`)
  const ended = settledFlag(turnEnd($))
  await quiet(w)
  await w.clock.advance(TURN_END_HOLD_MS)
  await quiet(w)
  await w.clock.settle()
  expect(ended.done).toBe(true)
  // c1's program was stopped; c2's was never started.
  expect(w.hung.map(h => h.argv[h.argv.length - 1])).toEqual([`${APP}/src/one.ts`])
  expect(lines(w, 'program-cut-off')).toMatchObject([
    { program: 'git', ms: TURN_END_HOLD_MS, waiting: 'the wait at the end of the turn' },
    { program: 'git', ms: null, waiting: 'the wait at the end of the turn' },
  ])
  expect(lines(w, 'unjudged').filter(l => l.why === undefined)).toMatchObject([
    { call: 'c1', error: expect.stringContaining(stoppedLine('turn', TURN_END_HOLD_MS)) },
    { call: 'c2', error: expect.stringContaining(unstartedLine('turn')) },
  ])
  expect(held(w)).toEqual([])
})

test('a program that ends inside the wait is untouched: its answer judges the call, and nothing is cut off', KIT, async ($, on) => {
  const w = await appAt($, on, false)
  await unsettled($, 'c1')
  await turnEnd($)
  expect(held(w)).toHaveLength(1)
  expect(lines(w, 'program-cut-off')).toEqual([])
  expect(lines(w, 'unjudged')).toEqual([])
  expect(w.logs).toEqual([])
  // Given no more than the wait leaves, and never more than its own limit.
  const ignore = w.limits.filter(l => l.argv.includes('check-ignore'))
  expect(ignore).toHaveLength(1)
  expect(ignore[0]?.timeoutMs).toBeLessThanOrEqual(TURN_END_HOLD_MS)
})

test('a program no end waits on keeps its own limit, and one that never returns is stopped there and logged as any failed read is', KIT, async ($, on) => {
  const w = await appAt($, on, true)
  await unsettled($, 'c1')
  await w.clock.settle()
  expect(w.limits.filter(l => l.argv.includes('check-ignore')).map(l => l.timeoutMs)).toEqual([10_000])
  expect(held(w)).toHaveLength(1)
  w.tctl.hangs = argv => argv.includes('check-ignore')
  await unsettled($, 'c2', `${APP}/src/two.ts`)
  await w.clock.settle()
  await quiet(w)
  expect(w.hung.map(h => h.to)).toEqual([undefined])
  await w.clock.advance(10_000)
  await quiet(w)
  await w.clock.settle()
  expect(w.hung.map(h => [h.limit, (h.to ?? 0) - h.from])).toEqual([[10_000, 10_000]])
  expect(lines(w, 'program-cut-off')).toEqual([])
  expect(lines(w, 'unjudged')).toMatchObject([{ call: 'c2', error: expect.stringContaining('still running after 10000ms') }])
})

test('R24: an end with every call already judged, or with no call at all, waits on nothing and reads nothing', KIT, async ($, on) => {
  const w = await appAt($, on, false)
  const quietEnd = async () => {
    const before = JSON.stringify([w.counts, w.events().length, w.storeAsks])
    for (const end of [turnEnd, sessionEnd]) {
      // Ended with the clock where it was: an end that waited on a timer would still be waiting.
      const ended = settledFlag(end($))
      await quiet(w)
      expect(ended.done).toBe(true)
    }
    expect(JSON.stringify([w.counts, w.events().length, w.storeAsks])).toBe(before)
  }
  await quietEnd()
  await edit(w, $)
  await w.call($, 'Read', { file_path: FILE })
  await quietEnd()
  expect(lines(w, 'unjudged')).toEqual([])
})

for (const [name, isInteractive, extra] of [
  ['where somebody is at the prompt', true, {}],
  ["that is a subagent's", false, { agentId: 'a1' }],
] as const)
  test(`the end of a turn ${name} is not held: the timer judges the call as before`, KIT, async ($, on) => {
    const w = await appAt($, on, isInteractive)
    await unsettled($)
    await turnEnd($, extra)
    expect(held(w)).toHaveLength(0)
    expect(w.counts.ignore).toBe(0)
    await w.clock.settle()
    expect(held(w)).toHaveLength(1)
  })

test('the time a session end may be held is what Claude Code has left for it less what writing the lines takes, never more than the limit and never less than nothing', () => {
  expect(sessionEndLimit({ ms: 1500, remainingMs: 1500 })).toBe(SESSION_END_HOLD_MS)
  expect(sessionEndLimit({ ms: 5000, remainingMs: 4990 })).toBe(SESSION_END_HOLD_MS)
  expect(sessionEndLimit({ ms: 1500, remainingMs: SESSION_END_KEPT_MS + 300 })).toBe(300)
  expect(sessionEndLimit({ ms: 1500, remainingMs: SESSION_END_KEPT_MS })).toBe(0)
  expect(sessionEndLimit({ ms: 1500, remainingMs: 20 })).toBe(0)
  // Nothing meters the hook: the limit alone bounds the wait.
  expect(sessionEndLimit({ ms: 0, remainingMs: 0 })).toBe(SESSION_END_HOLD_MS)
  expect(SESSION_END_HOLD_MS + SESSION_END_KEPT_MS).toBeLessThanOrEqual(1500)
  expect(TURN_END_HOLD_MS).toBeLessThanOrEqual(10_000 / 2)
})

test('the time a turn end may be held fits what Claude Code gives a hook on either kind of build, and shrinks with what is left rather than being cut', () => {
  // A build with a JIT gives a hook 10,000 ms of its own time and one without gives 40,000.
  expect(turnEndLimit({ ms: 10_000, remainingMs: 10_000 })).toBe(TURN_END_HOLD_MS)
  expect(turnEndLimit({ ms: 40_000, remainingMs: 39_990 })).toBe(TURN_END_HOLD_MS)
  expect(turnEndLimit({ ms: 10_000, remainingMs: TURN_END_KEPT_MS + 300 })).toBe(300)
  expect(turnEndLimit({ ms: 10_000, remainingMs: TURN_END_KEPT_MS })).toBe(0)
  expect(turnEndLimit({ ms: 10_000, remainingMs: 20 })).toBe(0)
  expect(turnEndLimit({ ms: 0, remainingMs: Infinity })).toBe(TURN_END_HOLD_MS)
  expect(TURN_END_HOLD_MS + TURN_END_KEPT_MS).toBeLessThanOrEqual(10_000)
})
