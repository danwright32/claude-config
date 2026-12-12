import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { DESIGN_SCHEMA, HOW_FAR_SCRIPT, howFarArgv, readHowFar } from '../hooks/design.ts'
import { claimProblem } from '../hooks/passes.ts'
import { HOW_FAR_AMBITIOUS, HOW_FAR_EXPECTED, HOW_FAR_NONE, NONE, TWO } from './fixtures.ts'
import { APP, HOME, KIT, OLD_RELEASE, answered, answeredUnread, offer, onBranch, said, start, treeWorld, type R, type Run, type T$, type TW } from './world.ts'

const DESIGN = 'mcp__bigger-is-better__design'
const FAILED = 'The bigger is better guard could not '
const FILE = `${APP}/docs/design/late-orders.html`
const SETTLED = '/scratch/42/late-orders.html'
const READER = `${HOME}/.claude/skills/design-rounds/design_file.py`
const ok = (stdout: string): Run => ({ exitCode: 0, stdout, stderr: '' })
const says = (stdout: string): Run => ({ exitCode: 1, stdout: `${stdout}\n`, stderr: '' })

const tool = async ($: T$, input: object, extra: object = {}) => (await $.tool.call({ tool: DESIGN, tool_use_id: 't1', ...input, ...extra } as never)) as R
/** A world with the invented app on a branch naming issue 42, a session started, and a settled design the reader answers for. */
const app = async ($: T$, on: Parameters<typeof treeWorld>[1], record: Run = ok(HOW_FAR_AMBITIOUS)) => {
  const w = treeWorld($, on)
  w.trees[APP] = onBranch('42-late-orders', [42])
  w.tctl.designs = { [SETTLED]: record }
  w.tctl.designRan = []
  await start($, w)
  return w
}
const passesKept = (w: TW) => w.kept('pass:')
const kinds = (w: TW, kind: string) => w.decisions().filter(l => l.kind === kind)
const refusals = (w: TW) => w.events().filter(l => l.kind === 'design-refused')
// A change the guard refused, and one it let run and wrote down as one it would have held.
const held = (w: TW) => w.events().filter(l => l.kind === 'held' || l.kind === 'would-have-held')
const edit = (w: TW, $: T$) => w.call($, 'Write', { file_path: FILE, content: 'the settled design' })
const BOUND = 'Building under your pick, the bigger version (chosen just now): Precompute the report nightly and serve it from a table. For 42-late-orders in app, offer o1.'

test('a session start registers the design tool to load through tool search, taking the settled design and a path and nothing else', KIT, async ($, on) => {
  const w = await app($, on)
  expect(w.tools.map(t => t.name)).toContain('design')
  expect(w.tools.find(t => t.name === 'design')?.isDeferred).toBe(true)
  expect(Object.keys(DESIGN_SCHEMA.properties)).toEqual(['design', 'path'])
  expect(DESIGN_SCHEMA.required).toEqual(['design', 'path'])
})

test('the reader is the design rounds skill own, run on the settled file through a shell that first sees the file is there', () => {
  expect(howFarArgv(HOME, SETTLED)).toEqual(['/bin/sh', '-c', HOW_FAR_SCRIPT, 'bigger-is-better', READER, SETTLED])
  expect(HOW_FAR_SCRIPT).toContain('--how-far')
  expect(HOW_FAR_SCRIPT).toContain('exit 3')
})

test('the record the reader prints is read whole or not at all', () => {
  expect(readHowFar(HOW_FAR_AMBITIOUS)).toEqual({ offer: 'o1', chose: 'ambitious' })
  expect(readHowFar(HOW_FAR_EXPECTED)).toEqual({ offer: 'o1', chose: 'expected' })
  expect(readHowFar(HOW_FAR_NONE)).toEqual({ none: 'One confirmation line, with no further direction to take it in' })
  for (const [text, why] of [
    ['', 'not JSON'],
    ['[]', 'not a record'],
    ['{"offer": "o1"}', 'which direction'],
    ['{"chose": "ambitious", "offer": "o1", "also": 1}', 'no place for'],
    ['{"chose": "further", "offer": "o1"}', 'which direction'],
    ['{"chose": "ambitious", "offer": "two words"}', 'no offer'],
    ['{"chose": "ambitious", "offer": "o1", "none": "A reason given as well"}', 'both'],
    ['{"none": ""}', 'no reason'],
    ['{"none": 4}', 'no reason'],
  ] as const) {
    const read = readHowFar(text)
    expect('unread' in read ? read.unread : `read: ${JSON.stringify(read)}`).toContain(why)
  }
})

