import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { SMALL_EDIT_TEST_BAR } from '../hooks/passes.ts'
import { ASKS, GIT_READS, PATH_HANDED, LISTED_MAX, LISTED_SUBJECTS_MAX, asked, keepListed, listedOf, statusArgv, statusFiles, statusRun } from '../hooks/unseen.ts'
import { APP, KIT, answered, onBranch, start, treeWorld, type R, type T$, type TW } from './world.ts'

const CLAIM = 'mcp__bigger-is-better__claim'
const EXEMPT = 'mcp__bigger-is-better__exempt'
const FAILED = 'The bigger is better guard could not '
const FILE = `${APP}/src/report.ts`
const OTHER = '/w/other'
const SUBJECT = `${APP}@12-faster-report`
const SMALL = { reason: 'small mechanical edit', why: 'renaming one helper in two files', kindOfWork: 'upkeep', whatItIsFor: 'config and tooling', path: FILE }

type On = Parameters<typeof treeWorld>[1]
/** A session in the app's checkout, where the write reader knows none of `notKnown`. */
const app = async ($: T$, on: On, notKnown: string[] = ['make']) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('12-faster-report', [12])
  w.tctl.notKnown = notKnown
  await start($, w)
  return w
}
/** What git status says of the app's checkout from now on. */
const changed = (w: TW, status: string) => void (w.trees[APP] = onBranch('12-faster-report', [12], { status }))
const bash = (w: TW, $: T$, command: string, extra: object = {}) => w.call($, 'Bash', { command }, extra)
const own = async ($: T$, name: string, input: object) => (await $.tool.call({ tool: name, tool_use_id: 't1', ...input } as never)) as R
const lines = (w: TW, kind: string) => w.events().filter(l => l.kind === kind)
const unseen = (w: TW) => lines(w, 'unseen-change')

// ---- Which commands are followed by a reading ----

for (const [command, program] of [
  ['./gen.sh', './gen.sh'],
  ['bash ../change.sh', 'bash'],
  ['python3 gen.py', 'python3'],
  ['make', 'make'],
] as const)
  test(`${command}, which names no file, is followed by a reading of git status, and the tracked file it changed is logged`, KIT, async ($, on) => {
    const w = await app($, on, [program])
    changed(w, ' M src/generated.ts\n')
    const r = await bash(w, $, command)
    expect(r).toEqual({ result: 'ran beneath' })
    expect(w.reads.asked).toEqual([program])
    expect(w.counts.status).toBe(1)
    expect(unseen(w)).toHaveLength(1)
    expect(unseen(w)[0]).toMatchObject({ subject: SUBJECT, tool: 'Bash', why: 'no-pass', count: 1, made: 0, files: ['src/generated.ts'], agent: null })
  })

test('a new file a command made is logged by its own name, and counted as made', KIT, async ($, on) => {
  const w = await app($, on)
  changed(w, ' M src/a.ts\n?? src/new.ts\n?? "docs/a b.md"\n')
  await bash(w, $, 'make')
  expect(unseen(w)).toHaveLength(1)
  expect(unseen(w)[0]).toMatchObject({ subject: SUBJECT, why: 'no-pass', count: 3, made: 2, files: ['src/a.ts', 'src/new.ts', 'docs/a b.md'] })
})

test('a line names the first five files a reading found and counts them all', KIT, async ($, on) => {
  const w = await app($, on)
  changed(w, Array.from({ length: 8 }, (_, i) => `?? gen/f${i}.ts\n`).join(''))
  await bash(w, $, 'make')
  expect(unseen(w).map(l => [l.count, l.made, l.files])).toEqual([[8, 8, ['gen/f0.ts', 'gen/f1.ts', 'gen/f2.ts', 'gen/f3.ts', 'gen/f4.ts']]])
})

test('git is asked for every new file by its own name, with each name as it is on disk, and takes no lock', KIT, async ($, on) => {
  const w = await app($, on)
  await bash(w, $, 'make')
  expect(w.reads.status).toEqual([['git', '--no-optional-locks', '-C', APP, 'status', '--porcelain', '-z', '--untracked-files=all']])
})

