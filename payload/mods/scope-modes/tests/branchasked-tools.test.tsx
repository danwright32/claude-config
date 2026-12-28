import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import type { On } from 'claude-code'
import type {} from '../types/index.d.ts'
import { asleepRecord, bash, call, closingChecks, command, CURRENT, edit, type Opts, start, stop, T0, type $T, withDeps, world } from './engine-harness.tsx'

// Winding down's three questions about a branch or a pull request, asked through the tools (#3966).
// Each of the three tools asks only with the answer the session recommends and why (R1), says what
// each answer does to the branch on this Mac, its worktree and the branch on GitHub (R2), and shows
// the state it read itself from git and GitHub (R3). An answer in Dan's own words is no choice of
// either answer. tests/branchasked.test.ts holds the wording of every state; here each tool is
// called as a session calls it, with git and GitHub answered by the harness.

const BRANCH_TOOL = 'mcp__scope-modes__leave_branch'
const PR_TOOL = 'mcp__scope-modes__leave_pr_open'
const CLEANUP_TOOL = 'mcp__scope-modes__open_cleanup_branch'
const PASS = (answers: string) =>
  `Pass recommend, the answer you recommend to Dan, as exactly ${answers}, and reason, one or two plain sentences (at most 160 characters) saying why you recommend it.`
const NO_RECOMMEND = 'This question is asked only with a recommendation.'
const NO_REASON = 'This question is asked only with the reason for the recommendation.'
const HIS_WORDS = 'can you commit it without merging to main?'
const notAnsweredSaid = (still: string) =>
  `Dan has not answered: he wrote "${HIS_WORDS}". That is not a choice of either answer, so nothing is recorded as his decision and neither answer may be acted on: ${still}. Answer what he wrote, then ask him again with this tool.`
// What the mod holds as Dan's recorded answers: the last value it wrote under each key of its own
// state, which a test sees only as it is written. Each test's world starts with nothing written.
let written: Record<string, unknown> = {}
const watched = (on: On, o: Opts = {}) => {
  written = {}
  on('state.set', async ($, e, next) => {
    const { key, value } = e as { key: string; value: unknown }
    const done = await next(e)
    written[key] = value
    return done
  })
  return world(on, o)
}
const kept = (key: 'leftBranch' | 'leftOpen' | 'cleanup') => (written[key] as unknown[] | undefined) ?? []

// ---- leave_branch ----

// The session's folder as a worktree of the repository, on the branch asked about.
const LINKED = 'worktree /main\nbranch refs/heads/main\n\nworktree /repo\nbranch refs/heads/fix-700\n'
const branchAsk = (extra: Record<string, unknown> = {}, id = 'b1') => ({ tool: BRANCH_TOOL, branch: 'fix-700', recommend: 'Clean it up', reason: 'nothing is left to do on it', tool_use_id: id, ...extra }) as never

test('leave_branch asks nothing without a recommendation that is one of its own answers and a reason, and says what to pass (#3966 R1)', withDeps, async ($, on) => {
  const { w, clock } = watched(on,{ branch: 'fix-700', worktrees: LINKED, ask: 'Leave it as it is' })
  await start($ as never, clock)
  const pass = `${PASS('"Leave it as it is" or "Clean it up"')} Dan was not asked and nothing was recorded.`
  expect(await call($ as never, { tool: BRANCH_TOOL, branch: 'fix-700', tool_use_id: 'b1' } as never)).toBe(`${NO_RECOMMEND} ${pass}`)
  // The reason for leaving that the tool once took is no recommendation.
  expect(await call($ as never, { tool: BRANCH_TOOL, branch: 'fix-700', why: 'another session stands on it', tool_use_id: 'b2' } as never)).toBe(`${NO_RECOMMEND} ${pass}`)
  expect(await call($ as never, branchAsk({ recommend: 'Keep it' }, 'b3'))).toBe(`"Keep it" is not an answer this question offers. ${pass}`)
  expect(await call($ as never, branchAsk({ reason: ' ' }, 'b4'))).toBe(`${NO_REASON} ${pass}`)
  expect(await call($ as never, branchAsk({ reason: 'x'.repeat(161) }, 'b5'))).toBe(`The reason is 161 characters, and at most 160 are shown beside the answers. ${pass}`)
  expect(w.asked).toEqual([])
  expect(kept('leftBranch')).toEqual([])
})

test('leave_branch draws the recommended answer first and marked, its reason, the state read and what each answer does, whichever answer is recommended (#3966 R1, R2)', withDeps, async ($, on) => {
  const { w, clock } = watched(on,{ branch: 'fix-700', worktrees: LINKED, ask: 'Clean it up (Recommended)' })
  await start($ as never, clock)
  expect(await call($ as never, branchAsk())).toBe('Dan said clean it up: winding down waits for the branch fix-700 to be deleted here and any worktree on it to go.')
  expect(w.asked).toEqual([
    [
      'Leave the branch fix-700 in o/r as it is, or clean it up?',
      'Read just now, from this Mac and GitHub:',
      '- On this Mac: the branch is here, with a worktree at /repo.',
      '- Not committed: nothing.',
      '- Not pushed: nothing, GitHub has every commit.',
      '- Pull request: none.',
      'Claude recommends "Clean it up": nothing is left to do on it.',
      'Leave it as it is: nothing is deleted, on this Mac or on GitHub. Winding down does not wait on the branch.',
      'Clean it up: Claude deletes the branch on this Mac and removes its worktree. It has no pull request, so Claude also deletes the branch on GitHub, or opens and merges a pull request for it.',
    ].join('\n'),
  ])
  expect(w.askedOptions).toEqual([['Clean it up (Recommended)', 'Leave it as it is']])
  expect(kept('leftBranch')).toEqual([])
  // Leaving is recommended as easily, and his pick of the marked answer is recorded with its reason.
  w.o.ask = 'Leave it as it is (Recommended)'
  expect(await call($ as never, branchAsk({ recommend: 'Leave it as it is', reason: 'Another session stands on it.' }, 'b2'))).toBe('Dan chose to leave the branch fix-700 in o/r as it is: winding down counts it settled.')
  expect(w.askedOptions[1]).toEqual(['Leave it as it is (Recommended)', 'Clean it up'])
  expect(w.asked[1]).toContain('\nClaude recommends "Leave it as it is": Another session stands on it.\nLeave it as it is: ')
  expect(kept('leftBranch')).toEqual([{ repo: 'o/r', branch: 'fix-700', files: [], why: 'Another session stands on it' }])
  // Picked against the recommendation, the record says so, never the reason given for cleaning up.
  w.o.ask = 'Leave it as it is'
  await call($ as never, branchAsk({}, 'b3'))
  expect(kept('leftBranch')).toEqual([{ repo: 'o/r', branch: 'fix-700', files: [], why: 'chosen over the recommendation to clean it up' }])
})

