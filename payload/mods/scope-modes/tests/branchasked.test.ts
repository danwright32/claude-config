import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import {
  BRANCH_ANSWERS,
  CLEANUP_ANSWERS,
  MAX_REASON,
  PR_ANSWERS,
  branchQuestion,
  chosen,
  cleanBranchSaid,
  cleanupAsked,
  cleanupQuestion,
  leaveBranchSaid,
  notAnswered,
  optionsFor,
  prAnswersSaid,
  prQuestion,
  readBranchState,
  readCleanupState,
  recommendFault,
  stateLines,
  type BranchState,
  type Run,
} from '../hooks/branchasked.ts'

// #3966: the questions winding down asks about a branch or a pull request. Here git and GitHub answer
// as each test says; tests/test-winddown-branch-state.sh reads the same states from repositories it
// builds, since a mod's test cannot start a process.

type Gh = { prs: { number: number; state: string }[] } | { fails: string }
type Canned = {
  /** `git branch --list`, as git prints it. */
  list?: string
  /** git is set to color its output always: it does, unless asked for none. */
  colored?: true
  trees?: string
  status?: string | { fails: string }
  /** What git prints for the same files when it is not asked for every untracked file: a new folder as one line. */
  folded?: string
  /** GitHub's commit for the branch, 'none' where it has no such branch, or why it could not be asked. */
  remote?: { sha: string } | 'none' | { fails: string }
  /** Every reference GitHub holds, commit then name. With it, the name asked is matched as git matches it. */
  refs?: [string, string][]
  tip?: string
  /** GitHub's commit is not among this Mac's commits. */
  unfetched?: true
  /** Why git could not say whether GitHub's commit is on this Mac. */
  has?: { fails: string }
  /** The commits only the branch here holds, and the commits only GitHub's copy holds, as git counts them. */
  ahead?: string | { fails: string }
  behind?: string
  gh?: Gh
}
const runOf = (c: Canned = {}): Run => async argv => {
  const ok = (stdout = '') => ({ exitCode: 0, stdout, stderr: '' })
  const fail = (exitCode: number, stderr = '') => ({ exitCode, stdout: '', stderr })
  if (argv[0] === 'gh') {
    const gh = c.gh ?? { prs: [] }
    return 'fails' in gh ? fail(1, gh.fails) : ok(JSON.stringify(gh.prs))
  }
  if (argv.includes('--list')) return ok(c.colored && !argv.includes('--no-color') ? '+ \u001b[36mfix-a\u001b[m\n' : (c.list ?? '+ fix-a\n'))
  if (argv.includes('worktree')) return ok(c.trees ?? 'worktree /repo\nHEAD 111\nbranch refs/heads/main\n\nworktree /repo/wt\nHEAD aaa\nbranch refs/heads/fix-a\n')
  if (argv.includes('status') && c.folded !== undefined && !argv.includes('--untracked-files=all')) return ok(c.folded)
  if (argv.includes('status')) return typeof c.status === 'object' ? fail(128, c.status.fails) : ok(c.status ?? '')
  if (argv.includes('ls-remote') && c.refs) {
    // git matches the name asked against the tail of each reference: the whole of it, or from a slash.
    const asked = argv[argv.length - 1] as string
    const found = c.refs.filter(([, ref]) => (!argv.includes('--heads') || ref.startsWith('refs/heads/')) && (ref === asked || ref.endsWith(`/${asked}`)))
    return found.length ? ok(found.map(([sha, ref]) => `${sha}\t${ref}\n`).join('')) : fail(2)
  }
  if (argv.includes('ls-remote')) return c.remote === 'none' ? fail(2) : typeof c.remote === 'object' && 'fails' in c.remote ? fail(128, c.remote.fails) : ok(`${typeof c.remote === 'object' ? c.remote.sha : 'aaa'}\trefs/heads/fix-a\n`)
  if (argv.includes('rev-parse')) return ok(`${c.tip ?? 'aaa'}\n`)
  if (argv.includes('cat-file')) return c.unfetched ? fail(1) : c.has ? fail(128, c.has.fails) : ok()
  if (argv.includes('rev-list')) return typeof c.ahead === 'object' ? fail(128, c.ahead.fails) : ok(`${c.ahead ?? '0'}\t${c.behind ?? '0'}\n`)
  return fail(1, `unexpected: ${argv.join(' ')}`)
}
const ON_MAIN = { branch: 'main' }
const read = (c: Canned = {}, branch = 'fix-a') => readBranchState(runOf(c), { root: '/repo' }, 'o/r', branch)
const lines = (s: BranchState) => stateLines(s).join('\n')
const REC = { recommend: 'Clean it up', reason: 'its work is merged and nothing is left on it' }
const drawnFor = (state: BranchState, own: string[] = []) => {
  const d = branchQuestion({ branch: 'fix-a', repo: 'o/r', state, own, ...REC })
  if ('fault' in d) throw new Error(d.fault)
  return d
}
const ask = (state: BranchState, own: string[] = []) => drawnFor(state, own).question