test('a command of programs the write reader reads as only reading is followed by no reading of git status', KIT, async ($, on) => {
  const w = await app($, on)
  changed(w, ' M src/a.ts\n?? src/new.ts\n')
  for (const command of ['ls -la', 'cat src/a.ts', 'grep -rn report src']) await bash(w, $, command)
  expect(w.reads.asked).toEqual(['ls', 'cat', 'grep'])
  expect(w.counts.status).toBe(0)
  expect(unseen(w)).toEqual([])
})

test('a git command that leaves the working tree as it was is followed by no reading, and the write reader is asked nothing about it', KIT, async ($, on) => {
  const w = await app($, on, ['git'])
  changed(w, ' M src/a.ts\n')
  await bash(w, $, 'git log --oneline')
  expect(w.reads.asked).toEqual([])
  expect(w.counts.status).toBe(0)
})

test('a command mod-kit cannot read is followed by a reading, with nothing asked of the write reader', KIT, async ($, on) => {
  const w = await app($, on)
  changed(w, ' M src/a.ts\n')
  w.tctl.pipeline['eval "$STEP"'] = [{ words: ['eval', '$STEP'], unread: 'eval runs text the shell builds' }]
  await bash(w, $, 'eval "$STEP"')
  expect(w.reads.asked).toEqual([])
  expect(unseen(w).map(l => l.files)).toEqual([['src/a.ts']])
})

test('a sum the shell works out runs no program: nothing is asked of the write reader, and git status is not read', KIT, async ($, on) => {
  const w = await app($, on, ['n'])
  changed(w, ' M src/a.ts\n')
  w.tctl.pipeline['(( n = 1 + 2 ))'] = [{ words: ['n', '=', '1', '+', '2'], arithmetic: true }]
  await bash(w, $, '(( n = 1 + 2 ))')
  expect(w.reads.asked).toEqual([])
  expect(w.counts.status).toBe(0)
})

test('a write reader that marks no program it does not know clears no command: git status is read after each', KIT, async ($, on) => {
  const w = await app($, on)
  w.tctl.readerMarksNone = true
  changed(w, ' M src/a.ts\n')
  await bash(w, $, 'ls -la')
  expect(w.counts.status).toBe(1)
  expect(unseen(w).map(l => l.files)).toEqual([['src/a.ts']])
})

test('the write reader answering an unnamed write, or a command it cannot read, for the command it was asked about is a reading too', KIT, async ($, on) => {
  const w = await app($, on, [])
  const run = { what: 'a program the write reader does not know', script: ASKS, tool: true, unknown: true, args: [{ word: PATH_HANDED, path: PATH_HANDED }] }
  w.tctl.writes[asked(['tar', '-xf', 'a.tar'])] = { files: [], changes: [], unnamed: [{ what: 'an archive tar unpacks', words: [], inputs: [] }], runs: [run] }
  w.tctl.writes[asked(['ssh', 'box', 'ls'])] = { files: [], changes: [], unnamed: [], runs: [run], unread: [{ words: ['ssh', 'box', 'ls'], why: 'ssh runs on another machine' }] }
  w.tctl.writes[asked(['tee', 'out.txt'])] = { files: [{ word: PATH_HANDED, path: PATH_HANDED }], changes: [], unnamed: [], runs: [run] }
  await bash(w, $, 'tar -xf a.tar')
  expect(w.counts.status).toBe(1)
  await bash(w, $, 'ssh box ls')
  expect(w.counts.status).toBe(2)
  // A write the reader names is judged as that file, and calls for no reading.
  await bash(w, $, 'tee out.txt')
  expect(w.counts.status).toBe(2)
})

// ---- Where it is read ----