const SAME_REASON = 'could not be read either, for the same reason.'
const pr40 = (state: string) => ({ pr: { number: 40, state, url: 'https://github.com/o/r/pull/40', headRefName: 'fix-700', closingIssuesReferences: [] }, issues: {} })
const HERE_LINKED = '- On this Mac: the branch is here, with a worktree at /repo.'
for (const [state, opts, lines] of [
  ['committed and pushed, with no pull request', {}, [HERE_LINKED, '- Not committed: nothing.', '- Not pushed: nothing, GitHub has every commit.', '- Pull request: none.']],
  ['with files not committed', { dirty: ['/repo'], dirtyFiles: ['notes.md', 'app.ts'] }, [HERE_LINKED, '- Not committed: 2 files (notes.md, app.ts).', '- Not pushed: nothing, GitHub has every commit.', '- Pull request: none.']],
  ['with commits not pushed', { branchTip: 'def', ahead: 2 }, [HERE_LINKED, '- Not committed: nothing.', '- Not pushed: 2 commits.', '- Pull request: none.']],
  [
    'whose commit on GitHub is not on this Mac',
    { branchTip: 'def', githubCommitHere: false },
    [HERE_LINKED, '- Not committed: nothing.', "- Not pushed: not counted, as GitHub's copy has at least one commit this Mac lacks: deleting that copy loses what only it holds, unless saved first.", '- Pull request: none.'],
  ],
  [
    'that has diverged from GitHub',
    { branchTip: 'def', ahead: 1, behind: 2 },
    [HERE_LINKED, '- Not committed: nothing.', "- Not pushed: 1 commit. GitHub's copy has 2 commits the branch here lacks: deleting that copy loses what only it holds, unless saved first.", '- Pull request: none.'],
  ],
  ['never pushed', { branchOnGitHub: false }, [HERE_LINKED, '- Not committed: nothing.', '- Not pushed: the whole branch, which is not on GitHub.', '- Pull request: none.']],
  ['with an open pull request', { gh: pr40('OPEN') }, [HERE_LINKED, '- Not committed: nothing.', '- Not pushed: nothing, GitHub has every commit.', '- Pull request: #40, open.']],
  [
    'with a merged pull request, its branch gone from GitHub',
    { gh: pr40('MERGED'), branchOnGitHub: false },
    [HERE_LINKED, '- Not committed: nothing.', '- Not pushed: not compared, as the branch is no longer on GitHub (pull request #40 is merged).', '- Pull request: #40, merged.'],
  ],
  [
    "on the repository's main folder",
    { worktrees: 'worktree /repo\nbranch refs/heads/fix-700\n' },
    ["- On this Mac: the branch is here, checked out in the repository's main folder, /repo.", '- Not committed: nothing.', '- Not pushed: nothing, GitHub has every commit.', '- Pull request: none.'],
  ],
  [
    'that GitHub cannot be asked about',
    { gh: { pr: null, issues: {}, fails: 'error connecting to api.github.com' }, lsRemoteFails: 'fatal: unable to access origin' },
    [
      HERE_LINKED,
      '- Not committed: nothing.',
      '- Not pushed: could not be read (fatal: unable to access origin). Deleting it on GitHub loses every commit that is only there.',
      '- Pull request: could not be read (error connecting to api.github.com).',
    ],
  ],
] as [string, Opts, string[]][])
  test(`leave_branch shows the state it read of a branch ${state}, whatever the reason passed says (#3966 R3)`, withDeps, async ($, on) => {
    const { w, clock } = watched(on,{ branch: 'fix-700', worktrees: LINKED, ask: 'Clean it up' })
    await start($ as never, clock)
    Object.assign(w.o, opts)
    await call($ as never, branchAsk({ reason: 'every file is committed, every commit is pushed and its pull request is merged' }))
    expect(w.asked.length).toBe(1)
    expect((w.asked[0] as string).split('\n').slice(1, 6)).toEqual(['Read just now, from this Mac and GitHub:', ...lines])
  })

test('leave_branch says a branch in another repository could not be read on this Mac, never that nothing is uncommitted or unpushed (#3966 R3)', withDeps, async ($, on) => {
  const { w, clock } = watched(on,{ branch: 'fix-700', worktrees: LINKED, ask: 'Clean it up' })
  await start($ as never, clock)
  await call($ as never, branchAsk({ repo: 'o/other' }))
  // The reason is written once, and the loss on GitHub is said in the line of the commits it is about.
  expect((w.asked[0] as string).split('\n').slice(2, 6)).toEqual([
    '- On this Mac: could not be read (it is in another repository than this checkout).',
    `- Not committed: ${SAME_REASON}`,
    `- Not pushed: ${SAME_REASON} Deleting it on GitHub loses every commit that is only there.`,
    '- Pull request: none.',
  ])
})

test('leave_branch asks nothing when the question would not reach Dan whole, and says so with what still holds (#3966)', withDeps, async ($, on) => {
  // The branch's name is what the answer acts on, so it is never cut: one this long passes what the dialog shows whole.
  const branch = `fix-${'x'.repeat(1500)}`
  const { w, clock } = watched(on, { branch, worktrees: `worktree /main\nbranch refs/heads/main\n\nworktree /repo\nbranch refs/heads/${branch}\n`, ask: 'Leave it as it is' })
  await start($ as never, clock)
  // Compared with the name set aside: a failure would otherwise bury its message under the name.
  expect(((await call($ as never, branchAsk({ branch }))) as string).split(branch).join('<the branch>')).toBe(
    'The question would not reach Dan whole (The question: it is 2110 UTF-16 code units, and the dialog shows text whole only up to 1500), so he was not asked and nothing was recorded: winding down still waits on the branch <the branch>. No reason fits, however short: tell Dan that this question cannot be drawn, and why.',
  )
  expect(w.asked).toEqual([])
  expect(kept('leftBranch')).toEqual([])
})

test('leave_branch, where the question fits with a shorter reason, says how many characters of the reason passed fit, and asks with a reason that short (#3966)', withDeps, async ($, on) => {
  // A branch name long enough that the question has room for a short reason and not for a long one.
  const branch = `fix-${'x'.repeat(540)}`
  const { w, clock } = watched(on, { branch, worktrees: `worktree /main\nbranch refs/heads/main\n\nworktree /repo\nbranch refs/heads/${branch}\n`, ask: 'Leave it as it is' })
  await start($ as never, clock)
  const reason = 'the notes on it are not finished, and another session still stands on it, so '.repeat(3).slice(0, 160)
  const said = ((await call($ as never, branchAsk({ branch, reason }))) as string).split(branch).join('<the branch>')
  const room = Number(/cut to its first (\d+) characters/.exec(said)?.[1])
  const any = Number(/any reason of at most (\d+) characters/.exec(said)?.[1])
  expect(said).toBe(
    `The question would not reach Dan whole (The question: it takes 22 rows in a window 76 columns wide, and text is asked only up to 20 rows, so that no part of it is far above the answers), so he was not asked and nothing was recorded: winding down still waits on the branch <the branch>. This reason fits when cut to its first ${room} characters, and so does any reason of at most ${any} characters, whatever its words (a character outside ASCII counting as two).`,
  )
  expect(room).toBeGreaterThan(0)
  expect(room).toBeLessThan(160)
  expect(any).toBeGreaterThan(0)
  expect(any).toBeLessThanOrEqual(room)
  expect(w.asked).toEqual([])
  expect(await call($ as never, branchAsk({ branch, reason: reason.slice(0, room) }, 'b2'))).toBe(`Dan chose to leave the branch ${branch} in o/r as it is: winding down counts it settled.`)
  expect(w.asked.length).toBe(1)
})

test('leave_branch still asks about a branch in a folder whose path alone passes what the dialog shows whole, with the path shown by its end (#3966)', withDeps, async ($, on) => {
  const folder = `/${'x'.repeat(1500)}`
  const { w, clock } = watched(on, { branch: 'fix-700', worktrees: `worktree /main\nbranch refs/heads/main\n\nworktree ${folder}\nbranch refs/heads/fix-700\n`, ask: 'Leave it as it is' })
  await start($ as never, clock)
  expect(await call($ as never, branchAsk())).toBe('Dan chose to leave the branch fix-700 in o/r as it is: winding down counts it settled.')
  expect((w.asked[0] as string).split('\n')[2]).toBe(`- On this Mac: the branch is here, with a worktree at ...${'x'.repeat(57)}.`)
})

// What his "leave" answer records is cut from the question he read: every name it holds is one the
// question named, and files it could not name are recorded as a number.
const wroteFiles = async ($: $T, files: string[]) => {
  for (const [i, f] of files.entries()) expect(await call($, edit(`/repo/${f}`, `w${i}`))).toBe('ran')
}
const leaveAsk = (id = 'b1') => branchAsk({ recommend: 'Leave it as it is', reason: 'the notes are not finished' }, id)
const LONG_NAMES = Array.from({ length: 40 }, (_, i) => `a/long/folder/of/this/project/holding/file-number-${i}.ts`)
const COUNTED_LEAVE = " Winding down does not wait on this session's files, not named here, while 40 or fewer are uncommitted."