test('a settled design that records the ambitious direction binds the bigger version Dan picked to the branch, by the pass and the line a claim writes', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  const r = await tool($, { design: SETTLED, path: FILE })
  expect(r.deny).toBeUndefined()
  expect(passesKept(w)).toHaveLength(1)
  expect(passesKept(w)[0]).toMatchObject({ v: 1, subject: `${APP}@42-late-orders`, kind: 'claimed', from: 'dan', lasting: true, offer: 'o1', picked: 'bigger', session: 's1' })
  expect(w.logs).toEqual([BOUND])
  expect(kinds(w, 'claimed')).toHaveLength(1)
  expect(kinds(w, 'design-settled')).toHaveLength(1)
  expect(kinds(w, 'design-settled')[0]).toMatchObject({ offer: 'o1', chose: 'ambitious', picked: 'bigger', design: SETTLED })
  expect(w.tctl.designRan).toEqual([howFarArgv(HOME, SETTLED)])
  expect(said(r)).toContain('built under offer o1')
  expect(said(r)).toContain('the ambitious direction')
  expect(refusals(w)).toEqual([])
})

test('the first change of a job whose settled design bound the pick is passed: no line says the guard would have held it', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  expect((await tool($, { design: SETTLED, path: FILE })).deny).toBeUndefined()
  expect(await edit(w, $)).toEqual({ result: 'ran beneath' })
  expect(held(w)).toEqual([])
})

test('the same first change, after a settled design that bound nothing, is refused as a change with no pass', KIT, async ($, on) => {
  const w = await app($, on, ok(HOW_FAR_EXPECTED))
  await answered($, w, 'o1')
  expect((await tool($, { design: SETTLED, path: FILE })).deny).toContain('Nothing was bound')
  expect((await edit(w, $)).deny).toContain('docs/design/late-orders.html is in 42-late-orders in app, which has no pass')
  expect(held(w)).toHaveLength(1)
  expect(held(w)[0]).toMatchObject({ kind: 'held', subject: `${APP}@42-late-orders`, tool: 'Write', why: 'no-pass' })
})

test('the expected direction binds his pick of the version he asked for', KIT, async ($, on) => {
  const w = await app($, on, ok(HOW_FAR_EXPECTED))
  await answered($, w, 'o1', TWO, 'As asked')
  const r = await tool($, { design: SETTLED, path: FILE })
  expect(r.deny).toBeUndefined()
  expect(passesKept(w)[0]).toMatchObject({ kind: 'claimed', from: 'dan', offer: 'o1', picked: 'asked' })
  expect(kinds(w, 'design-settled')[0]).toMatchObject({ chose: 'expected', picked: 'asked' })
  expect(said(r)).toContain('the expected direction')
})

for (const [name, record, answer, input, needle] of [
  ['says ambitious where Dan picked the version he asked for', HOW_FAR_AMBITIOUS, 'As asked', TWO, 'the version he asked for'],
  ['says expected where Dan picked the bigger version', HOW_FAR_EXPECTED, 'Bigger (Recommended)', TWO, 'the bigger version'],
  ['names an offer of no bigger version', HOW_FAR_EXPECTED, 'Go ahead as asked', NONE, 'offered no bigger version'],
] as const)
  test(`a settled design that ${name} binds nothing, and says what the record and the offer each hold`, KIT, async ($, on) => {
    const w = await app($, on, ok(record))
    await answered($, w, 'o1', input, answer)
    const r = await tool($, { design: SETTLED, path: FILE })
    expect(r.deny).toContain(needle)
    expect(r.deny).toContain('Nothing was bound')
    expect(passesKept(w)).toEqual([])
    expect(w.logs).toEqual([])
    expect(kinds(w, 'design-settled')).toEqual([])
    expect(refusals(w)).toHaveLength(1)
    expect(refusals(w)[0]).toMatchObject({ why: 'disagrees', offer: 'o1' })
  })

test('a record naming an offer still waiting on Dan binds nothing: a missing answer is never his choice', KIT, async ($, on) => {
  const w = await app($, on)
  expect((await offer($, TWO, 'o1')).deny).toBeUndefined()
  const r = await tool($, { design: SETTLED, path: FILE })
  expect(r.deny).toContain("still waits on Dan's choice")
  expect(passesKept(w)).toEqual([])
  expect(kinds(w, 'design-settled')).toEqual([])
})