test('git status is read in the checkout mod-kit says the command runs in, never the one the session is in', KIT, async ($, on) => {
  const w = await app($, on)
  w.trees[OTHER] = { ...onBranch('7-other-job', [7], { status: ' M lib/x.ts\n' }), main: OTHER }
  changed(w, ' M src/a.ts\n')
  w.tctl.pipeline[`cd ${OTHER} && make`] = [{ words: ['cd', OTHER], folder: APP }, { words: ['make'], folder: OTHER }]
  await bash(w, $, `cd ${OTHER} && make`)
  expect(w.reads.status.map(a => a[3])).toEqual([OTHER])
  expect(unseen(w).map(l => [l.subject, l.files])).toEqual([[`${OTHER}@7-other-job`, ['lib/x.ts']]])
})

test('a run the whole call is read as making is read in the folder its own command ran in, not the one the session is in', KIT, async ($, on) => {
  const w = await app($, on)
  w.trees[OTHER] = { ...onBranch('7-other-job', [7], { status: ' M lib/x.ts\n' }), main: OTHER }
  changed(w, ' M src/a.ts\n')
  const command = `cd ${OTHER} && make`
  w.tctl.pipeline[command] = [{ words: ['cd', OTHER], folder: APP }, { words: ['make'], folder: OTHER }]
  w.tctl.writes[command] = { files: [], changes: [], unnamed: [], runs: [{ what: 'a program the write reader does not know', script: 'make', unknown: true }] }
  await bash(w, $, command)
  expect(w.reads.status.map(a => a[3])).toEqual([OTHER])
  expect(unseen(w).map(l => l.subject)).toEqual([`${OTHER}@7-other-job`])
})

test('a write the whole call cannot name is read in the folder it lands in', KIT, async ($, on) => {
  const w = await app($, on, [])
  w.trees[OTHER] = { ...onBranch('7-other-job', [7], { status: '?? downloads/a.zip\n' }), main: OTHER }
  changed(w, ' M src/a.ts\n')
  const command = `wget -i list.txt -P ${OTHER}/downloads`
  w.tctl.writes[command] = { files: [], changes: [], unnamed: [{ what: 'a wget download of the addresses in a file', words: [], inputs: ['list.txt'], into: `${OTHER}/downloads`, folder: APP }] }
  await bash(w, $, command)
  expect(w.reads.status.map(a => a[3])).toEqual([OTHER])
})

test('a git command that can change the working tree is read in the folder it runs in', KIT, async ($, on) => {
  const w = await app($, on)
  w.trees[OTHER] = { ...onBranch('7-other-job', [7], { status: ' M lib/x.ts\n' }), main: OTHER }
  const command = `cd ${OTHER} && git checkout main -- lib/x.ts`
  w.tctl.pipeline[command] = [{ words: ['cd', OTHER], folder: APP }, { words: ['git', 'checkout', 'main', '--', 'lib/x.ts'], folder: OTHER }]
  await bash(w, $, command)
  expect(w.reads.status.map(a => a[3])).toEqual([OTHER])
})

test('one checkout is read once for a command, however many of its commands could have written', KIT, async ($, on) => {
  const w = await app($, on, ['make', './gen.sh'])
  changed(w, ' M src/a.ts\n')
  w.tctl.pipeline['make && ./gen.sh'] = [{ words: ['make'], folder: APP }, { words: ['./gen.sh'], folder: `${APP}/src` }]
  await bash(w, $, 'make && ./gen.sh')
  expect(w.reads.asked).toEqual(['make', './gen.sh'])
  expect(w.counts.status).toBe(1)
  expect(unseen(w)).toHaveLength(1)
})

test('a command run outside any checkout is followed by no reading', KIT, async ($, on) => {
  const w = await app($, on)
  w.tctl.pipeline['cd /tmp && make'] = [{ words: ['cd', '/tmp'], folder: APP }, { words: ['make'], folder: '/tmp' }]
  await bash(w, $, 'cd /tmp && make')
  expect(w.reads.asked).toEqual(['cd', 'make'])
  expect(w.counts.status).toBe(0)
  expect(lines(w, 'unjudged')).toEqual([])
})

// ---- Once, and never under a pass ----