for (const n of [1, 5, 6])
  test(`leave_branch names each of ${n} uncommitted files this session wrote, and records exactly the names it showed (#3966)`, withDeps, async ($, on) => {
    const files = Array.from({ length: n }, (_, i) => `f${i}.md`)
    const { w, clock } = watched(on, { branch: 'fix-700', worktrees: LINKED, dirty: ['/repo'], dirtyFiles: files, ask: 'Leave it as it is' })
    await start($ as never, clock)
    await wroteFiles($ as never, files)
    expect(await call($ as never, leaveAsk())).toBe(`Dan chose to leave the branch fix-700 in o/r as it is: winding down counts it settled, with ${files.join(', ')} uncommitted.`)
    const question = w.asked[0] as string
    expect(question).toContain(`\n- Not committed: ${n} file${n === 1 ? '' : 's'} (${files.join(', ')}).\n`)
    expect(question).toContain(` This answer also covers ${files.join(', ')}, and no other file: winding down does not wait for ${n === 1 ? 'it' : 'them'} to be committed.`)
    expect(kept('leftBranch')).toEqual([{ repo: 'o/r', branch: 'fix-700', files, why: 'the notes are not finished' }])
    // A name the record holds is a name the question showed.
    expect((kept('leftBranch')[0] as { files: string[] }).files.filter(f => !question.includes(f))).toEqual([])
    // A file he was not asked about asks again.
    w.o.dirtyFiles = [...files, 'new.ts']
    expect(await call($ as never, edit('/repo/new.ts', 'x1'))).toBe('ran')
    await command($ as never, 'winddown')
    expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: there are uncommitted changes \(new\.ts\)/)
  })

test('leave_branch counts 40 uncommitted files whose names do not fit, says they are not named, and records their number and no name (#3966)', withDeps, async ($, on) => {
  const { w, clock } = watched(on, { branch: 'fix-700', worktrees: LINKED, dirty: ['/repo'], dirtyFiles: LONG_NAMES, ask: 'Leave it as it is' })
  await start($ as never, clock)
  await wroteFiles($ as never, LONG_NAMES)
  expect(await call($ as never, leaveAsk())).toBe(
    'Dan chose to leave the branch fix-700 in o/r as it is: winding down counts it settled, with 40 files uncommitted that the question counted and did not name: his answer covers no more than 40.',
  )
  const question = w.asked[0] as string
  expect(question).toContain('\n- Not committed: 40 files, whose names this question does not show.\n')
  expect(question).toContain(COUNTED_LEAVE)
  expect(question).not.toContain('file-number-')
  expect(kept('leftBranch')).toEqual([{ repo: 'o/r', branch: 'fix-700', files: [], unnamed: 40, why: 'the notes are not finished' }])
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toBeUndefined()
})

test('leave_branch names 4 files once where their names do not fit twice, covers them as "those 4 files", and records their names (#3966)', withDeps, async ($, on) => {
  const files = LONG_NAMES.slice(0, 4)
  const { w, clock } = watched(on, { branch: 'fix-700', worktrees: LINKED, dirty: ['/repo'], dirtyFiles: files, ask: 'Leave it as it is' })
  await start($ as never, clock)
  await wroteFiles($ as never, files)
  expect(await call($ as never, leaveAsk())).toBe(`Dan chose to leave the branch fix-700 in o/r as it is: winding down counts it settled, with ${files.join(', ')} uncommitted.`)
  const question = w.asked[0] as string
  expect(question).toContain(`\n- Not committed: 4 files (${files.join(', ')}).\n`)
  expect(question).toContain(' This answer also covers those 4 files, and no other file: winding down does not wait for them to be committed.')
  expect(kept('leftBranch')).toEqual([{ repo: 'o/r', branch: 'fix-700', files, why: 'the notes are not finished' }])
  // Recorded by name, so a fifth file is not covered, as the answer said.
  w.o.dirtyFiles = [...files, 'new.ts']
  expect(await call($ as never, edit('/repo/new.ts', 'x1'))).toBe('ran')
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: there are uncommitted changes \(new\.ts\)/)
})

test('a counted leave answer asks again once more files are uncommitted than it counted (#3966)', withDeps, async ($, on) => {
  const { w, clock } = watched(on, { branch: 'fix-700', worktrees: LINKED, dirty: ['/repo'], dirtyFiles: LONG_NAMES, ask: 'Leave it as it is' })
  await start($ as never, clock)
  await wroteFiles($ as never, LONG_NAMES)
  await call($ as never, leaveAsk())
  w.o.dirtyFiles = [...LONG_NAMES, 'new.ts']
  expect(await call($ as never, edit('/repo/new.ts', 'x1'))).toBe('ran')
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: there are uncommitted changes \(/)
})

test("leave_branch covers only the files this session wrote, each by its name, where the checkout holds another's too (#3966)", withDeps, async ($, on) => {
  const { w, clock } = watched(on, { branch: 'fix-700', worktrees: LINKED, dirty: ['/repo'], dirtyFiles: ['mine.md', 'theirs.md'], ask: 'Leave it as it is' })
  await start($ as never, clock)
  await wroteFiles($ as never, ['mine.md'])
  await call($ as never, leaveAsk())
  const question = w.asked[0] as string
  expect(question).toContain('\n- Not committed: 2 files (mine.md, theirs.md).\n')
  expect(question).toContain(' This answer also covers mine.md, and no other file: winding down does not wait for it to be committed.')
  expect(kept('leftBranch')).toEqual([{ repo: 'o/r', branch: 'fix-700', files: ['mine.md'], why: 'the notes are not finished' }])
})

test("leave_branch takes an answer in Dan's own words as no choice: nothing is recorded, an earlier answer no longer stands, and the session is told he has not answered (#3966)", withDeps, async ($, on) => {
  const { w, clock } = watched(on,{ branch: 'fix-700', worktrees: LINKED, ask: HIS_WORDS })
  await start($ as never, clock)
  expect(await call($ as never, bash('git commit -m wip'))).toBe('ran')
  await command($ as never, 'winddown')
  expect(await call($ as never, branchAsk())).toBe(notAnsweredSaid('winding down still waits on the branch fix-700'))
  expect(kept('leftBranch')).toEqual([])
  expect((await stop($ as never)).block).toMatch(/there is no PR for fix-700 yet/)
  // After a recorded answer to leave it, his own words withdraw it, and that is said.
  w.o.ask = 'Leave it as it is'
  await call($ as never, branchAsk({}, 'b2'))
  expect((kept('leftBranch')).length).toBe(1)
  w.o.ask = HIS_WORDS
  expect(await call($ as never, branchAsk({}, 'b3'))).toBe(notAnsweredSaid('winding down still waits on the branch fix-700, and his earlier answer to leave it as it is no longer stands'))
  expect(kept('leftBranch')).toEqual([])
  expect((await stop($ as never)).block).toMatch(/there is no PR for fix-700 yet/)
})

// ---- leave_pr_open ----

const merged = () => ({ pr: { number: 12, state: 'MERGED', url: 'https://github.com/o/r/pull/12', closingIssuesReferences: [{ number: 616 }] }, issues: { 616: 'CLOSED' } })
const openPr = (number: number, head: string) => ({ number, state: 'OPEN', url: `https://github.com/o/r/pull/${number}`, headRefName: `fix-${number}`, headRefOid: head, closingIssuesReferences: [] })
// Closed with the comment such a close leaves, naming the PR that replaced it: the one reason Dan is asked about a closed PR.
const CLOSED_AT = '2026-10-09T15:00:00Z'
const closedPr = (number: number, head: string) => ({ ...openPr(number, head), state: 'CLOSED', closedAt: CLOSED_AT, comments: [{ body: 'Replaced by #716.', createdAt: CLOSED_AT }] })
const pr716 = { ...openPr(716, 'ddd4444'), state: 'MERGED' }
const prAsk = (pr: number, extra: Record<string, unknown> = {}, id = 'l1') => ({ tool: PR_TOOL, pr, repo: 'o/r', recommend: 'Merge it', reason: 'its checks pass and nothing waits on a reviewer', tool_use_id: id, ...extra }) as never