test('a record naming an offer he answered in another session, and one naming no stored offer, bind nothing', KIT, async ($, on) => {
  const w = await app($, on)
  w.tctl.session = 's2'
  await answered($, w, 'o1')
  w.tctl.session = undefined
  const other = await tool($, { design: SETTLED, path: FILE })
  expect(other.deny).toContain('answered in another session')
  w.tctl.designs = { [SETTLED]: ok(HOW_FAR_AMBITIOUS.replace('o1', 'o9')) }
  const unknown = await tool($, { design: SETTLED, path: FILE })
  expect(unknown.deny).toContain('No offer is stored under o9')
  expect(passesKept(w)).toEqual([])
  expect(kinds(w, 'design-settled')).toEqual([])
})

for (const [name, record, why, needle] of [
  ['changed since it was sealed', says('not sealed: it has changed since make-settled.py sealed it'), 'not-sealed', 'it has changed since make-settled.py sealed it'],
  ['recording no how far to go round', says('no how far record: it records no how far to go round'), 'no-record', 'it records no how far to go round'],
  ['recording a reason it had no such round', ok(HOW_FAR_NONE), 'no-round', 'One confirmation line, with no further direction to take it in'],
  ['recording a reason it had no such round, which sends the session to the exempt tool through tool search', ok(HOW_FAR_NONE), 'no-round', 'or say why the job needs none with mcp__bigger-is-better__exempt (load it with ToolSearch first: query "select:mcp__bigger-is-better__exempt").'],
  ['whose record does not read', ok('{"chose": "further", "offer": "o1"}\n'), 'unread-record', 'which direction'],
] as const)
  test(`a settled design ${name} binds nothing and says why`, KIT, async ($, on) => {
    const w = await app($, on, record)
    await answered($, w, 'o1')
    const r = await tool($, { design: SETTLED, path: FILE })
    expect(r.deny).toContain(needle)
    expect(passesKept(w)).toEqual([])
    expect(w.logs).toEqual([])
    expect(kinds(w, 'design-settled')).toEqual([])
    expect(refusals(w)).toHaveLength(1)
    expect(refusals(w)[0]).toMatchObject({ why })
    expect(w.errors()).toEqual([])
  })

test('a path that holds no file binds nothing and names the path', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  const r = await tool($, { design: '/scratch/42/gone.html', path: FILE })
  expect(r.deny).toContain('/scratch/42/gone.html')
  expect(r.deny).toContain('no file')
  expect(refusals(w)[0]).toMatchObject({ why: 'no-file' })
  expect(passesKept(w)).toEqual([])
})

for (const [name, record] of [
  ['exits in a way it has no meaning for', { exitCode: 2, stdout: '', stderr: "python3: can't open file 'design_file.py'" }],
  ['says nothing it is known to say', { exitCode: 1, stdout: 'Traceback (most recent call last)', stderr: '' }],
] as const)
  test(`the reader that ${name} is the guard's own failure, said to Dan, with nothing bound`, KIT, async ($, on) => {
    const w = await app($, on, record)
    await answered($, w, 'o1')
    const logsBefore = w.logs.length
    const r = await tool($, { design: SETTLED, path: FILE })
    expect(r.deny).toContain(FAILED)
    expect(r.deny).toContain('nothing was bound')
    expect(r.deny).toContain('read the settled design')
    expect(w.logs.slice(logsBefore).some(l => l.startsWith(FAILED))).toBe(true)
    expect(w.errors()).toHaveLength(1)
    expect(passesKept(w)).toEqual([])
  })

test('with no home folder to find the reader in, the reader is not run and the failure is said', KIT, async ($, on) => {
  const w = treeWorld($, on, { home: '' })
  w.trees[APP] = onBranch('42-late-orders', [42])
  w.tctl.designs = { [SETTLED]: ok(HOW_FAR_AMBITIOUS) }
  w.tctl.designRan = []
  await start($, w)
  const r = await tool($, { design: SETTLED, path: FILE })
  expect(w.tctl.designRan).toEqual([])
  expect(r.deny).toContain(FAILED)
})

test('when the store will not keep the pass, the claim says so and no line says a settled design bound one', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  w.tctl.writesLeft = 0
  const r = await tool($, { design: SETTLED, path: FILE })
  expect(r.deny).toContain(FAILED)
  expect(kinds(w, 'design-settled')).toEqual([])
})

