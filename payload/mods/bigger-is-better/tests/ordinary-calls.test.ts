import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { HUNDRED } from './fixtures.ts'
import { APP, HOME, KIT, answered, onBranch, start, treeWorld, type R, type T$, type TW } from './world.ts'

const CLAIM = 'mcp__bigger-is-better__claim'
const BRANCH = '12-faster-export'
const FILE = `${APP}/src/export.ts`
const MERGE = 'gh pr merge 34 --squash'
const RAN = { result: 'ran beneath' }
const FAILED = 'The bigger is better guard could not judge a merge before it ran'
const HOLDING = 'The bigger is better guard is holding this'
const OPEN_PULL = {
  number: 34,
  state: 'OPEN',
  headRefName: BRANCH,
  closingIssuesReferences: [],
  additions: 300,
  deletions: 40,
  changedFiles: 1,
  files: [{ path: 'src/export.ts', additions: 300, deletions: 40, changeType: 'MODIFIED' }],
}

type On = Parameters<typeof treeWorld>[1]

const app = async ($: T$, on: On) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch(BRANCH, [12])
  w.tctl.prs['34'] = OPEN_PULL
  await start($, w)
  return w
}

const builtUnderBigger = async ($: T$, on: On) => {
  const w = await app($, on)
  await answered($, w, 'o1', HUNDRED)
  expect(((await $.tool.call({ tool: CLAIM, tool_use_id: 't1', offer: 'o1', path: FILE } as never)) as R).deny).toBeUndefined()
  await w.clock.settle()
  return w
}

const waitedOn = async ($: T$, w: TW, tool: string, input: object) => {
  const gets = () => Object.values(w.storeAsks.gets).reduce((sum, n) => sum + n, 0)
  const before = { gets: gets(), keys: w.storeAsks.keys, programs: w.programs.length }
  const answer = (await $.tool.call({ tool, tool_use_id: 'c1', ...input } as never)) as R
  const waited = { gets: gets() - before.gets, keys: w.storeAsks.keys - before.keys, programs: w.programs.slice(before.programs).map(argv => argv.slice(0, 4).join(' ')) }
  await w.clock.settle()
  return { answer, waited }
}
const NOTHING = { gets: 0, keys: 0, programs: [] }

const words = (...lines: string[]) => lines.map(line => ({ words: line.split(' ') }))
const NOTE = `bash ${HOME}/.claude/hooks/lib/issue-spool.sh note . finding agent`
const ORDINARY: { name: string; command: string; pipeline?: object[]; writes?: object }[] = [
  { name: 'a read of a file', command: 'sed -n 1,40p src/export.ts' },
  { name: 'a read of a file whose name says merge', command: 'sed -n 1,40p docs/merge-turns.md' },
  { name: "git's own merge", command: 'git merge --ff-only origin/main' },
  { name: "git's own merge in a named checkout", command: `git -C ${APP} merge --ff-only origin/main` },
  { name: 'a merge base', command: 'git merge-base HEAD origin/main' },
  { name: 'a search for the word', command: 'git grep -n merge' },
  { name: 'a note', command: NOTE },
  { name: 'a note that says merge', command: `${NOTE} merge` },
  { name: 'a line of ordinary commands', command: 'git fetch origin && git merge --ff-only origin/main | tail -1', pipeline: words('git fetch origin', 'git merge --ff-only origin/main', 'tail -1') },
  { name: 'a read of a pull request that asks whether it merges', command: 'gh pr view 34 --json mergeable' },
  { name: 'a write outside every checkout', command: 'echo merged > /tmp/out.txt', writes: { files: [{ word: '/tmp/out.txt', path: '/tmp/out.txt' }], changes: [], unnamed: [] } },
]