test("leave_pr_open asks nothing without a recommendation that is an answer to the question the PR's state calls for, and says what to pass (#3966 R1)", withDeps, async ($, on) => {
  const { w, clock } = watched(on,{ ask: 'Leave it open' })
  w.o.gh = { ...merged(), others: [openPr(31, 'aaa1111'), closedPr(711, 'bbb2222'), pr716] }
  await start($ as never, clock)
  const open = `${PASS('"Leave it open" or "Merge it"')} Dan was not asked and nothing was recorded.`
  const closed = `${PASS('"Leave it closed" or "Reopen it"')} Dan was not asked and nothing was recorded.`
  expect(await call($ as never, { tool: PR_TOOL, pr: 31, repo: 'o/r', tool_use_id: 'l1' } as never)).toBe(`PR #31 in o/r is open. ${NO_RECOMMEND} ${open}`)
  // The reason for leaving that the tool once took is no recommendation.
  expect(await call($ as never, { tool: PR_TOOL, pr: 31, repo: 'o/r', why: "awaiting Denys's review", tool_use_id: 'l2' } as never)).toBe(`PR #31 in o/r is open. ${NO_RECOMMEND} ${open}`)
  expect(await call($ as never, prAsk(31, { reason: '' }, 'l3'))).toBe(`PR #31 in o/r is open. ${NO_REASON} ${open}`)
  // An answer of the other question is no answer of this one: the state GitHub gives decides which is asked.
  expect(await call($ as never, prAsk(31, { recommend: 'Reopen it' }, 'l4'))).toBe(`PR #31 in o/r is open. "Reopen it" is not an answer this question offers. ${open}`)
  expect(await call($ as never, prAsk(711, {}, 'l5'))).toBe(`PR #711 in o/r is closed without merging. "Merge it" is not an answer this question offers. ${closed}`)
  expect(await call($ as never, { tool: PR_TOOL, pr: 711, repo: 'o/r', tool_use_id: 'l6' } as never)).toBe(`PR #711 in o/r is closed without merging. ${NO_RECOMMEND} ${closed}`)
  expect(w.asked).toEqual([])
  expect(kept('leftOpen')).toEqual([])
})

test('leave_pr_open draws the recommended answer first and marked, its reason, the state read and what each answer does, whichever answer is recommended (#3966 R1, R2)', withDeps, async ($, on) => {
  const { w, clock } = watched(on,{ alsoHere: ['fix-31'], ask: 'Merge it (Recommended)' })
  w.o.gh = { ...merged(), others: [openPr(31, 'aaa1111')] }
  await start($ as never, clock)
  expect(await call($ as never, prAsk(31))).toBe('Dan said merge it: winding down waits on PR #31 in o/r until it is merged.')
  expect(w.asked).toEqual([
    [
      'Leave PR #31 in o/r open, or merge it?',
      'Read just now, from this Mac and GitHub:',
      '- Pull request: #31, open at commit aaa1111, from the branch fix-31.',
      '- On this Mac: the branch is here, with no worktree.',
      '- Not committed: nothing.',
      '- Not pushed: nothing, GitHub has every commit.',
      'Claude recommends "Merge it": its checks pass and nothing waits on a reviewer.',
      'Leave it open: nothing is merged or deleted. Its branch stays as it is on GitHub and on this Mac. Winding down does not wait on it as it stands, and the answer covers no later push.',
      'Merge it: Claude merges it, then deletes its branch on this Mac and on GitHub.',
    ].join('\n'),
  ])
  expect(w.askedOptions).toEqual([['Merge it (Recommended)', 'Leave it open']])
  expect(kept('leftOpen')).toEqual([])
  w.o.ask = 'Leave it open (Recommended)'
  expect(await call($ as never, prAsk(31, { recommend: 'Leave it open', reason: "awaiting Denys's review" }, 'l2'))).toBe('Dan chose to leave PR #31 in o/r open at aaa1111: winding down counts it settled until it is pushed to again.')
  expect(w.askedOptions[1]).toEqual(['Leave it open (Recommended)', 'Merge it'])
  expect(w.asked[1]).toContain('\nClaude recommends "Leave it open": awaiting Denys\'s review.\nLeave it open: ')
  expect(kept('leftOpen')).toEqual([{ repo: 'o/r', number: 31, head: 'aaa1111', why: "awaiting Denys's review" }])
  w.o.ask = 'Leave it open'
  await call($ as never, prAsk(31, {}, 'l3'))
  expect(kept('leftOpen')).toEqual([{ repo: 'o/r', number: 31, head: 'aaa1111', why: 'chosen over the recommendation to merge it' }])
})

test('leave_pr_open asks about a closed PR with the answers of that question, and what leaving it closed or reopening it does (#3966 R1, R2)', withDeps, async ($, on) => {
  const { w, clock } = watched(on,{ ask: 'Reopen it (Recommended)' })
  w.o.gh = { ...merged(), others: [closedPr(711, 'aaa1111'), pr716] }
  await start($ as never, clock)
  expect(await call($ as never, prAsk(711, { recommend: 'Reopen it', reason: 'two of its commits never reached #716' }))).toBe('Dan said reopen it: winding down waits on PR #711 in o/r until it is reopened and merged.')
  expect(w.asked).toEqual([
    [
      'Leave PR #711 in o/r closed without merging, as its closing comment names PR #716 ("Replaced by #716."), or reopen it?',
      'Read just now, from this Mac and GitHub:',
      '- Pull request: #711, closed without merging, from the branch fix-711.',
      '- On this Mac: the branch is not here.',
      '- Not committed: nothing.',
      '- Not pushed: nothing to compare, as the branch is not on this Mac.',
      'Claude recommends "Reopen it": two of its commits never reached #716.',
      'Leave it closed: nothing is merged or deleted. Its branch stays as it is on GitHub if it is there, and is not on this Mac. Winding down does not wait on it while it stays closed, and the answer does not cover it once reopened.',
      'Reopen it: Claude reopens it and merges it, then deletes its branch on GitHub if it is there. Nothing of it is on this Mac to delete.',
    ].join('\n'),
  ])
  expect(w.askedOptions).toEqual([['Reopen it (Recommended)', 'Leave it closed']])
})

const WT_31 = 'worktree /repo\nbranch refs/heads/main\n\nworktree /wt\nbranch refs/heads/fix-31\n'
for (const [state, opts, lines] of [
  ['is not on this Mac', {}, ['- On this Mac: the branch is not here.', '- Not committed: nothing.', '- Not pushed: nothing to compare, as the branch is not on this Mac.']],
  ['has commits not pushed', { alsoHere: ['fix-31'], branchTip: 'def', ahead: 3 }, ['- On this Mac: the branch is here, with no worktree.', '- Not committed: nothing.', '- Not pushed: 3 commits.']],
  [
    'has a worktree with a file not committed',
    { alsoHere: ['fix-31'], worktrees: WT_31, dirty: ['/wt'], dirtyFiles: ['notes.md'] },
    ['- On this Mac: the branch is here, with a worktree at /wt.', '- Not committed: 1 file (notes.md).', '- Not pushed: nothing, GitHub has every commit.'],
  ],
  [
    'cannot be compared with GitHub',
    { alsoHere: ['fix-31'], lsRemoteFails: 'fatal: unable to access origin' },
    ['- On this Mac: the branch is here, with no worktree.', '- Not committed: nothing.', '- Not pushed: could not be read (fatal: unable to access origin).'],
  ],
] as [string, Opts, string[]][])
  test(`leave_pr_open shows the state it read of a PR whose branch ${state}, whatever the reason passed says (#3966 R3)`, withDeps, async ($, on) => {
    const { w, clock } = watched(on,{ ask: 'Merge it' })
    w.o.gh = { ...merged(), others: [openPr(31, 'aaa1111')] }
    await start($ as never, clock)
    Object.assign(w.o, opts)
    await call($ as never, prAsk(31, { reason: 'it is merged already, and its branch is clean and pushed' }))
    expect(w.asked.length).toBe(1)
    expect((w.asked[0] as string).split('\n').slice(1, 6)).toEqual(['Read just now, from this Mac and GitHub:', '- Pull request: #31, open at commit aaa1111, from the branch fix-31.', ...lines])
  })

test('leave_pr_open says the branch of a PR in another repository could not be read on this Mac (#3966 R3)', withDeps, async ($, on) => {
  const { w, clock } = watched(on,{ alsoHere: ['fix-31'], ask: 'Merge it' })
  w.o.gh = { ...merged(), others: [openPr(31, 'aaa1111')] }
  await start($ as never, clock)
  await call($ as never, prAsk(31, { repo: 'o/other' }))
  const other = 'could not be read (it is in another repository than this checkout).'
  expect((w.asked[0] as string).split('\n').slice(2, 6)).toEqual(['- Pull request: #31, open at commit aaa1111, from the branch fix-31.', `- On this Mac: ${other}`, `- Not committed: ${SAME_REASON}`, `- Not pushed: ${SAME_REASON}`])
})