// The design tool words no refusal of its own that a Claude Code too old can cause: it reads the
// settled file through the reader and the offer through a read that asks for no version, and the
// one read that asks for one is the claim's.
test("R28: on a Claude Code too old for the guard, a settled design that records Dan's pick is refused by the claim under it in the one line Dan is shown, with no advice to send it again, and the one after it in a few words", KIT, async ($, on) => {
  const w = await app($, on)
  await answeredUnread($, w, 'o1')
  w.logs.length = 0
  // The release is read once a load of the mod, so the world is put on the old one before the first versioned read.
  w.ctl.release = OLD_RELEASE
  const tooOld =
    'The bigger is better guard cannot judge changes in this session: this Claude Code is 2.1.328, too old for it, and the guard needs 2.1.333 or newer. No claim, cover or exemption is kept, and nothing is held. This is said once a session; the error is kept in ~/.claude-bigger-is-better/errors.jsonl.'
  expect((await tool($, { design: SETTLED, path: FILE })).deny).toBe(tooOld)
  const after = await tool($, { design: SETTLED, path: FILE })
  expect(after.deny).toBe('The bigger is better guard recorded nothing: this Claude Code is too old for it, as its earlier line in this session says.')
  expect(after.result).toBeUndefined()
  expect(w.logs).toEqual([tooOld])
  expect(w.errors()).toHaveLength(1)
  expect(w.events().filter(l => l.kind === 'too-old')).toHaveLength(1)
  expect(passesKept(w)).toEqual([])
  expect(kinds(w, 'design-settled')).toEqual([])
  expect(refusals(w)).toEqual([])
})

for (const [name, input, extra, needle] of [
  ['a subagent', { design: SETTLED, path: FILE }, { agentId: 'a1' }, 'Only the main session'],
  ['a settled design named by a relative path', { design: 'late-orders.html', path: FILE }, {}, '"design" must be the absolute path'],
  ['a path that is not absolute', { design: SETTLED, path: 'docs/design' }, {}, '"path" must be the absolute path'],
  ['a field the tool has no place for', { design: SETTLED, path: FILE, offer: 'o1' }, {}, 'no place for "offer"'],
] as const)
  test(`${name} is refused before the settled design is read`, KIT, async ($, on) => {
    const w = await app($, on)
    await answered($, w, 'o1')
    const r = await tool($, input, extra)
    expect(r.deny).toContain(needle)
    expect(w.tctl.designRan).toEqual([])
    expect(passesKept(w)).toEqual([])
    expect(refusals(w)).toHaveLength(1)
  })

test('a call another guard refuses beneath is refused in its words, and reads nothing', KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  w.ctl.screenRefuses = 'late-orders'
  const r = await tool($, { design: SETTLED, path: FILE })
  expect(r.deny).toContain('this call carries a secret')
  expect(w.tctl.designRan).toEqual([])
})

// A commit, as a checkout on no branch holds one in its HEAD.
const NO_BRANCH = '4f2a9c1d0e\n'
const SIDE = `${APP}/.claude/worktrees/side`

test('a settled design sent from a checkout on no branch binds nothing, and is refused as the design call it is: in its own words, with the call to send again, and logged as its own refusal', KIT, async ($, on) => {
  const w = await app($, on)
  w.trees[SIDE] = onBranch('x', [], { head: NO_BRANCH, gitdir: `${APP}/.git/worktrees/side` })
  await answered($, w, 'o1')
  const r = await tool($, { design: SETTLED, path: `${SIDE}/docs/design/late-orders.html` })
  expect(r.deny).toBe(
    `${SIDE} is on no branch, so no pull request could end a pass kept for it and no result could be recorded for the job. Nothing was bound. Check out the job's branch there, or name a path in the worktree the job is built in, then send the design call again.`,
  )
  expect(passesKept(w)).toEqual([])
  expect(w.kept('claimed:')).toEqual([])
  expect(w.logs).toEqual([])
  expect(kinds(w, 'design-settled')).toEqual([])
  expect(kinds(w, 'claimed')).toEqual([])
  expect(refusals(w)).toMatchObject([{ why: 'detached', offer: 'o1' }])
  expect(w.events().filter(l => l.kind === 'claim-refused')).toEqual([])
  // The same call from the checkout that is on a branch binds the pick.
  const bound = await tool($, { design: SETTLED, path: FILE })
  expect(bound.deny).toBeUndefined()
  expect(passesKept(w).map(p => p.subject)).toEqual([`${APP}@42-late-orders`])
})

// ---- What the claim under a design call refuses: each is the design call's own refusal ----

const claimRefusals = (w: TW) => w.events().filter(l => l.kind === 'claim-refused')
// A worktree's folder before the worktree is made: inside the checkout, and not on disk.
const UNMADE = `${APP}/.claude/worktrees/42-late-orders`