test('#5436: an ordinary command is answered with nothing read from the store and no program started, while a job under a bigger pick holds a merge', KIT, async ($, on) => {
  const w = await builtUnderBigger($, on)
  for (const { command, pipeline, writes } of ORDINARY) {
    if (pipeline !== undefined) w.tctl.pipeline[command] = pipeline
    if (writes !== undefined) w.tctl.writes[command] = writes
  }
  const waits: Record<string, unknown> = {}
  for (const { name, command } of ORDINARY) {
    const { answer, waited } = await waitedOn($, w, 'Bash', { command })
    expect(answer).toEqual(RAN)
    waits[name] = waited
  }
  expect(waits).toEqual(Object.fromEntries(ORDINARY.map(({ name }) => [name, NOTHING])))

  const held = await waitedOn($, w, 'Bash', { command: MERGE })
  expect(held.answer.deny).toContain(HOLDING)
  expect(held.waited.keys).toBeGreaterThan(0)
  expect(held.waited.gets).toBeGreaterThan(0)
  expect(held.waited.programs).toContain('gh pr view 34')

  const change = await waitedOn($, w, 'Edit', { file_path: FILE, old_string: 'a', new_string: 'b' })
  expect(change.waited.gets).toBeGreaterThan(0)
  expect(change.waited.programs.some(p => p.startsWith('git '))).toBe(true)
})

test('#5436: a call of a tool that only reads, and an edit outside every checkout, are answered with nothing read from the store and no program started', KIT, async ($, on) => {
  const w = await builtUnderBigger($, on)
  expect(await waitedOn($, w, 'Read', { file_path: FILE })).toEqual({ answer: RAN, waited: NOTHING })
  expect(await waitedOn($, w, 'Edit', { file_path: '/tmp/notes.md', old_string: 'a', new_string: 'b' })).toEqual({ answer: RAN, waited: NOTHING })
})

test('#5436: a merge anywhere in a line of ordinary commands is still held', KIT, async ($, on) => {
  const w = await builtUnderBigger($, on)
  w.tctl.lists['*'] = [OPEN_PULL]
  w.tctl.helper['$GH pr merge 34'] = { sub: 'pr', act: 'merge', flags: [], positionals: [], named: null, unreadable: true }
  w.tctl.helper['bash merge-when-ready.sh 34'] = { sub: 'pr', act: 'merge', flags: [], positionals: ['34'], unreadable: false }
  for (const pipeline of [words('git fetch origin', MERGE), words(MERGE, 'git merge --ff-only origin/main'), words('git grep -n merge', MERGE, 'tail -1'), words('git fetch origin', '$GH pr merge 34'), words('git fetch origin', 'bash merge-when-ready.sh 34')]) {
    const command = pipeline.map(c => c.words.join(' ')).join(' ; ')
    w.tctl.pipeline[command] = pipeline
    expect((await waitedOn($, w, 'Bash', { command })).answer.deny).toContain(HOLDING)
  }
  expect(w.reached).not.toContain('Bash')
})

test('#5436: a store that cannot be read says nothing of an ordinary command that only says merge, and is still said for a merge', KIT, async ($, on) => {
  const w = await builtUnderBigger($, on)
  const said = () => w.logs.filter(l => l.startsWith(FAILED)).length
  w.ctl.getFails = true
  expect((await waitedOn($, w, 'Bash', { command: 'git merge --ff-only origin/main' })).answer).toEqual(RAN)
  expect(said()).toBe(0)
  await waitedOn($, w, 'Bash', { command: MERGE })
  expect(said()).toBe(1)
})

for (const part of ['pipeline', 'mergeHelper', 'gh'])
  test(`#5436: a command that may merge and that mod-kit fails to read (its ${part}) is judged as before: the stored records are read and the failure is said`, KIT, async ($, on) => {
    const w = await builtUnderBigger($, on)
    w.tctl.kitFails = [part]
    const { answer, waited } = await waitedOn($, w, 'Bash', { command: MERGE })
    expect(answer).toEqual(RAN)
    expect(waited.keys).toBeGreaterThan(0)
    expect(w.logs.filter(l => l.startsWith(FAILED))).toHaveLength(1)
  })

test('#5436: where the guard keeps nothing, a command that may merge and that mod-kit fails to read runs with nothing said', KIT, async ($, on) => {
  const w = await app($, on)
  w.tctl.kitFails = ['pipeline']
  expect((await waitedOn($, w, 'Bash', { command: MERGE })).answer).toEqual(RAN)
  expect(w.logs.filter(l => l.startsWith(FAILED))).toEqual([])
})