test('a change is logged once: the next reading logs nothing for it, and logs what is new since', KIT, async ($, on) => {
  const w = await app($, on)
  changed(w, ' M src/a.ts\n')
  await bash(w, $, 'make')
  expect(unseen(w).map(l => [l.files, l.first])).toEqual([[['src/a.ts'], true]])
  await bash(w, $, 'make')
  expect(w.counts.status).toBe(2)
  expect(unseen(w)).toHaveLength(1)
  changed(w, ' M src/a.ts\n?? src/b.ts\n')
  await bash(w, $, 'make')
  expect(unseen(w).map(l => [l.files, l.count, l.made, l.first])).toEqual([[['src/a.ts'], 1, 0, true], [['src/b.ts'], 1, 1, false]])
})

test('a command that changes nothing logs nothing', KIT, async ($, on) => {
  const w = await app($, on)
  await bash(w, $, 'make')
  expect(w.counts.status).toBe(1)
  expect(unseen(w)).toEqual([])
  expect(lines(w, 'unjudged')).toEqual([])
  expect(lines(w, 'would-have-held')).toEqual([])
})

test('a file changed long ago is still known once many others were judged since, so it is not logged again', KIT, async ($, on) => {
  const w = await app($, on)
  const many = Array.from({ length: 260 }, (_, i) => `?? gen/f${i}.ts\n`).join('')
  changed(w, many)
  await bash(w, $, 'make')
  expect(unseen(w).map(l => l.count)).toEqual([260])
  await bash(w, $, 'make')
  expect(unseen(w).map(l => l.count)).toEqual([260])
})

test('a change under a claim is not logged, whether git tracks the file or it is new', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  expect((await own($, CLAIM, { offer: 'o1', path: FILE })).deny).toBeUndefined()
  changed(w, ' M src/a.ts\n?? src/new.ts\n')
  await bash(w, $, 'make')
  expect(w.counts.status).toBe(1)
  expect(unseen(w)).toEqual([])
  expect(lines(w, 'would-have-held')).toEqual([])
})

test('a small edit exemption counts the new files a command made, from git status', KIT, async ($, on) => {
  const w = await app($, on)
  expect((await own($, EXEMPT, SMALL)).deny).toBeUndefined()
  changed(w, Array.from({ length: SMALL_EDIT_TEST_BAR.files + 1 }, (_, i) => `?? src/n${i}.ts\n`).join(''))
  await bash(w, $, 'make')
  expect(lines(w, 'exemption-crossed')).toHaveLength(1)
  expect(lines(w, 'exemption-crossed')[0]).toMatchObject({ files: SMALL_EDIT_TEST_BAR.files + 1 })
  expect(unseen(w)).toEqual([])
})

test('a new file under the checkout\'s own .claude folder is no file of the work, and is not logged', KIT, async ($, on) => {
  const w = await app($, on)
  changed(w, '?? .claude/notes/plan.md\n?? src/new.ts\n')
  await bash(w, $, 'make')
  expect(unseen(w).map(l => [l.count, l.files])).toEqual([[1, ['src/new.ts']]])
})

test('a subagent\'s command is read like any other, and the line names the agent and how long after the call it was written', KIT, async ($, on) => {
  const w = await app($, on)
  changed(w, '?? src/new.ts\n')
  await bash(w, $, 'make', { agentId: 'a1' })
  expect(unseen(w)[0]).toMatchObject({ agent: 'a1', tool: 'Bash' })
  expect(typeof unseen(w)[0]?.ms).toBe('number')
})

// ---- A reading that fails ----