test('leave_pr_open shows the commit his answer to leave it open is recorded against, and records the commit it showed (#3966)', withDeps, async ($, on) => {
  const head = 'aaa1111bbb2222ccc3333ddd4444eee5555fff66'
  const { w, clock } = watched(on, { alsoHere: ['fix-31'], ask: 'Leave it open' })
  w.o.gh = { ...merged(), others: [openPr(31, head)] }
  await start($ as never, clock)
  expect(await call($ as never, prAsk(31))).toBe('Dan chose to leave PR #31 in o/r open at aaa1111: winding down counts it settled until it is pushed to again.')
  expect((w.asked[0] as string).split('\n')[2]).toBe('- Pull request: #31, open at commit aaa1111, from the branch fix-31.')
  expect(kept('leftOpen')).toEqual([{ repo: 'o/r', number: 31, head, why: 'chosen over the recommendation to merge it' }])
})

// Where this session stands is read the same way by both questions that read it: a read that
// throws is a fact not read, shown as that, and the answer covers nothing it could not see.
// The reason is the thrown read's own message, which under this harness is the engine's for a session.cwd that throws.
const FOLDER_UNREAD = 'could not be read (no implementation for session.cwd).'

test("leave_pr_open shows this Mac's side as not read when this session's folder cannot be read (#3966)", withDeps, async ($, on) => {
  const { w, clock } = watched(on, { alsoHere: ['fix-31'], ask: 'Merge it' })
  w.o.gh = { ...merged(), others: [openPr(31, 'aaa1111')] }
  await start($ as never, clock)
  w.o.cwdThrows = true
  expect(await call($ as never, prAsk(31))).toBe('Dan said merge it: winding down waits on PR #31 in o/r until it is merged.')
  expect((w.asked[0] as string).split('\n').slice(2, 6)).toEqual(['- Pull request: #31, open at commit aaa1111, from the branch fix-31.', `- On this Mac: ${FOLDER_UNREAD}`, `- Not committed: ${SAME_REASON}`, `- Not pushed: ${SAME_REASON}`])
})

test("leave_branch shows this Mac's side as not read when this session's folder cannot be read, and its answer covers no file (#3966)", withDeps, async ($, on) => {
  const { w, clock } = watched(on, { branch: 'fix-700', worktrees: LINKED, dirty: ['/repo'], dirtyFiles: ['notes.md'], ask: 'Leave it as it is' })
  await start($ as never, clock)
  await wroteFiles($ as never, ['notes.md'])
  w.o.cwdThrows = true
  expect(await call($ as never, leaveAsk())).toBe('Dan chose to leave the branch fix-700 in o/r as it is: winding down counts it settled.')
  expect((w.asked[0] as string).split('\n').slice(2, 6)).toEqual([
    `- On this Mac: ${FOLDER_UNREAD}`,
    `- Not committed: ${SAME_REASON}`,
    `- Not pushed: ${SAME_REASON} Deleting it on GitHub loses every commit that is only there.`,
    '- Pull request: none.',
  ])
  expect(w.asked[0]).not.toContain('notes.md')
  expect(kept('leftBranch')).toEqual([{ repo: 'o/r', branch: 'fix-700', files: [], why: 'the notes are not finished' }])
})

test("leave_pr_open takes an answer in Dan's own words as no choice: nothing is recorded, an earlier answer no longer stands, and the session is told he has not answered (#3966)", withDeps, async ($, on) => {
  const { w, clock } = watched(on,{ ask: HIS_WORDS })
  w.o.gh = { ...merged(), others: [openPr(31, 'aaa1111')] }
  await start($ as never, clock)
  expect(await call($ as never, prAsk(31))).toBe(notAnsweredSaid('winding down still waits on PR #31 in o/r'))
  expect(kept('leftOpen')).toEqual([])
  w.o.ask = 'Leave it open'
  await call($ as never, prAsk(31, {}, 'l2'))
  expect((kept('leftOpen')).length).toBe(1)
  w.o.ask = HIS_WORDS
  expect(await call($ as never, prAsk(31, {}, 'l3'))).toBe(notAnsweredSaid('winding down still waits on PR #31 in o/r, and his earlier answer to leave it open no longer stands'))
  expect(kept('leftOpen')).toEqual([])
})

// ---- open_cleanup_branch ----

const READINGS = 'tests/section-time-readings.tsv'
const onMainDirty = (extra: Opts = {}): Opts => ({ branch: 'main', dirty: ['/repo'], dirtyFiles: [READINGS], ...extra })
// The session wrote the reading itself, so it is this session's work to finish.
const startWrote = async ($: $T, clock: { settle: () => Promise<void> }) => {
  await start($, clock)
  expect(await call($, bash(`echo reading >> ${READINGS}`, 'w0'))).toBe('ran')
}
const cleanAsk = (extra: Record<string, unknown> = {}, id = 'k1') => ({ tool: CLEANUP_TOOL, branch: 'chore/readings', recommend: 'Open it', reason: 'the reading belongs in the committed record', tool_use_id: id, ...extra }) as never

test('open_cleanup_branch asks nothing without a recommendation that is one of its own answers and a reason, and says what to pass (#3966 R1)', withDeps, async ($, on) => {
  const { w, clock } = watched(on,onMainDirty({ ask: 'Open it' }))
  await startWrote($ as never, clock)
  await command($ as never, 'winddown')
  const pass = `${PASS('"Open it" or "Do not"')} Dan was not asked.`
  expect(await call($ as never, { tool: CLEANUP_TOOL, branch: 'chore/readings', tool_use_id: 'k1' } as never)).toBe(`${NO_RECOMMEND} ${pass}`)
  // The reason for the branch that the tool once took is no recommendation.
  expect(await call($ as never, { tool: CLEANUP_TOOL, branch: 'chore/readings', why: 'commit the monthly section time reading', tool_use_id: 'k2' } as never)).toBe(`${NO_RECOMMEND} ${pass}`)
  expect(await call($ as never, cleanAsk({ recommend: 'Yes' }, 'k3'))).toBe(`"Yes" is not an answer this question offers. ${pass}`)
  expect(await call($ as never, cleanAsk({ reason: undefined }, 'k4'))).toBe(`${NO_REASON} ${pass}`)
  expect(w.asked).toEqual([])
  expect(kept('cleanup')).toEqual([])
  expect(await call($ as never, bash('git switch -c chore/readings', 'c1'))).toMatch(/did not start a new branch/)
})

test('open_cleanup_branch draws the recommended answer first and marked, its reason, the state read and what each answer does, whichever answer is recommended (#3966 R1, R2)', withDeps, async ($, on) => {
  const { w, clock } = watched(on,onMainDirty({ ask: 'Do not (Recommended)' }))
  await startWrote($ as never, clock)
  await command($ as never, 'winddown')
  expect(await call($ as never, cleanAsk({ recommend: 'Do not', reason: 'the reading is a job of its own, due on the first' }))).toBe('Dan did not agree to the branch chore/readings, so winding down still refuses it.')
  expect(w.asked).toEqual([
    [
      'Open the branch chore/readings to commit 1 file this session wrote, or not?',
      'Read just now, from this Mac:',
      `- Not committed in /repo: ${READINGS}.`,
      '- That folder is on the branch: main.',
      '- The new branch: not on this Mac yet.',
      'Claude recommends "Do not": the reading is a job of its own, due on the first.',
      'Open it: Claude makes the new branch on this Mac, commits only this file on it, pushes it to GitHub as a pull request and merges that. Once merged, the branch is deleted on this Mac and on GitHub. No worktree is made.',
      'Do not: no branch is made, on this Mac or on GitHub. The file stays uncommitted, and this answer settles nothing about it.',
    ].join('\n'),
  ])
  expect(w.askedOptions).toEqual([['Do not (Recommended)', 'Open it']])
  expect(kept('cleanup')).toEqual([])
  w.o.ask = 'Open it (Recommended)'
  expect(await call($ as never, cleanAsk({}, 'k2'))).toMatch(/^Dan agreed: make the branch chore\/readings now/)
  expect(w.askedOptions[1]).toEqual(['Open it (Recommended)', 'Do not'])
  expect(w.asked[1]).toContain('\nClaude recommends "Open it": the reading belongs in the committed record.\nOpen it: ')
  expect(kept('cleanup')).toEqual([{ root: '/repo', branch: 'chore/readings', files: [READINGS], why: 'the reading belongs in the committed record' }])
  w.o.ask = 'Open it'
  await call($ as never, cleanAsk({ recommend: 'Do not', reason: 'the reading is a job of its own' }, 'k3'))
  expect(kept('cleanup')).toEqual([{ root: '/repo', branch: 'chore/readings', files: [READINGS], why: 'chosen over the recommendation not to open it' }])
})