describe('R3: the branch state in the question is read from git and GitHub', () => {
  test('a branch committed and pushed, with no pull request', async () => {
    const s = await read()
    expect(s).toEqual({ here: true, worktree: '/repo/wt', uncommitted: [], unpushed: 0, pr: null })
    expect(lines(s)).toBe(['- On this Mac: the branch is here, with a worktree at /repo/wt.', '- Not committed: nothing.', '- Not pushed: nothing, GitHub has every commit.', '- Pull request: none.'].join('\n'))
  })

  test('files not committed are counted and named from the worktree on the branch', async () => {
    const s = await read({ status: ' M a.txt\n?? notes.md\n' })
    expect(s.uncommitted).toEqual(['a.txt', 'notes.md'])
    expect(lines(s)).toContain('- Not committed: 2 files (a.txt, notes.md).')
  })

  test('a renamed file is named by its new name, and a name git quoted as the file it is', async () => {
    const s = await read({ status: 'R  old.txt -> new.txt\n?? "caf\\303\\251.md"\n?? "two words.md"\n' })
    expect(s.uncommitted).toEqual(['new.txt', 'café.md', 'two words.md'])
    expect(lines(s)).toContain('- Not committed: 3 files (new.txt, café.md, two words.md).')
  })

  test('the files of a new folder are each named, as the finish check reads them, never the folder as one file', async () => {
    const s = await read({ status: '?? drafts/one.md\n?? drafts/two.md\n', folded: '?? drafts/\n' })
    expect(s.uncommitted).toEqual(['drafts/one.md', 'drafts/two.md'])
  })

  test('commits not pushed are counted against GitHub, and a branch never pushed is said so', async () => {
    expect(lines(await read({ remote: { sha: 'bbb' }, ahead: '2' }))).toContain('- Not pushed: 2 commits.')
    expect(lines(await read({ remote: { sha: 'bbb' }, ahead: '1' }))).toContain('- Not pushed: 1 commit.')
    const never = await read({ remote: 'none', list: '  fix-a\n', trees: 'worktree /repo\nbranch refs/heads/main\n' })
    expect(never.unpushed).toBe('not on GitHub')
    expect(lines(never)).toContain('- Not pushed: the whole branch, which is not on GitHub.')
    expect(lines(never)).toContain('- On this Mac: the branch is here, with no worktree.')
  })

  test('a branch and GitHub\'s copy of it that differ are told apart: only this Mac ahead, only GitHub ahead, both, and not known', async () => {
    const differs = { remote: { sha: 'bbb' } } as const
    // Only this Mac holds commits the other lacks.
    const mac = await read({ ...differs, ahead: '2' })
    expect([mac.unpushed, mac.onlyOnGitHub]).toEqual([2, undefined])
    expect(lines(mac)).toContain('- Not pushed: 2 commits.')
    // Only GitHub does, and its commit is on this Mac to count from.
    const github = await read({ ...differs, behind: '1' })
    expect([github.unpushed, github.onlyOnGitHub]).toEqual([0, 1])
    expect(lines(github)).toContain("- Not pushed: nothing. GitHub's copy of the branch holds 1 commit that the branch here does not.")
    // Both do.
    const both = await read({ ...differs, ahead: '1', behind: '2' })
    expect([both.unpushed, both.onlyOnGitHub]).toEqual([1, 2])
    expect(lines(both)).toContain("- Not pushed: 1 commit. GitHub's copy of the branch holds 2 commits that the branch here does not.")
    // GitHub's commit is not on this Mac: it holds at least that one, and neither side can be counted.
    const unfetched = await read({ ...differs, unfetched: true, ahead: { fails: 'fatal: Invalid symmetric difference expression' } })
    expect([unfetched.unpushed, unfetched.onlyOnGitHub]).toEqual(['not counted', 'at least one'])
    expect(lines(unfetched)).toContain("- Not pushed: not counted, as GitHub's copy of the branch holds at least one commit that is not on this Mac.")
    expect(lines(unfetched)).not.toMatch(/\d+ commits? that/)
    // Not known: a read that fails, or an answer that is no pair of counts, is never a count.
    expect(lines(await read({ ...differs, has: { fails: 'fatal: not a git repository' } }))).toContain('- Not pushed: could not be read (fatal: not a git repository).')
    expect(lines(await read({ ...differs, ahead: { fails: 'fatal: bad revision' } }))).toContain('- Not pushed: could not be read (fatal: bad revision).')
    expect(lines(await read({ ...differs, ahead: 'many' }))).toContain('- Not pushed: could not be read (git counted the commits between the branch here and the one on GitHub in a form this tool does not know).')
    // Two different commits with no commit between them is no count either.
    expect(lines(await read(differs))).toContain('- Not pushed: could not be read (git counted no commit between the branch here and a different one on GitHub).')
    // The same commit in both places is asked nothing more.
    const same = await read({ unfetched: true, ahead: { fails: 'never asked' } })
    expect([same.unpushed, same.onlyOnGitHub]).toEqual([0, undefined])
  })

  test('a branch never pushed under its own name is not given the commit of another branch whose name ends with it', async () => {
    // GitHub holds only feature/fix-a, which the bare name fix-a matches by its tail.
    const never = await read({ refs: [['aaa', 'refs/heads/feature/fix-a']] })
    expect(never.unpushed).toBe('not on GitHub')
    expect(lines(never)).toContain('- Not pushed: the whole branch, which is not on GitHub.')
    // The answer is read by the reference's name, wherever its line falls.
    expect((await read({ refs: [['bbb', 'refs/heads/refs/heads/fix-a'], ['aaa', 'refs/heads/fix-a']] })).unpushed).toBe(0)
    expect((await read({ refs: [['bbb', 'refs/heads/refs/heads/fix-a']] })).unpushed).toBe('not on GitHub')
  })

  test('an open pull request and a merged one are read from GitHub, the open one first', async () => {
    expect(lines(await read({ gh: { prs: [{ number: 40, state: 'OPEN' }] } }))).toContain('- Pull request: #40, open.')
    expect(lines(await read({ gh: { prs: [{ number: 40, state: 'MERGED' }] } }))).toContain('- Pull request: #40, merged.')
    expect(lines(await read({ gh: { prs: [{ number: 39, state: 'CLOSED' }] } }))).toContain('- Pull request: #39, closed without merging.')
    expect((await read({ gh: { prs: [{ number: 38, state: 'MERGED' }, { number: 41, state: 'OPEN' }] } })).pr).toEqual({ number: 41, state: 'OPEN' })
  })

  test('a fact that cannot be read is said as not read, never as nothing', async () => {
    const text = lines(await read({ remote: { fails: 'fatal: unable to access origin' }, gh: { fails: 'error connecting to api.github.com' }, status: { fails: 'fatal: not a work tree' } }))
    expect(text).toContain('- Not pushed: could not be read (fatal: unable to access origin).')
    expect(text).toContain('- Pull request: could not be read (error connecting to api.github.com).')
    expect(text).toContain('- Not committed: could not be read (fatal: not a work tree).')
    expect(text).not.toContain('nothing')
    expect(text).not.toContain('none')
  })

  test('an answer that is not in the form asked for is said as not read, never as none, nothing or not here', async () => {
    const unknown = '- Pull request: could not be read (GitHub listed a pull request in a form this tool does not know).'
    expect(lines(await read({ gh: { prs: [{ number: 40, state: 'DRAFT' }] } }))).toContain(unknown)
    expect(lines(await read({ gh: { prs: [{ state: 'OPEN' } as never] } }))).toContain(unknown)
    // As many as were asked for may not be all there are, so finding no open one among them is not "none open".
    const full = Array.from({ length: 30 }, (_, i) => ({ number: i + 1, state: 'MERGED' }))
    expect(lines(await read({ gh: { prs: full } }))).toContain('- Pull request: could not be read (GitHub listed 30 pull requests for it, and may hold more).')
    expect((await read({ gh: { prs: [...full.slice(1), { number: 99, state: 'OPEN' }] } })).pr).toEqual({ number: 99, state: 'OPEN' })
    expect((await read({ gh: { prs: full.slice(1) } })).pr).toEqual({ number: 2, state: 'MERGED' })
    // git's own answers: a line that names no commit, a tip that is no commit, and a list with no worktree in it.
    expect(lines(await read({ remote: { sha: '' } }))).toContain('- Not pushed: could not be read (git listed the branch on GitHub in a form this tool does not know).')
    expect(lines(await read({ remote: { sha: 'aaa' }, tip: '' }))).toContain('- Not pushed: could not be read (git named no commit for the branch here).')
    const noTrees = lines(await read({ trees: '\n' }))
    expect(noTrees).toContain('- On this Mac: the branch is here, and whether a worktree is on it could not be read (git listed no worktree at all).')
    expect(noTrees).toContain('- Not committed: could not be read (git listed no worktree at all).')
    // A git set to color its output even into a pipe is asked for none, so the branch's name is read as it is.
    expect((await read({ colored: true })).here).toBe(true)
    expect((await readCleanupState(runOf({ colored: true }), '/repo', 'fix-a', ON_MAIN)).exists).toBe(true)
  })

  test('with no checkout to read, every fact of this Mac says why, and a branch not here has nothing to compare', async () => {
    const s = await readBranchState(runOf(), { unread: 'it is in another repository than this checkout' }, 'o/other', 'fix-a')
    expect(lines(s)).toBe(
      ['- On this Mac: could not be read (it is in another repository than this checkout).', '- Not committed: could not be read (it is in another repository than this checkout).', '- Not pushed: could not be read (it is in another repository than this checkout).', '- Pull request: none.'].join('\n'),
    )
    const absent = await read({ list: '' }, 'no-such-branch')
    expect(absent.here).toBe(false)
    expect(lines(absent)).toContain('- Not pushed: nothing to compare, as the branch is not on this Mac.')
  })

  test('the cleanup question reads whether the new branch exists, and takes the branch the files are on from the one reader of a checkout the mods share', async () => {
    expect(await readCleanupState(runOf({ list: '' }), '/repo', 'chore/readings', ON_MAIN)).toEqual({ on: 'main', exists: false })
    expect(await readCleanupState(runOf({ list: '  chore/readings\n' }), '/repo', 'chore/readings', ON_MAIN)).toEqual({ on: 'main', exists: true })
    // git is not asked for the branch a second time here: this stand-in answers that question with a failure.
    expect((await runOf()(['git', '-C', '/repo', 'branch', '--show-current'])).exitCode).toBe(1)
  })

  test('a detached head, a folder in no repository and a read that failed are each shown as what they are, never as a branch', async () => {
    const line = async (at: Parameters<typeof readCleanupState>[3]) => {
      const read = await readCleanupState(runOf({ list: '' }), '/repo', 'chore/readings', at)
      const asked = cleanupAsked('chore/readings', read)
      if ('fault' in asked) throw new Error(asked.fault)
      const c = cleanupQuestion({ branch: 'chore/readings', root: '/repo', files: ['readings.csv'], state: asked.state, recommend: 'Open it', reason: 'finishing needs the reading committed' })
      return 'question' in c ? c.question.split('\n')[3] : c.fault
    }
    expect(await line(ON_MAIN)).toBe('- That folder is on the branch: main.')
    expect(await line({ unreadable: 'a detached head names no branch' })).toBe('- That folder is on the branch: could not be read (a detached head names no branch).')
    expect(await line(null)).toBe('- That folder is on the branch: could not be read (the folder is in no repository).')
    expect(await line({ unreadable: 'git could not read the branch: fatal: not a git repository' })).toBe('- That folder is on the branch: could not be read (git could not read the branch: fatal: not a git repository).')
    // A reader that answered nothing it can use is a read that failed, never a branch with no name.
    expect(await line({ branch: '' })).toBe('- That folder is on the branch: could not be read (no branch was named for the folder).')
  })
})

const STATE: BranchState = { here: true, worktree: '/repo/wt', uncommitted: [], unpushed: 0, pr: null }

describe('R1: every question carries the recommended answer and why', () => {
  for (const [tool, answers] of [['leave_branch', BRANCH_ANSWERS], ['leave_pr_open, open', PR_ANSWERS.OPEN], ['leave_pr_open, closed', PR_ANSWERS.CLOSED], ['open_cleanup_branch', CLEANUP_ANSWERS]] as const)
    test(`${tool}: a call with no recommendation, one that is no answer of the question, or no reason is refused, saying what to pass`, () => {
      const pass = `Pass recommend, the answer you recommend to Dan, as exactly "${answers[0]}" or "${answers[1]}", and reason, one or two plain sentences (at most 160 characters) saying why you recommend it.`
      expect(recommendFault({ why: 'another session stands on it' } as never, answers)).toBe(`This question is asked only with a recommendation. ${pass}`)
      expect(recommendFault({ recommend: 'Whatever is best', reason: 'r' }, answers)).toBe(`"Whatever is best" is not an answer this question offers. ${pass}`)
      expect(recommendFault({ recommend: answers[1] }, answers)).toBe(`This question is asked only with the reason for the recommendation. ${pass}`)
      expect(recommendFault({ recommend: answers[0], reason: 'x'.repeat(MAX_REASON + 1) }, answers)).toBe(`The reason is 161 characters, and at most 160 are shown beside the answers. ${pass}`)
      // Either answer is recommended as easily as the other, and is drawn first and marked.
      for (const a of answers) {
        expect(recommendFault({ recommend: a, reason: 'x'.repeat(MAX_REASON) }, answers)).toBeUndefined()
        expect(optionsFor(answers, a)).toEqual([`${a} (Recommended)`, answers.find(x => x !== a) as string])
      }
    })

  test('each question shows the recommendation and its reason above what the answers do', () => {
    expect(ask(STATE)).toContain('Claude recommends "Clean it up": its work is merged and nothing is left on it.\nLeave it as it is: ')
    const pr = prQuestion({ pr: 'PR #31 in o/r', number: 31, state: 'OPEN', branch: 'fix-31', branchState: STATE, recommend: 'Leave it open', reason: 'Denys reviews it on Monday' })
    expect('question' in pr && pr.question).toContain('Claude recommends "Leave it open": Denys reviews it on Monday.\nLeave it open: ')
    const c = cleanupQuestion({ branch: 'chore/readings', root: '/repo', files: ['readings.csv'], state: { on: 'main', exists: false }, recommend: 'Do not', reason: 'the reading is a job of its own' })
    expect('question' in c && c.question).toContain('Claude recommends "Do not": the reading is a job of its own.\nOpen it: ')
  })
})