for (const [name, breakIt, mend, words] of [
  ['git cannot give the status', (w: TW) => void (w.tctl.statusFails = 'fatal: unable to read the index'), (w: TW) => void (w.tctl.statusFails = undefined), 'unable to read the index'],
  ['the status comes back cut short', (w: TW) => void (w.tctl.statusCut = true), (w: TW) => void (w.tctl.statusCut = false), 'more than could be read whole'],
  // The engine of these tests words a run that rejects in its own way, so the words held are its own.
  ['git is still running at its time limit, which rejects the run', (w: TW) => void (w.tctl.statusOutOfTime = true), (w: TW) => void (w.tctl.statusOutOfTime = false), 'process.run'],
] as const)
  test(`R13: when ${name}, the command is logged as not judged and Dan is told, nothing is taken as seen, and the next reading logs the change`, KIT, async ($, on) => {
    const w = await app($, on)
    changed(w, ' M src/a.ts\n')
    breakIt(w)
    const r = await bash(w, $, 'make')
    expect(r).toEqual({ result: 'ran beneath' })
    expect(lines(w, 'unjudged')).toHaveLength(1)
    expect(JSON.stringify(lines(w, 'unjudged')[0])).toContain(words)
    expect(w.logs.filter(l => l.startsWith(`${FAILED}judge a Bash call it watched`))).toHaveLength(1)
    expect(unseen(w)).toEqual([])
    mend(w)
    await bash(w, $, 'make')
    expect(unseen(w).map(l => [l.files, l.first])).toEqual([[['src/a.ts'], true]])
  })

test('what git says when it cannot give the status is cut at a length in the line that keeps it', KIT, async ($, on) => {
  const w = await app($, on)
  changed(w, ' M src/a.ts\n')
  w.tctl.statusFails = `fatal: ${'x'.repeat(600)}`
  await bash(w, $, 'make')
  const said = String(lines(w, 'unjudged')[0]?.error)
  expect(said).toContain(`fatal: ${'x'.repeat(100)}`)
  expect(said).not.toContain('x'.repeat(200))
})

test('R13: more changed and new files than the guard follows in one checkout is logged as not judged, with the count, and none is taken as seen', KIT, async ($, on) => {
  const w = await app($, on)
  changed(w, Array.from({ length: LISTED_MAX + 1 }, (_, i) => `?? gen/f${i}.ts\n`).join(''))
  await bash(w, $, 'make')
  expect(lines(w, 'unjudged')).toHaveLength(1)
  expect(JSON.stringify(lines(w, 'unjudged')[0])).toContain(`${LISTED_MAX + 1} files`)
  expect(unseen(w)).toEqual([])
  changed(w, '?? gen/f0.ts\n')
  await bash(w, $, 'make')
  expect(unseen(w).map(l => l.files)).toEqual([['gen/f0.ts']])
})

// ---- Tools that are not a command ----

test('NotebookEdit names its notebook under a key ending in path, so its change is judged at the call like any other tool', KIT, async ($, on) => {
  const w = await app($, on)
  const r = await w.call($, 'NotebookEdit', { notebook_path: `${APP}/notes/plan.ipynb`, cell_id: 'c1', new_source: 'x = 2' })
  expect(r.deny).toContain('notes/plan.ipynb is in')
  expect(lines(w, 'held').map(l => [l.tool, l.file, l.why])).toEqual([['NotebookEdit', 'notes/plan.ipynb', 'no-pass']])
})

test('another server’s tool that names its file under a key not ending in path is not judged at the call, and the file it made is logged at the next reading'.replace('’', "'"), KIT, async ($, on) => {
  const w = await app($, on)
  await w.call($, 'mcp__notes__save_note', { file: `${APP}/note.txt`, text: 'kept' })
  expect(w.events().filter(l => l.kind !== 'loaded')).toEqual([])
  expect(w.counts.status).toBe(0)
  changed(w, '?? note.txt\n')
  await bash(w, $, 'make')
  expect(unseen(w).map(l => [l.tool, l.files, l.made])).toEqual([['Bash', ['note.txt'], 1]])
})

// ---- The parts ----

test('how git status is read: the file each entry names, a rename and a copy by where they went, a new file marked, a name with a space or an accent as it is', () => {
  expect(statusFiles(' M src/a.ts\0R  src/new.ts\0src/old.ts\0C  src/copy.ts\0src/a.ts\0?? docs/a b.md\0?? café/menú.md\0 D src/gone.ts\0')).toEqual([
    { path: 'src/a.ts', isNew: false },
    { path: 'src/new.ts', isNew: false },
    { path: 'src/copy.ts', isNew: false },
    { path: 'docs/a b.md', isNew: true },
    { path: 'café/menú.md', isNew: true },
    { path: 'src/gone.ts', isNew: false },
  ])
  expect(statusFiles('')).toEqual([])
})