test('open_cleanup_branch shows the files, the branch they are on and whether the new branch exists as it read them, whatever the reason passed says (#3966 R3)', withDeps, async ($, on) => {
  const { w, clock } = watched(on,onMainDirty({ ask: 'Do not', dirtyFiles: [READINGS, 'notes.md'] }))
  await startWrote($ as never, clock)
  expect(await call($ as never, edit('/repo/notes.md', 'w1'))).toBe('ran')
  await command($ as never, 'winddown')
  const claim = { reason: 'one file is uncommitted, on a branch of its own that does not exist yet' }
  await call($ as never, cleanAsk(claim))
  expect((w.asked[0] as string).split('\n').slice(0, 5)).toEqual([
    'Open the branch chore/readings to commit 2 files this session wrote, or not?',
    'Read just now, from this Mac:',
    `- Not committed in /repo: ${READINGS}, notes.md.`,
    '- That folder is on the branch: main.',
    '- The new branch: not on this Mac yet.',
  ])
})

for (const [what, branch, said] of [
  ['a detached head', '', 'a detached head names no branch'],
  ['a branch git cannot read', '__fails', 'git could not read the branch: fatal: not a git repository'],
] as const)
  test(`open_cleanup_branch shows ${what} as what it is, never as a branch, when the folder has come to stand on it since winding down began (#3966)`, withDeps, async ($, on) => {
    const { w, clock } = watched(on, onMainDirty({ ask: 'Do not' }))
    await startWrote($ as never, clock)
    await command($ as never, 'winddown')
    w.o.branch = branch
    await call($ as never, cleanAsk())
    expect((w.asked[0] as string).split('\n')[3]).toBe(`- That folder is on the branch: could not be read (${said}).`)
  })

test('open_cleanup_branch asks nothing about a branch already on this Mac, which cannot be opened as a new one, and says to pass another name (#3966)', withDeps, async ($, on) => {
  const { w, clock } = watched(on, onMainDirty({ ask: 'Open it' }))
  await startWrote($ as never, clock)
  await command($ as never, 'winddown')
  w.o.alsoHere = ['chore/readings']
  expect(await call($ as never, cleanAsk())).toBe('The branch chore/readings is already on this Mac, so it cannot be opened as a new branch: pass a name no branch has yet. Dan was not asked.')
  expect(w.asked).toEqual([])
  expect(kept('cleanup')).toEqual([])
  // The same call once no branch has the name is asked.
  w.o.alsoHere = []
  expect(await call($ as never, cleanAsk({}, 'k2'))).toMatch(/^Dan agreed: make the branch chore\/readings now/)
  expect((w.asked[0] as string).split('\n')[4]).toBe('- The new branch: not on this Mac yet.')
})

test('open_cleanup_branch tells the session every file Dan agreed to, as the question named them and the record holds them (#3966)', withDeps, async ($, on) => {
  const files = [READINGS, 'f1.md', 'f2.md', 'f3.md', 'f4.md', 'f5.md']
  const { w, clock } = watched(on, onMainDirty({ ask: 'Open it', dirtyFiles: files }))
  await startWrote($ as never, clock)
  for (const [i, f] of files.slice(1).entries()) expect(await call($ as never, edit(`/repo/${f}`, `e${i}`))).toBe('ran')
  await command($ as never, 'winddown')
  expect(await call($ as never, cleanAsk())).toBe(
    `Dan agreed: make the branch chore/readings now, with git switch -c chore/readings in /repo, commit only ${files.join(', ')} on it, and open its PR. Winding down lets it start once, while nothing else is uncommitted.`,
  )
  expect(w.asked[0]).toContain(`\n- Not committed in /repo: ${files.join(', ')}.\n`)
  expect(kept('cleanup')).toEqual([{ root: '/repo', branch: 'chore/readings', files, why: 'the reading belongs in the committed record' }])
})

// Twenty files of ordinary names: more than the question's lines hold with any reason, and fewer than one sentence does.
const TWENTY = [READINGS, ...Array.from({ length: 19 }, (_, i) => `payload/mods/scope-modes/tests/more-${i}.test.ts`)]
const TWENTY_ASKED = `Open the branch chore/readings to commit ${TWENTY.join(', ')} (Claude recommends "Open it": the reading belongs in the committed record)? Winding down lets it start for these files only, and finishes it like any other PR.`
const wroteTwenty = async ($: $T, clock: { settle: () => Promise<void> }) => {
  await startWrote($, clock)
  for (const [i, f] of TWENTY.slice(1).entries()) expect(await call($, edit(`/repo/${f}`, `e${i}`))).toBe('ran')
  await command($, 'winddown')
}

test("open_cleanup_branch asks in one sentence naming every file where the files' names leave its lines no room, with the recommended answer first and marked, and records the files it named (#3966)", withDeps, async ($, on) => {
  const { w, clock } = watched(on, onMainDirty({ ask: 'Open it (Recommended)', dirtyFiles: TWENTY }))
  await wroteTwenty($ as never, clock)
  expect(await call($ as never, cleanAsk())).toBe(
    `Dan agreed: make the branch chore/readings now, with git switch -c chore/readings in /repo, commit only ${TWENTY.join(', ')} on it, and open its PR. Winding down lets it start once, while nothing else is uncommitted.`,
  )
  expect(w.asked).toEqual([TWENTY_ASKED])
  expect(w.askedOptions).toEqual([['Open it (Recommended)', 'Do not']])
  expect(kept('cleanup')).toEqual([{ root: '/repo', branch: 'chore/readings', files: TWENTY, why: 'the reading belongs in the committed record' }])
})

// A file of the session's that becomes uncommitted while Dan reads the question is one he was not asked about.
const LATE = 'late/added-while-the-question-was-open.md'
for (const [form, files] of [
  ['in lines', [READINGS, 'f1.md', 'f2.md']],
  ['in one sentence', TWENTY],
] as const)
  test(`open_cleanup_branch, asking ${form}, records the files its question named and not a file that becomes uncommitted while Dan reads it, so the branch may not start beside that file (#3966)`, withDeps, async ($, on) => {
    const { w, clock } = watched(on, onMainDirty({ dirtyFiles: [...files] }))
    await startWrote($ as never, clock)
    for (const [i, f] of [...files.slice(1), LATE].entries()) expect(await call($ as never, edit(`/repo/${f}`, `e${i}`))).toBe('ran')
    await command($ as never, 'winddown')
    // Dan's answer to whatever is asked, given once the late file is uncommitted too.
    w.o.issueAnswers = new Proxy({} as Record<string, string>, {
      getOwnPropertyDescriptor: () => ({ configurable: true, enumerable: true, value: '' }),
      get: () => {
        w.o.dirtyFiles = [...files, LATE]
        return 'Open it (Recommended)'
      },
    })
    expect(await call($ as never, cleanAsk())).toBe(
      `Dan agreed: make the branch chore/readings now, with git switch -c chore/readings in /repo, commit only ${files.join(', ')} on it, and open its PR. Winding down lets it start once, while nothing else is uncommitted.`,
    )
    expect(w.asked.map(q => [q.includes('\n') ? 'in lines' : 'in one sentence', q.includes(LATE)])).toEqual([[form, false]])
    expect(w.o.dirtyFiles).toEqual([...files, LATE])
    expect(kept('cleanup')).toEqual([{ root: '/repo', branch: 'chore/readings', files: [...files], why: 'the reading belongs in the committed record' }])
    expect(await call($ as never, bash('git switch -c chore/readings', 's1'))).toMatch(
      / only, and late\/added-while-the-question-was-open\.md is uncommitted too\. /,
    )
  })