describe('R2: each answer says what it does to the branch on this Mac, its worktree and the branch on GitHub', () => {
  test('leave_branch, with no pull request', () => {
    expect(leaveBranchSaid(STATE)).toBe('Leave it as it is: nothing is deleted, on this Mac or on GitHub. Winding down does not wait on the branch.')
    expect(cleanBranchSaid(STATE)).toBe(
      'Clean it up: Claude deletes the branch on this Mac and removes its worktree. It has no pull request, so to finish Claude also deletes the branch on GitHub, or opens a pull request for it and merges that.',
    )
  })

  test('leave_branch, by the pull request read: merged, open, closed and unread each say what happens on GitHub', () => {
    const merged: BranchState = { ...STATE, pr: { number: 40, state: 'MERGED' } }
    expect(leaveBranchSaid(merged)).toBe('Leave it as it is: the branch and its worktree stay on this Mac. Claude may still delete the branch on GitHub, as pull request #40 is merged.')
    expect(cleanBranchSaid(merged)).toBe('Clean it up: Claude deletes the branch on this Mac and removes its worktree. The branch on GitHub is deleted too. Pull request #40 is merged, so its work is kept.')
    // A merged pull request's branch is usually gone from GitHub already: nothing there is left to delete, and nothing reads as never pushed.
    const gone: BranchState = { ...merged, unpushed: 'not on GitHub' }
    expect(stateLines(gone)[2]).toBe('- Not pushed: not compared, as the branch is no longer on GitHub (pull request #40 is merged).')
    expect(leaveBranchSaid(gone)).toBe('Leave it as it is: the branch and its worktree stay on this Mac.')
    expect(cleanBranchSaid(gone)).toBe('Clean it up: Claude deletes the branch on this Mac and removes its worktree. Pull request #40 is merged, so its work is kept.')
    const unknown: BranchState = { ...STATE, unpushed: 'not on GitHub', pr: { unread: 'no network' } }
    expect(stateLines(unknown)[2]).toBe('- Not pushed: the branch is not on GitHub, and whether a pull request merged it could not be read.')
    expect(cleanBranchSaid(unknown)).toContain(' Deleting it loses every commit on it that was never merged, as none is on GitHub, unless that is saved first.')
    const open: BranchState = { ...STATE, worktree: null, pr: { number: 40, state: 'OPEN' } }
    expect(leaveBranchSaid(open)).toBe(
      'Leave it as it is: the branch stays on this Mac. Winding down does not wait on the branch here. This answer settles nothing about pull request #40: once that is merged, Claude may still delete the branch on GitHub.',
    )
    expect(cleanBranchSaid(open)).toBe('Clean it up: Claude deletes the branch on this Mac. Pull request #40 is merged first, and the branch on GitHub is deleted too.')
    expect(cleanBranchSaid({ ...STATE, pr: { number: 40, state: 'CLOSED' } })).toContain('Pull request #40, closed without merging, is reopened and merged first, and the branch on GitHub is deleted too.')
    expect(cleanBranchSaid({ ...STATE, pr: { unread: 'no network' } })).toContain('Whether the branch on GitHub is deleted depends on its pull request, which could not be read.')
  })

  test('leave_branch, with a pull request open or closed without merging: leaving says what stays on this Mac, and never that nothing is deleted on GitHub, since the merge of a pull request of the session ends with its branch deleted there', () => {
    const open = { number: 40, state: 'OPEN' } as const
    const closed = { number: 40, state: 'CLOSED' } as const
    const WAIT = ' Winding down does not wait on the branch here.'
    const OPEN = ' This answer settles nothing about pull request #40: once that is merged, Claude may still delete the branch on GitHub.'
    const CLOSED = ' This answer settles nothing about pull request #40, closed without merging: if that is reopened and merged, Claude may still delete the branch on GitHub.'
    expect(leaveBranchSaid({ ...STATE, pr: open })).toBe(`Leave it as it is: the branch and its worktree stay on this Mac.${WAIT}${OPEN}`)
    expect(leaveBranchSaid({ ...STATE, pr: closed })).toBe(`Leave it as it is: the branch and its worktree stay on this Mac.${WAIT}${CLOSED}`)
    expect(leaveBranchSaid({ ...STATE, worktree: '/repo', mainFolder: true, pr: open })).toBe(`Leave it as it is: the branch stays on this Mac, and /repo stays on it.${WAIT}${OPEN}`)
    expect(leaveBranchSaid({ ...STATE, worktree: NO_NETWORK, uncommitted: NO_NETWORK, pr: closed })).toBe(`Leave it as it is: the branch stays on this Mac, with any worktree on it.${WAIT}${CLOSED}`)
    // A branch that is not here, or was not read here, is not said to be waited on here.
    const absent: BranchState = { here: false, worktree: null, uncommitted: [], unpushed: null, pr: open }
    expect(leaveBranchSaid(absent)).toBe(`Leave it as it is: nothing on this Mac is deleted, and the branch is not here.${OPEN}`)
    // GitHub was not asked for a branch that is not here, and a closed pull request's branch may be gone.
    expect(leaveBranchSaid({ ...absent, pr: closed })).toBe(
      'Leave it as it is: nothing on this Mac is deleted, and the branch is not here. This answer settles nothing about pull request #40, closed without merging: if that is reopened and merged, Claude may still delete the branch on GitHub if it is there.',
    )
    expect(leaveBranchSaid({ here: OTHER_REPO, worktree: OTHER_REPO, uncommitted: OTHER_REPO, unpushed: OTHER_REPO, pr: open })).toBe(
      `Leave it as it is: nothing on this Mac is deleted, and whether the branch is here could not be read.${OPEN}`,
    )
    // Read as not on GitHub, the branch has nothing there to delete.
    expect(leaveBranchSaid({ ...STATE, unpushed: 'not on GitHub', pr: closed })).toBe(
      `Leave it as it is: the branch and its worktree stay on this Mac.${WAIT} This answer settles nothing about pull request #40, closed without merging.`,
    )
    expect(leaveBranchSaid({ ...STATE, unpushed: 'not on GitHub', pr: open })).toBe(`Leave it as it is: the branch and its worktree stay on this Mac.${WAIT} This answer settles nothing about pull request #40.`)
    // The files a leave answer covers follow, as with any other pull request.
    expect(leaveBranchSaid({ ...STATE, uncommitted: ['notes.md'], pr: open }, { files: ['notes.md'], unnamed: 0 })).toBe(
      `Leave it as it is: the branch and its worktree stay on this Mac.${WAIT}${OPEN} This answer also leaves notes.md uncommitted: winding down does not wait for it to be committed, and the answer covers no other file.`,
    )
    // In every state with such a pull request, no leaving answer says nothing is deleted on GitHub.
    for (const pr of [open, closed])
      for (const s of [STATE, { ...STATE, worktree: null }, { ...STATE, unpushed: 3 }, { ...STATE, unpushed: NO_NETWORK }, { ...STATE, unpushed: 'not on GitHub' as const }, absent, UNFETCHED, DIVERGED])
        expect(leaveBranchSaid({ ...s, pr })).not.toMatch(/nothing is deleted, on this Mac or on GitHub|on GitHub is kept|stays on GitHub/)
  })

  test('leave_branch names what deleting would lose, from the state read, and the files a leave answer covers', () => {
    const risky: BranchState = { ...STATE, uncommitted: ['notes.md'], unpushed: 3 }
    expect(cleanBranchSaid(risky)).toContain(' Deleting it loses the 1 file not committed and the 3 commits not pushed, unless that is saved first.')
    expect(cleanBranchSaid({ ...STATE, unpushed: 'not on GitHub' })).toContain(' Deleting it loses every commit on it, as none is on GitHub, unless that is saved first.')
    expect(cleanBranchSaid(STATE)).not.toContain('loses')
    expect(leaveBranchSaid(risky, { files: ['notes.md'], unnamed: 0 })).toContain(' This answer also leaves notes.md uncommitted: winding down does not wait for it to be committed, and the answer covers no other file.')
  })

  test('leave_branch, with a pull request: the files sentence says no wait was ended and no file asks again, since the finish check reads uncommitted files only while it holds no pull request for the session', () => {
    for (const state of ['OPEN', 'MERGED', 'CLOSED'] as const) {
      const s: BranchState = { ...STATE, uncommitted: ['notes.md', 'plan.md'], pr: { number: 40, state } }
      const named = leaveBranchSaid(s, { files: ['notes.md', 'plan.md'], unnamed: 0 })
      expect(named.endsWith(' This answer also leaves notes.md, plan.md uncommitted: winding down does not wait for them to be committed, and the answer covers no other file.')).toBe(true)
      const counted = leaveBranchSaid(s, { files: [], unnamed: 2 })
      expect(
        counted.endsWith(
          " This answer also leaves 2 files this session wrote uncommitted, counted here and not named, as their names do not fit: winding down does not wait while no more than 2 of this session's files are uncommitted, and the answer covers no more than that.",
        ),
      ).toBe(true)
      for (const said of [named, counted]) {
        expect(said).not.toContain('asks again')
        expect(said).not.toContain('stops waiting for')
      }
    }
    expect(leaveBranchSaid({ ...STATE, uncommitted: ['a-name-too-long.md'] }, { files: [], unnamed: 1 })).toContain(
      " This answer also leaves 1 file this session wrote uncommitted, counted here and not named, as its name does not fit: winding down does not wait while no more than 1 of this session's files is uncommitted, and the answer covers no more than that.",
    )
  })

  // An answer's line never claims less loss than the state lines above it show.
  const NO_NETWORK = { unread: 'no network' }
  const OTHER_REPO = { unread: 'it is in another repository than this checkout' }
  const cleanUp = (s: BranchState) => ask(s).split('\n').slice(2).filter(l => !l.startsWith('Claude recommends') && !l.startsWith('Leave it as it is'))
  test('leave_branch, where the commits not pushed could not be read: cleaning up says it may lose them', () => {
    expect(cleanUp({ ...STATE, unpushed: NO_NETWORK, pr: { number: 40, state: 'OPEN' } })).toEqual([
      '- On this Mac: the branch is here, with a worktree at /repo/wt.',
      '- Not committed: nothing.',
      '- Not pushed: could not be read (no network).',
      '- Pull request: #40, open.',
      'Clean it up: Claude deletes the branch on this Mac and removes its worktree. Pull request #40 is merged first, and the branch on GitHub is deleted too. Whether it holds commits not pushed could not be read, so deleting it may lose them.',
    ])
  })

  // GitHub's copy of the branch holds a commit the branch here does not: its commit is not on this
  // Mac to count from, or it is and GitHub is ahead by one, or each side is ahead of the other.
  const UNFETCHED: BranchState = { ...STATE, unpushed: 'not counted', onlyOnGitHub: 'at least one' }
  const BEHIND: BranchState = { ...STATE, unpushed: 0, onlyOnGitHub: 1 }
  const DIVERGED: BranchState = { ...STATE, unpushed: 1, onlyOnGitHub: 2 }
  const MERGED = { number: 40, state: 'MERGED' } as const
  const NOT_COUNTED = ' Commits that are only here could not be counted, so deleting it may lose some.'
  const NO_PR = 'Clean it up: Claude deletes the branch on this Mac and removes its worktree. It has no pull request, so to finish Claude also deletes the branch on GitHub, or opens a pull request for it and merges that.'
  const WITH_MERGED = 'Clean it up: Claude deletes the branch on this Mac and removes its worktree. The branch on GitHub is deleted too. Pull request #40 is merged, so its work is kept.'
  const MAY_STILL = 'Leave it as it is: the branch and its worktree stay on this Mac. Claude may still delete the branch on GitHub, as pull request #40 is merged.'

  test('leave_branch, where GitHub holds a commit the branch here does not and no pull request is merged first: cleaning up says deleting the branch on GitHub loses it', () => {
    expect(cleanUp({ ...UNFETCHED, uncommitted: ['notes.md'] })).toEqual([
      '- On this Mac: the branch is here, with a worktree at /repo/wt.',
      '- Not committed: 1 file (notes.md).',
      "- Not pushed: not counted, as GitHub's copy of the branch holds at least one commit that is not on this Mac.",
      '- Pull request: none.',
      `${NO_PR} Deleting it loses the 1 file not committed, unless that is saved first.${NOT_COUNTED} Deleting it on GitHub loses at least one commit that is not on this Mac, unless that is saved first.`,
    ])
    expect(cleanBranchSaid(BEHIND)).toBe(`${NO_PR} Deleting it on GitHub loses the 1 commit there that the branch here lacks, unless that is saved first.`)
    expect(cleanBranchSaid(DIVERGED)).toBe(
      `${NO_PR} Deleting it loses the 1 commit not pushed, unless that is saved first. Deleting it on GitHub loses the 2 commits there that the branch here lacks, unless that is saved first.`,
    )
    // The commit's number is said only where it was read.
    expect(ask(UNFETCHED)).not.toMatch(/\d+ commits? (there|that|not pushed)/)
  })

  test('leave_branch, where GitHub holds a commit the branch here does not and its pull request is merged: both answers say what deleting the branch on GitHub loses', () => {
    expect(cleanBranchSaid({ ...UNFETCHED, pr: MERGED })).toBe(`${WITH_MERGED}${NOT_COUNTED} Deleting it on GitHub loses at least one commit that is not on this Mac, unless pull request #40 merged it.`)
    expect(cleanBranchSaid({ ...BEHIND, pr: MERGED })).toBe(`${WITH_MERGED} Deleting it on GitHub loses the 1 commit there that the branch here lacks, unless pull request #40 merged it.`)
    expect(cleanBranchSaid({ ...DIVERGED, pr: MERGED })).toBe(
      `${WITH_MERGED} Deleting it loses the 1 commit not pushed, unless that is saved first. Deleting it on GitHub loses the 2 commits there that the branch here lacks, unless pull request #40 merged them.`,
    )
    expect(leaveBranchSaid({ ...UNFETCHED, pr: MERGED })).toBe(`${MAY_STILL} Deleting it on GitHub loses at least one commit that is not on this Mac, unless pull request #40 merged it.`)
    expect(leaveBranchSaid({ ...BEHIND, pr: MERGED })).toBe(`${MAY_STILL} Deleting it on GitHub loses the 1 commit there that the branch here lacks, unless pull request #40 merged it.`)
    expect(leaveBranchSaid({ ...DIVERGED, pr: MERGED })).toBe(`${MAY_STILL} Deleting it on GitHub loses the 2 commits there that the branch here lacks, unless pull request #40 merged them.`)
    // Commits only this Mac holds stay on the branch a leaving answer keeps, so none is said to be lost.
    expect(leaveBranchSaid({ ...STATE, unpushed: 3, pr: MERGED })).toBe(MAY_STILL)
  })

  test('leave_branch, where what GitHub holds was not read and no pull request is merged first: an answer that may delete the branch on GitHub says it may lose commits', () => {
    expect(leaveBranchSaid({ ...STATE, unpushed: NO_NETWORK, pr: MERGED })).toBe(
      'Leave it as it is: the branch and its worktree stay on this Mac. Claude may still delete the branch on GitHub if it is there, and with it any commit only GitHub holds, as pull request #40 is merged.',
    )
    expect(leaveBranchSaid({ ...STATE, unpushed: NO_NETWORK, pr: NO_NETWORK })).toBe(
      'Leave it as it is: the branch and its worktree stay on this Mac. Whether Claude still deletes the branch on GitHub, and with it any commit only GitHub holds, depends on its pull request, which could not be read.',
    )
    expect(cleanBranchSaid({ ...STATE, unpushed: NO_NETWORK })).toBe(
      'Clean it up: Claude deletes the branch on this Mac and removes its worktree. It has no pull request, so to finish Claude also deletes the branch on GitHub if it is there, or opens a pull request for it and merges that. Its commits not pushed and any commits only GitHub holds could not be read, so deleting it may lose them.',
    )
    // The pull request could not be read: the branch on GitHub may be deleted, so what that loses is said.
    expect(leaveBranchSaid({ ...UNFETCHED, pr: NO_NETWORK })).toBe(
      'Leave it as it is: the branch and its worktree stay on this Mac. Whether Claude still deletes the branch on GitHub depends on its pull request, which could not be read. Deleting it on GitHub loses at least one commit that is not on this Mac, unless that is saved first.',
    )
    expect(cleanBranchSaid({ ...BEHIND, pr: NO_NETWORK })).toBe(
      'Clean it up: Claude deletes the branch on this Mac and removes its worktree. Whether the branch on GitHub is deleted depends on its pull request, which could not be read. Deleting it on GitHub loses the 1 commit there that the branch here lacks, unless that is saved first.',
    )
    // A branch that is not on this Mac was not compared: whatever only GitHub holds goes with the branch there.
    const absent: BranchState = { here: false, worktree: null, uncommitted: [], unpushed: null, pr: null }
    expect(cleanBranchSaid(absent)).toBe(
      'Clean it up: Nothing of it is on this Mac to delete. It has no pull request, so to finish Claude also deletes the branch on GitHub if it is there, or opens a pull request for it and merges that. Deleting it there loses every commit that is only on GitHub.',
    )
  })

  test('leave_branch and leave_pr_open, where GitHub holds a commit the branch here does not and its pull request is open or closed: the pull request is merged first, so no commit on GitHub is said to be lost', () => {
    for (const state of ['OPEN', 'CLOSED'] as const) {
      const first = state === 'OPEN' ? 'Pull request #40 is merged first, and the branch on GitHub is deleted too.' : 'Pull request #40, closed without merging, is reopened and merged first, and the branch on GitHub is deleted too.'
      expect(cleanBranchSaid({ ...UNFETCHED, uncommitted: ['notes.md'], pr: { number: 40, state } })).toBe(
        `Clean it up: Claude deletes the branch on this Mac and removes its worktree. ${first} Deleting it loses the 1 file not committed, unless that is saved first.${NOT_COUNTED}`,
      )
      expect(cleanBranchSaid({ ...DIVERGED, pr: { number: 40, state } })).toBe(`Clean it up: Claude deletes the branch on this Mac and removes its worktree. ${first} Deleting it loses the 1 commit not pushed, unless that is saved first.`)
      expect(cleanBranchSaid({ ...BEHIND, pr: { number: 40, state } })).toBe(`Clean it up: Claude deletes the branch on this Mac and removes its worktree. ${first}`)
      for (const s of [UNFETCHED, BEHIND, DIVERGED]) expect(prAnswersSaid(state, s).join('\n')).not.toMatch(/Deleting it on GitHub|only GitHub holds|lost with it/)
    }
    expect(prAnswersSaid('OPEN', DIVERGED)[1]).toBe(
      'Merge it: Claude merges it, then deletes its branch on this Mac and on GitHub and removes its worktree. Deleting the branch loses the 1 commit not pushed, unless that is saved first.',
    )
    expect(prAnswersSaid('OPEN', UNFETCHED)[1]).toBe(
      'Merge it: Claude merges it, then deletes its branch on this Mac and on GitHub and removes its worktree. Commits that are only here could not be counted, so deleting the branch may lose some.',
    )
  })

  test('the tallest question, a branch in another repository whose pull request could not be read, is still drawn with a short reason', () => {
    const net = { unread: "fatal: unable to access 'https://github.com/o/r.git/': Could not resolve host: g" }
    for (const pr of [net, MERGED, null]) {
      const d = branchQuestion({ branch: 'fix-a', repo: 'o/r', state: { here: OTHER_REPO, worktree: OTHER_REPO, uncommitted: OTHER_REPO, unpushed: OTHER_REPO, pr }, own: [], recommend: 'Clean it up', reason: 'x'.repeat(26) })
      expect('fault' in d ? d.fault : '').toBe('')
    }
  })

  test('the state line of a pull request question says what only GitHub holds too', () => {
    const d = prQuestion({ pr: 'PR #31 in o/r', number: 31, state: 'OPEN', branch: 'fix-31', branchState: DIVERGED, recommend: 'Merge it', reason: 'its checks pass' })
    expect('question' in d && d.question.split('\n')[5]).toBe("- Not pushed: 1 commit. GitHub's copy of the branch holds 2 commits that the branch here does not.")
  })

  test('leave_branch, where the files not committed could not be read: cleaning up says it may lose them, beside what it is known to lose', () => {
    expect(cleanUp({ ...STATE, uncommitted: { unread: 'fatal: not a work tree' }, unpushed: 2 })).toEqual([
      '- On this Mac: the branch is here, with a worktree at /repo/wt.',
      '- Not committed: could not be read (fatal: not a work tree).',
      '- Not pushed: 2 commits.',
      '- Pull request: none.',
      'Clean it up: Claude deletes the branch on this Mac and removes its worktree. It has no pull request, so to finish Claude also deletes the branch on GitHub, or opens a pull request for it and merges that. Deleting it loses the 2 commits not pushed, unless that is saved first. Whether it holds files not committed could not be read, so deleting it may lose them.',
    ])
    // The main folder is moved to another branch with its files, read or not, so none of them is at risk.
    expect(cleanBranchSaid({ ...STATE, worktree: '/repo', mainFolder: true, uncommitted: { unread: 'fatal: not a work tree' } })).not.toContain('may lose')
  })

  test('leave_branch, where whether a worktree is on the branch could not be read: cleaning up says a worktree is removed if there is one, and what that may lose', () => {
    const unseen = { unread: 'fatal: not a git repository' }
    expect(cleanUp({ ...STATE, worktree: unseen, uncommitted: unseen })).toEqual([
      '- On this Mac: the branch is here, and whether a worktree is on it could not be read (fatal: not a git repository).',
      '- Not committed: could not be read (fatal: not a git repository).',
      '- Not pushed: nothing, GitHub has every commit.',
      '- Pull request: none.',
      'Clean it up: Claude deletes the branch on this Mac, and removes its worktree if it has one, which could not be read. It has no pull request, so to finish Claude also deletes the branch on GitHub, or opens a pull request for it and merges that. Whether it holds files not committed could not be read, so deleting it may lose them.',
    ])
  })

  test('leave_branch, where nothing of this Mac could be read: cleaning up says what it deletes if the branch is here, and that it may lose files and commits', () => {
    expect(cleanUp({ here: OTHER_REPO, worktree: OTHER_REPO, uncommitted: OTHER_REPO, unpushed: OTHER_REPO, pr: NO_NETWORK })).toEqual([
      '- On this Mac: could not be read (it is in another repository than this checkout).',
      '- Not committed: could not be read (it is in another repository than this checkout).',
      '- Not pushed: could not be read (it is in another repository than this checkout).',
      '- Pull request: could not be read (no network).',
      'Clean it up: Claude deletes the branch on this Mac if it is here, with any worktree on it. Whether it is here could not be read. Whether the branch on GitHub is deleted depends on its pull request, which could not be read. Its files not committed, its commits not pushed and any commits only GitHub holds could not be read, so deleting it may lose them.',
    ])
  })

  test('leave_branch, where the branch is not on this Mac or could not be read there: leaving names no branch or worktree that stays here', () => {
    const merged = { number: 40, state: 'MERGED' } as const
    const absent: BranchState = { here: false, worktree: null, uncommitted: [], unpushed: null, pr: merged }
    expect(ask(absent)).toBe(
      [
        'Leave the branch fix-a in o/r as it is, or clean it up?',
        'Read just now, from this Mac and GitHub:',
        '- On this Mac: the branch is not here.',
        '- Not committed: nothing.',
        '- Not pushed: nothing to compare, as the branch is not on this Mac.',
        '- Pull request: #40, merged.',
        'Claude recommends "Clean it up": its work is merged and nothing is left on it.',
        'Leave it as it is: nothing on this Mac is deleted, and the branch is not here. Claude may still delete the branch on GitHub if it is there, as pull request #40 is merged. Any commit there that pull request #40 did not merge is lost with it.',
        'Clean it up: Nothing of it is on this Mac to delete. The branch on GitHub is deleted too, if it is there. Pull request #40 is merged, so its work is kept. Any commit there that pull request #40 did not merge is lost with it.',
      ].join('\n'),
    )
    const unseen: BranchState = { here: OTHER_REPO, worktree: OTHER_REPO, uncommitted: OTHER_REPO, unpushed: OTHER_REPO, pr: merged }
    expect(leaveBranchSaid(unseen)).toBe(
      'Leave it as it is: nothing on this Mac is deleted, and whether the branch is here could not be read. Claude may still delete the branch on GitHub if it is there, and with it any commit only GitHub holds, as pull request #40 is merged.',
    )
    // Here, with a worktree that could not be read: no worktree is said to stay as a fact.
    expect(leaveBranchSaid({ ...STATE, worktree: NO_NETWORK, uncommitted: NO_NETWORK, pr: merged })).toBe(
      'Leave it as it is: the branch stays on this Mac, with any worktree on it. Claude may still delete the branch on GitHub, as pull request #40 is merged.',
    )
  })

  test('leave_branch, where the pull request could not be read: leaving does not say the branch on GitHub is kept', () => {
    expect(leaveBranchSaid({ ...STATE, pr: NO_NETWORK }, { files: ['notes.md'], unnamed: 0 })).toBe(
      'Leave it as it is: the branch and its worktree stay on this Mac. Whether Claude still deletes the branch on GitHub depends on its pull request, which could not be read. This answer also leaves notes.md uncommitted: winding down does not wait for it to be committed, and the answer covers no other file.',
    )
  })

  test('no answer says the branch on GitHub is deleted or stays where the state shows it is not there, or where GitHub was not asked', () => {
    const absent: BranchState = { here: false, worktree: null, uncommitted: [], unpushed: null, pr: null }
    const closed = { number: 40, state: 'CLOSED' } as const
    // No pull request and never pushed: nothing is on GitHub to delete.
    expect(cleanBranchSaid({ ...STATE, unpushed: 'not on GitHub' })).toBe(
      'Clean it up: Claude deletes the branch on this Mac and removes its worktree. It has no pull request and is not on GitHub, so nothing is left there to delete. Deleting it loses every commit on it, as none is on GitHub, unless that is saved first.',
    )
    // No pull request, and GitHub was not asked for the branch, as it is not here to compare.
    expect(cleanBranchSaid(absent)).toBe(
      'Clean it up: Nothing of it is on this Mac to delete. It has no pull request, so to finish Claude also deletes the branch on GitHub if it is there, or opens a pull request for it and merges that. Deleting it there loses every commit that is only on GitHub.',
    )
    // A closed pull request's branch may be gone from GitHub: it is pushed there again first, and is then there to delete.
    expect(cleanBranchSaid({ ...STATE, unpushed: 'not on GitHub', pr: closed })).toBe(
      'Clean it up: Claude deletes the branch on this Mac and removes its worktree. GitHub reopens no pull request whose branch is gone, so the branch is pushed there again first: pull request #40, closed without merging, is then reopened and merged, and the branch on GitHub is deleted too. Deleting it loses any commit on it that pull request #40 does not hold, unless that is saved first.',
    )
    // The same of the answer that reopens it: the branch is pushed first, and is then on GitHub to delete.
    expect(prAnswersSaid('CLOSED', { ...STATE, unpushed: 'not on GitHub' })[1]).toBe(
      'Reopen it: GitHub reopens no pull request whose branch is gone, so Claude first pushes the branch there again, reopens it and merges it, then deletes its branch on this Mac and on GitHub and removes its worktree. Deleting the branch loses any commit on it that the pull request does not hold, unless that is saved first.',
    )
    expect(prAnswersSaid('CLOSED', { ...STATE, worktree: '/repo', mainFolder: true, unpushed: 'not on GitHub' })[1]).toBe(
      'Reopen it: GitHub reopens no pull request whose branch is gone, so Claude first pushes the branch there again, reopens it and merges it, then moves /repo to another branch and deletes its branch on this Mac and on GitHub. Deleting the branch loses any commit on it that the pull request does not hold, unless that is saved first.',
    )
    // A pull request keeps its own commits on GitHub, so no answer about one says every commit on the branch is lost.
    for (const state of ['OPEN', 'CLOSED'] as const) {
      expect(prAnswersSaid(state, { ...STATE, unpushed: 'not on GitHub' }).join('\n')).not.toContain('every commit on it')
      expect(cleanBranchSaid({ ...STATE, unpushed: 'not on GitHub', pr: { number: 40, state } })).not.toContain('every commit on it')
    }
    expect(prAnswersSaid('OPEN', { ...STATE, unpushed: 'not on GitHub' })[1]).toBe(
      'Merge it: Claude merges it, then deletes its branch on this Mac and removes its worktree. Deleting the branch loses any commit on it that the pull request does not hold, unless that is saved first.',
    )
    expect(cleanBranchSaid({ ...absent, pr: closed })).toBe(
      'Clean it up: Nothing of it is on this Mac to delete. Pull request #40, closed without merging, is reopened and merged first, and the branch on GitHub is deleted too, if it is there.',
    )
    expect(cleanBranchSaid({ ...absent, pr: { number: 40, state: 'OPEN' } })).toBe('Clean it up: Nothing of it is on this Mac to delete. Pull request #40 is merged first, and the branch on GitHub is deleted too.')
    expect(prAnswersSaid('CLOSED', { ...STATE, worktree: null, unpushed: 'not on GitHub' })[0]).toBe(
      'Leave it closed: nothing is merged and nothing is deleted. Its branch stays as it is on this Mac, and is not on GitHub. Winding down does not wait on it while it stays closed, and the answer does not cover it once reopened.',
    )
    expect(prAnswersSaid('CLOSED', { ...STATE, unpushed: 'not on GitHub' })[0]).toBe(
      'Leave it closed: nothing is merged and nothing is deleted. Its branch stays as it is on this Mac, with its worktree, and is not on GitHub. Winding down does not wait on it while it stays closed, and the answer does not cover it once reopened.',
    )
    expect(prAnswersSaid('CLOSED', absent)[0]).toBe(
      'Leave it closed: nothing is merged and nothing is deleted. Its branch stays as it is on GitHub if it is there, and is not on this Mac. Winding down does not wait on it while it stays closed, and the answer does not cover it once reopened.',
    )
    expect(prAnswersSaid('OPEN', absent)[0]).toBe(
      'Leave it open: nothing is merged and nothing is deleted. Its branch stays as it is on GitHub, and is not on this Mac. Winding down does not wait on it as it stands, and the answer covers no later push.',
    )
  })

  test('leave_branch, where the branch is read as not on GitHub and its pull request is open: cleaning up does not say the branch on GitHub is deleted', () => {
    const open = { number: 40, state: 'OPEN' } as const
    expect(cleanBranchSaid({ ...STATE, unpushed: 'not on GitHub', pr: open })).toBe(
      'Clean it up: Claude deletes the branch on this Mac and removes its worktree. Pull request #40 is merged first. The branch is not on GitHub, so nothing is left there to delete. Deleting it loses any commit on it that pull request #40 does not hold, unless that is saved first.',
    )
    // Read as there, the branch on GitHub still goes after the merge.
    expect(cleanBranchSaid({ ...STATE, pr: open })).toContain('Pull request #40 is merged first, and the branch on GitHub is deleted too.')
    // Whatever the pull request read, a branch read as not on GitHub is deleted there only where it is pushed again first.
    for (const pr of [null, open, { number: 40, state: 'MERGED' } as const, NO_NETWORK])
      expect(cleanBranchSaid({ ...STATE, unpushed: 'not on GitHub', pr })).not.toContain('the branch on GitHub is deleted')
  })

  test('leave_branch, where the branch is read as not on GitHub and its pull request could not be read: no answer makes a deletion there depend on the pull request', () => {
    const s: BranchState = { ...STATE, unpushed: 'not on GitHub', pr: { unread: 'no network' } }
    expect(leaveBranchSaid(s)).toBe('Leave it as it is: the branch and its worktree stay on this Mac. The branch is not on GitHub, so nothing there is deleted.')
    expect(cleanBranchSaid(s)).toBe(
      'Clean it up: Claude deletes the branch on this Mac and removes its worktree. The branch is not on GitHub, so nothing is left there to delete. Whether it has a pull request could not be read. Deleting it loses every commit on it that was never merged, as none is on GitHub, unless that is saved first.',
    )
  })

  test("leave_branch, on the repository's main folder: cleaning up moves the folder to another branch, and removes nothing", async () => {
    const s = await read({ list: '* fix-a\n', trees: 'worktree /repo\nHEAD aaa\nbranch refs/heads/fix-a\n', status: ' M notes.md\n', gh: { prs: [{ number: 40, state: 'MERGED' }] } })
    expect(s.mainFolder).toBe(true)
    expect(stateLines(s)[0]).toBe("- On this Mac: the branch is here, checked out in the repository's main folder, /repo.")
    expect(leaveBranchSaid(s)).toBe('Leave it as it is: the branch stays on this Mac, and /repo stays on it. Claude may still delete the branch on GitHub, as pull request #40 is merged.')
    // The files not committed move with the folder, so none is said to be lost.
    expect(cleanBranchSaid(s)).toBe('Clean it up: Claude moves /repo to another branch, then deletes this branch on this Mac. The branch on GitHub is deleted too. Pull request #40 is merged, so its work is kept.')
    expect((await read()).mainFolder).toBeUndefined()
  })

  test('leave_pr_open: leaving deletes nothing, and merging or reopening ends with the branch deleted in both places, each worded from the branch state read', () => {
    expect(prAnswersSaid('OPEN', { ...STATE, worktree: null })).toEqual([
      'Leave it open: nothing is merged and nothing is deleted. Its branch stays as it is on GitHub and on this Mac. Winding down does not wait on it as it stands, and the answer covers no later push.',
      'Merge it: Claude merges it, then deletes its branch on this Mac and on GitHub.',
    ])
    expect(prAnswersSaid('CLOSED', STATE)).toEqual([
      'Leave it closed: nothing is merged and nothing is deleted. Its branch stays as it is on GitHub and on this Mac, with its worktree. Winding down does not wait on it while it stays closed, and the answer does not cover it once reopened.',
      'Reopen it: Claude reopens it and merges it, then deletes its branch on this Mac and on GitHub and removes its worktree.',
    ])
    // A branch that is not here, or could not be read here, is not said to stay or to be deleted here.
    expect(prAnswersSaid('OPEN', { here: false, worktree: null, uncommitted: [], unpushed: null, pr: null })).toEqual([
      'Leave it open: nothing is merged and nothing is deleted. Its branch stays as it is on GitHub, and is not on this Mac. Winding down does not wait on it as it stands, and the answer covers no later push.',
      'Merge it: Claude merges it, then deletes its branch on GitHub. Nothing of it is on this Mac to delete.',
    ])
    expect(prAnswersSaid('OPEN', { here: OTHER_REPO, worktree: OTHER_REPO, uncommitted: OTHER_REPO, unpushed: OTHER_REPO, pr: null })).toEqual([
      'Leave it open: nothing is merged and nothing is deleted. Its branch stays as it is on GitHub, and on this Mac, where it could not be read. Winding down does not wait on it as it stands, and the answer covers no later push.',
      'Merge it: Claude merges it, then deletes its branch on GitHub, and on this Mac if it is here, with any worktree on it. Whether it is here could not be read. Whether the branch holds files not committed or commits not pushed could not be read, so deleting the branch may lose either.',
    ])
    expect(prAnswersSaid('OPEN', { ...STATE, worktree: NO_NETWORK, uncommitted: NO_NETWORK })[1]).toBe(
      'Merge it: Claude merges it, then deletes its branch on this Mac and on GitHub and removes any worktree on it. Whether the branch holds files not committed could not be read, so deleting the branch may lose them.',
    )
    // What deleting the branch loses is said beside the answer that deletes it, as it is for a branch.
    expect(prAnswersSaid('OPEN', { ...STATE, uncommitted: ['notes.md'], unpushed: 3 })[1]).toBe(
      'Merge it: Claude merges it, then deletes its branch on this Mac and on GitHub and removes its worktree. Deleting the branch loses the 1 file not committed and the 3 commits not pushed, unless that is saved first.',
    )
  })

  test("leave_pr_open, with the branch checked out in the repository's main folder: merging moves the folder to another branch, and no worktree is said to be removed", () => {
    const main: BranchState = { ...STATE, worktree: '/repo', mainFolder: true, uncommitted: ['notes.md'] }
    const d = prQuestion({ pr: 'PR #31 in o/r', number: 31, state: 'OPEN', branch: 'fix-31', branchState: main, recommend: 'Merge it', reason: 'its checks pass' })
    expect('question' in d && d.question).toBe(
      [
        'Leave PR #31 in o/r open, or merge it?',
        'Read just now, from this Mac and GitHub:',
        '- Pull request: #31, open, from the branch fix-31.',
        "- On this Mac: the branch is here, checked out in the repository's main folder, /repo.",
        '- Not committed: 1 file (notes.md).',
        '- Not pushed: nothing, GitHub has every commit.',
        'Claude recommends "Merge it": its checks pass.',
        'Leave it open: nothing is merged and nothing is deleted. Its branch stays as it is on GitHub and on this Mac, and /repo stays on it. Winding down does not wait on it as it stands, and the answer covers no later push.',
        'Merge it: Claude merges it, then moves /repo to another branch and deletes its branch on this Mac and on GitHub.',
      ].join('\n'),
    )
  })

  test('open_cleanup_branch: opening names the branch made, its pull request and its deletion, and declining names what stays', () => {
    const c = cleanupQuestion({ branch: 'chore/readings', root: '/repo', files: ['readings.csv', 'log.md'], state: { on: 'main', exists: false }, recommend: 'Open it', reason: 'finishing needs the reading committed' })
    expect('question' in c && c.question).toBe(
      [
        'Open the branch chore/readings to commit 2 files this session wrote, or not?',
        'Read just now, from this Mac:',
        '- Not committed in /repo: readings.csv, log.md.',
        '- That folder is on the branch: main.',
        '- The branch chore/readings: not on this Mac yet.',
        'Claude recommends "Open it": finishing needs the reading committed.',
        'Open it: Claude makes the branch chore/readings on this Mac, commits only these files on it, pushes it to GitHub as a pull request and merges that. Once merged, the branch is deleted on this Mac and on GitHub. No worktree is made.',
        'Do not: no branch is made, on this Mac or on GitHub. The files stay uncommitted, and this answer settles nothing about them.',
      ].join('\n'),
    )
  })

  test('open_cleanup_branch, where whether the branch is already on this Mac could not be read: opening says the branch cannot be made if one is', () => {
    const c = cleanupQuestion({ branch: 'chore/readings', root: '/repo', files: ['readings.csv'], state: { on: 'main', exists: { unread: 'fatal: not a git repository' } }, recommend: 'Open it', reason: 'finishing needs the reading committed' })
    const lines = 'question' in c ? c.question.split('\n') : []
    expect(lines[4]).toBe('- The branch chore/readings: could not be read (fatal: not a git repository).')
    expect(lines[6]).toBe(
      'Open it: Claude makes the branch chore/readings on this Mac, commits only this file on it, pushes it to GitHub as a pull request and merges that. Once merged, the branch is deleted on this Mac and on GitHub. No worktree is made. Whether a branch of that name is already on this Mac could not be read: if one is, this branch cannot be made.',
    )
  })

  test('a branch already on this Mac is a fault of the cleanup call, in words that say what to pass, and one not here or not read is none', () => {
    expect(cleanupAsked('chore/readings', { on: 'main', exists: true })).toEqual({ fault: 'The branch chore/readings is already on this Mac, so it cannot be opened as a new branch: pass a name no branch has yet.' })
    expect(cleanupAsked('chore/readings', { on: 'main', exists: false })).toEqual({ state: { on: 'main', exists: false } })
    expect(cleanupAsked('chore/readings', { on: 'main', exists: { unread: 'no git' } })).toEqual({ state: { on: 'main', exists: { unread: 'no git' } } })
  })

  test('the whole leave_branch question, as drawn', () => {
    expect(ask({ ...STATE, uncommitted: ['notes.md'], unpushed: 3 }, ['notes.md'])).toBe(
      [
        'Leave the branch fix-a in o/r as it is, or clean it up?',
        'Read just now, from this Mac and GitHub:',
        '- On this Mac: the branch is here, with a worktree at /repo/wt.',
        '- Not committed: 1 file (notes.md).',
        '- Not pushed: 3 commits.',
        '- Pull request: none.',
        'Claude recommends "Clean it up": its work is merged and nothing is left on it.',
        'Leave it as it is: nothing is deleted, on this Mac or on GitHub. Winding down does not wait on the branch. This answer also leaves notes.md uncommitted: winding down does not wait for it to be committed, and the answer covers no other file.',
        'Clean it up: Claude deletes the branch on this Mac and removes its worktree. It has no pull request, so to finish Claude also deletes the branch on GitHub, or opens a pull request for it and merges that. Deleting it loses the 1 file not committed and the 3 commits not pushed, unless that is saved first.',
      ].join('\n'),
    )
  })

  test('a question too tall for the dialog counts the files, and one that still cannot be shown whole is not drawn', () => {
    const many = Array.from({ length: 5 }, (_, i) => `a/long/folder/of/this/project/holding/file-number-${i}.ts`)
    const reason = 'x'.repeat(MAX_REASON)
    const d = branchQuestion({ branch: 'fix-a', repo: 'o/r', state: { ...STATE, uncommitted: many, unpushed: 3, pr: { number: 40, state: 'CLOSED' } }, own: [], recommend: 'Clean it up', reason })
    expect('question' in d && d.question).toContain('- Not committed: 5 files, whose names do not fit in this question.')
    const c = cleanupQuestion({ branch: 'chore/readings', root: '/repo', files: Array.from({ length: 40 }, (_, i) => `a/long/folder/of/this/project/file-${i}.ts`), state: { on: 'main', exists: false }, recommend: 'Open it', reason })
    expect('fault' in c && c.fault).toMatch(/^The question: it is \d+ UTF-16 code units/)
  })
})