test("a record naming an offer with no pick of Dan's in this session is refused as the design call it is: each is logged as the design tool's own refusal, with its reason, and none as a claim's", KIT, async ($, on) => {
  const w = await app($, on)
  const naming = (id: string) => void (w.tctl.designs = { [SETTLED]: ok(HOW_FAR_AMBITIOUS.replace('o1', id)) })
  expect((await offer($, TWO, 'o1')).deny).toBeUndefined()
  expect((await tool($, { design: SETTLED, path: FILE })).deny).toContain("Offer o1 still waits on Dan's choice")
  await answered($, w, 'o2', NONE, 'Look for a bigger version')
  naming('o2')
  expect((await tool($, { design: SETTLED, path: FILE })).deny).toContain('Offer o2 was closed with no pick')
  w.tctl.session = 's2'
  await answered($, w, 'o3')
  w.tctl.session = undefined
  naming('o3')
  expect((await tool($, { design: SETTLED, path: FILE })).deny).toContain('Offer o3 was answered in another session')
  naming('o9')
  expect((await tool($, { design: SETTLED, path: FILE })).deny).toContain('No offer is stored under o9')
  expect(refusals(w).map(l => [l.why, l.offer])).toEqual([
    ['unanswered', 'o1'],
    ['declined', 'o2'],
    ['another-session', 'o3'],
    ['unknown-offer', 'o9'],
  ])
  expect(claimRefusals(w)).toEqual([])
  expect(passesKept(w)).toEqual([])
  expect(kinds(w, 'design-settled')).toEqual([])
})

test('a settled design sent with a path that is not on disk, or one in no checkout, binds nothing and is refused as the design call it is: nothing was bound, the design call is the one to send again, and each is logged as its own refusal', KIT, async ($, on) => {
  const w = await app($, on)
  w.tctl.gone = [UNMADE]
  await answered($, w, 'o1')
  w.logs.length = 0
  const unmade = await tool($, { design: SETTLED, path: UNMADE })
  expect(unmade.deny).toBe(
    `${UNMADE} is not on disk yet, so the guard cannot tell which checkout and branch this job is built in. Nothing was bound. Make the worktree, then send the design call again with its folder as the path.`,
  )
  const outside = await tool($, { design: SETTLED, path: '/tmp/notes.txt' })
  expect(outside.deny).toContain('is in no git checkout')
  expect(refusals(w).map(l => l.why)).toEqual(['path-not-there', 'no-checkout'])
  expect(claimRefusals(w)).toEqual([])
  expect(passesKept(w)).toEqual([])
  expect(w.logs).toEqual([])
  expect(kinds(w, 'design-settled')).toEqual([])
  expect(kinds(w, 'claimed')).toEqual([])
  // The claim tool's own refusal of the same path is still worded and logged as a claim's.
  const claim = (await $.tool.call({ tool: 'mcp__bigger-is-better__claim', tool_use_id: 't2', offer: 'o1', path: UNMADE } as never)) as R
  expect(claim.deny).toBe(`${UNMADE} is not on disk yet, so the guard cannot tell which checkout and branch this job is built in. Nothing was claimed. Make the worktree, then send the claim again with its folder as the path.`)
  expect(claimRefusals(w).map(l => l.why)).toEqual(['path-not-there'])
})

test("a disk that cannot say whether the path is there, and a store that will not keep the pass, are the guard's own failures said of the design call: nothing was bound, and the design call is the one to send again", KIT, async ($, on) => {
  const w = await app($, on)
  await answered($, w, 'o1')
  w.tctl.existsFails = [FILE]
  const unseen = await tool($, { design: SETTLED, path: FILE })
  expect(unseen.deny).toContain(`${FAILED}look whether the path of this design call is on disk`)
  expect(unseen.deny).toContain('nothing was bound')
  expect(unseen.deny).not.toContain('claim')
  w.tctl.existsFails = []
  w.tctl.writesLeft = 0
  const unkept = await tool($, { design: SETTLED, path: FILE })
  expect(unkept.deny).toContain(`${FAILED}keep the pass for this design call`)
  expect(unkept.deny).toContain('nothing was bound')
  expect(unkept.deny).toContain('Send the design call again, and if it fails again tell Dan.')
  expect(unkept.deny).not.toContain('claim')
  expect(passesKept(w)).toEqual([])
  expect(kinds(w, 'design-settled')).toEqual([])
  expect(claimRefusals(w)).toEqual([])
})

test('an input that is no claim is refused in the words of the call that made the claim', () => {
  expect(claimProblem({ offer: 'two words', path: FILE })).toContain('refused this claim: ')
  expect(claimProblem({ offer: 'two words', path: FILE }, 'design call')).toContain('refused this design call: ')
})