test('asleep, the cleanup question in one sentence is noted as it would be asked, its recommendation said once (#3966)', withDeps, async ($, on) => {
  const { w, clock } = watched(on, onMainDirty({ ask: 'Open it', dirtyFiles: TWENTY }))
  await wroteTwenty($ as never, clock)
  w.files[CURRENT] = asleepRecord()
  await call($ as never, cleanAsk())
  expect(w.asked).toEqual([])
  expect(w.appended.map(a => (JSON.parse(a.line) as { questions: string[] }).questions)).toEqual([[TWENTY_ASKED]])
})

// File names Dan would not read as written: the real name, the name as git status prints it, and
// the name as a question shows it. The second is under the name macOS gives a screenshot on a 12 hour clock.
const ODD_FILES: [string, string, string, string][] = [
  ['a line break', 'notes\ndraft.md', '"notes\\ndraft.md"', '"notes\\ndraft.md"'],
  ['the narrow no break space of a macOS screenshot name', `Screenshot 2026-12-01 at 10.48.18${String.fromCodePoint(0x202f)}AM.png`, '"Screenshot 2026-12-01 at 10.48.18\\342\\200\\257AM.png"', '"Screenshot 2026-12-01 at 10.48.18\\342\\200\\257AM.png"'],
  ['an HTML tag', 'docs/<b>.md', 'docs/<b>.md', '"docs/\\074b>.md"'],
]
const QUOTED_NOTE = 'A name in double quotes holds a character that might not show here as written: each such character is written with backslashes.'
for (const [kind, real, printed, shown] of ODD_FILES)
  for (const [form, beside] of [
    ['in lines', [READINGS]],
    ['in one sentence', TWENTY],
  ] as const)
    test(`open_cleanup_branch asks ${form} about a file whose name holds ${kind}, shows the name in double quotes behind backslashes, and records and tells the session the real name (#3966)`, withDeps, async ($, on) => {
      const { w, clock } = watched(on, onMainDirty({ ask: 'Open it (Recommended)', dirtyFiles: [...beside, printed] }))
      await startWrote($ as never, clock)
      for (const [i, f] of [...beside.slice(1), real].entries()) expect(await call($ as never, edit(`/repo/${f}`, `e${i}`))).toBe('ran')
      await command($ as never, 'winddown')
      const files = [...beside, real]
      expect(await call($ as never, cleanAsk())).toBe(
        `Dan agreed: make the branch chore/readings now, with git switch -c chore/readings in /repo, commit only ${files.join(', ')} on it, and open its PR. Winding down lets it start once, while nothing else is uncommitted.`,
      )
      const named = [...beside, shown].join(', ')
      expect(w.asked[0]).toContain(form === 'in lines' ? `\n- Not committed in /repo: ${named}. ${QUOTED_NOTE}\n` : `to commit ${named} (Claude recommends "Open it": the reading belongs in the committed record)? ${QUOTED_NOTE} Winding down lets it start `)
      expect([w.asked.length, w.asked[0]?.includes(real), w.asked[0]?.includes('\n') ? 'in lines' : 'in one sentence']).toEqual([1, false, form])
      expect(kept('cleanup')).toEqual([{ root: '/repo', branch: 'chore/readings', files, why: 'the reading belongs in the committed record' }])
    })

test('open_cleanup_branch asks nothing where even one sentence naming every file would be cut by the dialog, records nothing, and names leave_branch for the branch the folder is on, which then ends the wait on the files (#3966)', withDeps, async ($, on) => {
  const files = [READINGS, ...Array.from({ length: 59 }, (_, i) => `a/long/folder/of/this/project/file-${i}.ts`)]
  const { w, clock } = watched(on, onMainDirty({ ask: 'Open it', dirtyFiles: files }))
  await startWrote($ as never, clock)
  for (const [i, f] of files.slice(1).entries()) expect(await call($ as never, edit(`/repo/${f}`, `e${i}`))).toBe('ran')
  await command($ as never, 'winddown')
  expect(await call($ as never, cleanAsk())).toMatch(
    /^The question would not reach Dan whole \(The question: it is \d+ UTF-16 code units, and the dialog shows text whole only up to 1500; and as one sentence it is \d+ UTF-16 code units, which the dialog cuts at 2000\), so he was not asked and nothing was recorded: winding down still refuses the branch chore\/readings\. No reason fits, however short: tell Dan that this question cannot be drawn, and why\. These files can be left uncommitted instead: ask Dan with leave_branch about the branch main, which their folder is on, and winding down does not wait on the files his "Leave it as it is" covers\.$/,
  )
  expect(w.asked).toEqual([])
  expect(kept('cleanup')).toEqual([])
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: there are uncommitted changes \(/)
  // The way the refusal names is one the session can take: the wait on the files ends with Dan's answer.
  w.o.ask = 'Leave it as it is'
  expect(await call($ as never, branchAsk({ branch: 'main', recommend: 'Leave it as it is', reason: 'the readings are not ready to commit' }))).toBe(
    'Dan chose to leave the branch main in o/r as it is: winding down counts it settled, with 60 files uncommitted that the question counted and did not name: his answer covers no more than 60.',
  )
  expect((await stop($ as never)).block).toBeUndefined()
})

test('on a detached head no tool covers files the cleanup question cannot name, and its refusal says so: leave_branch takes no name there, and its answer about another branch covers no file (#3966)', withDeps, async ($, on) => {
  const files = [READINGS, ...Array.from({ length: 59 }, (_, i) => `a/long/folder/of/this/project/file-${i}.ts`)]
  const { w, clock } = watched(on, onMainDirty({ ask: 'Leave it as it is', dirtyFiles: files }))
  await startWrote($ as never, clock)
  for (const [i, f] of files.slice(1).entries()) expect(await call($ as never, edit(`/repo/${f}`, `e${i}`))).toBe('ran')
  await command($ as never, 'winddown')
  w.o.branch = ''
  expect(await call($ as never, cleanAsk())).toMatch(
    /No reason fits, however short: tell Dan that this question cannot be drawn, and why\. Their folder is on no branch that could be read \(a detached head names no branch\), so leave_branch covers none of these files: tell Dan that too, who can turn winding down off\.$/,
  )
  expect(w.asked).toEqual([])
  const leave = { recommend: 'Leave it as it is', reason: 'the readings are not ready to commit' }
  expect(await call($ as never, branchAsk({ branch: '', ...leave }))).toBe('"" is not a branch name git takes, so Dan was not asked and nothing was recorded.')
  expect(await call($ as never, branchAsk({ branch: 'main', ...leave }, 'b2'))).toBe('Dan chose to leave the branch main in o/r as it is: winding down counts it settled.')
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: there are uncommitted changes \(/)
})

test("open_cleanup_branch takes an answer in Dan's own words as no choice: no branch may start, and the session is told he has not answered (#3966)", withDeps, async ($, on) => {
  const { w, clock } = watched(on,onMainDirty({ ask: HIS_WORDS }))
  await startWrote($ as never, clock)
  await command($ as never, 'winddown')
  expect(await call($ as never, cleanAsk())).toBe(notAnsweredSaid('winding down still refuses the branch chore/readings'))
  expect(kept('cleanup')).toEqual([])
  expect(await call($ as never, bash('git switch -c chore/readings', 'c1'))).toMatch(/did not start a new branch/)
  w.o.ask = 'Open it'
  await call($ as never, cleanAsk({}, 'k2'))
  expect((kept('cleanup')).length).toBe(1)
  w.o.ask = HIS_WORDS
  expect(await call($ as never, cleanAsk({}, 'k3'))).toBe(notAnsweredSaid('winding down still refuses the branch chore/readings, and his earlier answer to open it no longer stands'))
  expect(kept('cleanup')).toEqual([])
  expect(await call($ as never, bash('git switch -c chore/readings', 'c2'))).toMatch(/did not start a new branch/)
})