describe('what "Leave it as it is" covers is exactly what the question shows', () => {
  const short = (n: number) => Array.from({ length: n }, (_, i) => `f${i}.md`)
  const long = (n: number) => Array.from({ length: n }, (_, i) => `a/long/folder/of/this/project/holding/file-number-${i}.ts`)
  // The names the question shows as not committed, read back from its own line.
  const shown = (question: string): string[] => {
    const m = /^- Not committed: \d+ files? \((.*)\)\.$/m.exec(question)
    return m ? (m[1] as string).split(', ') : []
  }
  const leaveLine = (question: string) => question.split('\n').find(l => l.startsWith('Leave it as it is: ')) ?? ''

  for (const n of [1, 5, 6])
    test(`${n} files that fit are each named, in the state and in the answer, and the answer covers those names`, () => {
      const files = short(n)
      const d = drawnFor({ ...STATE, uncommitted: files }, files)
      expect(shown(d.question)).toEqual(files)
      expect(leaveLine(d.question)).toContain(` This answer also leaves ${files.join(', ')} uncommitted: winding down does not wait for ${n === 1 ? 'it' : 'them'} to be committed, and the answer covers no other file.`)
      expect(d.question).not.toContain(' more')
      expect(d.leaves).toEqual({ files, unnamed: 0 })
    })

  test('40 files that do not fit are counted in the state and in the answer, and the answer covers that number and no name', () => {
    const files = long(40)
    const d = drawnFor({ ...STATE, uncommitted: files }, files)
    expect(d.question).toContain('- Not committed: 40 files, whose names do not fit in this question.')
    expect(leaveLine(d.question)).toContain(
      " This answer also leaves 40 files this session wrote uncommitted, counted here and not named, as their names do not fit: winding down does not wait while no more than 40 of this session's files are uncommitted, and the answer covers no more than that.",
    )
    expect(d.question).not.toContain('file-number-')
    expect(d.leaves).toEqual({ files: [], unnamed: 40 })
  })

  for (const [kind, files] of [
    ['1 short name', short(1)],
    ['5 short names', short(5)],
    ['6 short names', short(6)],
    ['40 short names', short(40)],
    ['6 long names', long(6)],
    ['40 long names', long(40)],
  ] as [string, string[]][])
    test(`the answer covers every file, and no name the question did not show: ${kind}`, () => {
      const d = drawnFor({ ...STATE, uncommitted: files }, files)
      // The names recorded are the names shown, and what is not named is counted, never both.
      expect(d.leaves.files).toEqual(shown(d.question))
      expect(d.leaves.files.length + d.leaves.unnamed).toBe(files.length)
      expect(Math.min(d.leaves.files.length, d.leaves.unnamed)).toBe(0)
      // The answer names every file it covers, or names none and points at the ones named above it.
      const inAnswer = files.filter(f => leaveLine(d.question).includes(f))
      if (inAnswer.length) expect(inAnswer).toEqual(d.leaves.files)
      else if (d.leaves.files.length) expect(leaveLine(d.question)).toContain(files.length === 1 ? ' This answer also leaves that file uncommitted: ' : ` This answer also leaves those ${files.length} files uncommitted: `)
      else expect(leaveLine(d.question)).toContain(` This answer also leaves ${files.length} files this session wrote uncommitted, counted here and not named, `)
    })

  test('4 names that fit the question once and not twice are named in the state, and the answer covers them as "those 4 files"', () => {
    const files = long(4)
    const d = drawnFor({ ...STATE, uncommitted: files }, files)
    expect(shown(d.question)).toEqual(files)
    expect(leaveLine(d.question)).toBe(
      'Leave it as it is: nothing is deleted, on this Mac or on GitHub. Winding down does not wait on the branch. This answer also leaves those 4 files uncommitted: winding down does not wait for them to be committed, and the answer covers no other file.',
    )
    expect(d.leaves).toEqual({ files, unnamed: 0 })
  })

  test('one name that fits the question once and not twice is named in the state, and the answer covers it as "that file"', () => {
    const name = (len: number) => `${'n'.repeat(len)}.md`
    const at = (len: number) => drawnFor({ ...STATE, uncommitted: [name(len)] }, [name(len)])
    // The shortest name the answer no longer repeats.
    const len = Array.from({ length: 40 }, (_, i) => (i + 1) * 20).find(l => !leaveLine(at(l).question).includes(name(l))) as number
    const d = at(len)
    expect(shown(d.question)).toEqual([name(len)])
    expect(leaveLine(d.question)).toContain(' This answer also leaves that file uncommitted: winding down does not wait for it to be committed, and the answer covers no other file.')
    expect(d.leaves).toEqual({ files: [name(len)], unnamed: 0 })
  })

  test('"those files" is said only where every file the state names is one the answer covers: with another\'s file among them, names that do not fit twice are counted', () => {
    // Three such names alone are named above and covered as "those 3 files"; a fourth file, not the session's, ends that.
    const files = long(3)
    expect(drawnFor({ ...STATE, uncommitted: files }, files).leaves).toEqual({ files, unnamed: 0 })
    const d = drawnFor({ ...STATE, uncommitted: [...files, 'theirs.md'] }, files)
    expect(d.question).toContain('- Not committed: 4 files, whose names do not fit in this question.')
    expect(leaveLine(d.question)).not.toContain('those')
    expect(d.leaves).toEqual({ files: [], unnamed: 3 })
  })

  test('only the files this session wrote are covered, each by its name', () => {
    const d = drawnFor({ ...STATE, uncommitted: ['a.md', 'b.md', 'c.md'] }, ['a.md', 'c.md'])
    expect(shown(d.question)).toEqual(['a.md', 'b.md', 'c.md'])
    expect(leaveLine(d.question)).toContain(' This answer also leaves a.md, c.md uncommitted: winding down does not wait for them to be committed, and the answer covers no other file.')
    expect(d.leaves).toEqual({ files: ['a.md', 'c.md'], unnamed: 0 })
  })

  test('a file the state read does not show is never covered, whatever the caller hands in', () => {
    const ghost = drawnFor({ ...STATE, uncommitted: ['a.md'] }, ['ghost.md'])
    expect(ghost.leaves).toEqual({ files: [], unnamed: 0 })
    expect(ghost.question).not.toContain('ghost.md')
    const unread = drawnFor({ ...STATE, uncommitted: { unread: 'no network' } }, ['notes.md'])
    expect(unread.leaves).toEqual({ files: [], unnamed: 0 })
    expect(unread.question).not.toContain('notes.md')
    expect(unread.question).not.toContain('This answer also leaves')
  })

  test('where the names fit once and are covered as "those 4 files", a fifth file the caller hands in that the state does not hold is not covered', () => {
    const files = long(4)
    const d = drawnFor({ ...STATE, uncommitted: files }, [...files, 'ghost.md'])
    expect(leaveLine(d.question)).toContain(' This answer also leaves those 4 files uncommitted: ')
    expect(shown(d.question)).toEqual(files)
    expect(d.leaves).toEqual({ files, unnamed: 0 })
    expect(d.question).not.toContain('ghost.md')
  })

  test('the pull request question that counts its files still shows the commit, and hands back the commit it shows', () => {
    const head = 'aaa1111bbb2222ccc3333ddd4444eee5555fff66'
    const d = prQuestion({ pr: 'PR #31 in o/r', number: 31, state: 'OPEN', head, branch: 'fix-31', branchState: { ...STATE, uncommitted: long(40) }, recommend: 'Merge it', reason: 'its checks pass' })
    if ('fault' in d) throw new Error(d.fault)
    expect(d.question).toContain('- Not committed: 40 files, whose names do not fit in this question.')
    expect(d.question.split('\n')[2]).toBe('- Pull request: #31, open at commit aaa1111, from the branch fix-31.')
    expect(d.leaves).toEqual({ head })
  })

  test('the pull request question shows the commit a "Leave it open" answer is recorded against, and hands back that commit', () => {
    const head = 'aaa1111bbb2222ccc3333ddd4444eee5555fff66'
    const open = prQuestion({ pr: 'PR #31 in o/r', number: 31, state: 'OPEN', head, branch: 'fix-31', branchState: STATE, recommend: 'Merge it', reason: 'its checks pass' })
    expect('question' in open && open.question.split('\n')[2]).toBe('- Pull request: #31, open at commit aaa1111, from the branch fix-31.')
    expect('question' in open && open.leaves).toEqual({ head })
    // A closed one is recorded against no commit, so none is shown.
    const closed = prQuestion({ pr: 'PR #31 in o/r', number: 31, state: 'CLOSED', branch: 'fix-31', branchState: STATE, closedAs: 'its closing comment names PR #40', recommend: 'Reopen it', reason: 'its work is not in #40' })
    expect('question' in closed && closed.question.split('\n')[2]).toBe('- Pull request: #31, closed without merging, from the branch fix-31.')
    expect('question' in closed && closed.leaves).toEqual({ head: '' })
  })

  test('the cleanup question hands back the files "Open it" covers, which are the files it names', () => {
    const files = short(6)
    const c = cleanupQuestion({ branch: 'chore/readings', root: '/repo', files, state: { on: 'main', exists: false }, recommend: 'Open it', reason: 'finishing needs them committed' })
    expect('question' in c && c.question).toContain(`\n- Not committed in /repo: ${files.join(', ')}.\n`)
    expect('question' in c && c.opens).toEqual({ files })
  })

  test('the pull request question names every file that fits too, and counts them where they do not', () => {
    const pr = (uncommitted: string[]) => prQuestion({ pr: 'PR #31 in o/r', number: 31, state: 'OPEN', branch: 'fix-31', branchState: { ...STATE, uncommitted }, recommend: 'Merge it', reason: 'its checks pass' })
    const fits = pr(short(6))
    expect('question' in fits && shown(fits.question)).toEqual(short(6))
    const not = pr(long(40))
    expect('question' in not && not.question).toContain('- Not committed: 40 files, whose names do not fit in this question.')
  })
})