test('how the write reader is asked about a command: its own words, each quoted whole, handed one path, after a program no reader knows', () => {
  expect(asked(['./gen.sh'])).toBe(`${ASKS} ${PATH_HANDED}\n'./gen.sh' '${PATH_HANDED}'`)
  expect(asked(['echo', "it's", 'a b', '<<EOF', '$HOME'])).toBe(`${ASKS} ${PATH_HANDED}\n'echo' 'it'\\''s' 'a b' '<<EOF' '$HOME' '${PATH_HANDED}'`)
})

test('a reading hands git the time limit its caller gives, with the status asked for as the mod asks it', async () => {
  const ran: unknown[][] = []
  const answer = { exitCode: 0, stdout: '?? a.ts\0', stderr: '', isStdoutTruncated: false, isStderrTruncated: false }
  const $ = { process: { run: async (...handed: unknown[]) => (ran.push(handed), answer) } }
  expect(await statusRun($ as unknown as Parameters<typeof statusRun>[0], '/w/app', 1234)).toBe(answer)
  expect(ran).toEqual([[statusArgv('/w/app'), { timeoutMs: 1234 }]])
})

/** An engine that keeps one value, as far as the listings need one. */
const keeping = (value: unknown = undefined) => {
  const kept = { value }
  const $ = { state: { get: async () => ({ value: kept.value, version: 0 }), set: async (_ref: unknown, next: unknown) => ((kept.value = next), { isSet: true }) } }
  return { $: $ as unknown as Parameters<typeof listedOf>[0], kept }
}

test('a subject never listed reads as having no listing, and one listed with nothing reads as listed', async () => {
  const { $ } = keeping()
  expect(await listedOf($, 'a')).toBe(null)
  await keepListed($, 'a', [])
  expect(await listedOf($, 'a')).toEqual([])
  await keepListed($, 'a', ['x.ts'])
  await keepListed($, 'b', ['y.ts'])
  expect([await listedOf($, 'a'), await listedOf($, 'b'), await listedOf($, 'toString')]).toEqual([['x.ts'], ['y.ts'], null])
})

test('the listings kept are bounded: past the bound the subject listed longest ago is dropped, and one listed again is the newest', async () => {
  const { $, kept } = keeping()
  for (let i = 0; i < LISTED_SUBJECTS_MAX; i++) await keepListed($, `s${i}`, [`f${i}.ts`])
  await keepListed($, 's0', ['again.ts'])
  await keepListed($, 'one-more', ['m.ts'])
  expect(Object.keys(kept.value as object)).toHaveLength(LISTED_SUBJECTS_MAX)
  expect([await listedOf($, 's1'), await listedOf($, 's0'), await listedOf($, 's2'), await listedOf($, 'one-more')]).toEqual([null, ['again.ts'], ['f2.ts'], ['m.ts']])
})

test('what was kept is read back checked: a value that is no listing is none, and a name that is no text is left out', async () => {
  for (const junk of ['text', 7, null, ['a']]) expect(await listedOf(keeping(junk).$, 'a')).toBe(null)
  expect(await listedOf(keeping({ a: 'x.ts', b: ['y.ts', 7, null] }).$, 'a')).toBe(null)
  expect(await listedOf(keeping({ a: 'x.ts', b: ['y.ts', 7, null] }).$, 'b')).toEqual(['y.ts'])
})

test('the git commands that leave the working tree as it was', () => {
  for (const reads of ['status', 'log', 'diff', 'show']) expect(GIT_READS.has(reads)).toBe(true)
  for (const changes of ['checkout', 'restore', 'merge', 'pull', 'stash', 'apply', 'reset']) expect(GIT_READS.has(changes)).toBe(false)
})