test('asleep, each of the three questions is noted in one line with the recommendation, never asked (#3966)', withDeps, async ($, on) => {
  const { w, clock } = watched(on,onMainDirty({ ask: 'Open it' }))
  w.o.gh = { ...merged(), others: [openPr(31, 'aaa1111')] }
  await startWrote($ as never, clock)
  await command($ as never, 'winddown')
  w.files[CURRENT] = asleepRecord()
  await call($ as never, cleanAsk())
  await call($ as never, branchAsk({ branch: 'main' }))
  await call($ as never, prAsk(31))
  expect(w.asked).toEqual([])
  expect(w.appended.map(a => (JSON.parse(a.line) as { questions: string[] }).questions)).toEqual([
    ['Open the branch chore/readings to commit 1 file this session wrote, or not? Claude recommends "Open it": the reading belongs in the committed record.'],
    ['Leave the branch main in o/r as it is, or clean it up? Claude recommends "Clean it up": nothing is left to do on it.'],
    ['Leave PR #31 in o/r open, or merge it? Claude recommends "Merge it": its checks pass and nothing waits on a reviewer.'],
  ])
})

// ---- the finish check asks GitHub for a branch through the reader the questions use ----

// git matches a bare branch name against the tail of every reference, so feature/<name> answers for <name>.
const windDown = async ($: $T, clock: { settle: () => Promise<void> }) => {
  await start($, clock)
  expect(await call($, bash('git commit -m wip'))).toBe('ran')
  await command($, 'winddown')
  return (await stop($)).block
}

test('a branch of the session with no PR, gone here, is gone from GitHub too when GitHub holds only feature/<its name> (#3966)', withDeps, async ($, on) => {
  const { w, clock } = watched(on, { branch: 'fix-a', branchHere: false, githubRefs: ['refs/heads/main', 'refs/heads/feature/fix-a'] })
  expect(await windDown($ as never, clock)).toBeUndefined()
  expect(w.toasts).toEqual(['Wind down finished: safe to close this session.'])
})

test('a branch of the session with no PR, gone here and on GitHub under its own name, still holds winding down (#3966)', withDeps, async ($, on) => {
  const { clock } = watched(on, { branch: 'fix-a', branchHere: false, githubRefs: ['refs/heads/main', 'refs/heads/fix-a'] })
  expect(await windDown($ as never, clock)).toMatch(/^Winding down is not finished: there is no PR for fix-a yet\./)
})

test("a merged PR's branch is gone from GitHub when GitHub holds only feature/<its name> (#3966)", withDeps, async ($, on) => {
  const { w, clock } = watched(on, { gh: merged(), branchHere: false, githubRefs: ['refs/heads/main', 'refs/heads/feature/scope-modes-616'], verdict: { state: 'live', at: T0 } })
  expect(await windDown($ as never, clock)).toBeUndefined()
  expect(w.toasts).toEqual(['Wind down finished: safe to close this session.'])
})

test("a merged PR's branch on GitHub under its own name still holds winding down (#3966)", withDeps, async ($, on) => {
  const { clock } = watched(on, { gh: merged(), branchHere: false, githubRefs: ['refs/heads/main', 'refs/heads/scope-modes-616'], verdict: { state: 'live', at: T0 } })
  expect(await windDown($ as never, clock)).toMatch(/the branch scope-modes-616 still exists on GitHub/)
})

// Whether a branch is on this Mac has one reader, the questions' (asked of git with no color, and
// read by the branch's whole name). The finish check asks through it in both places it asks.
for (const [what, opts, holds] of [
  ["a merged PR's branch", { gh: merged(), branchOnGitHub: false, verdict: { state: 'live', at: T0 } }, /the branch scope-modes-616 still exists here/],
  ['a branch with no PR', { branchHere: false, githubRefs: ['refs/heads/main', 'refs/heads/scope-modes-616'] }, /there is no PR for scope-modes-616 yet/],
] as [string, Opts, RegExp][])
  test(`the finish check asks whether ${what} is on this Mac as the questions ask it (#3966)`, withDeps, async ($, on) => {
    const { w, clock } = watched(on, opts)
    expect(await windDown($ as never, clock)).toMatch(holds)
    const lists = w.runs.filter(x => x[0] === 'git' && x.includes('--list'))
    expect(lists.length).toBeGreaterThan(0)
    for (const x of lists) expect(x.slice(3)).toEqual(['branch', '--no-color', '--list', 'scope-modes-616'])
  })

// ---- what a session reads before it calls a tool ----

// A registration as the mod hands it over: the description and input schema a session is shown.
type Registered = {
  name: string
  description: string
  inputSchema: { properties: Record<string, { type: string; enum?: string[]; description: string }>; required: string[] }
}
const HIS_WORDS_RULE = 'An answer in his own words is a choice of neither answer: answer what he wrote, then ask again.'
const reasonSaid = (example: string) => `Why you recommend it, in one or two plain sentences of at most 160 characters, shown to Dan beside the answers ("${example}")`

test('each of the three tools tells a session to pass recommend and reason, in its description and in its input schema, and names no why (#3966 R1)', withDeps, async ($, on) => {
  const { w, clock } = watched(on, {})
  await start($ as never, clock)
  const of = (name: string) => {
    const r = w.registered.find(t => t.name === name) as Registered | undefined
    if (!r) throw new Error(`${name} was not registered`)
    return { ...r, fields: Object.keys(r.inputSchema.properties), required: r.inputSchema.required, recommend: r.inputSchema.properties.recommend, reason: r.inputSchema.properties.reason }
  }

  const pr = of('leave_pr_open')
  expect(pr.fields).toEqual(['pr', 'repo', 'recommend', 'reason', 'dan_said'])
  expect(pr.required).toEqual(['pr', 'recommend', 'reason'])
  expect(pr.recommend).toEqual({
    type: 'string',
    enum: ['Leave it open', 'Merge it', 'Leave it closed', 'Reopen it'],
    description: 'The answer you recommend to Dan: "Leave it open" or "Merge it" for an open PR, "Leave it closed" or "Reopen it" for a closed one',
  })
  expect(pr.reason).toEqual({ type: 'string', description: reasonSaid('its checks pass and nothing waits on a reviewer') })
  expect(
    pr.description.endsWith(
      ` Pass recommend, the answer you recommend (for an open PR "Leave it open" or "Merge it", for a closed one "Leave it closed" or "Reopen it"), and reason, why you recommend it: recommend merging or reopening as readily as leaving. The tool reads the PR and its branch itself and shows Dan that state with what each answer does, so the reason need not describe the state. ${HIS_WORDS_RULE}`,
    ),
  ).toBe(true)

  const branch = of('leave_branch')
  expect(branch.fields).toEqual(['branch', 'repo', 'recommend', 'reason'])
  expect(branch.required).toEqual(['branch', 'recommend', 'reason'])
  expect(branch.recommend).toEqual({ type: 'string', enum: ['Leave it as it is', 'Clean it up'], description: 'The answer you recommend to Dan: "Leave it as it is" or "Clean it up"' })
  expect(branch.reason).toEqual({ type: 'string', description: reasonSaid('another session stands on it') })
  expect(
    branch.description.endsWith(
      ` Pass recommend, the answer you recommend ("Leave it as it is" or "Clean it up"), and reason, why you recommend it: recommend cleaning up as readily as leaving. The tool reads the branch itself and shows Dan that state with what each answer does, so the reason need not describe the state. ${HIS_WORDS_RULE}`,
    ),
  ).toBe(true)

  const cleanup = of('open_cleanup_branch')
  expect(cleanup.fields).toEqual(['branch', 'recommend', 'reason'])
  expect(cleanup.required).toEqual(['branch', 'recommend', 'reason'])
  expect(cleanup.recommend).toEqual({ type: 'string', enum: ['Open it', 'Do not'], description: 'The answer you recommend to Dan: "Open it" or "Do not"' })
  expect(cleanup.reason).toEqual({ type: 'string', description: reasonSaid('the reading belongs in the committed record') })
  expect(
    cleanup.description.endsWith(
      ` Pass recommend, the answer you recommend ("Open it" or "Do not"), and reason, why you recommend it: recommend not opening it as readily as opening it. The tool reads the uncommitted files and the branch they are on itself and shows Dan that state with what each answer does, so the reason need not describe the state. ${HIS_WORDS_RULE}`,
    ),
  ).toBe(true)
})

// The last line of the file: its two closing checks read every world above.
closingChecks({ holds: ['cleanup branch', 'left branch', 'left open'], ownAsksOver: 20 })