describe("an answer in Dan's own words is no choice of either answer", () => {
  test('only an answer of the question, marked recommended or not, is a choice', () => {
    expect(chosen('Clean it up', BRANCH_ANSWERS)).toBe('Clean it up')
    expect(chosen('Clean it up (Recommended)', BRANCH_ANSWERS)).toBe('Clean it up')
    expect(chosen('can you commit it without merging to main?', BRANCH_ANSWERS)).toBeUndefined()
    expect(chosen('Leave it as it is, but delete it on GitHub', BRANCH_ANSWERS)).toBeUndefined()
    expect(chosen('yes', CLEANUP_ANSWERS)).toBeUndefined()
    expect(chosen('Open it (Recommended)', CLEANUP_ANSWERS)).toBe('Open it')
    expect(chosen('Merge it', PR_ANSWERS.CLOSED)).toBeUndefined()
  })

  test('the session is told it was not answered, with his words, and to ask again', () => {
    expect(notAnswered('can you commit it without merging to main?', 'winding down still waits on the branch fix-a')).toBe(
      'Dan has not answered: he wrote "can you commit it without merging to main?". That is not a choice of either answer, so nothing is recorded as his decision and neither answer may be acted on: winding down still waits on the branch fix-a. Answer what he wrote, then ask him again with this tool.',
    )
  })
})
